@isTest
private class FollowUpReportServiceTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse(); res.setStatusCode(200); res.setBody('{}'); return res;
        }
    }

    @testSetup
    static void setup() {
        List<User> coordinators = RoundRobinTestData.users(1, 'FurCoord');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id });
        insert new Project__c(Name = 'Report Project');
    }

    @isTest
    static void allCardsForTheUser() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = new Lead(LastName = 'Fur Lead', Company = 'N/A', Primary_Phone_No__c = '9111100951',
                          Project__c = [SELECT Id FROM Project__c LIMIT 1].Id, LeadSource = 'Website', OwnerId = UserInfo.getUserId());
        insert l;
        update new Lead(Id = l.Id, OwnerId = UserInfo.getUserId());
        insert new Task(WhoId = l.Id, Subject = 'Call', TaskSubtype = 'Call', Status = 'Completed', OwnerId = UserInfo.getUserId());
        insert new List<Follow_Up__c>{
            new Follow_Up__c(Lead__c = l.Id, Scheduled_Date__c = System.now().addHours(-1), Status__c = 'Planned', Follow_Up_Type__c = 'Call', OwnerId = UserInfo.getUserId()),
            new Follow_Up__c(Lead__c = l.Id, Scheduled_Date__c = System.now().addDays(1), Status__c = 'Planned', Follow_Up_Type__c = 'Call', OwnerId = UserInfo.getUserId())
        };
        Test.startTest();
        FollowUpReportService.Result r = FollowUpReportService.getData('THIS_WEEK', null, null);
        FollowUpReportService.Result c = FollowUpReportService.getData('CUSTOM', Date.today().addDays(1), Date.today().addDays(-6));
        Test.stopTest();
        Map<String, FollowUpReportService.Section> byKey = new Map<String, FollowUpReportService.Section>();
        for (FollowUpReportService.Section s : r.sections) byKey.put(s.key, s);
        System.assertEquals(9, r.sections.size(), 'nine BRD 5.7 cards');
        System.assert(byKey.get('dailyCalls').total >= 1);
        System.assert(byKey.get('productivity').total >= 1);
        System.assertEquals(1, byKey.get('overdue').total);
        System.assertEquals(1, byKey.get('pending').total);
        System.assert(byKey.get('ageing').total >= 1);
        System.assertEquals(9, c.sections.size());
    }
}