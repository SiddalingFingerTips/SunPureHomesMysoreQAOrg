@isTest
private class FollowUpLinkServiceTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse(); res.setStatusCode(200); res.setBody('{}'); return res;
        }
    }

    @testSetup
    static void setup() {
        List<User> coordinators = RoundRobinTestData.users(1, 'FulCoord');
        List<User> managers = RoundRobinTestData.users(1, 'FulMgr');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id });
        RoundRobinTestData.pool(RoundRobinService.SALES_MANAGER, new List<Id>{ managers[0].Id });
        insert new Project__c(Name = 'Link Project');
    }

    @isTest
    static void followUpsGetVisitAndOpportunityFromTheirLead() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = new Lead(LastName = 'Link Lead', Company = 'N/A', Primary_Phone_No__c = '9111100701',
                          Project__c = [SELECT Id FROM Project__c LIMIT 1].Id, LeadSource = 'Website');
        insert l;
        // follow-ups before the lead has a visit: one closed, one planned
        Follow_Up__c done = new Follow_Up__c(Lead__c = l.Id, Scheduled_Date__c = System.now().addHours(-2), Status__c = 'Completed',
                                             Follow_Up_Type__c = 'Call', Customer_Response__c = 'Follow-Up', Remarks__c = 'Spoke');
        Follow_Up__c planned = new Follow_Up__c(Lead__c = l.Id, Scheduled_Date__c = System.now().addDays(1), Status__c = 'Planned', Follow_Up_Type__c = 'Call');
        insert new List<Follow_Up__c>{ done, planned };
        System.assertEquals(0, [SELECT COUNT() FROM Follow_Up__c WHERE Lead__c = :l.Id AND Site_Visit__c != null]);

        Test.startTest();
        Site_Visit__c v = new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(2));
        insert v;
        Follow_Up__c later = new Follow_Up__c(Lead__c = l.Id, Scheduled_Date__c = System.now().addDays(3), Status__c = 'Planned', Follow_Up_Type__c = 'Call');
        insert later;
        Test.stopTest();

        Id oppId = [SELECT Opportunity__c FROM Site_Visit__c WHERE Id = :v.Id].Opportunity__c;
        for (Follow_Up__c f : [SELECT Opportunity__c, Site_Visit__c FROM Follow_Up__c WHERE Lead__c = :l.Id]) {
            System.assertEquals(v.Id, f.Site_Visit__c, 'closed and open follow-ups linked to the visit');
            if (oppId != null) System.assertEquals(oppId, f.Opportunity__c);
        }
    }

    @isTest
    static void newVisitMovesEarlierClosedFollowUps() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = new Lead(LastName = 'Relink Lead', Company = 'N/A', Primary_Phone_No__c = '9111100702',
                          Project__c = [SELECT Id FROM Project__c LIMIT 1].Id, LeadSource = 'Website');
        insert l;
        Site_Visit__c first = new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(1));
        insert first;
        Follow_Up__c done = new Follow_Up__c(Lead__c = l.Id, Scheduled_Date__c = System.now().addHours(-2), Status__c = 'Completed',
                                             Follow_Up_Type__c = 'Call', Customer_Response__c = 'Follow-Up', Remarks__c = 'Spoke');
        insert done;
        System.assertEquals(first.Id, [SELECT Site_Visit__c FROM Follow_Up__c WHERE Id = :done.Id].Site_Visit__c);
        update new Site_Visit__c(Id = first.Id, Status__c = 'Cancelled', Cancellation_Reason__c = 'Customer Postponed');

        Test.startTest();
        Site_Visit__c second = new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(5));
        insert second;
        Test.stopTest();
        System.assertEquals(second.Id, [SELECT Site_Visit__c FROM Follow_Up__c WHERE Id = :done.Id].Site_Visit__c,
                            'earlier completed follow-up moves to the new visit');
    }

    @isTest
    static void followUpFromOpportunityOrVisitGetsTheLead() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = new Lead(LastName = 'Parent Lead', Company = 'N/A', Primary_Phone_No__c = '9111100703',
                          Project__c = [SELECT Id FROM Project__c LIMIT 1].Id, LeadSource = 'Website');
        insert l;
        Site_Visit__c v = new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(1));
        insert v;
        Id oppId = [SELECT Opportunity__c FROM Site_Visit__c WHERE Id = :v.Id].Opportunity__c;
        Test.startTest();
        Follow_Up__c fromVisit = new Follow_Up__c(Site_Visit__c = v.Id, Scheduled_Date__c = System.now().addDays(2), Status__c = 'Planned', Follow_Up_Type__c = 'Call');
        insert fromVisit;
        Follow_Up__c fromOpp = null;
        if (oppId != null) {
            fromOpp = new Follow_Up__c(Opportunity__c = oppId, Scheduled_Date__c = System.now().addDays(3), Status__c = 'Planned', Follow_Up_Type__c = 'Call');
            insert fromOpp;
        }
        Test.stopTest();
        System.assertEquals(l.Id, [SELECT Lead__c FROM Follow_Up__c WHERE Id = :fromVisit.Id].Lead__c);
        if (fromOpp != null) System.assertEquals(l.Id, [SELECT Lead__c FROM Follow_Up__c WHERE Id = :fromOpp.Id].Lead__c);
    }
}