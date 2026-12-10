@isTest
private class ActivityLogTemplateBatchTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse(); res.setStatusCode(200); res.setBody('{}'); return res;
        }
    }

    private static final String BODY = '<div style="background:#1f2a44"><p>Hi there, please call {!Lead.Name} today about their enquiry '
        + 'regarding available apartments, pricing details and the site visit</p></div>';

    @isTest
    static void emailsGetTheirOriginalLookBack() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        EmailTemplate t = new EmailTemplate(DeveloperName = 'Log_Rebuild_Test_X1', Name = 'Log Rebuild Test', TemplateType = 'custom',
            FolderId = UserInfo.getUserId(), IsActive = true, Subject = 'Waiting: lead {!Lead.Name} needs a call', HtmlValue = BODY);
        System.runAs(new User(Id = UserInfo.getUserId())) { insert t; }
        Lead l = new Lead(LastName = 'Rebuild Lead', Company = 'N/A', Primary_Phone_No__c = '9111100881', LeadSource = 'Website');
        insert l;
        Account acc = new Account(Name = 'Rebuild Account');
        insert acc;
        // an old email saved by Salesforce (EmailMessage behind its Task)
        EmailMessage em = new EmailMessage(RelatedToId = acc.Id, Subject = 'Cost sheet', ToAddress = 'b@example.com', Incoming = false, Status = '3',
                                           HtmlBody = '<table style="background:#f4f5f7"><tr><td>Sheet</td></tr></table>', MessageDate = System.now());
        insert em;
        Id taskId = [SELECT ActivityId FROM EmailMessage WHERE Id = :em.Id].ActivityId;
        Activity_Log__c fromEmail = row(null, 'Cost sheet', 'Sheet');
        fromEmail.Old_Task_Id__c = taskId;
        fromEmail.Related_Record_Id__c = acc.Id;
        Activity_Log__c bySubject = row(l.Id, 'Email: Waiting: lead Rebuild Lead needs a call (01 Dec 2026, 6:00 PM)', 'Hi, please call Rebuild Lead');
        Activity_Log__c byContent = row(l.Id, 'An older subject', 'Hi there, please call Rebuild Lead today about their enquiry regarding available apartments, pricing details and the site visit');
        Activity_Log__c other = row(l.Id, 'Something else', 'plain text https://example.com/form');
        Activity_Log__c done = row(l.Id, 'Waiting: lead Rebuild Lead needs a call', '<p>already</p>');
        done.Email_Html__c = '<p>already as sent</p>';
        insert new List<Activity_Log__c>{ fromEmail, bySubject, byContent, other, done };

        Test.startTest();
        Database.executeBatch(new ActivityLogTemplateBatch(), 20);
        Test.stopTest();

        System.assert(html(fromEmail.Id).contains('background:#f4f5f7'), 'original email kept with its styling');
        System.assert(html(bySubject.Id).contains('background:#1f2a44') && html(bySubject.Id).contains('Rebuild Lead'), html(bySubject.Id));
        System.assert(html(byContent.Id).contains('background:#1f2a44'), 'matched by content: ' + html(byContent.Id));
        System.assert(html(other.Id).contains('<a href="https://example.com/form">'), 'text kept, link clickable: ' + html(other.Id));
        System.assertEquals('<p>already as sent</p>', html(done.Id));
    }

    private static Activity_Log__c row(Id leadId, String subject, String body) {
        return new Activity_Log__c(Type__c = ActivityLogService.EMAIL, Lead__c = leadId, Logged_At__c = System.now(), Subject__c = subject, Email_Body__c = body);
    }

    private static String html(Id id) {
        return [SELECT Email_Html__c FROM Activity_Log__c WHERE Id = :id].Email_Html__c;
    }

    @isTest
    static void viewShowsTheEmailWithoutAnythingRunnable() {
        Activity_Log__c a = new Activity_Log__c(Type__c = ActivityLogService.EMAIL, Logged_At__c = System.now(), Subject__c = 'x',
            Email_Html__c = '<div style="color:red" onclick="steal()">Hi<script>alert(1)</script><a href="javascript:alert(1)">x</a><iframe src="x"></iframe></div>');
        insert a;
        Test.setCurrentPage(Page.ActivityLogEmail);
        ApexPages.currentPage().getParameters().put('id', a.Id);
        String out = new ActivityLogEmailController().html;
        System.assert(out.contains('style="color:red"') && out.contains('Hi'), out);
        System.assert(!out.containsIgnoreCase('<script') && !out.containsIgnoreCase('onclick') && !out.containsIgnoreCase('javascript:')
                      && !out.containsIgnoreCase('<iframe'), out);
        ApexPages.currentPage().getParameters().put('id', 'bad');
        System.assertEquals('', new ActivityLogEmailController().html);
        ApexPages.currentPage().getParameters().put('id', UserInfo.getUserId());
        System.assertEquals('', new ActivityLogEmailController().html);
    }

    @isTest
    static void helpers() {
        System.assertEquals('Overdue follow-up: F-055', ActivityLogTemplateBatch.cleanSubject('Email: Overdue follow-up: F-055 (01 Dec 2026, 6:00 PM)'));
        System.assertEquals('', ActivityLogTemplateBatch.cleanSubject(null));
        System.assert(ActivityLogTemplateBatch.isFormatted('<table><tr><td>x</td></tr></table>'));
        System.assert(!ActivityLogTemplateBatch.isFormatted('line 1<br>line 2 <a href="x">x</a>'));
        System.assert(!ActivityLogTemplateBatch.isFormatted(null));
        System.assertEquals(0, ActivityLogTemplateBatch.words(null).size());
    }
}