@IsTest
private class BookingTriggerTest {

    // ============================================================
    // TEST SETUP DATA
    // ============================================================
    @TestSetup
    static void setupData() {

        Project__c project = new Project__c(Name = 'Test Project');
        insert project;

        Block__c block = new Block__c(Name = 'Test Block', Project__c = project.Id);
        insert block;

        Floor__c floor = new Floor__c(Name = 'Test Floor', Block__c = block.Id);
        insert floor;

        Unit__c oldUnit = new Unit__c(
            Name = 'Old Unit',
            Floor__c = floor.Id,
            Booking_Status__c = 'Booked'
        );
        insert oldUnit;

        Unit__c swapUnit = new Unit__c(
            Name = 'Swap Unit',
            Floor__c = floor.Id,
            Booking_Status__c = 'Available'
        );
        insert swapUnit;

        Opportunity opp = new Opportunity(
            Name = 'Test Opportunity',
            StageName = 'Prospecting',
            CloseDate = Date.today().addDays(30),
            Project__c = project.Id
        );
        insert opp;

        Contact con = new Contact(
            LastName = 'Test Contact',
            Email = 'test@example.com',
            Phone = '9999999999'
        );
        insert con;

        Quote quote = new Quote(
            Name = 'Original Test Quote',
            OpportunityId = opp.Id,
            ContactId = con.Id,
            Phone = '9999999999',
            Email = 'test@example.com',
            Description = 'Original Quote Description',
            ExpirationDate = Date.today().addDays(30),
            Base_Price_per_SFT__c = 500
        );
        insert quote;

        // ========================================================
        // CREATE TEST USERS
        // ========================================================

        Profile profile = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];

        User financeHead = new User(
            FirstName = 'Test',
            LastName = 'Finance Head',
            Alias = 'tfin',
            Email = 'financehead@test.com',
            Username = 'financehead' + System.currentTimeMillis() + '@test.com',
            ProfileId = profile.Id,
            TimeZoneSidKey = 'Asia/Kolkata',
            LocaleSidKey = 'en_IN',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US'
        );
        insert financeHead;

        User businessHead = new User(
            FirstName = 'Test',
            LastName = 'Business Head',
            Alias = 'tbus',
            Email = 'businesshead@test.com',
            Username = 'businesshead' + System.currentTimeMillis() + '@test.com',
            ProfileId = profile.Id,
            TimeZoneSidKey = 'Asia/Kolkata',
            LocaleSidKey = 'en_IN',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US'
        );
        insert businessHead;

        // ========================================================
        // CREATE ESIGNING USER
        // ========================================================

        Esigning_User__c esigningUser = new Esigning_User__c(
            Name = 'Booking Form',
            Finance_Head__c = financeHead.Id,
            Business_Head__c = businessHead.Id
        );
        insert esigningUser;

        // ========================================================
        // CREATE BOOKING
        // ========================================================

