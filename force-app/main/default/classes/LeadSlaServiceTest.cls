@isTest
private class LeadSlaServiceTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse r = new HttpResponse();
            r.setStatusCode(200);
            r.setBody('{}');
            return r;
        }
    }

    /** IST wall-clock time as a Datetime. */
    private static Datetime ist(Integer y, Integer m, Integer d, Integer h, Integer mi) {
        return Datetime.newInstanceGmt(y, m, d, h, mi, 0).addMinutes(-330);
    }

    private static void useSettings(String adminGroup) {
        LeadSlaService.settingOverride = new Lead_SLA_Setting__mdt(
            Active__c = true, First_Call_Minutes__c = 30, Reminder_Interval_Minutes__c = 30,
            Escalation_After_Minutes__c = 60, Inactive_After_Days__c = 1, Inactivity_Notify_After_Days__c = 2,
            Send_Email__c = true, Standard_Business_Hours__c = 'Sunpure Business Hours',
            Roster_Business_Hours__c = 'Sunpure Roster Hours', CRM_Admin_Group__c = adminGroup,
            Closed_Statuses__c = 'Unqualified,Lost', Call_Task_Types__c = 'Call', Ignored_Task_Subtypes__c = 'Email,ListEmail',
            Follow_Up_Completed_Status__c = 'Completed', Notification_Type__c = 'Lead_SLA_Alert',
            Reminder_Email_Template__c = 'SLA_Lead_Reminder', Escalation_Email_Template__c = 'SLA_Lead_Escalation',
            Inactivity_Email_Template__c = 'SLA_Lead_Inactivity', Monitor_Batch_Size__c = 100,
            Monitor_Interval_Minutes__c = 1, First_Call_SLA_Statuses__c = 'New',
            Inactivity_Statuses__c = 'New,Contacted,Follow-Up');
    }

    @isTest
    static void templateTokensComeFromSettings() {
        useSettings(null);
        System.assertEquals('every 30 min, 2 days', LeadSlaMonitor.fillTokens('every [[REMINDER_MINUTES]] min, [[INACTIVITY_DAYS]] days'));
        LeadSlaService.settingOverride = null;
        LeadSlaService.minutesOf(null);
    }

    @isTest
    static void configComesFromSetupAndSettings() {
        useSettings(null);
        Set<String> closed = LeadSlaService.closedStatuses();
        System.assert(closed.contains('Lost') && closed.contains('Unqualified'));
        for (LeadStatus s : [SELECT ApiName, IsConverted, IsDefault FROM LeadStatus]) {
            if (s.IsConverted) System.assert(closed.contains(s.ApiName), 'converted status read from Setup');
            if (s.IsDefault) System.assertEquals(s.ApiName, LeadSlaService.reopenStatus());
        }
        System.assertEquals('Asia/Kolkata', LeadSlaService.timeZoneFor(new User()));
        System.assertEquals(new Set<String>{ 'a', 'b' }, LeadSlaService.csv(' a, b ,'));
    }

    private static Lead newLead(String name) {
        Lead l = new Lead(LastName = name, Company = 'N/A', Phone = '98111' + String.valueOf(Crypto.getRandomInteger()).right(5).leftPad(5, '0'),
                          Round_Robin__c = false, OwnerId = UserInfo.getUserId());
        insert l;
        return l;
    }

    private static Lead reload(Id leadId) {
        return [SELECT Id, Name, OwnerId, Status, LeadSource, Assigned_Date_Time__c, SLA_Due__c, SLA_Breached__c,
                       SLA_Next_Reminder__c, SLA_Reminder_Count__c, SLA_Escalation_Due__c, SLA_Escalated__c,
                       SLA_Escalation_Notified__c, First_Call_Date_Time__c, First_Response_Time_Mins__c, Last_Activity_Date_Time__c,
                       Last_Follow_Up_Date__c, Next_Follow_Up_Date__c, Inactive__c, Inactivity_Notified__c, SLA_Status__c
                FROM Lead WHERE Id = :leadId];
    }

    // ------------------------------------------------------------ calendar

    @isTest
    static void calendar_standardHours() {
        useSettings(null);
        User std = new User();
        // Monday 10:00 + 30 -> 10:30 same day
        System.assertEquals(ist(2026, 11, 30, 10, 30), LeadSlaService.addWorkingMinutes(std, ist(2026, 11, 30, 10, 0), 30));
        // Monday 18:20 + 30 -> Tuesday 09:50 (10 min today, 20 tomorrow)
        System.assertEquals(ist(2026, 12, 1, 9, 50), LeadSlaService.addWorkingMinutes(std, ist(2026, 11, 30, 18, 20), 30));
        // Assigned at night -> clock starts next morning
        System.assertEquals(ist(2026, 12, 1, 10, 0), LeadSlaService.addWorkingMinutes(std, ist(2026, 11, 30, 23, 0), 30));
        // Saturday 18:20 + 30 -> Monday 09:50 (Sunday closed)
        System.assertEquals(ist(2026, 11, 30, 9, 50), LeadSlaService.addWorkingMinutes(std, ist(2026, 11, 28, 18, 20), 30));
        // Christmas holiday: Thursday 24-Dec 18:20 + 30 -> Saturday 26-Dec 09:50
        System.assertEquals(ist(2026, 12, 26, 9, 50), LeadSlaService.addWorkingMinutes(std, ist(2026, 12, 24, 18, 20), 30));
        // One full working day
        System.assertEquals(540, LeadSlaService.workingMinutesBetween(std, ist(2026, 11, 30, 10, 0), ist(2026, 12, 1, 10, 0)));
        System.assertEquals(0, LeadSlaService.workingMinutesBetween(std, null, ist(2026, 12, 1, 10, 0)));
        System.assert(LeadSlaService.isWorkingNow(std, ist(2026, 11, 30, 11, 0)));
        System.assert(!LeadSlaService.isWorkingNow(std, ist(2026, 11, 29, 11, 0)));   // Sunday
    }

    @isTest
    static void calendar_rosterWithWeeklyOff() {
        useSettings(null);
        User sm = new User(Weekly_Off__c = 'Monday');
        // Roster hours include Sunday; Monday is this user's off day.
        System.assertEquals(ist(2026, 11, 29, 10, 30), LeadSlaService.addWorkingMinutes(sm, ist(2026, 11, 29, 10, 0), 30));
        System.assertEquals(ist(2026, 12, 1, 9, 50), LeadSlaService.addWorkingMinutes(sm, ist(2026, 11, 29, 18, 20), 30));
        // Sunday 10:00 -> Tuesday 10:00 = one working day (Monday off)
        System.assertEquals(540, LeadSlaService.workingMinutesBetween(sm, ist(2026, 11, 29, 10, 0), ist(2026, 12, 1, 10, 0)));
        System.assert(!LeadSlaService.isWorkingNow(sm, ist(2026, 11, 30, 11, 0)));
    }

    // ------------------------------------------------------------ assignment + first call

    @isTest
    static void stampsOnInsertAndFirstCallFromCallLog() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        useSettings(null);
        Lead l = newLead('Sla Task');
        Lead s = reload(l.Id);
        System.assertNotEquals(null, s.Assigned_Date_Time__c);
        System.assertNotEquals(null, s.SLA_Due__c);
        System.assertEquals(s.SLA_Due__c, s.SLA_Next_Reminder__c);
        System.assertEquals('Pending', s.SLA_Status__c);

        Test.startTest();
        // the call is an Activity Log (type Call) - an email log on the same lead is not a call
        insert new List<Activity_Log__c>{ ActivityLogService.row(l.Id, ActivityLogService.EMAIL, 'Alert', null, null),
                                          ActivityLogService.row(l.Id, ActivityLogService.CALL, 'Call', null, null) };
        Test.stopTest();

        s = reload(l.Id);
        System.assertNotEquals(null, s.First_Call_Date_Time__c);
        System.assertEquals(false, s.SLA_Breached__c);
        System.assertEquals('Met', s.SLA_Status__c);
        System.assertEquals(null, s.SLA_Next_Reminder__c);
        System.assertNotEquals(null, s.First_Response_Time_Mins__c);
    }

    @isTest
    static void lateCallDetailIsBreached() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        useSettings(null);
        Lead l = newLead('Sla Call');
        Lead s = reload(l.Id);
        Test.startTest();
        insert new Call_Detail__c(Lead__c = l.Id, Start_Time__c = s.SLA_Due__c.addMinutes(5));
        Test.stopTest();
        s = reload(l.Id);
        System.assertEquals(s.SLA_Due__c.addMinutes(5), s.First_Call_Date_Time__c);
        System.assertEquals(true, s.SLA_Breached__c);
        System.assertEquals('Breached', s.SLA_Status__c);
    }

    @isTest
    static void completedFollowUpIsFirstCall() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        useSettings(null);
        Lead l = newLead('Sla FollowUp');
        Test.startTest();
        Follow_Up__c f = new Follow_Up__c(Lead__c = l.Id, Scheduled_Date__c = System.now().addDays(1),
                                          Follow_Up_Type__c = 'Call', Subject__c = 'Call back');
        insert f;
        System.assertEquals(null, reload(l.Id).First_Call_Date_Time__c, 'planning a follow-up is not a call');
        f.Status__c = 'Completed';
        f.Customer_Response__c = 'Follow-Up';
        f.Remarks__c = 'Spoke to customer';
        update f;
        insert new Event(WhoId = l.Id, Subject = 'Meet', StartDateTime = System.now().addDays(1), EndDateTime = System.now().addDays(1).addHours(1));
        Test.stopTest();
        System.assertNotEquals(null, reload(l.Id).First_Call_Date_Time__c);
    }

    @isTest
    static void ownerChangeRestartsSla() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        useSettings(null);
        List<User> others = [SELECT Id FROM User WHERE IsActive = true AND Id != :UserInfo.getUserId()
                             AND UserType = 'Standard' AND Profile.UserLicense.Name = 'Salesforce' LIMIT 1];
        Lead l = newLead('Sla Owner');
        Datetime old = Datetime.now().addDays(-3);
        update new Lead(Id = l.Id, Assigned_Date_Time__c = old, SLA_Breached__c = true, SLA_Escalated__c = true,
                        SLA_Escalation_Notified__c = true);
        System.assertEquals(old, reload(l.Id).Assigned_Date_Time__c, 'plain update keeps the clock');

        Test.startTest();
        if (!others.isEmpty()) update new Lead(Id = l.Id, OwnerId = others[0].Id);
        else update new Lead(Id = l.Id, Status = 'Contacted');
        Test.stopTest();

        Lead s = reload(l.Id);
        if (!others.isEmpty()) {
            System.assert(s.Assigned_Date_Time__c > old);
            // BRD 4.2: a breach / escalation stays on the lead after a reassignment (reports)
            System.assertEquals(true, s.SLA_Breached__c);
            System.assertEquals(true, s.SLA_Escalated__c);
            System.assertEquals(false, s.SLA_Escalation_Notified__c, 'the new owner can be escalated again');
        } else {
            System.assertNotEquals(null, s.Last_Activity_Date_Time__c);
        }
    }

    // ------------------------------------------------------------ monitor

    private static String adminGroup() {
        Group g = new Group(Name = 'SLA Test Admins', DeveloperName = 'SLA_Test_Admins_X1');
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert g;
            insert new GroupMember(GroupId = g.Id, UserOrGroupId = UserInfo.getUserId());
        }
        return g.DeveloperName;
    }

    @isTest
    static void monitor_breachReminderAndEscalation() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        useSettings(adminGroup());
        Lead l = newLead('Sla Unattended');
        Datetime now = ist(2026, 11, 30, 11, 0);   // Monday, working time
        update new Lead(Id = l.Id, Assigned_Date_Time__c = now.addMinutes(-90), SLA_Due__c = now.addMinutes(-60),
                        SLA_Next_Reminder__c = now.addMinutes(-1), SLA_Escalation_Due__c = now.addMinutes(-1),
                        SLA_Reminder_Count__c = 1);

        LeadSlaMonitor.nowOverride = now;
        LeadSlaMonitor.process(new List<Lead>{ reload(l.Id) });

        Lead s = reload(l.Id);
        System.assertEquals(true, s.SLA_Breached__c);
        System.assertEquals(true, s.SLA_Escalated__c);
        System.assertEquals(true, s.SLA_Escalation_Notified__c);
        System.assertEquals(2, s.SLA_Reminder_Count__c);
        System.assertEquals(ist(2026, 11, 30, 11, 30), s.SLA_Next_Reminder__c);
        System.assertEquals(l.OwnerId, s.OwnerId, 'escalation never changes the owner');
        System.assertEquals(2, LeadSlaMonitor.sentAlerts.size());   // reminder + escalation

        // Next run before the next reminder: nothing new is sent
        LeadSlaMonitor.sentAlerts.clear();
        LeadSlaMonitor.nowOverride = now.addMinutes(10);
        LeadSlaMonitor.process(new List<Lead>{ reload(l.Id) });
        System.assertEquals(0, LeadSlaMonitor.sentAlerts.size());
    }

    @isTest
    static void monitor_escalatesAgainForTheNewOwner() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        useSettings(adminGroup());
        Lead l = newLead('Sla Reassigned');
        Datetime now = ist(2026, 11, 30, 11, 0);   // Monday, working time
        // escalated under the previous owner, then reassigned: flags kept, Notified cleared
        update new Lead(Id = l.Id, Assigned_Date_Time__c = now.addMinutes(-90), SLA_Due__c = now.addMinutes(-60),
                        SLA_Next_Reminder__c = now.addMinutes(30), SLA_Escalation_Due__c = now.addMinutes(-1),
                        SLA_Breached__c = true, SLA_Escalated__c = true, SLA_Escalation_Notified__c = false);

        LeadSlaMonitor.nowOverride = now;
        LeadSlaMonitor.process(new List<Lead>{ reload(l.Id) });
        System.assertEquals(1, LeadSlaMonitor.sentAlerts.size(), 'escalation for the new owner');
        Lead s = reload(l.Id);
        System.assertEquals(true, s.SLA_Escalated__c);
        System.assertEquals(true, s.SLA_Escalation_Notified__c);

        LeadSlaMonitor.sentAlerts.clear();
        LeadSlaMonitor.nowOverride = now.addMinutes(5);
        LeadSlaMonitor.process(new List<Lead>{ reload(l.Id) });
        System.assertEquals(0, LeadSlaMonitor.sentAlerts.size(), 'only once per owner');
    }

    @isTest
    static void monitor_onlyNewLeadsGetFirstCallSla() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        useSettings(adminGroup());
        Lead l = newLead('Sla Moved On');
        Datetime now = ist(2026, 11, 30, 11, 0);   // Monday, working time
        update new Lead(Id = l.Id, Status = 'Contacted');
        update new Lead(Id = l.Id, Assigned_Date_Time__c = now.addMinutes(-90), SLA_Due__c = now.addMinutes(-60),
                        SLA_Next_Reminder__c = now.addMinutes(-1), SLA_Escalation_Due__c = now.addMinutes(-1),
                        First_Call_Date_Time__c = null, SLA_Breached__c = false, SLA_Escalated__c = false);
        Lead before = reload(l.Id);
        System.assertEquals('Contacted', before.Status);
        System.assert(!LeadSlaService.firstCallSlaApplies('Contacted'));
        System.assert(LeadSlaService.firstCallSlaApplies('New'));

        LeadSlaMonitor.nowOverride = now;
        LeadSlaMonitor.process(new List<Lead>{ before });

        Lead s = reload(l.Id);
        System.assertEquals(0, LeadSlaMonitor.sentAlerts.size(), 'no reminder / escalation once the lead left New');
        System.assertEquals(false, s.SLA_Escalated__c);
        System.assertEquals(false, s.SLA_Breached__c);
    }

    @isTest
    static void monitor_noReminderOutsideWorkingTime() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        useSettings(null);
        Lead l = newLead('Sla Night');
        Datetime night = ist(2026, 11, 30, 22, 0);
        update new Lead(Id = l.Id, Assigned_Date_Time__c = night.addHours(-5), SLA_Due__c = night.addHours(-4),
                        SLA_Next_Reminder__c = night.addMinutes(-5), SLA_Escalation_Due__c = night.addDays(1));
        LeadSlaMonitor.nowOverride = night;
        LeadSlaMonitor.process(new List<Lead>{ reload(l.Id) });
        System.assertEquals(0, LeadSlaMonitor.sentAlerts.size());
        System.assertEquals(true, reload(l.Id).SLA_Breached__c);
    }

    @isTest
    static void monitor_noInactivityOutsideItsStatuses() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        useSettings(adminGroup());
        Lead l = newLead('Sla Visit Done');
        Datetime mon = ist(2026, 11, 30, 10, 0);
        update new Lead(Id = l.Id, Assigned_Date_Time__c = mon, First_Call_Date_Time__c = mon,
                        Last_Activity_Date_Time__c = mon, Inactive__c = true);
        System.assert(!LeadSlaService.inactivityApplies('Interested'));
        System.assert(LeadSlaService.inactivityApplies('Follow-Up'));

        // three working days idle, but the status is not watched: never inactive, no alert
        LeadSlaMonitor.nowOverride = ist(2026, 12, 3, 10, 30);
        Lead current = reload(l.Id);
        current.Status = 'Interested';   // status the monitor sees (project rule not needed here)
        LeadSlaMonitor.process(new List<Lead>{ current });
        Lead s = reload(l.Id);
        System.assertEquals(false, s.Inactive__c, 'old flag cleared');
        System.assertEquals(false, s.Inactivity_Notified__c);
        System.assertEquals(0, LeadSlaMonitor.sentAlerts.size());
    }

    @isTest
    static void monitor_inactivityFlagAndNotify() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        useSettings(adminGroup());
        Lead l = newLead('Sla Idle');
        Datetime mon = ist(2026, 11, 30, 10, 0);
        update new Lead(Id = l.Id, Assigned_Date_Time__c = mon, First_Call_Date_Time__c = mon,
                        Last_Activity_Date_Time__c = mon);

        // Tuesday 10:30: one working day idle -> Inactive, no notification yet
        LeadSlaMonitor.nowOverride = ist(2026, 12, 1, 10, 30);
        LeadSlaMonitor.process(new List<Lead>{ reload(l.Id) });
        Lead s = reload(l.Id);
        System.assertEquals(true, s.Inactive__c);
        System.assertEquals(false, s.Inactivity_Notified__c);
        System.assertEquals(0, LeadSlaMonitor.sentAlerts.size());

        // Wednesday 10:30: two working days -> notification once
        LeadSlaMonitor.nowOverride = ist(2026, 12, 2, 10, 30);
        LeadSlaMonitor.process(new List<Lead>{ reload(l.Id) });
        System.assertEquals(true, reload(l.Id).Inactivity_Notified__c);
        System.assertEquals(1, LeadSlaMonitor.sentAlerts.size());

        // New activity clears the inactive flags
        Test.startTest();
        update new Lead(Id = l.Id, Status = 'Contacted');
        Test.stopTest();
        s = reload(l.Id);
        System.assertEquals(false, s.Inactive__c);
        System.assertEquals(false, s.Inactivity_Notified__c);
    }

    @isTest
    static void monitor_batchAndScheduling() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        useSettings(null);
        Lead l = newLead('Sla Batch');
        update new Lead(Id = l.Id, SLA_Due__c = System.now().addMinutes(-5), SLA_Next_Reminder__c = System.now().addDays(5));
        Test.startTest();
        // The org's live chain may already be scheduled (visible to tests), so
        // run the batch directly and only exercise the scheduling call.
        Database.executeBatch(new LeadSlaMonitor(), 100);
        LeadSlaMonitor.scheduleJobs();
        Test.stopTest();
        System.assertEquals(true, reload(l.Id).SLA_Breached__c);
        System.assertEquals(1, [SELECT COUNT() FROM CronTrigger WHERE CronJobDetail.Name = :LeadSlaMonitor.WATCHDOG]);
    }

    @isTest
    static void inactiveSwitchDoesNothing() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        LeadSlaService.settingOverride = new Lead_SLA_Setting__mdt(Active__c = false);
        Lead l = newLead('Sla Off');
        System.assertEquals(null, reload(l.Id).Assigned_Date_Time__c);
        LeadSlaService.settingOverride = null;
        System.assertNotEquals(null, LeadSlaService.setting());
    }
}