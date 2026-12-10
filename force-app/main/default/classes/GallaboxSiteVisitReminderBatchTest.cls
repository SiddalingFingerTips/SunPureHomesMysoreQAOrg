@IsTest
private class GallaboxSiteVisitReminderBatchTest {

    // =========================================================
    // CONSTANTS
    // =========================================================

    private static final String TEST_MOBILE = '917036536526';
    private static final String TEST_PROJECT_NAME = 'Test Project';
    private static final String TEST_COMPANY = 'Test Company';
    private static final String MAP_URL = 'https://maps.google.com';


    // =========================================================
    // HTTP CALLOUT MOCK
    // =========================================================

    private class GallaboxMock implements HttpCalloutMock {

        public HttpResponse respond(HttpRequest req) {

            System.assertEquals(
                'POST',
                req.getMethod()
            );

            System.assertEquals(
                'application/json',
                req.getHeader('Content-Type')
            );

            HttpResponse response = new HttpResponse();

            response.setStatusCode(200);
            response.setBody(
                '{"status":"success","message":"Message sent successfully"}'
            );

            return response;
        }
    }


    // =========================================================
    // TEST DATA CREATION
    // =========================================================

    private static Project__c createProject() {

        Project__c project = new Project__c(
            Name = TEST_PROJECT_NAME,
            Map_URL__c = MAP_URL
        );

        insert project;

        return project;
    }


    private static Lead createLead(Id projectId) {

        Lead lead = new Lead(
            FirstName = 'Test',
            LastName = 'Customer',
            MobilePhone = TEST_MOBILE,
            Primary_Phone_No__c = TEST_MOBILE,   // Lead validation: Primary Phone required
            Company = TEST_COMPANY,
            Project__c = projectId
        );

        insert lead;

        return lead;
    }


    private static List<Site_Visit__c> createSiteVisits(
        Id leadId,
        Id projectId
    ) {

        DateTime now = DateTime.now();
        Site_Visit_Setting__mdt st = SiteVisitNotificationService.setting();
        // reminder 1: a fixed time on the visit day -> a visit later today; else its minutes before
        DateTime visit1 = String.isNotBlank(st.Reminder_1_At_Time__c)
            ? DateTime.newInstance(Date.today(), Time.newInstance(23, 59, 0, 0))
            : now.addMinutes(st.Reminder_1_Minutes__c == null ? 1440 : st.Reminder_1_Minutes__c.intValue());
        DateTime visit2 = now.addMinutes(st.Reminder_2_Minutes__c == null ? 180 : st.Reminder_2_Minutes__c.intValue());
        DateTime visit3 = now.addMinutes(st.Reminder_3_Minutes__c == null ? 60 : st.Reminder_3_Minutes__c.intValue());

        List<Site_Visit__c> siteVisits = new List<Site_Visit__c>();


        // -----------------------------------------------------
        // 24-HOUR REMINDER
        // -----------------------------------------------------

        siteVisits.add(
            new Site_Visit__c(
                Lead__c = leadId,
                Project__c = projectId,
                Status__c = 'Scheduled',
                Scheduled_Date_Time__c = visit1,
                Reminder_1_Day_Sent__c = false,
                Reminder_3_Hour_Sent__c = false,
                Reminder_1_Hour_Sent__c = false
            )
        );


        // -----------------------------------------------------
        // 3-HOUR REMINDER
        // -----------------------------------------------------

        siteVisits.add(
            new Site_Visit__c(
                Lead__c = leadId,
                Project__c = projectId,
                Status__c = 'Scheduled',
                Scheduled_Date_Time__c = visit2,
                Reminder_1_Day_Sent__c = true,
                Reminder_3_Hour_Sent__c = false,
                Reminder_1_Hour_Sent__c = false
            )
        );


        // -----------------------------------------------------
        // 1-HOUR REMINDER
        // -----------------------------------------------------

        siteVisits.add(
            new Site_Visit__c(
                Lead__c = leadId,
                Project__c = projectId,
                Status__c = 'Scheduled',
                Scheduled_Date_Time__c = visit3,
                Reminder_1_Day_Sent__c = true,
                Reminder_3_Hour_Sent__c = true,
                Reminder_1_Hour_Sent__c = false
            )
        );


        insert siteVisits;

        return siteVisits;
    }


    // =========================================================
    // TEST - ALL REMINDER BUCKETS
    // =========================================================

