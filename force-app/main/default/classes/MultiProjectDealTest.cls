@isTest
private class MultiProjectDealTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse(); res.setStatusCode(200); res.setBody('{}'); return res;
        }
    }

    @testSetup
    static void setup() {
        List<User> coordinators = RoundRobinTestData.users(1, 'MpdCoord');
        List<User> managers = RoundRobinTestData.users(1, 'MpdMgr');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id });
        RoundRobinTestData.pool(RoundRobinService.SALES_MANAGER, new List<Id>{ managers[0].Id });
        insert new List<Project__c>{ new Project__c(Name = 'Deal Project A'), new Project__c(Name = 'Deal Project B') };
    }

    /** One Opportunity per Lead: visits in two projects belong to the same deal. */
    @isTest
    static void oneDealForAllProjects() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        if (s.Active__c != true) return;
        Project__c a = [SELECT Id FROM Project__c WHERE Name = 'Deal Project A'];
        Project__c b = [SELECT Id FROM Project__c WHERE Name = 'Deal Project B'];
        Lead l = new Lead(LastName = 'Three Projects', Company = 'N/A', Primary_Phone_No__c = '9111100995',
                          Project__c = a.Id, LeadSource = 'Website');
        insert l;
        Site_Visit__c va = new Site_Visit__c(Lead__c = l.Id, Project__c = a.Id, Scheduled_Date_Time__c = System.now().addDays(1));
        insert va;
        SiteVisitTestData.complete(va.Id);
        Test.startTest();
        // another project: same customer, same Opportunity
        Site_Visit__c vb = new Site_Visit__c(Lead__c = l.Id, Project__c = b.Id, Scheduled_Date_Time__c = System.now().addDays(2));
        insert vb;
        Test.stopTest();

        List<Opportunity> opps = [SELECT Id FROM Opportunity WHERE Lead__c = :l.Id];
        System.assertEquals(1, opps.size(), 'one Opportunity per Lead');
        System.assertEquals(opps[0].Id, [SELECT Opportunity__c FROM Site_Visit__c WHERE Id = :vb.Id].Opportunity__c,
            'the visit of the other project is on the same Opportunity');

        // a second open Opportunity for the Lead is refused, whatever its project
        Boolean blocked = false;
        try {
            insert new Opportunity(Name = 'Dup', Lead__c = l.Id, Project__c = b.Id, CloseDate = Date.today().addDays(10),
                StageName = [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName);
        } catch (DmlException e) { blocked = true; }
        System.assert(blocked, 'one open Opportunity per Lead');
    }
}