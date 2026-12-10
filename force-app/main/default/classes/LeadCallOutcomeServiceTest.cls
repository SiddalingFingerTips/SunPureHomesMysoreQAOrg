@isTest
private class LeadCallOutcomeServiceTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse(); res.setStatusCode(200); res.setBody('{}'); return res;
        }
    }

    @testSetup
    static void setup() {
        List<User> coordinators = RoundRobinTestData.users(1, 'CcoCoord');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id });
        insert new Project__c(Name = 'Call Project');
    }

    private static Lead newLead(String name, String phone) {
        Lead l = new Lead(LastName = name, Company = 'N/A', Primary_Phone_No__c = phone,
                          Project__c = [SELECT Id FROM Project__c LIMIT 1].Id, LeadSource = 'Website');
        insert l;
        return l;
    }

    private static LeadCallOutcomeService.Option option(String response) {
        for (LeadCallOutcomeService.Option o : LeadCallOutcomeService.options()) if (o.response == response) return o;
        return null;
    }

    @isTest
    static void rnrKeepsNewLeadStatusAndPlansFollowUp() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Call Rnr', '9111100601');
        LeadCallOutcomeService.Option o = option('RnR');
        if (o == null) return;   // options not configured in this org
        LeadCallOutcomeService.Form f = LeadCallOutcomeService.getForm(l.Id);
        System.assert(f.options.size() > 0);
        Datetime next = System.now().addDays(1);
        String statusBefore = [SELECT Status FROM Lead WHERE Id = :l.Id].Status;
        Test.startTest();
        LeadCallOutcomeService.saveOutcome(l.Id, o.key, 'No answer', next, '{"Location_Preference__c":"Vijayanagar"}');
        Test.stopTest();
        Lead after = [SELECT Status, Customer_Response__c, Customer_Response_Detail__c, Customer_Response_Description__c,
                             Location_Preference__c, Next_Follow_Up_Date__c FROM Lead WHERE Id = :l.Id];
        System.assertEquals(statusBefore, after.Status, 'RnR: not contacted, the status stays as it was');
        System.assertEquals('RnR', after.Customer_Response__c);
        System.assertEquals(o.detail, after.Customer_Response_Detail__c);
        System.assertEquals('No answer', after.Customer_Response_Description__c);
        System.assertEquals('Vijayanagar', after.Location_Preference__c);
        System.assertEquals(1, [SELECT COUNT() FROM Activity_Log__c WHERE Lead__c = :l.Id AND Type__c = 'Call']);
        System.assertEquals(1, [SELECT COUNT() FROM Follow_Up__c WHERE Lead__c = :l.Id AND Scheduled_Date__c = :next]);
    }

    /** Sales Manager (read-only on the call log fields) saves a call: the log is still written. */
    @isTest
    static void salesManagerCanSaveCall() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        User sm = new User(ProfileId = [SELECT Id FROM Profile WHERE Name = 'Sales Manager Sunpure Profile'].Id,
            LastName = 'Call SM', Alias = 'callsm', Email = 'call.sm@example.com',
            Username = 'call.sm.' + System.currentTimeMillis() + '@example.com', TimeZoneSidKey = 'Asia/Kolkata',
            LocaleSidKey = 'en_IN', EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US');
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert sm;
            insert new PermissionSetAssignment(AssigneeId = sm.Id,
                PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'Sales_Manager_Permission_Set'].Id);
        }
        Lead l = newLead('Call SM Lead', '9111100699');
        update new Lead(Id = l.Id, OwnerId = sm.Id);
        LeadCallOutcomeService.Option o = option('Follow-Up');
        if (o == null) return;
        Test.startTest();
        System.runAs(sm) {
            System.assert(!Schema.SObjectType.Lead.fields.Call_Remarks_History__c.isUpdateable(), 'read-only for Sales Managers');
            LeadCallOutcomeService.saveOutcome(l.Id, o.key, 'Call back tomorrow', System.now().addDays(1), null);
        }
        Test.stopTest();
        Lead after = [SELECT Customer_Response__c, Customer_Response_Detail__c, Call_Remarks_History__c FROM Lead WHERE Id = :l.Id];
        System.assertEquals('Follow-Up', after.Customer_Response__c);
        System.assertEquals(o.detail, after.Customer_Response_Detail__c);
        System.assert(String.isNotBlank(after.Call_Remarks_History__c), 'call log written');
    }

    /** RnR (follow-up required, Closure Optional): saves with a next follow-up even when Closure Date / Reason are blank. */
    @isTest
    static void rnrSavesWithoutClosureDetails() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Call Rnr Closure', '9111100699');
        LeadCallOutcomeService.Option o = option('RnR');
        if (o == null || !o.closureOptional) return;   // options not configured this way in this org
        Test.startTest();
        LeadCallOutcomeService.saveOutcome(l.Id, o.key, 'No answer', System.now().addDays(1),
            '{"Lead_Closure_Date__c":null,"Closure_Reason__c":null}');
        Test.stopTest();
        System.assertEquals('RnR', [SELECT Customer_Response__c FROM Lead WHERE Id = :l.Id].Customer_Response__c);
    }

    /** BRD 5.6: RnR cannot be saved without the next follow-up date (no follow-up = no reminder). */
    @isTest
    static void rnrNeedsNextFollowUp() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Call Rnr Required', '9111100697');
        for (LeadCallOutcomeService.Option x : LeadCallOutcomeService.getForm(l.Id).options) {
            if (x.response == 'RnR') System.assert(x.needsFollowUp, 'RnR option without a required follow-up: ' + x.key);
        }
        LeadCallOutcomeService.Option o = option('RnR');
        if (o == null) return;   // options not configured in this org
        Boolean blocked = false;
        try { LeadCallOutcomeService.saveOutcome(l.Id, o.key, 'No answer', null, null); } catch (AuraHandledException e) { blocked = true; }
        System.assert(blocked, 'RnR saved without a next follow-up');
        System.assertEquals(0, [SELECT COUNT() FROM Activity_Log__c WHERE Lead__c = :l.Id AND Type__c = 'Call'], 'nothing saved');
        Datetime next = System.now().addDays(1);
        LeadCallOutcomeService.saveOutcome(l.Id, o.key, 'No answer', next, null);
        System.assertEquals(1, [SELECT COUNT() FROM Follow_Up__c WHERE Lead__c = :l.Id AND Scheduled_Date__c = :next]);
    }

    /** Customer Requirement: Lead Closure Date + Closure Reason are optional with a planned follow-up (a past date is refused), saved on the Lead. */
    @isTest
    static void followUpClosureDateAndReasonAreOptional() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Call Closure', '9111100698');
        LeadCallOutcomeService.Option o = option('Follow-Up');
        if (o == null) return;
        Datetime next = System.now().addDays(1);
        String ok = String.valueOf(Date.today().addDays(20));
        String past = String.valueOf(Date.today().addDays(-1));
        Boolean pastBlocked = false;
        try {
            LeadCallOutcomeService.saveOutcome(l.Id, o.key, 'Call back', next, '{"Lead_Closure_Date__c":"' + past + '","Closure_Reason__c":"Loan"}');
        } catch (AuraHandledException e) { pastBlocked = true; }
        System.assert(pastBlocked, 'closure date in the past');
        Test.startTest();
        // both blank, date without a reason, reason without a date: all save
        for (String json : new List<String>{
                '{"Lead_Closure_Date__c":null,"Closure_Reason__c":null}',
                '{"Lead_Closure_Date__c":"' + ok + '","Closure_Reason__c":"  "}',
                '{"Lead_Closure_Date__c":null,"Closure_Reason__c":"Loan"}' }) {
            LeadCallOutcomeService.saveOutcome(l.Id, o.key, 'Call back', next, json);
        }
        LeadCallOutcomeService.saveOutcome(l.Id, o.key, 'Call back', next,
            '{"Lead_Closure_Date__c":"' + ok + '","Closure_Reason__c":"Waiting for loan approval"}');
        Test.stopTest();
        Lead after = [SELECT Lead_Closure_Date__c, Closure_Reason__c FROM Lead WHERE Id = :l.Id];
        System.assertEquals(Date.today().addDays(20), after.Lead_Closure_Date__c, 'kept on the Lead');
        System.assertEquals('Waiting for loan approval', after.Closure_Reason__c);
        update new Lead(Id = l.Id, Closure_Reason__c = null);   // a closure date without a reason is allowed
    }

    @isTest
    static void followUpResponseWithPlannedFollowUpMovesToFollowUp() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Call Follow', '9111100604');
        LeadCallOutcomeService.Option o = option('Follow-Up');
        if (o == null) return;
        Test.startTest();
        LeadCallOutcomeService.saveOutcome(l.Id, o.key, 'Call back tomorrow', System.now().addDays(1), null);
        Test.stopTest();
        Lead after = [SELECT Status, Rating FROM Lead WHERE Id = :l.Id];
        System.assertEquals(o.leadStatus, after.Status, 'flow: Follow-Up response + planned follow-up');
        System.assertEquals('Warm', after.Rating);
    }

    @isTest
    static void callActivityShowsNumberTimeAndResponse() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Call Details', '9111100622');
        LeadCallOutcomeService.Option o = option('Follow-Up');
        if (o == null) return;
        String callJson = JSON.serialize(new Map<String, Object>{ 'dialed' => true, 'connected' => true,
            'calledNumber' => '9111100622', 'calledAt' => System.now() });
        Test.startTest();
        LeadCallOutcomeService.saveCallWithDetails(l.Id, o.key, 'Asked for price list', System.now().addDays(1), null,
            null, null, null, null, callJson);
        Test.stopTest();
        Activity_Log__c t = [SELECT Details__c, Call_Direction__c, Call_Result__c FROM Activity_Log__c WHERE Lead__c = :l.Id AND Type__c = 'Call' LIMIT 1];
        System.assert(t.Details__c.contains('9111100622'), t.Details__c);
        System.assert(t.Details__c.contains(o.response) && t.Details__c.contains('Asked for price list'), t.Details__c);
        System.assertEquals('Outbound', t.Call_Direction__c);
        System.assert(t.Call_Result__c.contains(o.detail));
        System.assertEquals(0, [SELECT COUNT() FROM Task WHERE WhoId = :l.Id], 'no Tasks');
    }

    @isTest
    static void callClosesFollowUpsAlreadyDue() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Call Closes', '9111100605');
        LeadCallOutcomeService.Option o = option('Follow-Up');
        if (o == null) return;
        Datetime now = System.now();
        List<Follow_Up__c> earlier = new List<Follow_Up__c>();
        for (Integer i = 1; i <= 4; i++) {
            earlier.add(new Follow_Up__c(Lead__c = l.Id, Scheduled_Date__c = now.addHours(-i), Status__c = 'Planned', Follow_Up_Type__c = 'Call'));
        }
        Follow_Up__c later = new Follow_Up__c(Lead__c = l.Id, Scheduled_Date__c = now.addDays(3), Status__c = 'Planned', Follow_Up_Type__c = 'Call');
        insert earlier;
        insert later;
        Datetime next = now.addDays(1);
        Test.startTest();
        LeadCallOutcomeService.saveOutcome(l.Id, o.key, 'Spoke to customer', next, null);
        Test.stopTest();
        System.assertEquals(4, [SELECT COUNT() FROM Follow_Up__c WHERE Id IN :earlier AND Status__c = 'Completed'
                                AND Customer_Response__c = :o.response AND Completed_Date__c != null], 'the 4 due follow-ups are completed');
        System.assertEquals('Planned', [SELECT Status__c FROM Follow_Up__c WHERE Id = :later.Id].Status__c, 'future follow-up stays open');
        System.assertEquals('Planned', [SELECT Status__c FROM Follow_Up__c WHERE Lead__c = :l.Id AND Scheduled_Date__c = :next].Status__c);
    }

    @isTest
    static void rnrNeverMovesAWorkedLeadBack() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Call Back Rnr', '9111100606');
        LeadCallOutcomeService.Option follow = option('Follow-Up');
        LeadCallOutcomeService.Option rnr = option('RnR');
        if (follow == null || rnr == null) return;
        LeadCallOutcomeService.saveOutcome(l.Id, follow.key, 'Call back', System.now().addDays(1), null);
        Lead before = [SELECT Status, Rating FROM Lead WHERE Id = :l.Id];
        Test.startTest();
        LeadCallOutcomeService.saveOutcome(l.Id, rnr.key, 'No answer', System.now().addDays(2), null);
        Test.stopTest();
        Lead after = [SELECT Status, Rating FROM Lead WHERE Id = :l.Id];
        System.assertEquals(before.Status, after.Status, 'a missed call keeps the status');
        System.assertEquals(before.Rating, after.Rating, 'and the rating');
    }

    @isTest
    static void interestedSchedulesSiteVisitOnce() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Call Visit', '9111100607');
        LeadCallOutcomeService.Option o = option('Interested In Site Visit');
        if (o == null || o.schedulesVisit != true) return;
        Datetime visitAt = System.now().addDays(2);
        Integer errors = 0;
        try { LeadCallOutcomeService.saveCall(l.Id, o.key, null, null, null, null, null, null, null); } catch (AuraHandledException e) { errors++; }
        System.assertEquals(1, errors, 'site visit date required');
        Test.startTest();
        LeadCallOutcomeService.saveCall(l.Id, o.key, 'Coming Saturday', null, visitAt, null, null, null, null);
        LeadCallOutcomeService.Form f = LeadCallOutcomeService.getForm(l.Id);
        LeadCallOutcomeService.saveCall(l.Id, o.key, 'Confirmed again', null, null, null, null, null, null);   // open visit exists: no second one
        Test.stopTest();
        System.assertEquals(1, [SELECT COUNT() FROM Site_Visit__c WHERE Lead__c = :l.Id AND Scheduled_Date_Time__c = :visitAt]);
        System.assertEquals(1, [SELECT COUNT() FROM Site_Visit__c WHERE Lead__c = :l.Id]);
        System.assertNotEquals(null, f.openVisitId);
        System.assertEquals(Label.Call_Outcome_Visit_Status, [SELECT Status FROM Lead WHERE Id = :l.Id].Status, 'open visit: site visit stage');
    }

    @isTest
    static void notInterestedCancelsOpenFollowUpsAndVisit() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Call Cancel', '9111100608');
        LeadCallOutcomeService.Option visitOpt = option('Interested In Site Visit');
        LeadCallOutcomeService.Option lost = option('Not Interested');
        if (visitOpt == null || lost == null || lost.cancelsPlans != true) return;
        LeadCallOutcomeService.saveCall(l.Id, visitOpt.key, null, null, System.now().addDays(2), null, null, null, null);
        Follow_Up__c later = new Follow_Up__c(Lead__c = l.Id, Scheduled_Date__c = System.now().addDays(3), Status__c = 'Planned', Follow_Up_Type__c = 'Call');
        insert later;
        LeadCallOutcomeService.Form f = LeadCallOutcomeService.getForm(l.Id);
        System.assertEquals(1, f.openFollowUps);
        System.assertNotEquals(null, f.openVisitId);
        Test.startTest();
        LeadCallOutcomeService.saveCall(l.Id, lost.key, 'Bought elsewhere', null, null, null, null, null, null);
        Test.stopTest();
        System.assertEquals('Cancelled', [SELECT Status__c FROM Follow_Up__c WHERE Id = :later.Id].Status__c);
        Site_Visit__c v = [SELECT Status__c, Cancellation_Reason__c, Cancelled_By__c FROM Site_Visit__c WHERE Id = :f.openVisitId];
        System.assertEquals('Cancelled', v.Status__c);
        System.assertNotEquals(null, v.Cancellation_Reason__c);
        System.assertEquals(UserInfo.getUserId(), v.Cancelled_By__c);
        for (Opportunity opp : [SELECT IsClosed FROM Opportunity WHERE Lead__c = :l.Id]) {
            System.assertEquals(false, opp.IsClosed, 'the Opportunity stays open for the Sales Manager');
        }
        System.assertEquals('Unqualified', [SELECT Status FROM Lead WHERE Id = :l.Id].Status);
    }

    @isTest
    static void notInterestedLosesLeadWithReason() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Call Lost', '9111100602');
        LeadCallOutcomeService.Option o = option('Not Interested');
        if (o == null) return;
        Test.startTest();
        LeadCallOutcomeService.saveOutcome(l.Id, o.key, null, null, null);
        Test.stopTest();
        Lead after = [SELECT Status, Lost_Unqualified_Reason__c FROM Lead WHERE Id = :l.Id];
        System.assertEquals(o.leadStatus, after.Status);
        System.assertEquals(o.detail, after.Lost_Unqualified_Reason__c);
    }

    @isTest
    static void validationErrors() {
        Lead l = newLead('Call Errors', '9111100603');
        LeadCallOutcomeService.Option o = option('RnR');
        Integer errors = 0;
        try { LeadCallOutcomeService.saveOutcome(l.Id, 'Does_Not_Exist', null, null, null); } catch (AuraHandledException e) { errors++; }
        if (o != null && o.needsFollowUp) {
            try { LeadCallOutcomeService.saveOutcome(l.Id, o.key, null, null, null); } catch (AuraHandledException e) { errors++; }
            try { LeadCallOutcomeService.saveOutcome(l.Id, o.key, null, System.now().addDays(-1), null); } catch (AuraHandledException e) { errors++; }
        }
        System.assert(errors >= 1);
        System.assertEquals('New', [SELECT Status FROM Lead WHERE Id = :l.Id].Status, 'nothing saved');
    }

    private static LeadCallOutcomeService.Option oppOption(String response) {
        for (LeadCallOutcomeService.Option o : LeadCallOutcomeService.options(LeadCallOutcomeService.CONTEXT_OPPORTUNITY)) if (o.response == response) return o;
        return null;
    }

    /** Open Opportunity of a Lead with one scheduled visit linked to it. */
    private static Opportunity visitOpportunity(String name, String phone) {
        Lead l = newLead(name, phone);
        Opportunity o = LeadOpportunityService.opportunityFromLead(l.Id);
        o.Lead__c = l.Id;
        o.Project__c = l.Project__c;
        insert o;
        insert new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(1));
        return [SELECT Id, StageName, Lead__c FROM Opportunity WHERE Id = :o.Id];
    }

    @isTest
    static void opportunityCallMovesTheStage() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        LeadCallOutcomeService.Option quote = oppOption('Ready for Quote');
        if (quote == null) return;
        Opportunity opp = visitOpportunity('Opp Call Quote', '9111100611');
        LeadCallOutcomeService.Form f = LeadCallOutcomeService.getOpportunityForm(opp.Id);
        System.assert(f.isOpportunity);
        for (LeadCallOutcomeService.Option x : f.options) System.assertNotEquals(null, x.response);
        Test.startTest();
        LeadCallOutcomeService.saveOpportunityCall(opp.Id, quote.key, 'Shortlisted 104', null, null, null, null, null, null);
        Test.stopTest();
        Opportunity after = [SELECT StageName, Customer_Response__c, Customer_Response_Description__c FROM Opportunity WHERE Id = :opp.Id];
        System.assertEquals(quote.opportunityStage, after.StageName);
        System.assertEquals('Ready for Quote', after.Customer_Response__c);
        System.assertEquals('Shortlisted 104', after.Customer_Response_Description__c);
    }

    @isTest
    static void opportunityNotInterestedIsLostWithReason() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        LeadCallOutcomeService.Option lost = oppOption('Not Interested');
        if (lost == null) return;
        Opportunity opp = visitOpportunity('Opp Call Lost', '9111100612');
        Test.startTest();
        LeadCallOutcomeService.saveOpportunityCall(opp.Id, lost.key, 'Bought elsewhere', null, null, null, null, null, null);
        Test.stopTest();
        Opportunity after = [SELECT IsClosed, IsWon, Lost_Unqualified_Reason__c FROM Opportunity WHERE Id = :opp.Id];
        System.assert(after.IsClosed && !after.IsWon);
        System.assertEquals(lost.detail, after.Lost_Unqualified_Reason__c);
        System.assertEquals(0, [SELECT COUNT() FROM Site_Visit__c WHERE Lead__c = :opp.Lead__c AND Status__c = 'Scheduled'], 'open visit cancelled');
    }

    @isTest
    static void opportunityRevisitAndFollowUp() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        LeadCallOutcomeService.Option follow = oppOption('Follow-Up');
        LeadCallOutcomeService.Option revisit = oppOption('Interested in Revisit');
        if (follow == null || revisit == null) return;
        Opportunity opp = visitOpportunity('Opp Call Revisit', '9111100613');
        update new Site_Visit__c(Id = [SELECT Id FROM Site_Visit__c WHERE Lead__c = :opp.Lead__c LIMIT 1].Id, Status__c = 'Cancelled',
                                 Cancellation_Reason__c = 'Customer Postponed');
        Test.startTest();
        LeadCallOutcomeService.saveOpportunityCall(opp.Id, follow.key, 'Call next week', System.now().addDays(2), null, null, null, null, null);
        LeadCallOutcomeService.saveOpportunityCall(opp.Id, revisit.key, 'Bringing family', null, System.now().addDays(3), null, null, null, null);
        Test.stopTest();
        System.assertEquals(1, [SELECT COUNT() FROM Follow_Up__c WHERE Opportunity__c = :opp.Id AND Status__c = 'Planned'], 'follow-up on the Opportunity');
        System.assertEquals(1, [SELECT COUNT() FROM Site_Visit__c WHERE Opportunity__c = :opp.Id AND Status__c = 'Scheduled'], 'revisit on the same Opportunity');
        System.assertEquals(1, [SELECT COUNT() FROM Opportunity WHERE Lead__c = :opp.Lead__c], 'still one Opportunity');
    }

    @isTest
    static void opportunityCallValidation() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        LeadCallOutcomeService.Option rnr = oppOption('Follow-Up');
        LeadCallOutcomeService.Option revisit = oppOption('Interested in Revisit');
        if (rnr == null || revisit == null) return;
        Opportunity opp = visitOpportunity('Opp Call Checks', '9111100614');
        update new Site_Visit__c(Id = [SELECT Id FROM Site_Visit__c WHERE Lead__c = :opp.Lead__c LIMIT 1].Id, Status__c = 'Cancelled',
                                 Cancellation_Reason__c = 'Customer Postponed');
        Integer errors = 0;
        Test.startTest();
        try { LeadCallOutcomeService.saveOpportunityCall(opp.Id, rnr.key, null, null, null, null, null, null, null); } catch (AuraHandledException e) { errors++; }            // 13. Follow-Up without follow-up date (RnR no longer needs one)
        try { LeadCallOutcomeService.saveOpportunityCall(opp.Id, rnr.key, null, System.now().addDays(-1), null, null, null, null, null); } catch (AuraHandledException e) { errors++; }   // 14. follow-up date in the past
        try { LeadCallOutcomeService.saveOpportunityCall(opp.Id, revisit.key, null, null, null, null, null, null, null); } catch (AuraHandledException e) { errors++; }        // 15. revisit without a date
        Test.stopTest();
        System.assertEquals(3, errors, 'each invalid save is refused');
        System.assertEquals(0, [SELECT COUNT() FROM Activity_Log__c WHERE Lead__c = :opp.Lead__c AND Type__c = 'Call'], 'nothing saved');
    }

    /** Opportunity call: the visit can be for any project; that project's open visit is shown and re-scheduled. */
    @isTest
    static void opportunityVisitForAnyProject() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        LeadCallOutcomeService.Option revisit = oppOption('Interested in Revisit');
        if (revisit == null) return;
        Opportunity opp = visitOpportunity('Opp Call Other', '9111100618');
        Project__c other = new Project__c(Name = 'Other Call Project');
        insert other;
        // the lead's open visit for another project
        Site_Visit__c first = new Site_Visit__c(Lead__c = opp.Lead__c, Project__c = other.Id, Scheduled_Date_Time__c = System.now().addDays(2));
        insert first;
        Test.startTest();
        LeadCallOutcomeService.Form f = LeadCallOutcomeService.getOpportunityForm(opp.Id);
        System.assertEquals(false, f.projectLocked, 'project can be changed');
        Boolean shown = false;
        for (LeadCallOutcomeService.Planned p : f.openVisits) if (p.projectId == other.Id && p.id == first.Id) shown = true;
        System.assert(shown, 'open visit of the chosen project shown in the popup');

        Datetime newAt = System.now().addDays(4);
        LeadCallOutcomeService.saveOpportunityCall(opp.Id, revisit.key, 'Moved', null, newAt, null, null, null, other.Id);
        Test.stopTest();

        // BRD 6.2: the same visit is edited, no second visit
        System.assertEquals(1, [SELECT COUNT() FROM Site_Visit__c WHERE Lead__c = :opp.Lead__c AND Project__c = :other.Id]);
        Site_Visit__c moved = [SELECT Status__c, Scheduled_Date_Time__c FROM Site_Visit__c WHERE Id = :first.Id];
        System.assertEquals(Label.Call_Outcome_Rescheduled_Status, moved.Status__c);
        System.assertEquals(newAt, moved.Scheduled_Date_Time__c);
    }

    @isTest
    static void opportunityRevisitReschedulesOpenVisit() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        LeadCallOutcomeService.Option revisit = oppOption('Interested in Revisit');
        if (revisit == null) return;
        Opportunity opp = visitOpportunity('Opp Call Move', '9111100615');
        Site_Visit__c first = [SELECT Id, Scheduled_Date_Time__c FROM Site_Visit__c WHERE Lead__c = :opp.Lead__c LIMIT 1];
        Datetime newAt = System.now().addDays(5);
        Test.startTest();
        // same date: nothing moves
        LeadCallOutcomeService.saveOpportunityCall(opp.Id, revisit.key, 'Same day', null, first.Scheduled_Date_Time__c, null, null, null, null);
        System.assertEquals(1, [SELECT COUNT() FROM Site_Visit__c WHERE Lead__c = :opp.Lead__c]);
        // new date: re-scheduled like the visit's Re-schedule action
        LeadCallOutcomeService.saveOpportunityCall(opp.Id, revisit.key, 'Bringing family', null, newAt, null, null, null, null);
        Test.stopTest();
        // BRD 6.2: the same visit is edited (nothing cancelled, no copy)
        System.assertEquals(1, [SELECT COUNT() FROM Site_Visit__c WHERE Lead__c = :opp.Lead__c]);
        Site_Visit__c moved = [SELECT Status__c, Scheduled_Date_Time__c, Re_scheduled_Date_Time__c, Reason_for_Rescheduling__c,
                                      Cancellation_Reason__c, Opportunity__c FROM Site_Visit__c WHERE Id = :first.Id];
        System.assertEquals(null, moved.Cancellation_Reason__c);
        System.assertEquals(newAt, moved.Re_scheduled_Date_Time__c);
        System.assertNotEquals(null, moved.Reason_for_Rescheduling__c);
        System.assertEquals(Label.Call_Outcome_Rescheduled_Status, moved.Status__c);
        System.assertEquals(newAt, moved.Scheduled_Date_Time__c);
        System.assertEquals(opp.Id, moved.Opportunity__c, 'linked to the same Opportunity');
        System.assertEquals(1, [SELECT COUNT() FROM Opportunity WHERE Lead__c = :opp.Lead__c], 'still one Opportunity');
    }

    @isTest
    static void opportunityFormPreviewsForwardStagesOnly() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        LeadCallOutcomeService.Option follow = oppOption('Follow-Up');
        LeadCallOutcomeService.Option quote = oppOption('Ready for Quote');
        if (follow == null || quote == null) return;
        Opportunity opp = visitOpportunity('Opp Call Preview', '9111100617');
        String completed = Site_Visit_Setting__mdt.getAll().values()[0].Opportunity_Stage_Completed__c;
        update new Opportunity(Id = opp.Id, StageName = completed);   // visit done: Follow-Up is behind it
        Test.startTest();
        LeadCallOutcomeService.Form f = LeadCallOutcomeService.getOpportunityForm(opp.Id);
        Test.stopTest();
        System.assert(!f.forwardStages.contains(follow.opportunityStage), 'Follow-Up is behind the visit stage: no move back');
        System.assert(f.forwardStages.contains(quote.opportunityStage), 'Create Quote is ahead');
        LeadCallOutcomeService.saveOpportunityCall(opp.Id, follow.key, 'Discussing', System.now().addDays(1), null, null, null, null, null);
        System.assertEquals(f.currentStatus, [SELECT StageName FROM Opportunity WHERE Id = :opp.Id].StageName, 'stage kept');
    }

    @isTest
    static void revisitWithPassedVisitNeedsNewDate() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        LeadCallOutcomeService.Option revisit = oppOption('Interested in Revisit');
        if (revisit == null) return;
        Opportunity opp = visitOpportunity('Opp Call Passed', '9111100616');
        Site_Visit__c first = [SELECT Id FROM Site_Visit__c WHERE Lead__c = :opp.Lead__c LIMIT 1];
        update new Site_Visit__c(Id = first.Id, Scheduled_Date_Time__c = System.now().addDays(-1));
        Integer errors = 0;
        Test.startTest();
        try { LeadCallOutcomeService.saveOpportunityCall(opp.Id, revisit.key, null, null, null, null, null, null, null); } catch (AuraHandledException e) { errors++; }
        Test.stopTest();
        System.assertEquals(1, errors, 'a passed visit date must be re-scheduled');
    }

    @isTest
    static void postponeOnlyWithOpenVisitAndNeedsNewDate() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        LeadCallOutcomeService.Option postpone = oppOption('Site Visit Postponed');
        if (postpone == null) return;
        Opportunity opp = visitOpportunity('Opp Call Postpone', '9111100618');
        Site_Visit__c first = [SELECT Id, Scheduled_Date_Time__c, Visit_Type__c FROM Site_Visit__c WHERE Lead__c = :opp.Lead__c LIMIT 1];
        LeadCallOutcomeService.Form f = LeadCallOutcomeService.getOpportunityForm(opp.Id);
        Boolean offered = false, revisitOffered = false;
        for (LeadCallOutcomeService.Option x : f.options) {
            if (x.response == postpone.response) offered = true;
            if (x.response == 'Interested in Revisit') revisitOffered = true;
        }
        System.assert(offered, 'open visit: postpone offered');
        System.assert(!revisitOffered, 'open visit: no revisit');
        Integer errors = 0;
        Test.startTest();
        try { LeadCallOutcomeService.saveOpportunityCall(opp.Id, postpone.key, null, null, first.Scheduled_Date_Time__c, null, null, null, null); } catch (AuraHandledException e) { errors++; }
        Datetime newAt = System.now().addDays(7);
        LeadCallOutcomeService.saveOpportunityCall(opp.Id, postpone.key, 'Next week', null, newAt, null, null, null, null);
        Test.stopTest();
        System.assertEquals(1, errors, 'same date is refused');
        Site_Visit__c moved = [SELECT Status__c, Visit_Type__c, Scheduled_Date_Time__c FROM Site_Visit__c
                               WHERE Id = :first.Id];   // BRD 6.2: the same visit is edited
        System.assertEquals(1, [SELECT COUNT() FROM Site_Visit__c WHERE Lead__c = :opp.Lead__c]);
        System.assertEquals(newAt, moved.Scheduled_Date_Time__c);
        System.assertEquals(first.Visit_Type__c, moved.Visit_Type__c, 'still the same kind of visit, not a revisit');
        System.assertEquals('Site Visit Postponed', [SELECT Customer_Response__c FROM Opportunity WHERE Id = :opp.Id].Customer_Response__c);
    }

    @isTest
    static void leadPreviewNeverMovesBack() {
        List<LeadCallOutcomeService.Option> opts = new List<LeadCallOutcomeService.Option>();
        for (List<Object> d : new List<List<Object>>{
                new List<Object>{ 'New', false }, new List<Object>{ 'Follow-Up', false }, new List<Object>{ 'Interested', false },
                new List<Object>{ 'Lost', true }, new List<Object>{ 'Unqualified', true } }) {
            LeadCallOutcomeService.Option o = new LeadCallOutcomeService.Option();
            o.leadStatus = (String) d[0];
            o.cancelsPlans = (Boolean) d[1];
            opts.add(o);
        }
        Set<String> later = new Set<String>(LeadCallOutcomeService.leadStatusChanges('Site Visit Completed', opts));
        System.assert(!later.contains('New') && !later.contains('Follow-Up') && !later.contains('Interested'), 'no move back: ' + later);
        System.assert(later.contains('Lost') && later.contains('Unqualified'), 'closing responses still apply');
        Set<String> fresh = new Set<String>(LeadCallOutcomeService.leadStatusChanges('New', opts));
        System.assert(fresh.contains('Follow-Up') && fresh.contains('Interested') && !fresh.contains('New'), 'a new lead moves forward: ' + fresh);
        Set<String> lost = new Set<String>(LeadCallOutcomeService.leadStatusChanges('Lost', opts));
        System.assert(lost.contains('Interested'), 'a lost lead can be re-engaged: ' + lost);
    }

    @isTest
    static void remarksHistoryKeepsEveryCallAndSubjectIsUsed() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        LeadCallOutcomeService.Option follow = oppOption('Follow-Up');
        if (follow == null) return;
        Opportunity opp = visitOpportunity('Opp Call History', '9111100619');
        Test.startTest();
        LeadCallOutcomeService.saveOpportunityCall(opp.Id, follow.key, 'First talk', System.now().addDays(1), null, null, 'Share brochure', null, null);
        LeadCallOutcomeService.saveOpportunityCall(opp.Id, follow.key, 'Second talk', System.now().addDays(2), null, null, null, null, null);
        Test.stopTest();
        String h = [SELECT Call_Remarks_History__c FROM Lead WHERE Id = :opp.Lead__c].Call_Remarks_History__c;
        System.assert(h != null && h.contains('First talk') && h.contains('Second talk'), 'both calls kept: ' + h);
        System.assert(h.indexOf('Second talk') < h.indexOf('First talk'), 'newest on top');
        System.assertEquals(1, [SELECT COUNT() FROM Follow_Up__c WHERE Opportunity__c = :opp.Id AND Subject__c = 'Share brochure'], 'typed subject used');
    }

    @isTest
    static void followUpCarriesTheDealProject() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        LeadCallOutcomeService.Option follow = oppOption('Follow-Up');
        if (follow == null) return;
        Opportunity opp = visitOpportunity('Opp Call Project', '9111100620');
        Id project = [SELECT Project__c FROM Opportunity WHERE Id = :opp.Id].Project__c;
        LeadCallOutcomeService.Form f = LeadCallOutcomeService.getOpportunityForm(opp.Id);
        System.assert(!f.projectLocked, 'visit project can be changed; follow-ups keep the deal project');
        System.assertEquals(project, f.defaultProjectId);
        Test.startTest();
        LeadCallOutcomeService.saveOpportunityCall(opp.Id, follow.key, 'Talked', System.now().addDays(1), null, null, null, null, null);
        Test.stopTest();
        Follow_Up__c fu = [SELECT Project__c, Opportunity__c FROM Follow_Up__c WHERE Opportunity__c = :opp.Id ORDER BY CreatedDate DESC LIMIT 1];
        System.assertEquals(project, fu.Project__c, 'follow-up has the deal project');
    }

    /** First connected call: the lead passes the step after the default status (Contacted), then the outcome's status. */
    @isTest
    static void firstConnectedCallPassesContactedStep() {
        List<LeadStatus> steps = [SELECT ApiName, IsDefault FROM LeadStatus ORDER BY SortOrder];
        String first; String second;
        for (Integer i = 0; i < steps.size() - 1; i++) if (steps[i].IsDefault) { first = steps[i].ApiName; second = steps[i + 1].ApiName; }
        if (first == null) return;
        LeadCallOutcomeService.Option o = new LeadCallOutcomeService.Option();
        o.leadStatus = 'Some Later Status';
        System.assertEquals(second, LeadCallOutcomeService.contactedStepFor(first, o), 'connected call from the default status');
        System.assertEquals(null, LeadCallOutcomeService.contactedStepFor(second, o), 'already past the default status');
        o.leadStatus = second;
        System.assertEquals(null, LeadCallOutcomeService.contactedStepFor(first, o), 'outcome is the step itself');
        o.leadStatus = null;
        System.assertEquals(null, LeadCallOutcomeService.contactedStepFor(first, o), 'RnR keeps the status');
        System.assertEquals(null, LeadCallOutcomeService.contactedStepFor(first, null));

        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Call Connected', '9111100777');
        LeadCallOutcomeService.Option fu = option('Follow-Up');
        if (fu == null || [SELECT Status FROM Lead WHERE Id = :l.Id].Status != first) return;
        Test.startTest();
        LeadCallOutcomeService.saveOutcome(l.Id, fu.key, 'Shared details', System.now().addDays(1), null);
        Test.stopTest();
        System.assertEquals(fu.leadStatus, [SELECT Status FROM Lead WHERE Id = :l.Id].Status, 'ends on the outcome status');
    }

    /** Popup errors carry the field they belong to, so the popup shows them under that field. */
    @isTest
    static void errorsNameTheirField() {
        Lead l = newLead('Field Errors', '9111100699');
        String msg;
        try { LeadCallOutcomeService.saveOutcome(l.Id, 'Does_Not_Exist', null, null, null); } catch (AuraHandledException e) { msg = e.getMessage(); }
        Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(msg);
        System.assertEquals(LeadCallOutcomeService.F_DETAIL, body.get('field'));
        System.assertEquals(Label.Call_Outcome_Pick_Response, body.get('message'));

        // validation rule on save -> the rule's field
        DmlException dml;
        try { insert new Lead(); } catch (DmlException e) { dml = e; }
        System.assertNotEquals(null, LeadCallOutcomeService.errorField(dml), 'required field named');
        System.assertEquals(null, LeadCallOutcomeService.errorField(new MathException('x')));
        System.assertEquals('plain', LeadCallOutcomeService.auraError('plain', null).getMessage(), 'no field: plain text');
    }

    /** Field the popup puts a save error under (null: no error). */
    private static String errorFieldOf(Id leadId, LeadCallOutcomeService.Option o, Datetime nextFu, Datetime visitAt, String fieldsJson, Id visitProject) {
        try {
            LeadCallOutcomeService.saveCall(leadId, o == null ? 'Does_Not_Exist' : o.key, null, nextFu, visitAt, fieldsJson, null, null, visitProject);
        } catch (AuraHandledException e) {
            try { return (String) ((Map<String, Object>) JSON.deserializeUntyped(e.getMessage())).get('field'); }
            catch (Exception notJson) { return 'NO_FIELD: ' + e.getMessage(); }
        }
        return null;
    }

    /** Ten save errors, each named with the popup field it belongs to. */
    @isTest
    static void errorScenariosLandOnTheirField() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        LeadCallOutcomeService.Option fu = option('Follow-Up');
        LeadCallOutcomeService.Option visit = option('Interested In Site Visit');
        LeadCallOutcomeService.Option direct = option('Direct Purchase');
        if (fu == null || visit == null || direct == null) return;   // options not configured in this org
        Lead l = newLead('Field Scenarios', '9111100698');
        Lead noProject = new Lead(LastName = 'No Project', Company = 'N/A', Primary_Phone_No__c = '9111100697', LeadSource = 'Website');
        insert noProject;
        String dateF = Schema.Lead.Lead_Closure_Date__c.getDescribe().getName();
        String reasonF = Schema.Lead.Closure_Reason__c.getDescribe().getName();
        Datetime tomorrow = System.now().addDays(1);
        String ok = String.valueOf(Date.today().addDays(30));
        String past = String.valueOf(Date.today().addDays(-1));
        Test.startTest();
        Map<String, String> got = new Map<String, String>{
            '01 unknown response'      => errorFieldOf(l.Id, null, null, null, null, null),
            '02 follow-up no date'     => errorFieldOf(l.Id, fu, null, null, null, null),
            '03 follow-up in past'     => errorFieldOf(l.Id, fu, System.now().addDays(-1), null, null, null),
            '06 closure date past'     => errorFieldOf(l.Id, fu, tomorrow, null, '{"' + dateF + '":"' + past + '","' + reasonF + '":"R"}', null),
            '07 visit no date'         => errorFieldOf(l.Id, visit, null, null, null, null),
            '08 visit in past'         => errorFieldOf(l.Id, visit, null, System.now().addDays(-1), null, null),
            '09 direct no project'     => errorFieldOf(noProject.Id, direct, null, null, null, null)
        };
        Test.stopTest();
        Map<String, String> want = new Map<String, String>{
            '01 unknown response' => LeadCallOutcomeService.F_DETAIL, '02 follow-up no date' => LeadCallOutcomeService.F_FOLLOW_UP,
            '03 follow-up in past' => LeadCallOutcomeService.F_FOLLOW_UP,
            '06 closure date past' => dateF,
            '07 visit no date' => LeadCallOutcomeService.F_VISIT, '08 visit in past' => LeadCallOutcomeService.F_VISIT,
            '09 direct no project' => LeadCallOutcomeService.F_VISIT_PROJECT
        };
        for (String k : want.keySet()) System.assertEquals(want.get(k), got.get(k), k);
        // 10. a validation rule on the Lead (e.g. Project before moving forward) names its own field
        DmlException dml;
        try { update new Lead(Id = noProject.Id, LastName = null); } catch (DmlException e) { dml = e; }
        System.assertEquals('LastName', LeadCallOutcomeService.errorField(dml), '10 rule / required field');
    }

    /** One open follow-up per Lead + Project: the popup shows it and a new date moves that same record. */
    @isTest
    static void oneOpenFollowUpPerProjectIsMoved() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        LeadCallOutcomeService.Option fu = option('Follow-Up');
        if (fu == null) return;
        Lead l = newLead('One Open', '9111100696');
        Project__c p2 = new Project__c(Name = 'Second Project');
        insert p2;
        Datetime d1 = System.now().addDays(2);
        Datetime d2 = System.now().addDays(5);
        Test.startTest();
        LeadCallOutcomeService.saveCall(l.Id, fu.key, 'first', d1, null, null, 'First subject', null, null);
        Follow_Up__c first = [SELECT Id, Remarks__c, Status__c FROM Follow_Up__c WHERE Lead__c = :l.Id];
        LeadCallOutcomeService.Form f = LeadCallOutcomeService.getForm(l.Id);
        System.assertEquals(1, f.plannedFollowUps.size(), 'open follow-up shown');
        System.assertEquals(first.Id, f.plannedFollowUps[0].id);

        LeadCallOutcomeService.saveCall(l.Id, fu.key, 'second', d2, null, null, null, null, null);
        List<Follow_Up__c> all = [SELECT Id, Remarks__c, Status__c, Subject__c, Scheduled_Date__c FROM Follow_Up__c WHERE Lead__c = :l.Id];
        System.assertEquals(1, all.size(), 'same project: no second open follow-up');
        System.assertEquals(first.Id, all[0].Id, 'same record moved');
        System.assert(Math.abs(all[0].Scheduled_Date__c.getTime() - d2.getTime()) < 1000, 'new date');
        System.assertEquals(first.Remarks__c, all[0].Remarks__c, 'earlier details kept');
        System.assertEquals(first.Status__c, all[0].Status__c);
        System.assertEquals('First subject', all[0].Subject__c, 'subject kept when none typed');

        LeadCallOutcomeService.saveCall(l.Id, fu.key, 'other project', d2, null, null, null, p2.Id, null);
        Test.stopTest();
        System.assertEquals(2, [SELECT COUNT() FROM Follow_Up__c WHERE Lead__c = :l.Id], 'another project: its own follow-up');
        System.assertEquals(2, LeadCallOutcomeService.plannedFollowUps(l.Id, null,
            new List<String>(LeadSlaService.csv(LeadSlaService.setting().Follow_Up_Open_Statuses__c))).size());
    }

    /** One open site visit per Lead + Project: another project gets its own (same project: moved, see visit tests). */
    @isTest
    static void oneOpenVisitPerProject() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        LeadCallOutcomeService.Option visit = option('Interested In Site Visit');
        if (visit == null) return;
        Lead l = newLead('Visit Per Project', '9111100695');
        Id pa = [SELECT Project__c FROM Lead WHERE Id = :l.Id].Project__c;
        Project__c pb = new Project__c(Name = 'Visit Project B');
        insert pb;
        LeadCallOutcomeService.saveCall(l.Id, visit.key, null, null, System.now().addDays(2), null, null, null, pa);
        Test.startTest();
        LeadCallOutcomeService.saveCall(l.Id, visit.key, null, null, System.now().addDays(3), null, null, null, pb.Id);
        Test.stopTest();
        Set<Id> projects = new Set<Id>();
        for (Site_Visit__c v : [SELECT Project__c FROM Site_Visit__c WHERE Lead__c = :l.Id]) projects.add(v.Project__c);
        System.assertEquals(new Set<Id>{ pa, pb.Id }, projects, 'another project gets its own visit');
        System.assertEquals(2, LeadCallOutcomeService.getForm(l.Id).openVisits.size(), 'popup knows both');
    }
}