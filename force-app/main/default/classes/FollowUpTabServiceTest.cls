@isTest
private class FollowUpTabServiceTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse(); res.setStatusCode(200); res.setBody('{}'); return res;
        }
    }

    @testSetup
    static void setup() {
        List<User> coordinators = RoundRobinTestData.users(1, 'FtsCoord');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id });
        insert new Project__c(Name = 'Tab Project');
    }

    @isTest
    static void periodsStatusAndOverdue() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = new Lead(LastName = 'Tab Lead', Company = 'N/A', Primary_Phone_No__c = '9111100901',
                          Project__c = [SELECT Id FROM Project__c LIMIT 1].Id, LeadSource = 'Website');
        insert l;
        Datetime now = System.now();
        insert new List<Follow_Up__c>{
            new Follow_Up__c(Lead__c = l.Id, Scheduled_Date__c = now.addMinutes(-30), Status__c = 'Planned', Follow_Up_Type__c = 'Call', OwnerId = UserInfo.getUserId()),
            new Follow_Up__c(Lead__c = l.Id, Scheduled_Date__c = now.addDays(1), Status__c = 'Planned', Follow_Up_Type__c = 'Call', OwnerId = UserInfo.getUserId()),
            new Follow_Up__c(Lead__c = l.Id, Scheduled_Date__c = now.addDays(8), Status__c = 'Planned', Follow_Up_Type__c = 'Call', OwnerId = UserInfo.getUserId())
        };
        Test.startTest();
        FollowUpTabService.Result overdue = FollowUpTabService.getFollowUps('OVERDUE', 'OPEN', null, null);
        FollowUpTabService.Result tomorrow = FollowUpTabService.getFollowUps('TOMORROW', 'OPEN', null, null);
        FollowUpTabService.Result range = FollowUpTabService.getFollowUps('CUSTOM', 'ALL', Date.today().addDays(10), Date.today().addDays(-1));
        FollowUpTabService.Result done = FollowUpTabService.getFollowUps('THIS_WEEK', 'COMPLETED', null, null);
        FollowUpTabService.getFollowUps('NEXT_WEEK', 'OPEN', null, null);
        FollowUpTabService.Result bad = FollowUpTabService.getFollowUps('CUSTOM', 'OPEN', null, Date.today());
        Test.stopTest();
        System.assertEquals(1, overdue.rows.size());
        System.assert(overdue.rows[0].overdue);
        System.assertEquals(1, overdue.overdueCount);
        System.assertEquals(1, tomorrow.rows.size());
        System.assertEquals('Tab Lead', tomorrow.rows[0].leadName);
        System.assertEquals(3, range.rows.size(), 'custom range (dates in any order)');
        System.assertEquals(0, done.rows.size());
        System.assertNotEquals(null, bad);
    }
}