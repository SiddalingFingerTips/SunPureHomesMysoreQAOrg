@isTest
private class OpportunityStageServiceTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse(); res.setStatusCode(200); res.setBody('{}'); return res;
        }
    }

    @testSetup
    static void setup() {
        List<User> coordinators = RoundRobinTestData.users(1, 'OssCoord');
        List<User> managers = RoundRobinTestData.users(1, 'OssMgr');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id });
        RoundRobinTestData.pool(RoundRobinService.SALES_MANAGER, new List<Id>{ managers[0].Id });
        insert new Project__c(Name = 'Stage Project');
    }

    @isTest
    static void visitMovesOpportunityForwardOnly() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        if (s.Active__c != true || String.isBlank(s.Opportunity_Stage_Completed__c)) return;
        Lead l = new Lead(LastName = 'Stage Lead', Company = 'N/A', Primary_Phone_No__c = '9111100990',
                          Project__c = [SELECT Id FROM Project__c LIMIT 1].Id, LeadSource = 'Website');
        insert l;
        Test.startTest();
        Site_Visit__c v = new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(1));
        insert v;
        System.assertEquals(0, [SELECT COUNT() FROM Opportunity WHERE Lead__c = :l.Id], 'scheduled visit: no Opportunity yet');
        update completed(v.Id, s);
        Test.stopTest();
        Opportunity o = [SELECT Id, StageName FROM Opportunity WHERE Lead__c = :l.Id];
        System.assertEquals(s.Opportunity_Stage_Completed__c, o.StageName, 'completed visit moves the stage');

        // never backward
        OpportunityStageService.advance(new Map<Id, String>{ o.Id => [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName });
        System.assertEquals(s.Opportunity_Stage_Completed__c, [SELECT StageName FROM Opportunity WHERE Id = :o.Id].StageName);
        OpportunityStageService.fromCall(l.Id, null);
        System.assertEquals(null, OpportunityStageService.order('No Such Stage'));
    }

    /** Completed visit with the outcome the visit rule asks for (picklist values from the org). */
    private static Site_Visit__c completed(Id visitId, Site_Visit_Setting__mdt s) {
        return new Site_Visit__c(Id = visitId, Status__c = s.Completed_Status__c, Customer_Feedback__c = 'Liked the unit',
            Visit_Rating__c = firstValue(Site_Visit__c.Visit_Rating__c), Next_Action__c = firstValue(Site_Visit__c.Next_Action__c),
            Expected_Closure__c = firstValue(Site_Visit__c.Expected_Closure__c));
    }

    private static String firstValue(Schema.SObjectField f) {
        for (Schema.PicklistEntry e : f.getDescribe().getPicklistValues()) if (e.isActive()) return e.getValue();
        return null;
    }

    @isTest
    static void revisitUsesRevisitStages() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        if (s.Active__c != true || String.isBlank(s.Opportunity_Stage_Revisit_Scheduled__c)) return;
        Lead l = new Lead(LastName = 'Revisit Lead', Company = 'N/A', Primary_Phone_No__c = '9111100991',
                          Project__c = [SELECT Id FROM Project__c LIMIT 1].Id, LeadSource = 'Website');
        insert l;
        Site_Visit__c first = new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(1));
        insert first;
        update completed(first.Id, s);
        Id oppId = [SELECT Id FROM Opportunity WHERE Lead__c = :l.Id].Id;
        System.assertEquals(s.Opportunity_Stage_Completed__c, [SELECT StageName FROM Opportunity WHERE Id = :oppId].StageName);
        Test.startTest();
        Site_Visit__c again = new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(3));
        insert again;
        System.assertEquals(s.Revisit_Type__c, [SELECT Visit_Type__c FROM Site_Visit__c WHERE Id = :again.Id].Visit_Type__c);
        System.assertEquals(s.Opportunity_Stage_Revisit_Scheduled__c, [SELECT StageName FROM Opportunity WHERE Id = :oppId].StageName);
        update completed(again.Id, s);
        System.assertEquals(s.Opportunity_Stage_Revisit_Completed__c, [SELECT StageName FROM Opportunity WHERE Id = :oppId].StageName);
        // one more revisit: back to Revisit Scheduled (the revisit loop)
        insert new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(5));
        Test.stopTest();
        System.assertEquals(s.Opportunity_Stage_Revisit_Scheduled__c, [SELECT StageName FROM Opportunity WHERE Id = :oppId].StageName);
        // the loop is only for the revisit stages: nothing else moves back
        System.assert(!OpportunityStageService.movesForward(s.Opportunity_Stage_Completed__c, s.Opportunity_Stage_Scheduled__c));
    }
}