    @IsTest
    static void testAllReminderBuckets() {

        // -----------------------------------------------------
        // CREATE TEST DATA
        // -----------------------------------------------------

        Project__c testProject = createProject();

        Lead testLead = createLead(testProject.Id);

        List<Site_Visit__c> siteVisits = createSiteVisits(
            testLead.Id,
            testProject.Id
        );


        // -----------------------------------------------------
        // SET CALLOUT MOCK
        // -----------------------------------------------------

        Test.setMock(
            HttpCalloutMock.class,
            new GallaboxMock()
        );


        // -----------------------------------------------------
        // EXECUTE BATCH
        // -----------------------------------------------------

        Test.startTest();

        Database.executeBatch(
            new GallaboxSiteVisitReminderBatch(),
            3
        );

        Test.stopTest();


        // -----------------------------------------------------
        // QUERY UPDATED SITE VISITS
        // -----------------------------------------------------

        Set<Id> siteVisitIds = new Map<Id, Site_Visit__c>(
            siteVisits
        ).keySet();

        List<Site_Visit__c> results = [
            SELECT
                Id,
                Reminder_1_Day_Sent__c,
                Reminder_3_Hour_Sent__c,
                Reminder_1_Hour_Sent__c
            FROM Site_Visit__c
            WHERE Id IN :siteVisitIds
        ];


        Map<Id, Site_Visit__c> resultMap =
            new Map<Id, Site_Visit__c>(results);


        // -----------------------------------------------------
        // ASSERT 24-HOUR REMINDER
        // -----------------------------------------------------

        Site_Visit_Setting__mdt st = SiteVisitNotificationService.setting();
        // fixed-time reminder (e.g. 09:00 on the visit day): due only once that time has come today
        Boolean morningDue = String.isBlank(st.Reminder_1_At_Time__c)
            || DateTime.now().format('HH:mm', UserInfo.getTimeZone().getID()) >= st.Reminder_1_At_Time__c;
        if (morningDue && String.isNotBlank(st.Reminder_1_Template__c)) {
            System.assertEquals(
                true,
                resultMap.get(siteVisits[0].Id).Reminder_1_Day_Sent__c,
                'reminder 1 should be marked as sent'
            );
        }


        // -----------------------------------------------------
        // ASSERT 3-HOUR REMINDER
        // -----------------------------------------------------

        System.assertEquals(
            true,
            resultMap.get(siteVisits[1].Id).Reminder_3_Hour_Sent__c,
            '3-hour reminder should be marked as sent'
        );


        // -----------------------------------------------------
        // ASSERT 1-HOUR REMINDER
        // -----------------------------------------------------

        if (st.Reminder_3_Minutes__c != null && String.isNotBlank(st.Reminder_3_Template__c)) {
            System.assertEquals(
                true,
                resultMap.get(siteVisits[2].Id).Reminder_1_Hour_Sent__c,
                'reminder 3 should be marked as sent'
            );
        }
    }


    // =========================================================
    // TEST - SCHEDULER EXECUTE
    // =========================================================
  @IsTest
    static void test30MinuteReminder() {
        
        // Your existing code
        
    } // <-- Make sure this } exists


    // =========================================================
    // Scheduler execute test
    // =========================================================

    @IsTest
    static void testSchedulerExecute() {

        Test.startTest();

        GallaboxSiteVisitReminderScheduler scheduler =
            new GallaboxSiteVisitReminderScheduler();

        scheduler.execute(null);

        Test.stopTest();

        System.assert(
            [SELECT COUNT()
             FROM AsyncApexJob
             WHERE JobType = 'BatchApex'] > 0,
            'Batch job should have been submitted.'
        );
    }


    // =========================================================
    // Scheduler scheduling test
    // =========================================================

    @IsTest
    static void testScheduleReminderBatch() {

        Test.startTest();

        GallaboxSiteVisitReminderScheduler.scheduleReminderBatch();

        Test.stopTest();

        List<CronTrigger> jobs = [
            SELECT Id,
                   CronJobDetail.Name,
                   CronExpression
            FROM CronTrigger
            WHERE CronJobDetail.Name IN (
                'Gallabox Site Visit Reminder - Every Hour 00',
                'Gallabox Site Visit Reminder - Every Hour 30'
            )
        ];

        System.assertEquals(
            2,
            jobs.size(),
            'Two scheduled jobs should be created.'
        );
    }


    @isTest
    static void morningReminderOnTheVisitDay() {
        String tz = UserInfo.getTimeZone().getID();
        System.assertEquals(Time.newInstance(9, 0, 0, 0), GallaboxSiteVisitReminderBatch.parseTime('09:00'));
        System.assertEquals(null, GallaboxSiteVisitReminderBatch.parseTime('9am'));
        Datetime nineFifteen = Datetime.newInstance(Date.today(), Time.newInstance(9, 15, 0, 0));
        Datetime eightThirty = Datetime.newInstance(Date.today(), Time.newInstance(8, 30, 0, 0));
        Datetime visitToday = Datetime.newInstance(Date.today(), Time.newInstance(15, 0, 0, 0));
        Datetime visitTomorrow = visitToday.addDays(1);
        Time nine = Time.newInstance(9, 0, 0, 0);
        System.assert(GallaboxSiteVisitReminderBatch.dueAtTime(nine, visitToday, nineFifteen, tz), 'visit today, after 9:00 -> send');
        System.assert(!GallaboxSiteVisitReminderBatch.dueAtTime(nine, visitToday, eightThirty, tz), 'before 9:00 -> wait');
        System.assert(!GallaboxSiteVisitReminderBatch.dueAtTime(nine, visitTomorrow, nineFifteen, tz), 'visit tomorrow -> not today');
        System.assert(!GallaboxSiteVisitReminderBatch.dueAtTime(nine, eightThirty, nineFifteen, tz), 'visit already started -> no');
    }

    @isTest
    static void reminderAlsoGoesByEmail() {
        Site_Visit_Setting__mdt st = SiteVisitNotificationService.setting();
        Project__c p = createProject();
        Lead l = createLead(p.Id);
        update new Lead(Id = l.Id, Primary_Email_Id__c = 'customer@example.com');
        Site_Visit__c v = new Site_Visit__c(Lead__c = l.Id, Project__c = p.Id, Status__c = 'Scheduled',
                                            Scheduled_Date_Time__c = DateTime.now().addHours(2));
        insert v;
        Test.startTest();
        Set<Id> emailed = SiteVisitNotificationService.sendReminderEmails(new Set<Id>{ v.Id });
        Test.stopTest();
        Boolean expected = st.Active__c == true && st.Send_Email__c == true && String.isNotBlank(st.Reminder_Email_Template__c);
        System.assertEquals(expected, emailed.contains(v.Id), 'reminder email to the customer');
        System.assert(SiteVisitNotificationService.sendReminderEmails(new Set<Id>()).isEmpty());
    }
}