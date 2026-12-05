@isTest
private class GallaboxSiteVisitReminderTest {

    private class GallaboxMockSuccess implements HttpCalloutMock {
        public Integer callCount = 0;
        public HttpResponse respond(HttpRequest req) {
            callCount++;
            HttpResponse res = new HttpResponse();
            res.setStatusCode(202);
            res.setBody('{"status":"Accepted"}');
            return res;
        }
    }

    private class GallaboxMockFailure implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(422);
            res.setBody('{"status":"UNPROCESSABLE_ENTITY","message":"Template bodyValues contains invalid values"}');
            return res;
        }
    }

    private static DateTime tomorrowIstNoon() {
        Date tomorrowIst = DateTime.now().addHours(5).addMinutes(30).dateGmt().addDays(1);
        // 12:00 PM IST tomorrow = 06:30 GMT
        return DateTime.newInstanceGmt(tomorrowIst, Time.newInstance(6, 30, 0, 0));
    }

    @testSetup
    static void setup() {
        Lead l1 = new Lead(FirstName='Balaji', LastName='Test', Company='Test',
                           LeadSource='WhatsApp', MobilePhone='8885390777',
                           Primary_Phone_No__c='8885390777');   // Lead validation: Primary Phone required
        Lead l2 = new Lead(FirstName='NoPhone', LastName='Lead', Company='Test',
                           LeadSource='WhatsApp', Primary_Phone_No__c='8885390778');
        insert new List<Lead>{ l1, l2 };

        Project__c p = new Project__c(Name='RARE EARTH',
                                      Map_URL__c='https://share.google/EDZDmMKqZtBniO6EL');
        insert p;

        // Exactly one day ahead: inside the 1-day reminder window whatever time the test runs
        // (the batch works on windows around each reminder time, not on calendar days).
        DateTime visitDt = DateTime.now().addMinutes(24 * 60);
        insert new List<Site_Visit__c>{
            // Should send: Scheduled, tomorrow
            new Site_Visit__c(Lead__c=l1.Id, Project__c=p.Id, Status__c='Scheduled',
                              Scheduled_Date_Time__c=visitDt),
            // Should send: Rescheduled, tomorrow
            new Site_Visit__c(Lead__c=l1.Id, Project__c=p.Id, Status__c='Rescheduled',
                              Scheduled_Date_Time__c=visitDt),
            // Should NOT send: Cancelled
            new Site_Visit__c(Lead__c=l1.Id, Project__c=p.Id, Status__c='Cancelled',
                              Scheduled_Date_Time__c=visitDt),
            // Should NOT send: scheduled day after tomorrow
            new Site_Visit__c(Lead__c=l1.Id, Project__c=p.Id, Status__c='Scheduled',
                              Scheduled_Date_Time__c=visitDt.addDays(1)),
            // Should NOT send: later today, outside every reminder window (6 hours away;
            // a past time is rejected by the "not in the past" validation)
            new Site_Visit__c(Lead__c=l1.Id, Project__c=p.Id, Status__c='Scheduled',
                              Scheduled_Date_Time__c=DateTime.now().addHours(6)),
            // Lead validation now requires a Primary Phone, so this lead has a phone too -> sent
            new Site_Visit__c(Lead__c=l2.Id, Project__c=p.Id, Status__c='Scheduled',
                              Scheduled_Date_Time__c=visitDt)
        };
    }

    @isTest
    static void testOnlyTomorrowScheduledAndRescheduledSent() {
        GallaboxMockSuccess mock = new GallaboxMockSuccess();
        Test.setMock(HttpCalloutMock.class, mock);

        Test.startTest();
        Database.executeBatch(new GallaboxSiteVisitReminderBatch(), 20);
        Test.stopTest();

        // 3 valid SVs (Scheduled + Rescheduled for l1, Scheduled for l2; tomorrow, with phone) -> 3 callouts
        System.assertEquals(3, mock.callCount);
        // 202s -> no reminder error logs (lead welcome messages from setup log separately)
        System.assertEquals(0, [SELECT COUNT() FROM Whatsapp_Log__c WHERE Template_Name__c LIKE 'site_visit_reminder%']);
    }

    @isTest
    static void testFailureLogged() {
        Test.setMock(HttpCalloutMock.class, new GallaboxMockFailure());

        Test.startTest();
        Database.executeBatch(new GallaboxSiteVisitReminderBatch(), 20);
        Test.stopTest();

        List<Whatsapp_Log__c> logs = [SELECT Status_Code__c, Template_Name__c, Error_Message__c
                                      FROM Whatsapp_Log__c WHERE Template_Name__c = 'site_visit_reminder__1_day_before'];
        System.assertEquals(3, logs.size());
        for (Whatsapp_Log__c log : logs) {
            System.assertEquals(422, log.Status_Code__c);
            System.assertEquals('site_visit_reminder__1_day_before', log.Template_Name__c);
            System.assert(log.Error_Message__c.contains('RESPONSE'));
        }
    }

    @isTest
    static void testScheduler() {
        Test.setMock(HttpCalloutMock.class, new GallaboxMockSuccess());

        Test.startTest();
        String jobId = System.schedule('Test SV Reminder',
            '0 30 10 * * ?', new GallaboxSiteVisitReminderScheduler());
        Test.stopTest();

        CronTrigger ct = [SELECT CronExpression, TimesTriggered FROM CronTrigger WHERE Id = :jobId];
        System.assertEquals('0 30 10 * * ?', ct.CronExpression);
        System.assertEquals(0, ct.TimesTriggered);
    }
}