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

        List<Site_Visit__c> siteVisits = new List<Site_Visit__c>();


        // -----------------------------------------------------
        // 24-HOUR REMINDER
        // -----------------------------------------------------

        siteVisits.add(
            new Site_Visit__c(
                Lead__c = leadId,
                Project__c = projectId,
                Status__c = 'Scheduled',
                Scheduled_Date_Time__c = now.addMinutes(1440),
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
                Scheduled_Date_Time__c = now.addMinutes(180),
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
                Scheduled_Date_Time__c = now.addMinutes(60),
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

        System.assertEquals(
            true,
            resultMap.get(siteVisits[0].Id).Reminder_1_Day_Sent__c,
            '24-hour reminder should be marked as sent'
        );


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

        System.assertEquals(
            true,
            resultMap.get(siteVisits[2].Id).Reminder_1_Hour_Sent__c,
            '1-hour reminder should be marked as sent'
        );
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

}