@isTest
private class SiteVisitActivityServiceTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse(); res.setStatusCode(200); res.setBody('{}'); return res;
        }
    }

    private static Lead lead() {
        Project__c p = new Project__c(Name = 'SVA Project');
        insert p;
        Lead l = new Lead(LastName = 'Activity Lead', Company = 'N/A', Project__c = p.Id, LeadSource = 'Website',
                          Primary_Phone_No__c = TestLeadData.mobile());
        insert l;
        return l;
    }

    private static List<String> subjects(Id visitId) {
        List<String> out = new List<String>();
        for (Activity_Log__c t : [SELECT Subject__c FROM Activity_Log__c WHERE Site_Visit__c = :visitId ORDER BY CreatedDate, Id]) out.add(t.Subject__c);
        return out;
    }

    @isTest
    static void visitEventsShowOnItsTimeline() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = lead();
        Site_Visit__c v = new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(1));
        insert v;
        String scheduled = String.join(subjects(v.Id), '|');
        System.assert(scheduled.contains(Label.SV_Activity_Scheduled.substringBefore('{0}').trim()), 'scheduled logged: ' + scheduled);

        Test.startTest();
        update new Site_Visit__c(Id = v.Id, Scheduled_Date_Time__c = System.now().addDays(2),
                                 Reason_for_Rescheduling__c = 'Customer asked');
        SiteVisitTestData.complete(v.Id);
        Test.stopTest();

        List<Activity_Log__c> ts = [SELECT Subject__c, Details__c, Type__c FROM Activity_Log__c WHERE Site_Visit__c = :v.Id];
        String all = '';
        for (Activity_Log__c t : ts) { all += t.Subject__c + ' ' + t.Details__c + '|'; System.assertEquals(ActivityLogService.VISIT, t.Type__c); }
        System.assertEquals(0, [SELECT COUNT() FROM Task WHERE WhatId = :v.Id], 'no Tasks');
        System.assert(all.contains(Label.SV_Activity_Rescheduled.substringBefore('{0}').trim()), 'rescheduled logged: ' + all);
        System.assert(all.contains('Customer asked'), 'reason kept: ' + all);
        System.assert(all.contains(Label.SV_Activity_Completed), 'completed logged: ' + all);
    }

    @isTest
    static void emailsAndWhatsAppShowOnTheVisit() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = lead();
        Site_Visit__c v = new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(1));
        insert v;
        Integer before = [SELECT COUNT() FROM Activity_Log__c WHERE Site_Visit__c = :v.Id];

        Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
        m.setWhatId(v.Id);
        m.setSubject('Visit confirmed');
        m.setToAddresses(new List<String>{ 'customer@example.com' });
        Messaging.SingleEmailMessage other = new Messaging.SingleEmailMessage();
        other.setSubject('Not about a visit');
        Test.startTest();
        SiteVisitActivityService.fromEmails(new List<Messaging.SingleEmailMessage>{ m, other }, null);
        SiteVisitActivityService.fromWhatsApp(new Map<Id, List<String>>{ v.Id => new List<String>{ 'visit_reminder_1_day' } });
        Test.stopTest();

        List<Activity_Log__c> ts = [SELECT Subject__c, Type__c, Details__c FROM Activity_Log__c WHERE Site_Visit__c = :v.Id ORDER BY CreatedDate, Id];
        System.assertEquals(before + 2, ts.size(), 'one email + one WhatsApp');
        String all = '';
        for (Activity_Log__c t : ts) all += t.Subject__c + ' ' + t.Details__c + '|';
        System.assert(all.contains('Visit confirmed') && all.contains('customer@example.com'), all);
        System.assert(all.contains('visit_reminder_1_day'), all);
    }
}