        Booking__c booking = new Booking__c(
            Opportunity__c = opp.Id,
            Project__c = project.Id,
            Unit__c = oldUnit.Id,
            Swap_Unit__c = swapUnit.Id,
            Quote__c = quote.Id,
            Swap_Project__c = project.Id,
            Swap_Block__c = block.Id,
            Swap_Floor__c = floor.Id,
            Swap_Approval_Status__c = 'Submitted',
            Email_ID__c = 'customer1@test.com',
            E_mail_ID_secondbookingform__c = 'customer2@test.com',
            E_mail_ID_thirdbookingform__c = 'customer3@test.com'
        );
        insert booking;
    }


    // ============================================================
    // TEST BEFORE UPDATE - CANCELLATION DATE
    // ============================================================
    @IsTest
    static void testCancellationDateOnStageChange() {

        Booking__c booking = [
            SELECT Id, Stage__c, Cancellation_Date__c
            FROM Booking__c
            LIMIT 1
        ];

        booking.Stage__c = 'Cancelled';

        Test.startTest();
        update booking;
        Test.stopTest();

        Booking__c updatedBooking = [
            SELECT Id, Stage__c, Cancellation_Date__c
            FROM Booking__c
            WHERE Id = :booking.Id
        ];

        System.assertEquals('Cancelled', updatedBooking.Stage__c, 'Booking Stage should be Cancelled');
        System.assertEquals(Date.today(), updatedBooking.Cancellation_Date__c, 'Cancellation Date should be set');
    }


    // ============================================================
    // TEST BEFORE UPDATE - CANCELLATION DATE SHOULD NOT CHANGE
    // ============================================================
    @IsTest
    static void testCancellationDateNotChangedForOtherStage() {

        Booking__c booking = [
            SELECT Id, Stage__c, Cancellation_Date__c
            FROM Booking__c
            LIMIT 1
        ];

        booking.Stage__c = 'Cancelled';

        Test.startTest();
        update booking;
        Test.stopTest();

        Booking__c updatedBooking = [
            SELECT Id, Stage__c, Cancellation_Date__c
            FROM Booking__c
            WHERE Id = :booking.Id
        ];

        System.assertEquals(Date.today(), updatedBooking.Cancellation_Date__c, 'Cancellation Date should be set');

        booking.Stage__c = 'Booked';
        update booking;

        updatedBooking = [
            SELECT Id, Stage__c, Cancellation_Date__c
            FROM Booking__c
            WHERE Id = :booking.Id
        ];

        System.assertEquals('Booked', updatedBooking.Stage__c, 'Booking Stage should be updated');
        System.assertEquals(Date.today(), updatedBooking.Cancellation_Date__c, 'Existing Cancellation Date should remain');
    }


    // ============================================================
    // TEST SWAP APPROVAL
    // ============================================================
    @IsTest
    static void testSwapApproval() {

        Booking__c booking = [
            SELECT Id, Unit__c, Swap_Unit__c, Quote__c, Opportunity__c,
                   Swap_Project__c, Swap_Block__c, Swap_Floor__c,
                   Swap_Approval_Status__c
            FROM Booking__c
            LIMIT 1
        ];

        Unit__c oldUnit = [
            SELECT Id, Booking_Status__c
            FROM Unit__c
            WHERE Id = :booking.Unit__c
        ];

        System.assertEquals('Booked', oldUnit.Booking_Status__c, 'Old Unit should initially be Booked');

        Unit__c swapUnit = [
            SELECT Id, Booking_Status__c
            FROM Unit__c
            WHERE Id = :booking.Swap_Unit__c
        ];

        System.assertEquals('Available', swapUnit.Booking_Status__c, 'Swap Unit should initially be Available');

        Test.startTest();
        booking.Swap_Approval_Status__c = 'Approved';
        update booking;
        Test.stopTest();

        oldUnit = [
            SELECT Id, Booking_Status__c
            FROM Unit__c
            WHERE Id = :booking.Unit__c
        ];

        System.assertEquals('Available', oldUnit.Booking_Status__c, 'Old Unit should become Available after Swap Approval');

        swapUnit = [
            SELECT Id, Booking_Status__c
            FROM Unit__c
            WHERE Id = :booking.Swap_Unit__c
        ];

        System.assertEquals('Booked', swapUnit.Booking_Status__c, 'Swap Unit should become Booked after Swap Approval');

        Opportunity opp = [
            SELECT Id, Project__c, Block__c, Floor__c, Unit__c
            FROM Opportunity
            WHERE Id = :booking.Opportunity__c
        ];

        List<Quote> swapQuotes = [
            SELECT Id, Name, OpportunityId, ContactId, Phone, Email,
                   Description, ExpirationDate, Base_Price_per_SFT__c,
                   Swap_Quote__c, Project__c, Block__c, Floor__c, Unit__c
            FROM Quote
            WHERE OpportunityId = :booking.Opportunity__c
            AND Swap_Quote__c = true
        ];

        System.assertEquals(1, swapQuotes.size(), 'One Swap Quote should be created');

        Quote swapQuote = swapQuotes[0];

        System.assertEquals(true, swapQuote.Swap_Quote__c, 'Quote should be marked as Swap Quote');
        System.assertEquals(booking.Swap_Project__c, swapQuote.Project__c, 'Swap Quote Project should match');
        System.assertEquals(booking.Swap_Block__c, swapQuote.Block__c, 'Swap Quote Block should match');
        System.assertEquals(booking.Swap_Floor__c, swapQuote.Floor__c, 'Swap Quote Floor should match');
        System.assertEquals(booking.Swap_Unit__c, swapQuote.Unit__c, 'Swap Quote Unit should match');
    }


    // ============================================================
    // TEST SWAP - NON APPROVED STATUS
    // ============================================================
    @IsTest
    static void testSwapApprovalNotApproved() {

        Booking__c booking = [
            SELECT Id, Unit__c, Swap_Unit__c, Swap_Approval_Status__c
            FROM Booking__c
            LIMIT 1
        ];

        Test.startTest();
        booking.Swap_Approval_Status__c = 'Rejected';
        update booking;
        Test.stopTest();

        Unit__c oldUnit = [
            SELECT Id, Booking_Status__c
            FROM Unit__c
            WHERE Id = :booking.Unit__c
        ];

        System.assertEquals('Booked', oldUnit.Booking_Status__c, 'Old Unit should remain Booked');

        Unit__c swapUnit = [
            SELECT Id, Booking_Status__c
            FROM Unit__c
            WHERE Id = :booking.Swap_Unit__c
        ];

        System.assertEquals('Available', swapUnit.Booking_Status__c, 'Swap Unit should remain Available');

        Integer swapQuoteCount = [
            SELECT COUNT()
            FROM Quote
            WHERE Swap_Quote__c = true
        ];

        System.assertEquals(0, swapQuoteCount, 'No Swap Quote should be created');
    }


    // ============================================================
    // TEST SWAP - ALREADY APPROVED
    // ============================================================
    @IsTest
    static void testAlreadyApprovedDoesNotRunAgain() {

        Booking__c booking = [
            SELECT Id, Unit__c, Swap_Unit__c, Swap_Approval_Status__c
            FROM Booking__c
            LIMIT 1
        ];

        Test.startTest();
        booking.Swap_Approval_Status__c = 'Approved';
        update booking;
        Test.stopTest();

        Integer quoteCountBefore = [
            SELECT COUNT()
            FROM Quote
            WHERE Swap_Quote__c = true
        ];

        System.assertEquals(1, quoteCountBefore, 'One Swap Quote should be created');

        Unit__c oldUnitBefore = [
            SELECT Id, Booking_Status__c
            FROM Unit__c
            WHERE Id = :booking.Unit__c
        ];

        Unit__c swapUnitBefore = [
            SELECT Id, Booking_Status__c
            FROM Unit__c
            WHERE Id = :booking.Swap_Unit__c
        ];

        booking.Stage__c = 'Booked';
        update booking;

        Unit__c oldUnitAfter = [
            SELECT Id, Booking_Status__c
            FROM Unit__c
            WHERE Id = :booking.Unit__c
        ];

        Unit__c swapUnitAfter = [
            SELECT Id, Booking_Status__c
            FROM Unit__c
            WHERE Id = :booking.Swap_Unit__c
        ];

        System.assertEquals(oldUnitBefore.Booking_Status__c, oldUnitAfter.Booking_Status__c, 'Old Unit status should not change');
        System.assertEquals(swapUnitBefore.Booking_Status__c, swapUnitAfter.Booking_Status__c, 'Swap Unit status should not change');

        Integer quoteCountAfter = [
            SELECT COUNT()
            FROM Quote
            WHERE Swap_Quote__c = true
        ];

        System.assertEquals(quoteCountBefore, quoteCountAfter, 'Second Swap Quote should not be created');
    }


    // ============================================================
    // TEST SWAP - WITHOUT QUOTE
    // ============================================================
    @IsTest
    static void testApprovedWithoutQuote() {

        Project__c project = [SELECT Id FROM Project__c LIMIT 1];
        Block__c block = [SELECT Id FROM Block__c LIMIT 1];
        Floor__c floor = [SELECT Id FROM Floor__c LIMIT 1];
        // its own booked unit: the setup booking already holds the first one (one active booking per unit)
        Unit__c oldUnit = new Unit__c(Name = 'Own Booked Unit', Floor__c = [SELECT Id FROM Floor__c LIMIT 1].Id, Booking_Status__c = 'Booked');
        insert oldUnit;
        Unit__c swapUnit = [SELECT Id FROM Unit__c WHERE Booking_Status__c = 'Available' LIMIT 1];
        Opportunity opp = [SELECT Id FROM Opportunity LIMIT 1];

        Booking__c booking = new Booking__c(
            Opportunity__c = opp.Id,
            Project__c = project.Id,
            Unit__c = oldUnit.Id,
            Swap_Unit__c = swapUnit.Id,
            Swap_Project__c = project.Id,
            Swap_Block__c = block.Id,
            Swap_Floor__c = floor.Id,
            Swap_Approval_Status__c = 'Submitted'
        );
        insert booking;

        Test.startTest();
        booking.Swap_Approval_Status__c = 'Approved';
        update booking;
        Test.stopTest();

        Unit__c updatedOldUnit = [
            SELECT Id, Booking_Status__c
            FROM Unit__c
            WHERE Id = :oldUnit.Id
        ];

        System.assertEquals('Available', updatedOldUnit.Booking_Status__c, 'Old Unit should become Available');

        Unit__c updatedSwapUnit = [
            SELECT Id, Booking_Status__c
            FROM Unit__c
            WHERE Id = :swapUnit.Id
        ];

        System.assertEquals('Booked', updatedSwapUnit.Booking_Status__c, 'Swap Unit should become Booked');

        Integer swapQuoteCount = [
            SELECT COUNT()
            FROM Quote
            WHERE Swap_Quote__c = true
        ];

        System.assertEquals(0, swapQuoteCount, 'No Swap Quote should be created when original Quote is null');
    }


    // ============================================================
    // TEST SWAP - NULL OPTIONAL FIELDS
    // ============================================================
    @IsTest
    static void testSwapApprovalWithNullOptionalFields() {

        Project__c project = [SELECT Id FROM Project__c LIMIT 1];
        // its own booked unit: the setup booking already holds the first one (one active booking per unit)
        Unit__c oldUnit = new Unit__c(Name = 'Own Booked Unit', Floor__c = [SELECT Id FROM Floor__c LIMIT 1].Id, Booking_Status__c = 'Booked');
        insert oldUnit;

        Booking__c booking = new Booking__c(
            Project__c = project.Id,
            Unit__c = oldUnit.Id,
            Swap_Approval_Status__c = 'Submitted'
        );
        insert booking;

        Test.startTest();
        booking.Swap_Approval_Status__c = 'Approved';
        update booking;
        Test.stopTest();

        Unit__c updatedOldUnit = [
            SELECT Id, Booking_Status__c
            FROM Unit__c
            WHERE Id = :oldUnit.Id
        ];

        System.assertEquals('Available', updatedOldUnit.Booking_Status__c, 'Old Unit should become Available');
    }


    // ============================================================
    // TEST CANCELLATION APPROVAL - APPROVED
    // ============================================================
    @IsTest
    static void testCancellationApprovalApproved() {

        Booking__c booking = [
            SELECT Id, Stage__c, Cancellation_Approval_Status__c,
                   Cancel_Sales_Manager_Remarks__c, Cancel_Business_Head_Remarks__c,
                   Email_ID__c
            FROM Booking__c
            LIMIT 1
        ];

        booking.Stage__c = 'Cancelled';
        booking.Cancel_Sales_Manager_Remarks__c = 'Customer requested cancellation';

        Test.startTest();
        update booking;
        Test.stopTest();

        booking.Cancellation_Approval_Status__c = 'Approved';

        update booking;
      
        Booking__c updatedBooking = [
            SELECT Id, Stage__c, Cancellation_Approval_Status__c, Cancellation_Date__c
            FROM Booking__c
            WHERE Id = :booking.Id
        ];

        System.assertEquals('Cancelled', updatedBooking.Stage__c, 'Booking Stage should be Cancelled');
        System.assertEquals('Approved', updatedBooking.Cancellation_Approval_Status__c, 'Cancellation should be Approved');
        System.assertEquals(Date.today(), updatedBooking.Cancellation_Date__c, 'Cancellation Date should be set');
    }


    // ============================================================
    // TEST CANCELLATION APPROVAL - REJECTED
    // ============================================================
    @IsTest
    static void testCancellationApprovalRejected() {

        Booking__c booking = [
            SELECT Id, Cancellation_Approval_Status__c
            FROM Booking__c
            LIMIT 1
        ];

        Test.startTest();
        booking.Cancellation_Approval_Status__c = 'Rejected';
        update booking;
        Test.stopTest();

        Booking__c updatedBooking = [
            SELECT Id, Cancellation_Approval_Status__c
            FROM Booking__c
            WHERE Id = :booking.Id
        ];

        System.assertEquals('Rejected', updatedBooking.Cancellation_Approval_Status__c, 'Cancellation should be Rejected');
    }


    // ============================================================
    // TEST REFUND STATUS - REFUNDED
    // ============================================================
    @IsTest
    static void testRefundStatusRefunded() {

        Booking__c booking = [
            SELECT Id, Stage__c, Refundable_Status__c,
                   Refundable_Amount__c, Cancellation_Charges__c,
                   Email_ID__c, E_mail_ID_secondbookingform__c,
                   E_mail_ID_thirdbookingform__c
            FROM Booking__c
            LIMIT 1
        ];

        // First update Stage to Cancelled
        booking.Stage__c = 'Cancelled';
        booking.Refundable_Amount__c = 9000;
        booking.Cancellation_Charges__c = 1000;

        update booking;

        // Second update changes Refund Status
        booking.Refundable_Status__c = 'Refunded';

        Test.startTest();
        update booking;
        Test.stopTest();

        Booking__c updatedBooking = [
            SELECT Id, Stage__c, Refundable_Status__c,
                   Refundable_Amount__c, Cancellation_Charges__c,
                   Email_ID__c, E_mail_ID_secondbookingform__c,
                   E_mail_ID_thirdbookingform__c
            FROM Booking__c
            WHERE Id = :booking.Id
        ];

        System.assertEquals('Cancelled', updatedBooking.Stage__c, 'Booking Stage should be Cancelled');
        System.assertEquals('Refunded', updatedBooking.Refundable_Status__c, 'Refund status should be Refunded');
        System.assertEquals(9000, updatedBooking.Refundable_Amount__c, 'Refundable Amount should be retained');
        System.assertEquals(1000, updatedBooking.Cancellation_Charges__c, 'Cancellation Charges should be retained');
        System.assertEquals('customer1@test.com', updatedBooking.Email_ID__c, 'Customer Email 1 should be populated');
        System.assertEquals('customer2@test.com', updatedBooking.E_mail_ID_secondbookingform__c, 'Customer Email 2 should be populated');
        System.assertEquals('customer3@test.com', updatedBooking.E_mail_ID_thirdbookingform__c, 'Customer Email 3 should be populated');
    }


    // ============================================================
    // TEST REFUND STATUS - NOT APPLICABLE
    // ============================================================
    @IsTest
    static void testRefundStatusNotApplicable() {

        Booking__c booking = [
            SELECT Id, Stage__c, Refundable_Status__c
            FROM Booking__c
            LIMIT 1
        ];

        booking.Stage__c = 'Cancelled';

        update booking;

        booking.Refundable_Status__c = 'Not Applicable';

        Test.startTest();
        update booking;
        Test.stopTest();

        Booking__c updatedBooking = [
            SELECT Id, Stage__c, Refundable_Status__c
            FROM Booking__c
            WHERE Id = :booking.Id
        ];

        System.assertEquals('Cancelled', updatedBooking.Stage__c, 'Booking Stage should be Cancelled');
        System.assertEquals('Not Applicable', updatedBooking.Refundable_Status__c, 'Refund status should be Not Applicable');
    }
}