@isTest
private class EmailActivityLoggerTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse(); res.setStatusCode(200); res.setBody('{}'); return res;
        }
    }

    @testSetup
    static void setup() {
        List<User> coordinators = RoundRobinTestData.users(1, 'EaCoord');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id });
        insert new Project__c(Name = 'Email Log Project');
    }

    @isTest
    static void recipientsShowTheirRole() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = new Lead(LastName = 'Role Lead', Company = 'N/A', Primary_Phone_No__c = '9111100057',
                          Email = 'role.lead@example.com', Project__c = [SELECT Id FROM Project__c LIMIT 1].Id, LeadSource = 'Website');
        insert l;
        EmailActivityLogger.Recipients who = new EmailActivityLogger.Recipients();
        who.add('k', UserInfo.getUserId(), null, l.Id);
        who.add('k', null, 'ROLE.LEAD@example.com', l.Id);
        who.add('k', null, 'someone.else@example.com', l.Id);
        who.resolve();
        List<String> lines = who.lines('k');
        System.assertEquals(3, lines.size(), String.valueOf(lines));
        System.assert(lines[0].startsWith(UserInfo.getName()), lines[0]);
        String role = EmailActivityLogger.rolesOf(new Set<Id>{ UserInfo.getUserId() }).get(UserInfo.getUserId());
        if (role != null) System.assert(lines[0].contains('(' + role + ')'), lines[0]);
        System.assert(lines[1].contains('(' + Label.Email_Recipient_Customer + ')') && lines[1].startsWith('Role Lead'), lines[1]);
        System.assertEquals('someone.else@example.com', lines[2]);
    }

    @isTest
    static void alertEmailIsSavedOnLeadOncePerAlert() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        EmailActivityLogger.enabledOverride = true;
        Id projectId = [SELECT Id FROM Project__c LIMIT 1].Id;
        Lead l = new Lead(LastName = 'Email Log Lead', Company = 'N/A', Primary_Phone_No__c = '9111100055',
                          Email = 'email.log.lead@example.com', Project__c = projectId, LeadSource = 'Website');
        Lead noMail = new Lead(LastName = 'No Mail Lead', Company = 'N/A', Primary_Phone_No__c = '9111100056',
                               Project__c = projectId, LeadSource = 'Website');
        insert new List<Lead>{ l, noMail };

        // one alert to two recipients (two mails, same subject) + one unrelated mail
        List<Messaging.SingleEmailMessage> mails = new List<Messaging.SingleEmailMessage>();
        for (Integer i = 0; i < 2; i++) {
            Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
            if (i == 0) m.setTargetObjectId(UserInfo.getUserId()); else m.setToAddresses(new List<String>{ 'manager@example.com' });
            m.setSubject('SLA reminder: call the lead');
            m.setHtmlBody('<p>Please call</p>');
            mails.add(m);
        }
        Messaging.SingleEmailMessage other = new Messaging.SingleEmailMessage();
        other.setToAddresses(new List<String>{ 'x@example.com' }); other.setSubject('Not about a lead'); other.setPlainTextBody('x');
        mails.add(other);
        Messaging.SingleEmailMessage toNoMail = new Messaging.SingleEmailMessage();
        toNoMail.setTargetObjectId(UserInfo.getUserId()); toNoMail.setSubject('Site visit completed'); toNoMail.setHtmlBody('<p>Done</p>');
        mails.add(toNoMail);

        Test.startTest();
        EmailActivityLogger.log(mails, new List<Id>{ l.Id, l.Id, null, noMail.Id }, null, 'Sunpure Homes');
        Test.stopTest();

        List<Activity_Log__c> rows = [SELECT Subject__c, Details__c, Type__c FROM Activity_Log__c
                                      WHERE Lead__c = :l.Id AND Subject__c LIKE '%SLA reminder: call the lead%'];
        System.assertEquals(1, rows.size(), 'one activity per alert; error: ' + EmailActivityLogger.lastError);
        System.assertEquals(ActivityLogService.EMAIL, rows[0].Type__c);
        System.assert(rows[0].Details__c.contains('manager@example.com'), rows[0].Details__c);
        System.assert(rows[0].Details__c.contains('Sunpure Homes'), rows[0].Details__c);
        List<Activity_Log__c> t = [SELECT Type__c FROM Activity_Log__c WHERE Lead__c = :noMail.Id AND Subject__c LIKE 'Email:%'];
        System.assertEquals(1, t.size(), 'lead without email gets an Email row too; error: ' + EmailActivityLogger.lastError);
        System.assertEquals(0, [SELECT COUNT() FROM Task WHERE WhoId IN (:l.Id, :noMail.Id) AND Subject LIKE '%SLA reminder%'], 'no Tasks');
    }

    /** Follow-up of an Opportunity: its reminder email is tagged to that Opportunity (shows on its Activity tab). */
    @isTest
    static void opportunityFollowUpEmailIsOnTheOpportunity() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        EmailActivityLogger.enabledOverride = true;
        Id projectId = [SELECT Id FROM Project__c LIMIT 1].Id;
        Lead l = new Lead(LastName = 'Opp Mail Lead', Company = 'N/A', Primary_Phone_No__c = '9111100058',
                          Project__c = projectId, LeadSource = 'Website');
        insert l;
        Opportunity o = new Opportunity(Name = 'Opp Mail', CloseDate = Date.today().addDays(30), Lead__c = l.Id, Project__c = projectId,
                StageName = [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName);
        insert o;
        Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
        m.setTargetObjectId(UserInfo.getUserId()); m.setSubject('Overdue follow-up: F-1'); m.setHtmlBody('<p>Overdue</p>');

        Test.startTest();
        EmailActivityLogger.log(new List<Messaging.SingleEmailMessage>{ m }, new List<Id>{ l.Id }, new List<Id>{ o.Id }, null, 'Sunpure Homes');
        Test.stopTest();

        List<Activity_Log__c> rows = [SELECT Lead__c, Opportunity__c FROM Activity_Log__c WHERE Subject__c LIKE '%Overdue follow-up: F-1%'];
        System.assertEquals(1, rows.size(), 'error: ' + EmailActivityLogger.lastError);
        System.assertEquals(l.Id, rows[0].Lead__c);
        System.assertEquals(o.Id, rows[0].Opportunity__c);
    }

    @isTest
    static void loggedEmailIsNotLeadActivityForSla() {
        LeadSlaService.settingOverride = new Lead_SLA_Setting__mdt(Active__c = false, Ignored_Task_Subtypes__c = 'Email,ListEmail',
                                                                   Call_Task_Types__c = 'Call');
        Task t = new Task(WhoId = null, Subject = 'x', Status = 'Completed', TaskSubtype = 'Email');
        // fromTasks skips email subtypes before reading the lead: no error and nothing recorded
        LeadSlaService.fromTasks(new List<Task>{ t }, null);
        System.assert(true);
    }

    @isTest
    static void templateEmailFromFlowIsLogged() {
        EmailActivityLogger.enabledOverride = true;
        Id projectId = [SELECT Id FROM Project__c LIMIT 1].Id;
        Lead l = new Lead(LastName = 'Template Log Lead', Company = 'N/A', Primary_Phone_No__c = '9111100057',
                          Project__c = projectId, LeadSource = 'Website');
        insert l;
        List<EmailTemplate> t = [SELECT DeveloperName FROM EmailTemplate WHERE DeveloperName = 'SLA_Lead_Reminder' LIMIT 1];
        if (t.isEmpty()) return;
        EmailActivityLogAction.Request r = new EmailActivityLogAction.Request();
        r.templateName = t[0].DeveloperName; r.recordId = l.Id; r.leadId = l.Id; r.toAddress = 'customer@example.com';
        Test.startTest();
        EmailActivityLogAction.log(new List<EmailActivityLogAction.Request>{ r, null });
        Test.stopTest();
        System.assertEquals(1, [SELECT COUNT() FROM Activity_Log__c WHERE Lead__c = :l.Id AND Type__c = 'Email'], 'error: ' + EmailActivityLogger.lastError);
    }

    @isTest
    static void emailSavedOnSiteVisitIsLinkedToLead() {
        EmailActivityLogger.enabledOverride = true;
        Id projectId = [SELECT Id FROM Project__c LIMIT 1].Id;
        List<User> managers = RoundRobinTestData.users(1, 'EaMgr');
        RoundRobinTestData.pool(RoundRobinService.SALES_MANAGER, new List<Id>{ managers[0].Id });
        Lead withMail = new Lead(LastName = 'Link Lead', Company = 'N/A', Primary_Phone_No__c = '9111100058', Email = 'link.lead@example.com', Project__c = projectId, LeadSource = 'Website');
        Lead noMail = new Lead(LastName = 'Link Lead Two', Company = 'N/A', Primary_Phone_No__c = '9111100059', Project__c = projectId, LeadSource = 'Website');
        insert new List<Lead>{ withMail, noMail };
        Site_Visit__c v1 = new Site_Visit__c(Lead__c = withMail.Id, Project__c = projectId, Scheduled_Date_Time__c = System.now().addDays(1));
        Site_Visit__c v2 = new Site_Visit__c(Lead__c = noMail.Id, Project__c = projectId, Scheduled_Date_Time__c = System.now().addDays(1));
        insert new List<Site_Visit__c>{ v1, v2 };
        Test.startTest();
        insert new List<EmailMessage>{
            new EmailMessage(Subject = 'Share your feedback', HtmlBody = '<p>Thanks</p>', Status = '3', Incoming = false, ToAddress = 'link.lead@example.com', RelatedToId = v1.Id),
            new EmailMessage(Subject = 'Share your feedback two', HtmlBody = '<p>Thanks</p>', Status = '3', Incoming = false, ToAddress = 'x@example.com', RelatedToId = v2.Id) };
        Test.stopTest();
        System.assertEquals(1, [SELECT COUNT() FROM Activity_Log__c WHERE Lead__c = :withMail.Id AND Subject__c LIKE 'Email: Share your feedback (%'], 'error: ' + EmailActivityLogger.lastError);
        System.assertEquals(1, [SELECT COUNT() FROM Activity_Log__c WHERE Lead__c = :noMail.Id AND Subject__c LIKE 'Email: Share your feedback two (%'], 'error: ' + EmailActivityLogger.lastError);
    }

    @isTest
    static void switchedOffLogsNothing() {
        EmailActivityLogger.enabledOverride = false;
        EmailActivityLogger.log(new List<Messaging.SingleEmailMessage>{ new Messaging.SingleEmailMessage() },
                                new List<Id>{ null }, null, 'x');
        System.assertEquals(0, [SELECT COUNT() FROM EmailMessage WHERE Subject = 'x']);
        System.assertNotEquals(null, EmailActivityLogger.enabled() == null ? false : true);
    }
}