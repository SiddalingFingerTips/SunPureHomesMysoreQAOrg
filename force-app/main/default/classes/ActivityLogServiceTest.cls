@isTest
private class ActivityLogServiceTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse(); res.setStatusCode(200); res.setBody('{}'); return res;
        }
    }

    private static Lead lead() {
        Lead l = new Lead(LastName = 'Log Lead', Company = 'N/A', Primary_Phone_No__c = '9111100991', LeadSource = 'Website');
        insert l;
        return l;
    }

    @isTest
    static void rowsGoToTheirRecord() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = lead();
        Account a = new Account(Name = 'Log Account');
        insert a;
        Activity_Log__c onLead = ActivityLogService.row(l.Id, ActivityLogService.NOTE, 'x', 'y', null);
        Activity_Log__c onOther = ActivityLogService.row(a.Id, ActivityLogService.NOTE, 'x', 'y', null);
        System.assertEquals(l.Id, onLead.Lead__c);
        System.assertEquals(UserInfo.getUserId(), onLead.OwnerId);
        System.assertEquals(String.valueOf(a.Id), onOther.Related_Record_Id__c);
        ActivityLogService.save(new List<Activity_Log__c>{ onLead, onOther, new Activity_Log__c() });   // the last one fails (no type): logged
        System.assertEquals(2, [SELECT COUNT() FROM Activity_Log__c]);
        System.assertNotEquals(null, ActivityLogService.lastError);
    }

    @isTest
    static void sentEmailsAreLoggedOnTheirRecord() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = lead();
        Account a = new Account(Name = 'Mail Account');
        insert a;
        Messaging.SingleEmailMessage onRecord = new Messaging.SingleEmailMessage();
        onRecord.setWhatId(a.Id);
        onRecord.setSubject('Cancellation Approval Request');
        onRecord.setToAddresses(new List<String>{ 'finance@example.com' });
        onRecord.setCcAddresses(new List<String>{ 'head@example.com' });
        onRecord.setHtmlBody('<p>Remarks</p><br/>Thanks');
        Messaging.SingleEmailMessage toLead = new Messaging.SingleEmailMessage();
        toLead.setTargetObjectId(l.Id);
        toLead.setSubject('Welcome');
        toLead.setPlainTextBody('Hello');
        Messaging.SingleEmailMessage nowhere = new Messaging.SingleEmailMessage();
        nowhere.setSubject('No record');
        Test.startTest();
        ActivityLogService.fromEmails(new List<Messaging.SingleEmailMessage>{ onRecord, toLead, nowhere }, null);
        Test.stopTest();
        Activity_Log__c r = [SELECT Type__c, Subject__c, Details__c, Email_From__c, Email_To__c, Email_Cc__c, Email_Body__c
                             FROM Activity_Log__c WHERE Related_Record_Id__c = :a.Id];
        System.assertEquals(ActivityLogService.EMAIL, r.Type__c);
        System.assertEquals('finance@example.com', r.Email_To__c);
        System.assertEquals('head@example.com', r.Email_Cc__c);
        System.assertNotEquals(null, r.Email_From__c);
        System.assert(r.Email_Body__c.contains('Remarks'), r.Email_Body__c);
        Activity_Log__c w = [SELECT Email_To__c, Email_Body__c FROM Activity_Log__c WHERE Lead__c = :l.Id AND Subject__c = 'Welcome'];
        System.assert(w.Email_To__c.contains('Log Lead'), 'lead target shown as recipient: ' + w.Email_To__c);
        System.assertEquals('Hello', w.Email_Body__c);
        System.assert(r.Details__c.contains('finance@example.com') && r.Details__c.contains('Cc: head@example.com'), r.Details__c);
        System.assert(r.Details__c.contains('Remarks'), r.Details__c);
        System.assertEquals(1, [SELECT COUNT() FROM Activity_Log__c WHERE Lead__c = :l.Id AND Subject__c = 'Welcome']);
        System.assertEquals(2, [SELECT COUNT() FROM Activity_Log__c]);
    }

    @isTest
    static void flowEmailIsLoggedOnRecordAndLead() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = lead();
        Project__c p = new Project__c(Name = 'Log Project');
        insert p;
        Opportunity o = new Opportunity(Name = 'Log Opp', CloseDate = Date.today().addDays(30), Lead__c = l.Id, Project__c = p.Id,
            StageName = [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName);
        insert o;
        EmailActivityLogger.enabledOverride = true;
        ActivityLogAction.Request r = new ActivityLogAction.Request();
        r.recordId = o.Id; r.subject = 'Visit confirmed'; r.body = '<p>See you</p>'; r.toAddress = 'c@example.com'; r.ccAddress = 'm@example.com';
        Test.startTest();
        ActivityLogAction.log(new List<ActivityLogAction.Request>{ r, null });
        Test.stopTest();
        Activity_Log__c onRecord = [SELECT Type__c, Details__c, Email_To__c, Email_Cc__c, Email_Body__c FROM Activity_Log__c WHERE Opportunity__c = :o.Id AND Lead__c = null];
        System.assert(onRecord.Details__c.contains('Cc: m@example.com') && onRecord.Details__c.contains('See you'), onRecord.Details__c);
        System.assertEquals('c@example.com', onRecord.Email_To__c);
        System.assertEquals('m@example.com', onRecord.Email_Cc__c);
        System.assert(onRecord.Email_Body__c.contains('See you'), onRecord.Email_Body__c);
        Activity_Log__c copy = [SELECT Email_To__c, Email_Cc__c, Email_Body__c FROM Activity_Log__c WHERE Lead__c = :l.Id AND Subject__c LIKE 'Email: Visit confirmed%'];
        System.assertEquals('m@example.com', copy.Email_Cc__c);
        System.assert(copy.Email_Body__c.contains('See you'), copy.Email_Body__c);
        System.assertEquals(1, [SELECT COUNT() FROM Activity_Log__c WHERE Lead__c = :l.Id AND Subject__c LIKE 'Email: Visit confirmed%'], 'lead copy');
        System.assertEquals(0, [SELECT COUNT() FROM Task], 'no Tasks');
    }

    @isTest
    static void notifyUserNeverFails() {
        Account a = new Account(Name = 'Notify Account');
        insert a;
        List<CustomNotificationType> types = [SELECT DeveloperName FROM CustomNotificationType LIMIT 1];
        NotifyUserAction.Request r = new NotifyUserAction.Request();
        r.notificationType = types.isEmpty() ? 'None' : types[0].DeveloperName;
        r.userId = UserInfo.getUserId(); r.recordId = a.Id; r.title = 'Generate Receipt'; r.body = null;
        NotifyUserAction.Request bad = new NotifyUserAction.Request();
        bad.notificationType = 'Missing_Type'; bad.userId = UserInfo.getUserId(); bad.recordId = a.Id; bad.title = 'x';
        Test.startTest();
        NotifyUserAction.notify(new List<NotifyUserAction.Request>{ r, bad, null });
        Test.stopTest();
        System.assertEquals(0, [SELECT COUNT() FROM Task], 'a bell notification, not a Task');
    }

    @isTest
    static void oldTasksAreMovedOnce() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = lead();
        Account a = new Account(Name = 'Move Account');
        insert a;
        Task reminder = new Task(WhoId = l.Id, Subject = 'Follow-up due', Status = 'Not Started', Reminder_Key__c = 'X1');
        insert new List<Task>{
            new Task(WhoId = l.Id, Subject = 'Call: RnR', TaskSubtype = 'Call', Status = 'Completed', CallDisposition = 'RnR - No answer'),
            new Task(WhoId = l.Id, Subject = 'Email: Welcome', TaskSubtype = 'Email', Status = 'Completed'),
            new Task(WhatId = a.Id, Subject = 'WhatsApp sent', Status = 'Completed'),
            reminder };
        // an old email with a file (like a cost sheet): Salesforce made its Task
        EmailMessage em = new EmailMessage(RelatedToId = a.Id, Subject = 'Cost sheet old', ToAddress = 'buyer@example.com',
                                           HtmlBody = '<p>Your cost sheet</p>', Incoming = false, Status = '3', MessageDate = System.now());
        insert em;
        insert new ContentVersion(Title = 'Cost sheet', PathOnClient = 'cs.pdf', VersionData = Blob.valueOf('pdf'), FirstPublishLocationId = em.Id);
        Task open = new Task(WhatId = a.Id, Subject = 'Generate Receipt', Status = 'Not Started');
        insert open;
        // earlier vendor call outcome on a Task (Sub Status, reason, remarks)
        Lead other = new Lead(LastName = 'Vendor Lead', Company = 'N/A', Primary_Phone_No__c = '9111100992', LeadSource = 'Website');
        insert other;
        Task vendorCall = new Task(WhoId = other.Id, Subject = 'Call', Status = 'Completed', Sub_Status__c = 'Not Interested',
                                   Reason_for_Not_Intrested__c = 'Budget Issue', Remarks__c = 'Too costly');
        insert vendorCall;
        Lead before = [SELECT First_Call_Date_Time__c FROM Lead WHERE Id = :l.Id];
        Test.startTest();
        Database.executeBatch(new ActivityLogMoveBatch(), 200);
        Test.stopTest();
        // a second run copies nothing again (Old Task Id)
        ActivityLogMoveBatch again = new ActivityLogMoveBatch();
        again.execute(null, [SELECT Id, WhoId, WhatId, Subject, Description, TaskSubtype, Status, IsClosed, CompletedDateTime, CreatedDate,
                                    OwnerId, CallDisposition, CallType, Reminder_Key__c,
                                    Sub_Status__c, Customer_Response_SM__c, Reason_for_Not_Intrested__c, Remarks__c FROM Task]);
        System.assertEquals(0, again.copied);
        Activity_Log__c mail = [SELECT Id, Details__c, Email_To__c, Email_Body__c FROM Activity_Log__c WHERE Subject__c LIKE '%Cost sheet old'];
        System.assert(mail.Details__c.contains('To: buyer@example.com') && mail.Details__c.contains('Your cost sheet'), mail.Details__c);
        System.assertEquals('buyer@example.com', mail.Email_To__c);
        System.assertEquals('<p>Your cost sheet</p>', mail.Email_Body__c, 'formatted body as sent');
        System.assertEquals(1, [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :mail.Id], 'file moved with the email');
        System.assertEquals('Completed', [SELECT Status FROM Task WHERE Id = :open.Id].Status, 'old to-do closed');
        System.assertEquals(1, [SELECT COUNT() FROM Activity_Log__c WHERE Old_Task_Id__c = :open.Id]);
        Map<String, Activity_Log__c> byType = new Map<String, Activity_Log__c>();
        for (Activity_Log__c r : [SELECT Type__c, Lead__c, Related_Record_Id__c, Call_Result__c FROM Activity_Log__c WHERE Lead__c = :l.Id OR Subject__c = 'WhatsApp sent']) byType.put(r.Type__c, r);
        System.assertEquals(3, byType.size());
        System.assertEquals('RnR - No answer', byType.get('Call').Call_Result__c);
        System.assertEquals(l.Id, byType.get('Email').Lead__c);
        System.assertEquals(String.valueOf(a.Id), byType.get('WhatsApp').Related_Record_Id__c);
        System.assertEquals(0, [SELECT COUNT() FROM Task WHERE Id = :reminder.Id], 'open reminder Task removed');
        Activity_Log__c vendor = [SELECT Type__c, Call_Result__c, Details__c FROM Activity_Log__c WHERE Old_Task_Id__c = :vendorCall.Id];
        System.assertEquals(ActivityLogService.CALL, vendor.Type__c, 'old call outcome is a call');
        System.assertEquals('Not Interested', CallLogData.response(vendor));
        System.assertEquals('Budget Issue', CallLogData.reason(vendor));
        System.assertEquals('Too costly', CallLogData.remarks(vendor), 'remarks read back by the dashboards');
        System.assertEquals(before.First_Call_Date_Time__c, [SELECT First_Call_Date_Time__c FROM Lead WHERE Id = :l.Id].First_Call_Date_Time__c,
            'old calls are not new lead activity');
    }

    @isTest
    static void emailPartsAreReadBackFromDetails() {
        // old Salesforce email Task text
        List<String> p = ActivityLogService.parseDetails('To: a@example.com\nCC: b@example.com\nBCC: \nAttachment: --none--\n\nSubject: Hi\nBody:\nLine 1\nLine 2');
        System.assertEquals('a@example.com', p[1]);
        System.assertEquals('b@example.com', p[2]);
        System.assertEquals('Line 1\nLine 2', p[3]);
        // lead copy text
        p = ActivityLogService.parseDetails('Sent On: 03 Dec 2026, 7:00 PM\nTo: Pushpa (Customer) <p@example.com>\nFrom: Sunpure Homes\n\nDear Pushpa,\nThanks');
        System.assertEquals('Sunpure Homes', p[0]);
        System.assertEquals('Pushpa (Customer) <p@example.com>', p[1]);
        System.assertEquals('Dear Pushpa,\nThanks', p[3]);
        // plain note: no header, all text
        p = ActivityLogService.parseDetails('Just a note');
        System.assertEquals(null, p[1]);
        System.assertEquals('Just a note', p[3]);
        System.assertEquals('a &lt;b&gt;<br/>c', ActivityLogService.htmlOf('a <b>\nc'));
        System.assertEquals(null, ActivityLogService.htmlOf(' '));
    }

    @isTest
    static void existingEmailRowsAreFilledAndOpen() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = lead();
        update new Lead(Id = l.Id, Email = 'fill.lead@example.com');
        Account a = new Account(Name = 'Fill Account');
        insert a;
        EmailMessage em = new EmailMessage(RelatedToId = a.Id, Subject = 'Old cost sheet', ToAddress = 'buyer@example.com', CcAddress = 'sm@example.com',
                                           FromName = 'CRM', FromAddress = 'crm@example.com', HtmlBody = '<p>Sheet</p>',
                                           Incoming = false, Status = '3', MessageDate = System.now());
        insert em;
        Id taskId = [SELECT ActivityId FROM EmailMessage WHERE Id = :em.Id].ActivityId;
        Activity_Log__c fromTask = new Activity_Log__c(Type__c = ActivityLogService.EMAIL, Subject__c = 'Old cost sheet', Logged_At__c = System.now(),
                                                       Related_Record_Id__c = a.Id, Old_Task_Id__c = taskId, Details__c = 'To: buyer@example.com');
        Activity_Log__c leadCopy = new Activity_Log__c(Type__c = ActivityLogService.EMAIL, Subject__c = 'Welcome', Logged_At__c = System.now(), Lead__c = l.Id,
                                                       Details__c = 'Sent On: today\nTo: Log Lead (Customer) <l@example.com>\nFrom: Sunpure\n\nHello\nthere');
        Activity_Log__c note = new Activity_Log__c(Type__c = ActivityLogService.NOTE, Subject__c = 'Note', Logged_At__c = System.now(), Lead__c = l.Id, Details__c = 'x');
        Activity_Log__c bare = new Activity_Log__c(Type__c = ActivityLogService.EMAIL, Subject__c = 'Welcome', Logged_At__c = System.now(), Lead__c = l.Id,
                                                   Details__c = 'Dear customer, welcome');
        Activity_Log__c alert = new Activity_Log__c(Type__c = ActivityLogService.EMAIL, Subject__c = 'Alert', Logged_At__c = System.now(), Related_Record_Id__c = a.Id,
                                                    Details__c = 'Sent to: Sales Head');
        insert new List<Activity_Log__c>{ fromTask, leadCopy, note, bare, alert };
        Test.startTest();
        Database.executeBatch(new ActivityLogEmailFillBatch(), 200);
        Test.stopTest();
        Activity_Log__c t = [SELECT Email_From__c, Email_To__c, Email_Cc__c, Email_Body__c FROM Activity_Log__c WHERE Id = :fromTask.Id];
        System.assertEquals('CRM <crm@example.com>', t.Email_From__c);
        System.assertEquals('sm@example.com', t.Email_Cc__c);
        System.assertEquals('<p>Sheet</p>', t.Email_Body__c);
        Activity_Log__c c = [SELECT Email_From__c, Email_To__c, Email_Body__c FROM Activity_Log__c WHERE Id = :leadCopy.Id];
        System.assertEquals('Sunpure', c.Email_From__c);
        System.assert(c.Email_Body__c.startsWith('Hello<br') && c.Email_Body__c.endsWith('there'), c.Email_Body__c);
        System.assertEquals(null, [SELECT Email_From__c FROM Activity_Log__c WHERE Id = :note.Id].Email_From__c, 'only emails');
        Activity_Log__c b = [SELECT Email_From__c, Email_To__c, Email_Body__c FROM Activity_Log__c WHERE Id = :bare.Id];
        System.assertEquals('Log Lead <' + [SELECT Email FROM Lead WHERE Id = :l.Id].Email + '>', b.Email_To__c, 'no recipient line: the lead');
        System.assertNotEquals(null, b.Email_From__c, 'company sender or the user who sent it');
        System.assert(b.Email_Body__c.contains('welcome'), b.Email_Body__c);
        System.assertEquals('Sales Head', [SELECT Email_To__c FROM Activity_Log__c WHERE Id = :alert.Id].Email_To__c);
        OpportunityActivityService.EmailView v = OpportunityActivityService.getEmail(fromTask.Id);
        System.assertEquals('buyer@example.com', v.toText);
        System.assertEquals('<p>Sheet</p>', v.body);
        System.assertEquals(null, OpportunityActivityService.getEmail(a.Id).body, 'not an Activity Log');
    }
}