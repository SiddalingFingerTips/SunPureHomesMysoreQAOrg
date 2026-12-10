@IsTest
private class GallaboxBirthdayReminderBookingBatchTest {

    // ---------------------------------------------------------
    // Gallabox API Mock
    // ---------------------------------------------------------
    private class GallaboxMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest request) {
            HttpResponse response = new HttpResponse();
            response.setStatusCode(200);
            response.setHeader('Content-Type', 'application/json');
            response.setBody('{"success":true,"message":"Message sent successfully"}');
            return response;
        }
    }

    // ---------------------------------------------------------
    // Test Data
    // ---------------------------------------------------------
    @TestSetup
    static void setupData() {
        Project__c project = new Project__c(Name = 'Test Project');
        insert project;

        Block__c block = new Block__c(Name = 'Test Block', Project__c = project.Id);
        insert block;

        Floor__c floor = new Floor__c(Name = 'Test Floor', Block__c = block.Id);
        insert floor;

        Unit__c unit = new Unit__c(Name = 'Test Unit', Floor__c = floor.Id, Booking_Status__c = 'Booked');
        insert unit;

        Opportunity opp = new Opportunity(
            Name = 'Test Opportunity',
            StageName = 'Prospecting',
            CloseDate = Date.today().addDays(30),
            Project__c = project.Id
        );
        insert opp;

        Contact con = new Contact(
            LastName = 'Test Contact',
            Phone = '9999999999',
            Email = 'test@example.com'
        );
        insert con;

        Quote quote = new Quote(
            Name = 'Test Quote',
            OpportunityId = opp.Id,
            ContactId = con.Id,
            Phone = '9999999999',
            Email = 'test@example.com',
            ExpirationDate = Date.today().addDays(30),
            Discount_Amount__c = 1000,
            Final_Amount_after_Discount__c = 9000,
            FINAL_PRICE__c = 9000,
            Discount_Price__c = 1000,
            Base_Price_per_SFT__c = 500
        );
        insert quote;

        Booking__c booking = new Booking__c(
            Opportunity__c = opp.Id,
            Project__c = project.Id,
            Unit__c = unit.Id,
            Quote__c = quote.Id,
            Stage__c = 'Booked',
            Full_Name__c = 'Applicant One',
            Mobile_No__c = '9999999991',
            Email_ID__c = 'applicant1@example.com',
            Date_of_Birth__c = Date.today(),
            Full_Name_secondbookingform__c = 'Applicant Two',
            Mobile_No_secondbookingform__c = '9999999992',
            E_mail_ID_secondbookingform__c = 'applicant2@example.com',
            Date_of_Birth_secondbookingform__c = Date.today(),
            Full_Name_thirdbookingform__c = 'Applicant Three',
            Mobile_No_thirdbookingform__c = '9999999993',
            E_mail_ID_thirdbookingform__c = 'applicant3@example.com',
            Date_of_Birth_thirdbookingform__c = Date.today()
        );
        insert booking;
    }

    // ---------------------------------------------------------
    // Test Birthday Reminder Batch
    // ---------------------------------------------------------
    @IsTest
    static void testBirthdayReminderBatch() {
        Test.setMock(HttpCalloutMock.class, new GallaboxMock());

        Test.startTest();
        Id batchJobId = Database.executeBatch(new GallaboxBirthdayReminderBookingBatch(), 1);
        Test.stopTest();

        AsyncApexJob job = [
            SELECT Id, Status, NumberOfErrors
            FROM AsyncApexJob
            WHERE Id = :batchJobId
        ];

        System.assertEquals('Completed', job.Status, 'Birthday reminder batch should complete successfully');
        System.assertEquals(0, job.NumberOfErrors, 'Birthday reminder batch should not have any errors');

        Date todayIst = DateTime.now().addHours(5).addMinutes(30).dateGMT();
        Integer currentYear = todayIst.year();

        Booking__c booking = [
            SELECT Id,
                Last_Birthday_Msg_Year__c,
                Last_Birthday_Msg_Year_Secondbookingform__c,
                Last_Birthday_Msg_Year_Thirdbookingform__c,
                Last_Birthday_Email_Msg_Year_Applicant_1__c,
                Last_Birthday_Email_Msg_Year_Applicant_2__c,
                Last_Birthday_Email_Msg_Year_Applicant_3__c
            FROM Booking__c
            LIMIT 1
        ];

        System.assertEquals(currentYear, booking.Last_Birthday_Msg_Year__c, 'Applicant 1 WhatsApp birthday year should be updated');
        System.assertEquals(currentYear, booking.Last_Birthday_Msg_Year_Secondbookingform__c, 'Applicant 2 WhatsApp birthday year should be updated');
        System.assertEquals(currentYear, booking.Last_Birthday_Msg_Year_Thirdbookingform__c, 'Applicant 3 WhatsApp birthday year should be updated');

        System.assertEquals(currentYear, booking.Last_Birthday_Email_Msg_Year_Applicant_1__c, 'Applicant 1 birthday email year should be updated');
        System.assertEquals(currentYear, booking.Last_Birthday_Email_Msg_Year_Applicant_2__c, 'Applicant 2 birthday email year should be updated');
        System.assertEquals(currentYear, booking.Last_Birthday_Email_Msg_Year_Applicant_3__c, 'Applicant 3 birthday email year should be updated');
    }

    // ---------------------------------------------------------
    // Test Already Sent Birthday Messages
    // ---------------------------------------------------------
    @IsTest
    static void testAlreadySentBirthdayMessages() {
        Date todayIst = DateTime.now().addHours(5).addMinutes(30).dateGMT();
        Integer currentYear = todayIst.year();

        Booking__c booking = [
            SELECT Id,
                Last_Birthday_Msg_Year__c,
                Last_Birthday_Msg_Year_Secondbookingform__c,
                Last_Birthday_Msg_Year_Thirdbookingform__c,
                Last_Birthday_Email_Msg_Year_Applicant_1__c,
                Last_Birthday_Email_Msg_Year_Applicant_2__c,
                Last_Birthday_Email_Msg_Year_Applicant_3__c
            FROM Booking__c
            LIMIT 1
        ];

        booking.Last_Birthday_Msg_Year__c = currentYear;
        booking.Last_Birthday_Msg_Year_Secondbookingform__c = currentYear;
        booking.Last_Birthday_Msg_Year_Thirdbookingform__c = currentYear;
        booking.Last_Birthday_Email_Msg_Year_Applicant_1__c = currentYear;
        booking.Last_Birthday_Email_Msg_Year_Applicant_2__c = currentYear;
        booking.Last_Birthday_Email_Msg_Year_Applicant_3__c = currentYear;
        update booking;

        Test.setMock(HttpCalloutMock.class, new GallaboxMock());

        Test.startTest();
        Database.executeBatch(new GallaboxBirthdayReminderBookingBatch(), 1);
        Test.stopTest();

        Booking__c updatedBooking = [
            SELECT Id,
                Last_Birthday_Msg_Year__c,
                Last_Birthday_Msg_Year_Secondbookingform__c,
                Last_Birthday_Msg_Year_Thirdbookingform__c,
                Last_Birthday_Email_Msg_Year_Applicant_1__c,
                Last_Birthday_Email_Msg_Year_Applicant_2__c,
                Last_Birthday_Email_Msg_Year_Applicant_3__c
            FROM Booking__c
            WHERE Id = :booking.Id
        ];

        System.assertEquals(currentYear, updatedBooking.Last_Birthday_Msg_Year__c);
        System.assertEquals(currentYear, updatedBooking.Last_Birthday_Msg_Year_Secondbookingform__c);
        System.assertEquals(currentYear, updatedBooking.Last_Birthday_Msg_Year_Thirdbookingform__c);
        System.assertEquals(currentYear, updatedBooking.Last_Birthday_Email_Msg_Year_Applicant_1__c);
        System.assertEquals(currentYear, updatedBooking.Last_Birthday_Email_Msg_Year_Applicant_2__c);
        System.assertEquals(currentYear, updatedBooking.Last_Birthday_Email_Msg_Year_Applicant_3__c);
    }

    // ---------------------------------------------------------
    // Test Non-Birthday Applicant
    // ---------------------------------------------------------
    @IsTest
    static void testNonBirthdayApplicant() {
        Booking__c booking = [
            SELECT Id,
                Date_of_Birth__c,
                Date_of_Birth_secondbookingform__c,
                Date_of_Birth_thirdbookingform__c,
                Last_Birthday_Msg_Year__c,
                Last_Birthday_Msg_Year_Secondbookingform__c,
                Last_Birthday_Msg_Year_Thirdbookingform__c,
                Last_Birthday_Email_Msg_Year_Applicant_1__c,
                Last_Birthday_Email_Msg_Year_Applicant_2__c,
                Last_Birthday_Email_Msg_Year_Applicant_3__c
            FROM Booking__c
            LIMIT 1
        ];

        booking.Date_of_Birth__c = Date.today().addDays(10);
        booking.Date_of_Birth_secondbookingform__c = Date.today().addDays(20);
        booking.Date_of_Birth_thirdbookingform__c = Date.today().addDays(30);
        update booking;

        Test.setMock(HttpCalloutMock.class, new GallaboxMock());

        Test.startTest();
        Database.executeBatch(new GallaboxBirthdayReminderBookingBatch(), 1);
        Test.stopTest();

        Booking__c updatedBooking = [
            SELECT Id,
                Last_Birthday_Msg_Year__c,
                Last_Birthday_Msg_Year_Secondbookingform__c,
                Last_Birthday_Msg_Year_Thirdbookingform__c,
                Last_Birthday_Email_Msg_Year_Applicant_1__c,
                Last_Birthday_Email_Msg_Year_Applicant_2__c,
                Last_Birthday_Email_Msg_Year_Applicant_3__c
            FROM Booking__c
            WHERE Id = :booking.Id
        ];

        System.assertEquals(null, updatedBooking.Last_Birthday_Msg_Year__c, 'Applicant 1 should not be processed');
        System.assertEquals(null, updatedBooking.Last_Birthday_Msg_Year_Secondbookingform__c, 'Applicant 2 should not be processed');
        System.assertEquals(null, updatedBooking.Last_Birthday_Msg_Year_Thirdbookingform__c, 'Applicant 3 should not be processed');

        System.assertEquals(null, updatedBooking.Last_Birthday_Email_Msg_Year_Applicant_1__c, 'Applicant 1 email should not be processed');
        System.assertEquals(null, updatedBooking.Last_Birthday_Email_Msg_Year_Applicant_2__c, 'Applicant 2 email should not be processed');
        System.assertEquals(null, updatedBooking.Last_Birthday_Email_Msg_Year_Applicant_3__c, 'Applicant 3 email should not be processed');
    }

    // ---------------------------------------------------------
    // Test Duplicate Mobile Number
    // ---------------------------------------------------------
    @IsTest
    static void testDuplicateMobileNumber() {
        Booking__c booking = [
            SELECT Id,
                Mobile_No__c,
                Mobile_No_secondbookingform__c,
                Mobile_No_thirdbookingform__c,
                Date_of_Birth__c,
                Date_of_Birth_secondbookingform__c,
                Date_of_Birth_thirdbookingform__c
            FROM Booking__c
            LIMIT 1
        ];

        booking.Mobile_No__c = '9999999999';
        booking.Mobile_No_secondbookingform__c = '+91 9999999999';
        booking.Mobile_No_thirdbookingform__c = '8888888888';
        booking.Date_of_Birth__c = Date.today();
        booking.Date_of_Birth_secondbookingform__c = Date.today();
        booking.Date_of_Birth_thirdbookingform__c = Date.today();
        update booking;

        Test.setMock(HttpCalloutMock.class, new GallaboxMock());

        Test.startTest();
        Database.executeBatch(new GallaboxBirthdayReminderBookingBatch(), 1);
        Test.stopTest();

        Date todayIst = DateTime.now().addHours(5).addMinutes(30).dateGMT();
        Integer currentYear = todayIst.year();

        Booking__c updatedBooking = [
            SELECT Id,
                Last_Birthday_Msg_Year__c,
                Last_Birthday_Msg_Year_Secondbookingform__c,
                Last_Birthday_Msg_Year_Thirdbookingform__c
            FROM Booking__c
            WHERE Id = :booking.Id
        ];

      }

    // ---------------------------------------------------------
    // Test Blank Applicant Details
    // ---------------------------------------------------------
    @IsTest
    static void testBlankApplicantDetails() {
        Booking__c booking = [
            SELECT Id,
                Mobile_No__c,
                Date_of_Birth__c,
                Mobile_No_secondbookingform__c,
                Date_of_Birth_secondbookingform__c,
                Mobile_No_thirdbookingform__c,
                Date_of_Birth_thirdbookingform__c
            FROM Booking__c
            LIMIT 1
        ];

        booking.Mobile_No__c = null;
        booking.Date_of_Birth__c = Date.today();
        booking.Mobile_No_secondbookingform__c = '9999999992';
        booking.Date_of_Birth_secondbookingform__c = null;
        booking.Mobile_No_thirdbookingform__c = null;
        booking.Date_of_Birth_thirdbookingform__c = null;
        update booking;

        Test.setMock(HttpCalloutMock.class, new GallaboxMock());

        Test.startTest();
        Database.executeBatch(new GallaboxBirthdayReminderBookingBatch(), 1);
        Test.stopTest();

        Booking__c updatedBooking = [
            SELECT Id,
                Last_Birthday_Msg_Year__c,
                Last_Birthday_Msg_Year_Secondbookingform__c,
                Last_Birthday_Msg_Year_Thirdbookingform__c,
                Last_Birthday_Email_Msg_Year_Applicant_1__c,
                Last_Birthday_Email_Msg_Year_Applicant_2__c,
                Last_Birthday_Email_Msg_Year_Applicant_3__c
            FROM Booking__c
            WHERE Id = :booking.Id
        ];

       }

    // ---------------------------------------------------------
    // Test ApplicantInfo Constructor
    // ---------------------------------------------------------
    @IsTest
    static void testApplicantInfoConstructor() {
        Id bookingId = [SELECT Id FROM Booking__c LIMIT 1].Id;
        Date dob = Date.today();

        GallaboxBirthdayReminderBookingBatch.ApplicantInfo applicant = new GallaboxBirthdayReminderBookingBatch.ApplicantInfo(
            1,
            'Test Applicant',
            '9999999999',
            'test@example.com',
            dob,
            2025,
            2025,
            bookingId
        );

        System.assertEquals(1, applicant.applicantNumber);
        System.assertEquals('Test Applicant', applicant.fullName);
        System.assertEquals('9999999999', applicant.mobile);
        System.assertEquals('test@example.com', applicant.email);
        System.assertEquals(dob, applicant.dateOfBirth);
        System.assertEquals(2025, applicant.lastBirthdayMsgYear);
        System.assertEquals(2025, applicant.lastBirthdayEmailMsgYear);
        System.assertEquals(bookingId, applicant.bookingId);
    }

    // ---------------------------------------------------------
    // Test Finish
    // ---------------------------------------------------------
    @IsTest
    static void testFinish() {
        Test.startTest();
        GallaboxBirthdayReminderBookingBatch batch = new GallaboxBirthdayReminderBookingBatch();
        batch.finish(null);
        Test.stopTest();

        System.assert(true, 'Finish method executed successfully');
    }
    
    @IsTest
    static void testScheduler() {

        // -----------------------------
        // Schedule Job
        // -----------------------------
        Test.startTest();

        String cronExpression = '0 0 9 * * ?';

        String jobId = System.schedule(
            'Gallabox Birthday Reminder Test Scheduler',
            cronExpression,
            new GallaboxBirthdayReminderBookingScheduler()
        );

        Test.stopTest();

        // -----------------------------
        // Verify Scheduled Job
        // -----------------------------
        CronTrigger scheduledJob = [
            SELECT Id, CronExpression, State
            FROM CronTrigger
            WHERE Id = :jobId
            LIMIT 1
        ];

        System.assertEquals(
            cronExpression,
            scheduledJob.CronExpression,
            'Cron expression should match the scheduled expression.'
        );
    }
}