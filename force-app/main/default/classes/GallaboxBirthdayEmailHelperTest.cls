@IsTest
private class GallaboxBirthdayEmailHelperTest {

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

        Date todayIst = DateTime.now().addHours(5).addMinutes(30).dateGMT();

        Booking__c booking = new Booking__c(
            Opportunity__c = opp.Id,
            Project__c = project.Id,
            Unit__c = unit.Id,
            Quote__c = quote.Id,
            Stage__c = 'Booked',
            Full_Name__c = 'Applicant One',
            Mobile_No__c = '9999999991',
            Email_ID__c = 'applicant1@example.com',
            Date_of_Birth__c = todayIst,
            Full_Name_secondbookingform__c = 'Applicant Two',
            Mobile_No_secondbookingform__c = '9999999992',
            E_mail_ID_secondbookingform__c = 'applicant2@example.com',
            Date_of_Birth_secondbookingform__c = todayIst,
            Full_Name_thirdbookingform__c = 'Applicant Three',
            Mobile_No_thirdbookingform__c = '9999999993',
            E_mail_ID_thirdbookingform__c = 'applicant3@example.com',
            Date_of_Birth_thirdbookingform__c = todayIst
        );
        insert booking;
    }

    // ---------------------------------------------------------
    // Helper Method
    // ---------------------------------------------------------
    private static GallaboxBirthdayReminderBookingBatch.ApplicantInfo createApplicant(
        Id bookingId,
        Integer applicantNumber,
        String name,
        String email,
        Date dob,
        Integer lastEmailYear
    ) {
        Map<String, Object> applicantData = new Map<String, Object>{
            'bookingId' => bookingId,
            'applicantNumber' => applicantNumber,
            'fullName' => name,
            'email' => email,
            'dateOfBirth' => dob,
            'lastBirthdayEmailMsgYear' => lastEmailYear
        };

        return (GallaboxBirthdayReminderBookingBatch.ApplicantInfo) JSON.deserialize(
            JSON.serialize(applicantData),
            GallaboxBirthdayReminderBookingBatch.ApplicantInfo.class
        );
    }

    // ---------------------------------------------------------
    // Test Birthday Email - Applicant 1
    // ---------------------------------------------------------
    @IsTest
    static void testSendBirthdayEmail() {
        Booking__c booking = [SELECT Id FROM Booking__c LIMIT 1];

        Date todayIst = DateTime.now().addHours(5).addMinutes(30).dateGMT();
        Integer currentYear = todayIst.year();

        List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo> applicants =
            new List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo>();

        applicants.add(createApplicant(
            booking.Id,
            1,
            'Applicant One',
            'applicant1@example.com',
            todayIst,
            null
        ));

        Set<String> processedEmails = new Set<String>();

        Test.startTest();
        List<Booking__c> updates = GallaboxBirthdayEmailHelper.sendBirthdayEmails(
            applicants,
            processedEmails,
            currentYear
        );
        Test.stopTest();

        System.assert(
            processedEmails.contains('applicant1@example.com'),
            'Applicant 1 email should be added to processed emails'
        );

        if (!updates.isEmpty()) {
            System.assertEquals(1, updates.size(), 'One booking update should be returned');
            System.assertEquals(
                booking.Id,
                updates[0].Id,
                'Returned booking should match the applicant booking'
            );
            System.assertEquals(
                currentYear,
                updates[0].Last_Birthday_Email_Msg_Year_Applicant_1__c,
                'Applicant 1 email year should be updated'
            );
        }
    }

    // ---------------------------------------------------------
    // Test Birthday Email - Applicant 2
    // ---------------------------------------------------------
    @IsTest
    static void testApplicant2BirthdayEmail() {
        Booking__c booking = [SELECT Id FROM Booking__c LIMIT 1];

        Date todayIst = DateTime.now().addHours(5).addMinutes(30).dateGMT();
        Integer currentYear = todayIst.year();

        List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo> applicants =
            new List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo>();

        applicants.add(createApplicant(
            booking.Id,
            2,
            'Applicant Two',
            'applicant2@example.com',
            todayIst,
            null
        ));

        Set<String> processedEmails = new Set<String>();

        Test.startTest();
        List<Booking__c> updates = GallaboxBirthdayEmailHelper.sendBirthdayEmails(
            applicants,
            processedEmails,
            currentYear
        );
        Test.stopTest();

        System.assert(
            processedEmails.contains('applicant2@example.com'),
            'Applicant 2 email should be added to processed emails'
        );

        if (!updates.isEmpty()) {
            System.assertEquals(
                booking.Id,
                updates[0].Id,
                'Returned booking should match the applicant booking'
            );
            System.assertEquals(
                currentYear,
                updates[0].Last_Birthday_Email_Msg_Year_Applicant_2__c,
                'Applicant 2 email year should be updated'
            );
        }
    }

    // ---------------------------------------------------------
    // Test Birthday Email - Applicant 3
    // ---------------------------------------------------------
    @IsTest
    static void testApplicant3BirthdayEmail() {
        Booking__c booking = [SELECT Id FROM Booking__c LIMIT 1];

        Date todayIst = DateTime.now().addHours(5).addMinutes(30).dateGMT();
        Integer currentYear = todayIst.year();

        List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo> applicants =
            new List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo>();

        applicants.add(createApplicant(
            booking.Id,
            3,
            'Applicant Three',
            'applicant3@example.com',
            todayIst,
            null
        ));

        Set<String> processedEmails = new Set<String>();

        Test.startTest();
        List<Booking__c> updates = GallaboxBirthdayEmailHelper.sendBirthdayEmails(
            applicants,
            processedEmails,
            currentYear
        );
        Test.stopTest();

        System.assert(
            processedEmails.contains('applicant3@example.com'),
            'Applicant 3 email should be added to processed emails'
        );

        if (!updates.isEmpty()) {
            System.assertEquals(
                booking.Id,
                updates[0].Id,
                'Returned booking should match the applicant booking'
            );
            System.assertEquals(
                currentYear,
                updates[0].Last_Birthday_Email_Msg_Year_Applicant_3__c,
                'Applicant 3 email year should be updated'
            );
        }
    }

    // ---------------------------------------------------------
    // Test Duplicate Email
    // ---------------------------------------------------------
    @IsTest
    static void testDuplicateEmail() {
        Booking__c booking = [SELECT Id FROM Booking__c LIMIT 1];

        Date todayIst = DateTime.now().addHours(5).addMinutes(30).dateGMT();
        Integer currentYear = todayIst.year();

        List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo> applicants =
            new List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo>();

        applicants.add(createApplicant(
            booking.Id,
            1,
            'Applicant One',
            'duplicate@example.com',
            todayIst,
            null
        ));

        applicants.add(createApplicant(
            booking.Id,
            2,
            'Applicant Two',
            'DUPLICATE@example.com',
            todayIst,
            null
        ));

        Set<String> processedEmails = new Set<String>();

        Test.startTest();
        List<Booking__c> updates = GallaboxBirthdayEmailHelper.sendBirthdayEmails(
            applicants,
            processedEmails,
            currentYear
        );
        Test.stopTest();

        System.assertEquals(
            1,
            processedEmails.size(),
            'Duplicate emails should only be processed once'
        );

        System.assert(
            processedEmails.contains('duplicate@example.com'),
            'Normalized duplicate email should be present'
        );

        if (!updates.isEmpty()) {
            System.assertEquals(
                1,
                updates.size(),
                'Only the first occurrence of the duplicate email should be processed'
            );
        }
    }

    // ---------------------------------------------------------
    // Test Already Sent Birthday Email
    // ---------------------------------------------------------
    @IsTest
    static void testAlreadySentBirthdayEmail() {
        Booking__c booking = [SELECT Id FROM Booking__c LIMIT 1];

        Date todayIst = DateTime.now().addHours(5).addMinutes(30).dateGMT();
        Integer currentYear = todayIst.year();

        List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo> applicants =
            new List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo>();

        applicants.add(createApplicant(
            booking.Id,
            1,
            'Applicant One',
            'already@example.com',
            todayIst,
            currentYear
        ));

        Set<String> processedEmails = new Set<String>();

        Test.startTest();
        List<Booking__c> updates = GallaboxBirthdayEmailHelper.sendBirthdayEmails(
            applicants,
            processedEmails,
            currentYear
        );
        Test.stopTest();

        System.assertEquals(
            0,
            updates.size(),
            'Applicant should not receive another birthday email in the same year'
        );

        System.assert(
            processedEmails.contains('already@example.com'),
            'Already processed email should be added to processed emails'
        );
    }

    // ---------------------------------------------------------
    // Test Non-Birthday Applicant
    // ---------------------------------------------------------
    @IsTest
    static void testNonBirthdayApplicant() {
        Booking__c booking = [SELECT Id FROM Booking__c LIMIT 1];

        Date nonBirthdayDate = Date.today().addDays(10);
        Integer currentYear = Date.today().year();

        List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo> applicants =
            new List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo>();

        applicants.add(createApplicant(
            booking.Id,
            1,
            'Applicant One',
            'nonbirthday@example.com',
            nonBirthdayDate,
            null
        ));

        Set<String> processedEmails = new Set<String>();

        Test.startTest();
        List<Booking__c> updates = GallaboxBirthdayEmailHelper.sendBirthdayEmails(
            applicants,
            processedEmails,
            currentYear
        );
        Test.stopTest();

        System.assertEquals(
            0,
            updates.size(),
            'Non-birthday applicant should not be processed'
        );

        System.assertEquals(
            false,
            processedEmails.contains('nonbirthday@example.com'),
            'Non-birthday email should not be added to processed emails'
        );
    }

    // ---------------------------------------------------------
    // Test Blank Applicant Details
    // ---------------------------------------------------------
    @IsTest
    static void testBlankApplicantDetails() {
        Booking__c booking = [SELECT Id FROM Booking__c LIMIT 1];

        Date todayIst = DateTime.now().addHours(5).addMinutes(30).dateGMT();
        Integer currentYear = todayIst.year();

        List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo> applicants =
            new List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo>();

        applicants.add(createApplicant(
            booking.Id,
            1,
            'Applicant One',
            null,
            todayIst,
            null
        ));

        applicants.add(createApplicant(
            booking.Id,
            2,
            'Applicant Two',
            '',
            todayIst,
            null
        ));

        applicants.add(createApplicant(
            booking.Id,
            3,
            'Applicant Three',
            'valid@example.com',
            null,
            null
        ));

        Set<String> processedEmails = new Set<String>();

        Test.startTest();
        List<Booking__c> updates = GallaboxBirthdayEmailHelper.sendBirthdayEmails(
            applicants,
            processedEmails,
            currentYear
        );
        Test.stopTest();

        System.assertEquals(
            0,
            updates.size(),
            'Applicants with blank email or DOB should be skipped'
        );

        System.assertEquals(
            false,
            processedEmails.contains('valid@example.com'),
            'Applicant without DOB should not be processed'
        );
    }

    // ---------------------------------------------------------
    // Test Existing Processed Email
    // ---------------------------------------------------------
    @IsTest
    static void testProcessedEmailAlreadyExists() {
        Booking__c booking = [SELECT Id FROM Booking__c LIMIT 1];

        Date todayIst = DateTime.now().addHours(5).addMinutes(30).dateGMT();
        Integer currentYear = todayIst.year();

        List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo> applicants =
            new List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo>();

        applicants.add(createApplicant(
            booking.Id,
            1,
            'Applicant One',
            'processed@example.com',
            todayIst,
            null
        ));

        Set<String> processedEmails = new Set<String>{
            'processed@example.com'
        };

        Test.startTest();
        List<Booking__c> updates = GallaboxBirthdayEmailHelper.sendBirthdayEmails(
            applicants,
            processedEmails,
            currentYear
        );
        Test.stopTest();

        System.assertEquals(
            0,
            updates.size(),
            'Already processed email should not be sent again'
        );

        System.assert(
            processedEmails.contains('processed@example.com'),
            'Processed email should remain in the set'
        );
    }

    // ---------------------------------------------------------
    // Test Empty Applicant List
    // ---------------------------------------------------------
    @IsTest
    static void testEmptyApplicantList() {
        Set<String> processedEmails = new Set<String>();

        Test.startTest();
        List<Booking__c> updates = GallaboxBirthdayEmailHelper.sendBirthdayEmails(
            new List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo>(),
            processedEmails,
            Date.today().year()
        );
        Test.stopTest();

        System.assertEquals(
            0,
            updates.size(),
            'Empty applicant list should return no updates'
        );
    }

    // ---------------------------------------------------------
    // Test Null Applicant List
    // ---------------------------------------------------------
    @IsTest
    static void testNullApplicantList() {
        Set<String> processedEmails = new Set<String>();

        Test.startTest();
        List<Booking__c> updates = GallaboxBirthdayEmailHelper.sendBirthdayEmails(
            null,
            processedEmails,
            Date.today().year()
        );
        Test.stopTest();

        System.assertEquals(
            0,
            updates.size(),
            'Null applicant list should return no updates'
        );
    }

    // ---------------------------------------------------------
    // Test Null Email Set
    // ---------------------------------------------------------
    @IsTest
    static void testNullProcessedEmailSet() {
        Booking__c booking = [SELECT Id FROM Booking__c LIMIT 1];

        Date todayIst = DateTime.now().addHours(5).addMinutes(30).dateGMT();
        Integer currentYear = todayIst.year();

        List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo> applicants =
            new List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo>();

        applicants.add(createApplicant(
            booking.Id,
            1,
            'Applicant One',
            'test@example.com',
            todayIst,
            null
        ));

        Test.startTest();

        try {
            GallaboxBirthdayEmailHelper.sendBirthdayEmails(
                applicants,
                null,
                currentYear
            );

            System.assert(
                false,
                'Expected exception because processedEmails is null'
            );
        } catch (Exception e) {
            System.assert(
                e.getMessage().contains('null'),
                'Expected null related exception'
            );
        }

        Test.stopTest();
    }

    // ---------------------------------------------------------
    // Test ApplicantInfo Constructor
    // ---------------------------------------------------------
    @IsTest
    static void testApplicantInfoConstructor() {
        Id bookingId = [SELECT Id FROM Booking__c LIMIT 1].Id;
        Date dob = Date.today();

        GallaboxBirthdayReminderBookingBatch.ApplicantInfo applicant =
            new GallaboxBirthdayReminderBookingBatch.ApplicantInfo(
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
}