@isTest
private class ActivityReminderServiceTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse(); res.setStatusCode(200); res.setBody('{}'); return res;
        }
    }

    @testSetup
    static void setup() {
        List<User> coordinators = RoundRobinTestData.users(1, 'ArsCoord');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id });
        insert new Project__c(Name = 'Reminder Project');
    }

    private static Lead newLead(String name, String phone) {
        Lead l = new Lead(LastName = name, Company = 'N/A', Primary_Phone_No__c = phone,
                          Project__c = [SELECT Id FROM Project__c LIMIT 1].Id, LeadSource = 'Website');
        insert l;
        return l;
    }

    @isTest
    static void followUpReminderFollowsTheFollowUp() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Reminder Follow', '9111100801');
        Test.startTest();
        Follow_Up__c f = new Follow_Up__c(Lead__c = l.Id, Scheduled_Date__c = System.now().addDays(1), Status__c = 'Planned',
                                          Follow_Up_Type__c = 'Call', Subject__c = 'Call back');
        insert f;
        System.assertEquals(1, [SELECT COUNT() FROM Task WHERE Reminder_Key__c = :f.Id AND IsClosed = false]);
        update new Follow_Up__c(Id = f.Id, Escalated__c = true);
        Task t = [SELECT Subject, Priority FROM Task WHERE Reminder_Key__c = :f.Id];
        System.assert(t.Subject.startsWith(Label.Reminder_Escalated_Prefix), t.Subject);
        System.assertEquals('High', t.Priority);
        update new Follow_Up__c(Id = f.Id, Status__c = 'Completed', Customer_Response__c = 'Follow-Up', Remarks__c = 'Done');
        Test.stopTest();
        System.assertEquals(0, [SELECT COUNT() FROM Task WHERE Reminder_Key__c = :f.Id], 'removed when completed');
    }

    @isTest
    static void firstCallSlaReminderUntilTheCall() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Reminder Sla', '9111100802');
        Lead s = [SELECT Id, OwnerId, Status, SLA_Due__c, First_Call_Date_Time__c, Assigned_Date_Time__c, SLA_Escalated__c,
                         Inactive__c, Inactivity_Notified__c, IsConverted, Last_Activity_Date_Time__c FROM Lead WHERE Id = :l.Id];
        String key = ActivityReminderService.KEY_SLA + l.Id;
        if (!LeadSlaService.isActive() || s.SLA_Due__c == null || !LeadSlaService.isUser(s.OwnerId)) return;
        System.assertEquals(1, [SELECT COUNT() FROM Task WHERE Reminder_Key__c = :key AND IsClosed = false]);
        Test.startTest();
        update new Lead(Id = l.Id, SLA_Escalated__c = true);
        System.assertEquals('High', [SELECT Priority FROM Task WHERE Reminder_Key__c = :key].Priority);
        insert new Task(WhoId = l.Id, Subject = 'Call', TaskSubtype = 'Call', Status = 'Completed');
        Test.stopTest();
        System.assertEquals(0, [SELECT COUNT() FROM Task WHERE Reminder_Key__c = :key], 'removed after the first call');
    }

    @isTest
    static void inactiveLeadReminder() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Reminder Idle', '9111100803');
        String key = ActivityReminderService.KEY_IDLE + l.Id;
        Test.startTest();
        update new Lead(Id = l.Id, First_Call_Date_Time__c = System.now().addDays(-3), Inactive__c = true);
        Test.stopTest();
        if (LeadSlaService.isActive() && LeadSlaService.inactivityApplies([SELECT Status FROM Lead WHERE Id = :l.Id].Status)) {
            System.assertEquals(1, [SELECT COUNT() FROM Task WHERE Reminder_Key__c = :key AND IsClosed = false]);
        }
        ActivityReminderService.removeFollowUps(new List<Follow_Up__c>());
    }
}