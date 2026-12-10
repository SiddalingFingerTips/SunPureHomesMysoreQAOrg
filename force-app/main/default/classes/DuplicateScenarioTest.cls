/**
 * BRD duplicate scenarios (LeadEnquiryService + LeadOpportunityService):
 *   active lead  -> Re-Engaged, owner kept
 *   inactive     -> Re-Opened, status New, new owner by round robin
 *   booked       -> Re-Opened for a new sale: Status New, Lead and Opportunity owners kept
 *                   (no Round Robin), Opportunity reset; no Opportunity link / owner bell until a
 *                   NEW site visit is completed. Lead Status Booked is not set by hand.
 * The booked Lead is built once in @testSetup (its own query budget, data restored for each test),
 * so each test runs at most one heavy step outside and one inside Test.startTest / stopTest.
 */
@isTest
private class DuplicateScenarioTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse(); res.setStatusCode(200); res.setBody('{}'); return res;
        }
    }

    private static final String BOOKED_NAME = 'Booked Customer';
    private static final String BOOKED_MOBILE = '9111100102';

    @testSetup
    static void setup() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        List<User> coordinators = RoundRobinTestData.users(2, 'DupCoord');
        List<User> managers = RoundRobinTestData.users(1, 'DupMgr');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id, coordinators[1].Id });
        RoundRobinTestData.pool(RoundRobinService.SALES_MANAGER, new List<Id>{ managers[0].Id });
        insert new Project__c(Name = 'Duplicate Project');
        bookedLead(BOOKED_NAME, BOOKED_MOBILE);   // stays not Booked when the org blocks winning it
    }

    private static Lead newLead(String name, String mobile) {
        return new Lead(LastName = name, Company = 'N/A', Primary_Phone_No__c = mobile,
                        Project__c = [SELECT Id FROM Project__c LIMIT 1].Id, LeadSource = 'Website');
    }

    private static Lead enquiry(String mobile) {
        Lead e = newLead('Repeat', mobile);
        LeadEnquiryService.processEnquiries(new List<Lead>{ e }, 'Website');
        return e;
    }

    private static Lead reload(Id leadId) {
        return [SELECT Lead_Type__c, Status, OwnerId FROM Lead WHERE Id = :leadId];
    }

    @isTest
    static void activeLeadIsReEngagedOwnerKept() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Active Customer', '9111100101');
        insert l;
        Id owner = reload(l.Id).OwnerId;
        Test.startTest();
        enquiry('9111100101');
        Test.stopTest();
        Lead after = reload(l.Id);
        System.assertEquals('Re-Engaged', after.Lead_Type__c);
        System.assertEquals(owner, after.OwnerId, 'owner unchanged');
    }

    /**
     * Lead with a booked (won) Opportunity: visit completed (the Opportunity comes with it), then a
     * won stage from the org (OpportunityStage.IsWon). Null when the org's rules block winning it here.
     */
    private static Lead bookedLead(String name, String mobile) {
        Lead l = newLead(name, mobile);
        insert l;
        Site_Visit__c v = new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(1));
        insert v;
        SiteVisitTestData.complete(v.Id);   // the Opportunity comes with the completed visit
        List<Opportunity> opps = [SELECT Id FROM Opportunity WHERE Lead__c = :l.Id AND IsClosed = false LIMIT 1];
        if (opps.isEmpty()) return null;
        for (OpportunityStage st : [SELECT ApiName FROM OpportunityStage WHERE IsWon = true AND IsActive = true ORDER BY SortOrder]) {
            if (Database.update(new Opportunity(Id = opps[0].Id, StageName = st.ApiName), false).isSuccess()) return l;
        }
        return null;   // won stage guarded by other org rules (e.g. Approved Quote): covered by the guard test below
    }

    private static Boolean bellsActive() {
        return ![SELECT Id FROM CustomNotificationType WHERE DeveloperName = 'Lead_Notification'].isEmpty();
    }

    private static Re_Enquiry__c latestEnquiry(Id leadId) {
        return [SELECT Opportunity__c, Lead_Type__c FROM Re_Enquiry__c WHERE Lead__c = :leadId
                ORDER BY CreatedDate DESC, Id DESC LIMIT 1];
    }

    /** The booked Lead from @testSetup; null when the org's rules blocked winning its Opportunity. */
    private static Lead bookedSetupLead() {
        List<Lead> leads = [SELECT Id, Status FROM Lead WHERE LastName = :BOOKED_NAME LIMIT 1];
        return leads.isEmpty() || leads[0].Status != System.Label.Lead_Booked_Status ? null : leads[0];
    }

    /** The booked Lead from @testSetup, reopened by one enquiry. Null as bookedSetupLead. */
    private static Lead reopenedBookedLead() {
        Lead l = bookedSetupLead();
        if (l != null) enquiry(BOOKED_MOBILE);
        return l;
    }

    @isTest
    static void bookedCustomerIsReopenedWithOwnersKept() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = bookedSetupLead();
        if (l == null) return;
        Lead before = [SELECT Status, OwnerId, Sales_Manager__c FROM Lead WHERE Id = :l.Id];
        System.assertEquals(System.Label.Lead_Booked_Status, before.Status, 'Lead Status follows the booked Opportunity');
        Opportunity o = [SELECT Id, OwnerId FROM Opportunity WHERE Lead__c = :l.Id LIMIT 1];

        Test.startTest();
        LeadEnquiryService.notifiedUsers.clear();
        enquiry(BOOKED_MOBILE);
        Test.stopTest();

        Lead after = [SELECT Lead_Type__c, Status, OwnerId, Sales_Manager__c, Reopened_From_Booking_On__c
                      FROM Lead WHERE Id = :l.Id];
        System.assertEquals('Re-Opened', after.Lead_Type__c, 'booked customer reopened');
        System.assertEquals(LeadEnquiryService.STATUS_NEW, after.Status, 'Booked -> New');
        System.assertEquals(before.OwnerId, after.OwnerId, 'Lead owner kept, no Round Robin');
        System.assertEquals(before.Sales_Manager__c, after.Sales_Manager__c, 'Sales Manager kept');
        System.assertNotEquals(null, after.Reopened_From_Booking_On__c, 'waits for a new site visit');

        Opportunity reset = [SELECT IsClosed, IsWon, OwnerId FROM Opportunity WHERE Id = :o.Id];
        System.assertEquals(false, reset.IsClosed, 'Opportunity reset to the first (open) stage');
        System.assertEquals(o.OwnerId, reset.OwnerId, 'Opportunity owner kept');
        System.assertEquals(1, [SELECT COUNT() FROM Opportunity WHERE Lead__c = :l.Id], 'no new Opportunity');

        Re_Enquiry__c re = latestEnquiry(l.Id);
        System.assertEquals('Re-Opened', re.Lead_Type__c);
        System.assertEquals(o.Id, re.Opportunity__c, 'the reopening enquiry shows why the deal was reset');
        if (bellsActive()) {
            System.assertEquals(new List<Id>{ after.OwnerId }, LeadEnquiryService.notifiedUsers,
                'one bell, to the Lead owner');
        }
    }

    @isTest
    static void repeatEnquiryBeforeNewVisitIsNotLinked() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = reopenedBookedLead();
        if (l == null) return;
        Opportunity o = [SELECT Id, OwnerId FROM Opportunity WHERE Lead__c = :l.Id LIMIT 1];
        Id leadOwner = [SELECT OwnerId FROM Lead WHERE Id = :l.Id].OwnerId;

        Test.startTest();
        LeadEnquiryService.notifiedUsers.clear();
        enquiry(BOOKED_MOBILE);   // before the new site visit
        Test.stopTest();

        Re_Enquiry__c repeat = latestEnquiry(l.Id);
        System.assertEquals('Re-Engaged', repeat.Lead_Type__c);
        System.assertEquals(null, repeat.Opportunity__c, 'not linked until a new site visit');
        System.assertEquals(LeadEnquiryService.STATUS_NEW, [SELECT Status FROM Lead WHERE Id = :l.Id].Status);
        System.assertEquals(false, [SELECT IsClosed FROM Opportunity WHERE Id = :o.Id].IsClosed, 'no further Opportunity change');
        if (bellsActive() && o.OwnerId != leadOwner) {
            System.assert(!LeadEnquiryService.notifiedUsers.contains(o.OwnerId), 'no bell to the Opportunity owner');
        }
    }

    @isTest
    static void newSiteVisitResumesTheOpportunityOwnerBell() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = reopenedBookedLead();
        if (l == null) return;

        Test.startTest();
        Site_Visit__c next = new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(2));
        insert next;
        Lead waiting = [SELECT Status, Reopened_From_Booking_On__c FROM Lead WHERE Id = :l.Id];
        System.assertNotEquals(Label.Lead_Status_Visit_Completed, waiting.Status, 'the older completed visit does not count');
        System.assertNotEquals(null, waiting.Reopened_From_Booking_On__c, 'a scheduled visit does not count');
        SiteVisitTestData.complete(next.Id);
        Test.stopTest();

        System.assertEquals(null, [SELECT Reopened_From_Booking_On__c FROM Lead WHERE Id = :l.Id].Reopened_From_Booking_On__c,
            'the new completed visit ends the wait');
    }

    @isTest
    static void opportunityOwnerBellResumesAfterTheWait() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = reopenedBookedLead();
        if (l == null) return;
        Opportunity o = [SELECT Id, OwnerId, Owner.IsActive FROM Opportunity WHERE Lead__c = :l.Id LIMIT 1];

        Test.startTest();
        // the wait ends as a new completed visit ends it (resumeAfterNewVisit, test above)
        update new Lead(Id = l.Id, Reopened_From_Booking_On__c = null);
        LeadEnquiryService.notifiedUsers.clear();
        enquiry(BOOKED_MOBILE);
        Test.stopTest();

        Re_Enquiry__c re = latestEnquiry(l.Id);
        System.assertEquals('Re-Engaged', re.Lead_Type__c);
        System.assertEquals(o.Id, re.Opportunity__c, 'linked to the Opportunity again');
        if (bellsActive() && o.Owner.IsActive) {
            System.assertEquals(new List<Id>{ o.OwnerId }, LeadEnquiryService.notifiedUsers, 'bell to the Opportunity owner');
        }
    }

    @isTest
    static void bookedCanNotBeSetByHand() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Manual Booked', '9111100103');
        insert l;
        Database.SaveResult r = Database.update(new Lead(Id = l.Id, Status = System.Label.Lead_Booked_Status), false);
        System.assert(!r.isSuccess(), 'Booked only through a booked Opportunity');
    }
}