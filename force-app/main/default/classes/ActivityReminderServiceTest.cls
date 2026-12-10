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

    private static OpportunityActivityService.Item find(Id leadId, String id) {
        for (OpportunityActivityService.Item i : ActivityReminderService.forLead(leadId)) if (i.id == id) return i;
        return null;
    }

    @isTest
    static void followUpReminderFollowsTheFollowUp() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Reminder Follow', '9111100801');
        Test.startTest();
        Follow_Up__c f = new Follow_Up__c(Lead__c = l.Id, Scheduled_Date__c = System.now().addDays(1), Status__c = 'Planned',
                                          Follow_Up_Type__c = 'Call', Subject__c = 'Call back');
        insert f;
        OpportunityActivityService.Item r = find(l.Id, f.Id);
        System.assertNotEquals(null, r, 'open follow-up shows as a reminder');
        System.assertEquals(ActivityReminderService.KIND, r.kind);
        System.assert(r.isOpen && !r.overdue);
        update new Follow_Up__c(Id = f.Id, Escalated__c = true);
        r = find(l.Id, f.Id);
        System.assert(r.subject.startsWith(Label.Reminder_Escalated_Prefix), r.subject);
        System.assertEquals('High', r.priority);
        update new Follow_Up__c(Id = f.Id, Status__c = 'Completed', Customer_Response__c = 'Follow-Up', Remarks__c = 'Done');
        Test.stopTest();
        System.assertEquals(null, find(l.Id, f.Id), 'gone when completed');
        System.assertEquals(0, [SELECT COUNT() FROM Task WHERE WhoId = :l.Id AND IsClosed = false], 'no reminder Tasks');
    }

    @isTest
    static void firstCallSlaReminderUntilTheCall() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Reminder Sla', '9111100802');
        Lead s = [SELECT Id, OwnerId, Status, SLA_Due__c FROM Lead WHERE Id = :l.Id];
        String key = 'SLA:' + l.Id;
        if (!LeadSlaService.isActive() || s.SLA_Due__c == null || !LeadSlaService.isUser(s.OwnerId)) return;
        System.assertNotEquals(null, find(l.Id, key));
        Test.startTest();
        update new Lead(Id = l.Id, SLA_Escalated__c = true);
        System.assertEquals('High', find(l.Id, key).priority);
        insert ActivityLogService.row(l.Id, ActivityLogService.CALL, 'Call', null, null);
        Test.stopTest();
        System.assertEquals(null, find(l.Id, key), 'gone after the first call');
    }

    @isTest
    static void inactiveLeadReminder() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Reminder Idle', '9111100803');
        Test.startTest();
        update new Lead(Id = l.Id, First_Call_Date_Time__c = System.now().addDays(-3), Inactive__c = true);
        Test.stopTest();
        if (LeadSlaService.isActive() && LeadSlaService.inactivityApplies([SELECT Status FROM Lead WHERE Id = :l.Id].Status)) {
            OpportunityActivityService.Item r = find(l.Id, 'IDLE:' + l.Id);
            System.assertNotEquals(null, r);
            System.assertEquals(true, r.noLink);
        }
        System.assertEquals(0, ActivityReminderService.forLead(null).size());
    }
}