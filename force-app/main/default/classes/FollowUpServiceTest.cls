@isTest
private class FollowUpServiceTest {

    // Lead inserts enqueue Gallabox (WhatsApp) jobs that call out.
    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setBody('{}');
            return res;
        }
    }

    // No test users are created: the running user owns the records, and the
    // owner-change tests use another existing active user when one exists.
    @testSetup
    static void setup() {
        insert new Project__c(Name = 'Follow-Up Project');
    }

    private static User rep() {
        return [SELECT Id, ManagerId FROM User WHERE Id = :UserInfo.getUserId()];
    }

    /** Another active Salesforce user, or null if the org has none. */
    private static User otherUser() {
        List<User> users = [
            SELECT Id FROM User
            WHERE IsActive = true AND Id != :UserInfo.getUserId()
              AND UserType = 'Standard' AND Profile.UserLicense.Name = 'Salesforce'
            LIMIT 1
        ];
        return users.isEmpty() ? null : users[0];
    }

    private static Lead newLead(Id ownerId) {
        Lead l = new Lead(LastName = 'Follow Lead', Company = 'N/A', Project__c = [SELECT Id FROM Project__c LIMIT 1].Id, Phone = '9811100011',
                          Round_Robin__c = false, OwnerId = ownerId);
        insert l;
        return l;
    }

    private static Follow_Up__c newFollowUp(Id leadId, Datetime due) {
        return new Follow_Up__c(Lead__c = leadId, Scheduled_Date__c = due,
                                Follow_Up_Type__c = 'Call', Subject__c = 'Call back');
    }

    private static Lead reloadLead(Id leadId) {
        return [SELECT Id, OwnerId, Rating, Status, Customer_Response__c, Customer_Response_Description__c,
                       Next_Follow_Up_Date__c, Last_Follow_Up_Date__c, Total_Follow_Ups__c
                FROM Lead WHERE Id = :leadId];
    }

    @isTest
    static void defaultsOwnerAndStatusFromLead() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        User owner = rep();
        Lead l = newLead(owner.Id);

        Follow_Up__c f = newFollowUp(l.Id, System.now().addDays(1));
        insert f;

        f = [SELECT OwnerId, Status__c, Reminder_Sent__c FROM Follow_Up__c WHERE Id = :f.Id];
        System.assertEquals(owner.Id, f.OwnerId, 'Owner = Lead owner.');
        System.assertEquals('Planned', f.Status__c, 'Status defaults to Planned.');
        System.assertEquals(false, f.Reminder_Sent__c);
    }

    @isTest
    static void responseSetsLeadRatingAndResponse() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead(UserInfo.getUserId());
        Follow_Up__c f = newFollowUp(l.Id, System.now().addHours(3));
        f.Customer_Response__c = 'RnR';
        f.Remarks__c = 'No answer';
        insert f;

        // Expected Rating = what the flow Lead_Rating_from_Customer_Response gives a Lead
        // edited directly with the same response (no Rating value typed in the test).
        Lead ref = new Lead(LastName = 'Reference', Company = 'N/A', Project__c = [SELECT Id FROM Project__c LIMIT 1].Id, Primary_Phone_No__c = TestLeadData.mobile());
        insert ref;

        Lead after = reloadLead(l.Id);
        System.assertEquals(ratingOnLeadFor(ref.Id, 'RnR'), after.Rating, 'Rating from the Lead flow.');
        System.assertEquals('RnR', after.Customer_Response__c);
        System.assertEquals('No answer', after.Customer_Response_Description__c);

        // A reason on both Leads, so responses that close the Lead (Lost / Unqualified) can save
        String reason = firstActiveValue(Lead.Lost_Unqualified_Reason__c);
        update new List<Lead>{
            new Lead(Id = l.Id, Lost_Unqualified_Reason__c = reason),
            new Lead(Id = ref.Id, Lost_Unqualified_Reason__c = reason)
        };

        // Every Follow-Up response that also exists on the Lead: copied, same Rating and
        // Status as a direct Lead edit (own limits: each response runs the Lead automation)
        Test.startTest();
        for (Schema.PicklistEntry e : Follow_Up__c.Customer_Response__c.getDescribe().getPicklistValues()) {
            String response = e.getValue();
            if (!e.isActive() || !FollowUpService.isLeadResponse(response)) continue;
            update new Follow_Up__c(Id = f.Id, Customer_Response__c = response);
            Lead expected = onLeadFor(ref.Id, response);
            Lead actual = reloadLead(l.Id);
            System.assertEquals(response, actual.Customer_Response__c);
            System.assertEquals(expected.Rating, actual.Rating, 'Rating for ' + response);
            System.assertNotEquals(null, actual.Status, 'Status for ' + response);
        }
        Test.stopTest();
    }

    @isTest
    static void closingResponseWithoutReasonIsShownOnFollowUp() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead(UserInfo.getUserId());
        Lead ref = new Lead(LastName = 'Reference', Company = 'N/A', Project__c = [SELECT Id FROM Project__c LIMIT 1].Id, Primary_Phone_No__c = TestLeadData.mobile());
        insert ref;

        // A response whose Lead Status needs the Lost/Unqualified Reason (found by trying it on the reference Lead)
        String closing;
        for (Schema.PicklistEntry e : Follow_Up__c.Customer_Response__c.getDescribe().getPicklistValues()) {
            if (!e.isActive() || !FollowUpService.isLeadResponse(e.getValue())) continue;
            Database.SaveResult r = Database.update(new Lead(Id = ref.Id, Customer_Response__c = e.getValue()), false);
            if (!r.isSuccess()) {
                closing = e.getValue();
                break;
            }
        }
        if (closing == null) return;   // no response closes the Lead in this org

        Follow_Up__c f = newFollowUp(l.Id, System.now().addDays(1));
        f.Customer_Response__c = closing;
        f.Remarks__c = 'Not buying';
        Boolean blocked = false;
        try {
            insert f;
        } catch (DmlException e) {
            blocked = true;
        }
        System.assert(blocked, 'The Lead error is shown on the follow-up.');
        System.assertEquals(null, reloadLead(l.Id).Customer_Response__c, 'Nothing saved on the Lead.');

        // With the reason on the Lead the same follow-up saves and closes the Lead
        update new Lead(Id = l.Id, Lost_Unqualified_Reason__c = firstActiveValue(Lead.Lost_Unqualified_Reason__c));
        f.Id = null;
        insert f;
        System.assertEquals(closing, reloadLead(l.Id).Customer_Response__c);
    }

    /** Rating the Lead flow sets for a response, read from a reference Lead. */
    private static String ratingOnLeadFor(Id refLeadId, String response) {
        return onLeadFor(refLeadId, response).Rating;
    }

    /** Rating / Status the Lead flow sets for a response, read from a reference Lead. */
    private static Lead onLeadFor(Id refLeadId, String response) {
        update new Lead(Id = refLeadId, Customer_Response__c = response);
        return [SELECT Rating, Status FROM Lead WHERE Id = :refLeadId];
    }

    private static String firstActiveValue(Schema.SObjectField field) {
        for (Schema.PicklistEntry e : field.getDescribe().getPicklistValues()) {
            if (e.isActive()) return e.getValue();
        }
        return null;
    }

    @isTest
    static void completionRequiresResponseAndRemarksAndStampsDates() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead(UserInfo.getUserId());
        Datetime first = System.now().addDays(1);
        Datetime second = System.now().addDays(3);
        Follow_Up__c f1 = newFollowUp(l.Id, first);
        Follow_Up__c f2 = newFollowUp(l.Id, second);
        insert new List<Follow_Up__c>{ f1, f2 };

        System.assertEquals(first, reloadLead(l.Id).Next_Follow_Up_Date__c, 'Next = earliest planned.');

        Boolean blocked = false;
        try {
            update new Follow_Up__c(Id = f1.Id, Status__c = 'Completed');
        } catch (DmlException e) {
            blocked = true;
        }
        System.assert(blocked, 'Completing without response and remarks is blocked.');

        update new Follow_Up__c(Id = f1.Id, Status__c = 'Completed',
                                Customer_Response__c = 'Follow-Up', Remarks__c = 'Call again Friday');

        Follow_Up__c done = [SELECT Completed_Date__c FROM Follow_Up__c WHERE Id = :f1.Id];
        System.assertNotEquals(null, done.Completed_Date__c, 'Completed Date stamped.');

        Lead after = reloadLead(l.Id);
        System.assertEquals(second, after.Next_Follow_Up_Date__c, 'Next moves to the remaining planned one.');
        System.assertEquals(done.Completed_Date__c, after.Last_Follow_Up_Date__c);
        Lead ref = new Lead(LastName = 'Reference', Company = 'N/A', Project__c = [SELECT Id FROM Project__c LIMIT 1].Id, Primary_Phone_No__c = TestLeadData.mobile());
        insert ref;
        System.assertEquals(ratingOnLeadFor(ref.Id, 'Follow-Up'), after.Rating, 'Rating from the Lead flow.');

        // Re-open clears the completed date
        update new Follow_Up__c(Id = f1.Id, Status__c = 'Planned');
        System.assertEquals(null, [SELECT Completed_Date__c FROM Follow_Up__c WHERE Id = :f1.Id].Completed_Date__c);
    }

    @isTest
    static void deleteAndUndeleteRecomputeDates() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead(UserInfo.getUserId());
        Follow_Up__c f = newFollowUp(l.Id, System.now().addDays(2));
        Follow_Up__c f2 = newFollowUp(l.Id, System.now().addDays(3));
        insert new List<Follow_Up__c>{ f, f2 };
        System.assertEquals(2, Integer.valueOf(reloadLead(l.Id).Total_Follow_Ups__c), 'Total after insert.');

        // Completing does not change the total
        update new Follow_Up__c(Id = f2.Id, Status__c = 'Completed',
                                Customer_Response__c = 'Follow-Up', Remarks__c = 'Spoke');
        System.assertEquals(2, Integer.valueOf(reloadLead(l.Id).Total_Follow_Ups__c), 'Total after completion.');

        delete f;
        System.assertEquals(1, Integer.valueOf(reloadLead(l.Id).Total_Follow_Ups__c), 'Total after delete.');
        System.assertEquals(null, reloadLead(l.Id).Next_Follow_Up_Date__c);

        undelete f;
        System.assertEquals(2, Integer.valueOf(reloadLead(l.Id).Total_Follow_Ups__c), 'Total after undelete.');
        System.assertNotEquals(null, reloadLead(l.Id).Next_Follow_Up_Date__c);
    }

    @isTest
    static void leadOwnerChangeMovesOpenFollowUps() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        User owner = rep();
        User newOwner = otherUser();
        Lead l = newLead(owner.Id);

        Follow_Up__c open = newFollowUp(l.Id, System.now().addDays(1));
        Follow_Up__c closed = newFollowUp(l.Id, System.now().addDays(-1));
        closed.Status__c = 'Completed';
        closed.Customer_Response__c = 'RnR';
        closed.Remarks__c = 'Done';
        insert new List<Follow_Up__c>{ open, closed };

        if (newOwner == null) return;   // single-user org: nothing to move to
        update new Lead(Id = l.Id, OwnerId = newOwner.Id);

        System.assertEquals(newOwner.Id, [SELECT OwnerId FROM Follow_Up__c WHERE Id = :open.Id].OwnerId,
            'Open follow-up moves with the Lead.');
        System.assertEquals(owner.Id, [SELECT OwnerId FROM Follow_Up__c WHERE Id = :closed.Id].OwnerId,
            'Completed follow-up keeps its owner.');
    }

    @isTest
    static void opportunityFollowUpSyncsAndMoves() {
        User owner = rep();
        User newOwner = otherUser();
        Project__c project = [SELECT Id FROM Project__c LIMIT 1];
        Opportunity o = new Opportunity(Name = 'FU Opp', StageName = 'Prospecting',
                                        CloseDate = Date.today().addDays(30),
                                        Project__c = project.Id, OwnerId = owner.Id);
        insert o;

        Follow_Up__c f = new Follow_Up__c(Opportunity__c = o.Id, Scheduled_Date__c = System.now().addDays(1),
                                          Customer_Response__c = 'Follow-Up', Remarks__c = 'Wants revisit');
        insert f;

        System.assertEquals(owner.Id, [SELECT OwnerId FROM Follow_Up__c WHERE Id = :f.Id].OwnerId,
            'Owner = Opportunity owner.');
        Opportunity after = [SELECT Customer_Response__c, Customer_Response_Description__c
                             FROM Opportunity WHERE Id = :o.Id];
        System.assertEquals('Follow-Up', after.Customer_Response__c);
        System.assertEquals('Wants revisit', after.Customer_Response_Description__c);

        Opportunity summary = [SELECT Next_Follow_Up_Date__c, Total_Follow_Ups__c FROM Opportunity WHERE Id = :o.Id];
        System.assertEquals(1, Integer.valueOf(summary.Total_Follow_Ups__c), 'Opportunity follow-up count.');
        System.assertNotEquals(null, summary.Next_Follow_Up_Date__c, 'Opportunity next follow-up date.');

        if (newOwner == null) return;
        update new Opportunity(Id = o.Id, OwnerId = newOwner.Id);
        System.assertEquals(newOwner.Id, [SELECT OwnerId FROM Follow_Up__c WHERE Id = :f.Id].OwnerId);
    }

    // Follow_Up_Reminder_Flow sends the bells and sets the two flags; the
    // service must re-arm them when the follow-up is rescheduled or re-opened.
    @isTest
    static void rescheduleAndReopenRearmAlerts() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead(rep().Id);
        Follow_Up__c f = newFollowUp(l.Id, System.now().addHours(-3));
        insert f;

        // As the flow does after sending the bells
        update new Follow_Up__c(Id = f.Id, Reminder_Sent__c = true, Escalated__c = true);
        Follow_Up__c after = fetch(f.Id)[0];
        System.assertEquals(true, after.Reminder_Sent__c, 'Flags kept when nothing else changes.');
        System.assertEquals(true, after.Escalated__c);

        // Rescheduled: both alerts re-armed
        update new Follow_Up__c(Id = f.Id, Scheduled_Date__c = System.now().addDays(1));
        after = fetch(f.Id)[0];
        System.assertEquals(false, after.Reminder_Sent__c);
        System.assertEquals(false, after.Escalated__c);

        // Completed, then re-opened: re-armed again
        update new Follow_Up__c(Id = f.Id, Reminder_Sent__c = true, Escalated__c = true);
        update new Follow_Up__c(Id = f.Id, Status__c = 'Completed',
                                Customer_Response__c = 'Follow-Up', Remarks__c = 'Call later');
        update new Follow_Up__c(Id = f.Id, Status__c = 'Planned');
        after = fetch(f.Id)[0];
        System.assertEquals(false, after.Reminder_Sent__c);
        System.assertEquals(false, after.Escalated__c);
    }

    @isTest
    static void bulkInsertSetsEarliestNextDate() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead(UserInfo.getUserId());
        List<Follow_Up__c> many = new List<Follow_Up__c>();
        Datetime base = System.now().addDays(1);
        for (Integer i = 0; i < 200; i++) {
            many.add(newFollowUp(l.Id, base.addHours(i)));
        }
        insert many;
        System.assertEquals(base, reloadLead(l.Id).Next_Follow_Up_Date__c);
        System.assertEquals(200, Integer.valueOf(reloadLead(l.Id).Total_Follow_Ups__c));
    }

    private static List<Follow_Up__c> fetch(Id followUpId) {
        return [
            SELECT Id, Name, Subject__c, OwnerId, Scheduled_Date__c, Reminder_Sent__c, Escalated__c,
                   Lead__r.Name, Opportunity__r.Name
            FROM Follow_Up__c WHERE Id = :followUpId
        ];
    }
}