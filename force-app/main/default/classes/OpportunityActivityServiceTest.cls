@IsTest
private class OpportunityActivityServiceTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse(); res.setStatusCode(200); res.setBody('{}'); return res;
        }
    }
    @IsTest
    static void leadAndOpportunityActivitiesAreSeparate() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Project__c p = new Project__c(Name = 'Activity Project');
        insert p;
        Lead l = new Lead(LastName = 'Activity Test', Company = 'N/A', Primary_Phone_No__c = '9111100801',
                          Project__c = p.Id, LeadSource = 'Website', Round_Robin__c = false);
        insert l;
        Opportunity o = new Opportunity(Name = 'Activity Test', CloseDate = Date.today().addDays(30), Lead__c = l.Id, Project__c = p.Id,
                StageName = [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false
                             ORDER BY SortOrder LIMIT 1].ApiName);
        insert o;
        insert new List<Activity_Log__c>{
            ActivityLogService.row(l.Id, ActivityLogService.CALL, 'Call: test', null, null),
            ActivityLogService.row(l.Id, ActivityLogService.EMAIL, 'Email: test', null, null),
            ActivityLogService.row(o.Id, ActivityLogService.NOTE, 'Note: test', null, null)
        };
        // overdue follow-ups show as live reminders; once the lead has an opportunity its open follow-ups are linked to it (FollowUpLinkService)
        insert new List<Follow_Up__c>{
            new Follow_Up__c(Lead__c = l.Id, Scheduled_Date__c = System.now().addHours(-2), Status__c = 'Planned',
                             Follow_Up_Type__c = 'Call', Subject__c = 'Overdue lead test'),
            new Follow_Up__c(Lead__c = l.Id, Opportunity__c = o.Id, Scheduled_Date__c = System.now().addHours(-2),
                             Status__c = 'Planned', Follow_Up_Type__c = 'Call', Subject__c = 'Overdue opp test')
        };
        insert new Event(WhatId = o.Id, Subject = 'Meeting', StartDateTime = System.now().addHours(2),
                EndDateTime = System.now().addHours(3));

        Test.startTest();
        Map<String, Integer> opp = kinds(OpportunityActivityService.getActivities(o.Id, null));
        Map<String, Integer> lead = kinds(OpportunityActivityService.getActivities(l.Id, null));
        Test.stopTest();

        // Opportunity page: only the opportunity's own activity
        System.assertEquals(null, opp.get('Call'), 'lead calls stay on the Lead page ' + opp);
        System.assertEquals(null, opp.get('Email'), 'lead emails stay on the Lead page ' + opp);
        System.assertEquals(1, opp.get('Note'), String.valueOf(opp));
        System.assertEquals(1, opp.get('Event'), String.valueOf(opp));
        System.assertEquals(2, opp.get(ActivityReminderService.KIND), String.valueOf(opp));
        System.assertEquals(2, opp.get('overdue'), 'the past-due follow-ups are overdue ' + opp);
        // Follow-Up page: its opportunity's activity
        Follow_Up__c oppFu = [SELECT Id FROM Follow_Up__c WHERE Subject__c = 'Overdue opp test'];
        System.assertEquals(opp, kinds(OpportunityActivityService.getActivities(oppFu.Id, null)), 'follow-up shows its opportunity activity');
        // Lead page: only the lead's activity
        System.assertEquals(1, lead.get('Call'), String.valueOf(lead));
        System.assertEquals(1, lead.get('Email'), String.valueOf(lead));
        System.assertEquals(null, lead.get('Note'), 'opportunity rows stay on the Opportunity page ' + lead);
        System.assertEquals(null, lead.get('Event'), String.valueOf(lead));
        System.assertEquals(null, lead.get(ActivityReminderService.KIND), 'opportunity follow-ups stay on the Opportunity page ' + lead);
    }

    private static Map<String, Integer> kinds(List<OpportunityActivityService.Item> items) {
        Map<String, Integer> out = new Map<String, Integer>();
        for (OpportunityActivityService.Item i : items) {
            if (i.subject == null || !(i.subject.contains('test') || i.subject == 'Meeting')) continue;
            out.put(i.kind, (out.containsKey(i.kind) ? out.get(i.kind) : 0) + 1);
            if (i.overdue == true) out.put('overdue', (out.containsKey('overdue') ? out.get('overdue') : 0) + 1);
        }
        return out;
    }

    /** Lead page: the Lead's own activities, each coloured by the first matching Activity Colour rule. */
    @isTest
    static void leadActivitiesAreColoured() {
        Lead l = new Lead(LastName = 'Colour Lead', Company = 'N/A', Primary_Phone_No__c = '9111100881', LeadSource = 'Website');
        insert l;
        insert new List<Activity_Log__c>{
            ActivityLogService.row(l.Id, ActivityLogService.EMAIL, 'Escalation: follow-up not completed', null, null),
            ActivityLogService.row(l.Id, ActivityLogService.CALL, 'Call: Follow-Up - Details shared', null, null),
            ActivityLogService.row(l.Id, ActivityLogService.NOTE, 'Something else', null, null) };
        OpportunityActivityService.rulesOverride = new List<Activity_Colour__mdt>{
            new Activity_Colour__mdt(MasterLabel = 'Escalation', Subject_Contains__c = 'escalation', Colour__c = '#c23934'),
            new Activity_Colour__mdt(MasterLabel = 'Call', Kind__c = 'Call', Colour__c = '#2e844a'),
            new Activity_Colour__mdt(MasterLabel = 'Follow-Up', Subject_Contains__c = 'nothing, follow-up', Colour__c = '#0176d3'),
            new Activity_Colour__mdt(MasterLabel = 'Other', Colour__c = '#8c8c8c') };
        Test.startTest();
        List<OpportunityActivityService.Item> items = OpportunityActivityService.getActivities(l.Id, 50);
        Test.stopTest();
        Map<String, String> bySubject = new Map<String, String>();
        for (OpportunityActivityService.Item i : items) bySubject.put(i.subject, i.category + '|' + i.colour);
        System.assertEquals(3, items.size());
        System.assertEquals('Escalation|#c23934', bySubject.get('Escalation: follow-up not completed'), 'first rule wins');
        System.assertEquals('Call|#2e844a', bySubject.get('Call: Follow-Up - Details shared'), 'kind rule');
        System.assertEquals('Other|#8c8c8c', bySubject.get('Something else'), 'catch-all');
        System.assertEquals(4, OpportunityActivityService.getLegend().size(), 'legend lists every colour');

        // any other record: its own Activity Logs (Related Record Id), coloured the same way
        Account a = new Account(Name = 'Colour Account');
        insert a;
        insert ActivityLogService.row(a.Id, ActivityLogService.NOTE, 'Escalation: check', null, null);
        List<OpportunityActivityService.Item> other = OpportunityActivityService.getActivities(a.Id, 50);
        System.assertEquals(1, other.size());
        System.assertEquals('Escalation', other[0].category);
    }

    /** Email rows show Sent / Failed / Bounced; details and files open inline for anyone who can open the record. */
    @IsTest
    static void emailDeliveryAndInlineDetails() {
        Lead l = new Lead(LastName = 'Delivery Lead', Company = 'N/A', Primary_Phone_No__c = '9111100882', LeadSource = 'Website',
                          Email = 'delivery.lead@example.com');
        insert l;
        Datetime sentAt = System.now().addDays(-2);
        Activity_Log__c ok = ActivityLogService.mail(ActivityLogService.row(l.Id, ActivityLogService.EMAIL, 'Email: other address', null, null),
            'Sender <s@example.com>', 'someone@example.com', null, '<p>Hi</p>', null);
        Activity_Log__c bounced = ActivityLogService.mail(ActivityLogService.row(l.Id, ActivityLogService.EMAIL, 'Email: to lead', null, null),
            'Sender <s@example.com>', 'Delivery Lead <delivery.lead@example.com>', null, '<p>Hi</p>', null);
        Activity_Log__c failed = ActivityLogService.row(l.Id, ActivityLogService.EMAIL, 'Email: failed', 'Not sent', null);
        failed.Delivery_Status__c = ActivityLogService.FAILED;
        ActivityLogService.mail(failed, null, 'x@example.com', null, null, 'text');
        Activity_Log__c call = ActivityLogService.row(l.Id, ActivityLogService.CALL, 'Call: inline', 'Spoke', null);
        for (Activity_Log__c a : new List<Activity_Log__c>{ ok, bounced, failed, call }) a.Logged_At__c = sentAt;
        insert new List<Activity_Log__c>{ ok, bounced, failed, call };
        System.assertEquals(ActivityLogService.SENT, ok.Delivery_Status__c, 'emails are Sent by default');
        insert new ContentVersion(Title = 'Brochure', PathOnClient = 'Brochure.pdf', VersionData = Blob.valueOf('x'),
                                  FirstPublishLocationId = bounced.Id);

        // Salesforce bounce handling marks the lead after the email
        l.EmailBouncedDate = System.now().addDays(-1);
        l.EmailBouncedReason = '550 mailbox not found';
        update l;

        Test.startTest();
        Map<String, OpportunityActivityService.Item> bySubject = new Map<String, OpportunityActivityService.Item>();
        for (OpportunityActivityService.Item i : OpportunityActivityService.getActivities(l.Id, 50)) bySubject.put(i.subject, i);
        OpportunityActivityService.EmailView v = OpportunityActivityService.getEmail(bounced.Id);
        Test.stopTest();

        System.assertEquals(OpportunityActivityService.DELIVERY_SENT, bySubject.get('Email: other address').delivery);
        System.assertEquals(OpportunityActivityService.DELIVERY_BOUNCED, bySubject.get('Email: to lead').delivery);
        System.assertEquals('550 mailbox not found', bySubject.get('Email: to lead').deliveryNote);
        System.assertEquals(OpportunityActivityService.DELIVERY_FAILED, bySubject.get('Email: failed').delivery);
        System.assertEquals(null, bySubject.get('Call: inline').delivery, 'only emails have a delivery');
        System.assert(bySubject.get('Call: inline').isLog, 'log rows open inline');
        System.assertEquals('Sender <s@example.com>', v.fromText);
        System.assertEquals(1, v.files.size());
        System.assertEquals('Brochure', v.files[0].title);

        // nothing for a missing or foreign id
        System.assertEquals(0, OpportunityActivityService.getActivities(null, 10).size());
        System.assertEquals(null, OpportunityActivityService.readableLog(l.Id));
        System.assertEquals(null, OpportunityActivityService.getEmail(null).fromText);
        System.assertEquals('', ActivityLogService.errorOf(null));
    }

    /** Logs owned by someone else (site guest owner, SLA monitor, another user) still show to the lead's users. */
    @IsTest
    static void logsOwnedByOthersShowToLeadOwner() {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
        User sc = new User(Alias = 'oasc', Email = 'oas.sc@example.com', EmailEncodingKey = 'UTF-8', LastName = 'Coordinator',
                           LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_IN', ProfileId = p.Id, TimeZoneSidKey = 'Asia/Kolkata',
                           UserName = 'oas.sc.' + System.currentTimeMillis() + '@example.com');
        insert sc;
        Lead l = new Lead(LastName = 'Shared Lead', Company = 'N/A', Primary_Phone_No__c = '9111100883', LeadSource = 'Website', OwnerId = sc.Id);
        insert l;
        // the log stays owned by the running (other) user
        Activity_Log__c mail = ActivityLogService.mail(ActivityLogService.row(l.Id, ActivityLogService.EMAIL, 'Welcome mail', null, null),
            'Sender <s@example.com>', 'shared.lead@example.com', null, '<p>Welcome</p>', null);
        insert mail;
        System.assertNotEquals(sc.Id, [SELECT OwnerId FROM Activity_Log__c WHERE Id = :mail.Id].OwnerId);

        Set<String> subjects = new Set<String>();
        OpportunityActivityService.EmailView v;
        Test.startTest();
        System.runAs(sc) {
            for (OpportunityActivityService.Item i : OpportunityActivityService.getActivities(l.Id, 50)) subjects.add(i.subject);
            v = OpportunityActivityService.getEmail(mail.Id);
        }
        Test.stopTest();
        System.assert(subjects.contains('Welcome mail'), 'the lead owner sees an email log owned by someone else');
        System.assertEquals('Sender <s@example.com>', v.fromText, 'and can open it');
    }
}