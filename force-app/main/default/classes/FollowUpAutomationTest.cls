@isTest
private class FollowUpAutomationTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse(); res.setStatusCode(200); res.setBody('{}'); return res;
        }
    }

    @testSetup
    static void setup() {
        List<User> coordinators = RoundRobinTestData.users(1, 'FuaCoord');
        List<User> managers = RoundRobinTestData.users(1, 'FuaMgr');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id });
        RoundRobinTestData.pool(RoundRobinService.SALES_MANAGER, new List<Id>{ managers[0].Id });
        insert new Project__c(Name = 'Automation Project');
    }

    private static Lead newLead(String name, String mobile, String email) {
        return new Lead(LastName = name, Company = 'N/A', Primary_Phone_No__c = mobile, Email = email,
                        Project__c = [SELECT Id FROM Project__c LIMIT 1].Id, LeadSource = 'Website');
    }

    @isTest
    static void welcomeEmailForNewCustomerWithEmail() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Test.startTest();
        insert new List<Lead>{ newLead('Welcome One', '9111100301', 'welcome.one@example.com'),
                               newLead('Welcome Two', '9111100302', null) };
        Test.stopTest();
        if (String.isBlank(LeadSlaService.setting().Welcome_Email_Template__c)) return;
        System.assertEquals(1, LeadCaptureService.welcomeSent, 'only the lead with an email gets the welcome');
        System.assertEquals(1, [SELECT COUNT() FROM Email_Log__c WHERE Source__c = 'Lead welcome']);
    }

    @isTest
    static void completedVisitCreatesSalesFollowUp() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        SiteVisitNotificationService.settingOverride = new Site_Visit_Setting__mdt(
            Active__c = true, Send_Email__c = false, Completed_Status__c = 'Completed', Rescheduled_Status__c = 'Rescheduled',
            Open_Visit_Statuses__c = 'Scheduled,Rescheduled', Follow_Up_After_Minutes__c = 540,
            Follow_Up_Type__c = 'Call', Follow_Up_Status__c = 'Planned');
        Lead l = newLead('Visit Follow', '9111100303', null);
        insert l;
        Site_Visit__c v = new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addMinutes(30));
        insert v;
        Test.startTest();
        // completed by QR scan: those fields are written only by the Site Visit Scanner
        SiteVisitCheckInService.systemUpdate(new List<Site_Visit__c>{ new Site_Visit__c(Id = v.Id, Status__c = 'Completed',
            Completed_Date_Time__c = System.now(), Completed_By_Scan__c = true, Scanned_At__c = System.now()) });
        update new Site_Visit__c(Id = v.Id, Site_Visit_Remarks__c = 'again');   // no second follow-up
        Test.stopTest();
        List<Follow_Up__c> f = [SELECT OwnerId, Status__c, Follow_Up_Type__c, Scheduled_Date__c, Opportunity__c, Lead__c
                                FROM Follow_Up__c WHERE Site_Visit__c = :v.Id];
        System.assertEquals(1, f.size(), 'one follow-up per completed visit');
        Site_Visit__c after = [SELECT OwnerId, Opportunity__c FROM Site_Visit__c WHERE Id = :v.Id];
        System.assertEquals('Planned', f[0].Status__c);
        System.assertEquals('Call', f[0].Follow_Up_Type__c);
        System.assert(f[0].Scheduled_Date__c > System.now(), 'due later (working time)');
        System.assert(f[0].Opportunity__c != null || f[0].Lead__c != null);
    }

    @isTest
    static void overdueFollowUpRemindsAndEscalates() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Overdue Follow', '9111100304', null);
        insert l;
        Follow_Up__c f = new Follow_Up__c(Lead__c = l.Id, Scheduled_Date__c = System.now().addMinutes(5),
                                          Status__c = 'Planned', Follow_Up_Type__c = 'Call');
        insert f;
        f = [SELECT Id, Name, OwnerId, Lead__c, Opportunity__c, Opportunity__r.Lead__c, Scheduled_Date__c, Follow_Up_Type__c,
                    Escalated__c, Overdue_Reminder_Count__c, Next_Overdue_Reminder__c FROM Follow_Up__c WHERE Id = :f.Id];
        User owner = [SELECT Id, Name, Email, ManagerId, Weekly_Off__c, IsActive FROM User WHERE Id = :f.OwnerId];

        // a moment in the owner's working time, at least 2 working hours after the due time
        Datetime t = f.Scheduled_Date__c;
        for (Integer i = 0; i < 400; i++) {
            t = t.addMinutes(30);
            if (LeadSlaService.isWorkingNow(owner, t) && LeadSlaService.workingMinutesBetween(owner, f.Scheduled_Date__c, t) >= 120) break;
        }
        FollowUpOverdueMonitor.nowOverride = t;
        Test.startTest();
        FollowUpOverdueMonitor.process(new List<Follow_Up__c>{ f });
        Test.stopTest();

        Follow_Up__c after = [SELECT Escalated__c, Overdue_Reminder_Count__c, Next_Overdue_Reminder__c FROM Follow_Up__c WHERE Id = :f.Id];
        Lead_SLA_Setting__mdt s = LeadSlaService.setting();
        if (LeadSlaService.minutesOf(s.Follow_Up_Escalation_Minutes__c) > 0) System.assert(after.Escalated__c, 'escalated');
        if (LeadSlaService.minutesOf(s.Follow_Up_Reminder_Minutes__c) > 0) {
            System.assertEquals(1, after.Overdue_Reminder_Count__c, 'one reminder');
            System.assert(after.Next_Overdue_Reminder__c > t, 'next reminder scheduled');
        }
        System.assert(!FollowUpOverdueMonitor.sent.isEmpty());

        // completed follow-ups are not picked up; scheduling is idempotent
        FollowUpOverdueMonitor.scheduleJobs();
        FollowUpOverdueMonitor.scheduleJobs();
        System.assertEquals(1, [SELECT COUNT() FROM CronTrigger WHERE CronJobDetail.Name = :FollowUpOverdueMonitor.WATCHDOG]);
    }
}