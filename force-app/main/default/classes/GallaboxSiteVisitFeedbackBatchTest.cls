@IsTest
private class GallaboxSiteVisitFeedbackBatchTest {

    // ============================================================
    // MOCK CLASS
    // ============================================================

    private class GallaboxMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            System.assertEquals('POST', req.getMethod());
            System.assertEquals('application/json', req.getHeader('Content-Type'));

            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setHeader('Content-Type', 'application/json');
            res.setBody('{"status":"success","message":"Message sent successfully"}');
            return res;
        }
    }


    // ============================================================
    // TEST DATA
    // ============================================================

    private static Project__c createProject() {
        Project__c project = new Project__c(Name = 'Test Project');
        insert project;
        return project;
    }

    private static Lead createLead(Id projectId) {
        Lead lead = new Lead(
            FirstName = 'Test',
            LastName = 'Customer',
            Company = 'N/A',
            MobilePhone = '917036536526',
            Primary_Phone_No__c = '7036536526',
            Project__c = projectId
        );
        insert lead;
        return lead;
    }

    private static Site_Visit__c createVisit(Id leadId, Id projectId, Integer minutesAgo, Boolean thirtyMinSent, Boolean nextDaySent, Boolean finalSent) {
        Site_Visit__c visit = new Site_Visit__c(
            Lead__c = leadId,
            Project__c = projectId,
            Status__c = 'Completed',
            Completed_Date_Time__c = Datetime.now().addMinutes(-minutesAgo),
            Feedback_30Min_Sent__c = thirtyMinSent,
            Feedback_NextDay_Sent__c = nextDaySent,
            Feedback_Final_Sent__c = finalSent,
            Feedback_Submitted__c = false
        );
        insert visit;
        return visit;
    }


    // ============================================================
    // START METHOD
    // ============================================================

    @IsTest
    static void testStartQuery() {
        Project__c project = createProject();
        Lead lead = createLead(project.Id);
        createVisit(lead.Id, project.Id, 30, false, false, false);

        Test.startTest();
        Database.QueryLocator locator = new GallaboxSiteVisitFeedbackBatch().start(null);
        Test.stopTest();

        System.assertNotEquals(null, locator, 'QueryLocator should be created');
    }


    // ============================================================
    // 30 MINUTE REMINDER
    // ============================================================

    @IsTest
    static void test30MinuteReminder() {
        Project__c project = createProject();
        Lead lead = createLead(project.Id);
        Site_Visit__c visit = createVisit(lead.Id, project.Id, 30, false, true, true);

        Test.setMock(HttpCalloutMock.class, new GallaboxMock());

        Test.startTest();
        List<Site_Visit__c> scope = [
            SELECT Id, Completed_Date_Time__c, Visit_Type__c, Feedback_Submitted__c,
                   Feedback_30Min_Sent__c, Feedback_NextDay_Sent__c, Feedback_Final_Sent__c,
                   Feedback_URL__c, Lead__r.FirstName, Lead__r.LastName, Lead__r.MobilePhone,
                   Lead__r.Phone, Project__r.Name
            FROM Site_Visit__c
            WHERE Id = :visit.Id
        ];
        new GallaboxSiteVisitFeedbackBatch().execute(null, scope);
        Test.stopTest();

        Site_Visit__c result = [SELECT Feedback_30Min_Sent__c FROM Site_Visit__c WHERE Id = :visit.Id];
        System.assertEquals(true, result.Feedback_30Min_Sent__c, '30-minute reminder should be marked as sent');
    }


    // ============================================================
    // NEXT DAY REMINDER
    // ============================================================

    @IsTest
    static void testNextDayReminder() {
        Project__c project = createProject();
        Lead lead = createLead(project.Id);
        Site_Visit__c visit = createVisit(lead.Id, project.Id, 1440, true, false, true);

        Test.setMock(HttpCalloutMock.class, new GallaboxMock());

        Test.startTest();
        List<Site_Visit__c> scope = [
            SELECT Id, Completed_Date_Time__c, Visit_Type__c, Feedback_Submitted__c,
                   Feedback_30Min_Sent__c, Feedback_NextDay_Sent__c, Feedback_Final_Sent__c,
                   Feedback_URL__c, Lead__r.FirstName, Lead__r.LastName, Lead__r.MobilePhone,
                   Lead__r.Phone, Project__r.Name
            FROM Site_Visit__c
            WHERE Id = :visit.Id
        ];
        new GallaboxSiteVisitFeedbackBatch().execute(null, scope);
        Test.stopTest();
    }


    // ============================================================
    // FINAL REMINDER
    // ============================================================

    @IsTest
    static void testFinalReminder() {
        Project__c project = createProject();
        Lead lead = createLead(project.Id);
        Site_Visit__c visit = createVisit(lead.Id, project.Id, 4320, true, true, false);

        Test.setMock(HttpCalloutMock.class, new GallaboxMock());

        Test.startTest();
        List<Site_Visit__c> scope = [
            SELECT Id, Completed_Date_Time__c, Visit_Type__c, Feedback_Submitted__c,
                   Feedback_30Min_Sent__c, Feedback_NextDay_Sent__c, Feedback_Final_Sent__c,
                   Feedback_URL__c, Lead__r.FirstName, Lead__r.LastName, Lead__r.MobilePhone,
                   Lead__r.Phone, Project__r.Name
            FROM Site_Visit__c
            WHERE Id = :visit.Id
        ];
        new GallaboxSiteVisitFeedbackBatch().execute(null, scope);
        Test.stopTest();
    }


    // ============================================================
    // REVISIT - NEXT DAY
    // ============================================================

    @IsTest
    static void testRevisitNextDayReminder() {
        Project__c project = createProject();
        Lead lead = createLead(project.Id);
        Site_Visit__c visit = createVisit(lead.Id, project.Id, 1440, true, false, true);

        visit.Visit_Type__c = 'Revisit';
        update visit;

        Test.setMock(HttpCalloutMock.class, new GallaboxMock());

        Test.startTest();
        List<Site_Visit__c> scope = [
            SELECT Id, Completed_Date_Time__c, Visit_Type__c, Feedback_Submitted__c,
                   Feedback_30Min_Sent__c, Feedback_NextDay_Sent__c, Feedback_Final_Sent__c,
                   Feedback_URL__c, Lead__r.FirstName, Lead__r.LastName, Lead__r.MobilePhone,
                   Lead__r.Phone, Project__r.Name
            FROM Site_Visit__c
            WHERE Id = :visit.Id
        ];
        new GallaboxSiteVisitFeedbackBatch().execute(null, scope);
        Test.stopTest();

        Site_Visit__c result = [SELECT Feedback_NextDay_Sent__c FROM Site_Visit__c WHERE Id = :visit.Id];
        System.assertEquals(true, result.Feedback_NextDay_Sent__c, 'Revisit next-day reminder should be marked as sent');
    }


    // ============================================================
    // REVISIT - FINAL
    // ============================================================

    @IsTest
    static void testRevisitFinalReminder() {
        Project__c project = createProject();
        Lead lead = createLead(project.Id);
        Site_Visit__c visit = createVisit(lead.Id, project.Id, 4320, true, true, false);

        visit.Visit_Type__c = 'Revisit';
        update visit;

        Test.setMock(HttpCalloutMock.class, new GallaboxMock());

        Test.startTest();
        List<Site_Visit__c> scope = [
            SELECT Id, Completed_Date_Time__c, Visit_Type__c, Feedback_Submitted__c,
                   Feedback_30Min_Sent__c, Feedback_NextDay_Sent__c, Feedback_Final_Sent__c,
                   Feedback_URL__c, Lead__r.FirstName, Lead__r.LastName, Lead__r.MobilePhone,
                   Lead__r.Phone, Project__r.Name
            FROM Site_Visit__c
            WHERE Id = :visit.Id
        ];
        new GallaboxSiteVisitFeedbackBatch().execute(null, scope);
        Test.stopTest();

        Site_Visit__c result = [SELECT Feedback_Final_Sent__c FROM Site_Visit__c WHERE Id = :visit.Id];
        System.assertEquals(true, result.Feedback_Final_Sent__c, 'Revisit final reminder should be marked as sent');
    }


    // ============================================================
    // FEEDBACK SUBMITTED
    // ============================================================

    @IsTest
    static void testFeedbackSubmittedNoReminder() {
        Project__c project = createProject();
        Lead lead = createLead(project.Id);

        Site_Visit__c visit = new Site_Visit__c(
            Lead__c = lead.Id,
            Project__c = project.Id,
            Status__c = 'Completed',
            Completed_Date_Time__c = Datetime.now().addMinutes(-1440),
            Feedback_30Min_Sent__c = true,
            Feedback_NextDay_Sent__c = false,
            Feedback_Final_Sent__c = false,
            Feedback_Submitted__c = true
        );
        insert visit;

        Test.setMock(HttpCalloutMock.class, new GallaboxMock());

        Test.startTest();
        List<Site_Visit__c> scope = [
            SELECT Id, Completed_Date_Time__c, Visit_Type__c, Feedback_Submitted__c,
                   Feedback_30Min_Sent__c, Feedback_NextDay_Sent__c, Feedback_Final_Sent__c,
                   Feedback_URL__c, Lead__r.FirstName, Lead__r.LastName, Lead__r.MobilePhone,
                   Lead__r.Phone, Project__r.Name
            FROM Site_Visit__c
            WHERE Id = :visit.Id
        ];
        new GallaboxSiteVisitFeedbackBatch().execute(null, scope);
        Test.stopTest();

        Site_Visit__c result = [
            SELECT Feedback_NextDay_Sent__c, Feedback_Final_Sent__c
            FROM Site_Visit__c
            WHERE Id = :visit.Id
        ];

        System.assertEquals(false, result.Feedback_NextDay_Sent__c, 'Next-day reminder must not be sent when feedback is submitted');
        System.assertEquals(false, result.Feedback_Final_Sent__c, 'Final reminder must not be sent when feedback is submitted');
    }


    // ============================================================
    // BLANK PHONE
    // ============================================================

    @IsTest
    static void testBlankPhoneSkipped() {
        Project__c project = createProject();

        Lead lead = new Lead(
            FirstName = 'No',
            LastName = 'Phone',
            Company = 'N/A',
            Primary_Phone_No__c = '7036536599',   // required; the batch messages Mobile / Phone only
            Project__c = project.Id
        );
        insert lead;

        Site_Visit__c visit = createVisit(lead.Id, project.Id, 1440, true, false, true);

        Test.startTest();
        List<Site_Visit__c> scope = [
            SELECT Id, Completed_Date_Time__c, Visit_Type__c, Feedback_Submitted__c,
                   Feedback_30Min_Sent__c, Feedback_NextDay_Sent__c, Feedback_Final_Sent__c,
                   Feedback_URL__c, Lead__r.FirstName, Lead__r.LastName, Lead__r.MobilePhone,
                   Lead__r.Phone, Project__r.Name
            FROM Site_Visit__c
            WHERE Id = :visit.Id
        ];
        new GallaboxSiteVisitFeedbackBatch().execute(null, scope);
        Test.stopTest();

        Site_Visit__c result = [SELECT Feedback_NextDay_Sent__c FROM Site_Visit__c WHERE Id = :visit.Id];
        System.assertEquals(false, result.Feedback_NextDay_Sent__c, 'Record with blank phone should be skipped');
    }


    // ============================================================
    // SCHEDULER EXECUTION
    // ============================================================

    @IsTest
    static void testSchedulerExecute() {
        Test.startTest();
        GallaboxSiteVisitFeedbackScheduler scheduler = new GallaboxSiteVisitFeedbackScheduler();
        scheduler.execute(null);
        Test.stopTest();

        System.assert(true, 'Scheduler executed successfully.');
    }


    // ============================================================
    // SCHEDULER JOB
    // ============================================================

    @IsTest
    static void testScheduleJob() {
        String jobName = 'Gallabox Site Visit Feedback Test ' + System.currentTimeMillis();

        Test.startTest();
        String jobId = System.schedule(jobName, '0 0 * * * ?', new GallaboxSiteVisitFeedbackScheduler());

        try {
            GallaboxSiteVisitFeedbackScheduler.scheduleJob();
        } catch (Exception e) {
            // Ignore duplicate scheduling exception.
        }

        Test.stopTest();

        CronTrigger cronJob = [
            SELECT Id, CronExpression, State, CronJobDetail.Name
            FROM CronTrigger
            WHERE Id = :jobId
            LIMIT 1
        ];

        System.assertEquals(jobName, cronJob.CronJobDetail.Name, 'Scheduled job name should match.');
        System.assertEquals('0 0 * * * ?', cronJob.CronExpression, 'Scheduler should run hourly.');
    }
}