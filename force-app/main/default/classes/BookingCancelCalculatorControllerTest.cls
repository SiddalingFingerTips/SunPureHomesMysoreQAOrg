@IsTest
private class BookingCancelCalculatorControllerTest {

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

        Unit__c unit = new Unit__c(Name = 'Test Unit', Floor__c = floor.Id, Booking_Status__c = 'Booked');
        insert unit;

        Opportunity opp = new Opportunity(Name = 'Test Opportunity', StageName = 'Prospecting', CloseDate = Date.today().addDays(30), Project__c = project.Id);
        insert opp;

        Contact con = new Contact(LastName = 'Test Contact', Email = 'test@example.com', Phone = '9999999999');
        insert con;

        Quote quote = new Quote(Name = 'Test Quote', OpportunityId = opp.Id, ContactId = con.Id, Phone = '9999999999', Email = 'test@example.com', Description = 'Test Quote Description', ExpirationDate = Date.today().addDays(30), Base_Price_per_SFT__c = 500);
        insert quote;

        Booking__c booking = new Booking__c(Opportunity__c = opp.Id, Project__c = project.Id, Unit__c = unit.Id, Quote__c = quote.Id, Email_ID__c = 'customer1@test.com', E_mail_ID_secondbookingform__c = 'customer2@test.com', E_mail_ID_thirdbookingform__c = 'customer3@test.com');
        insert booking;
    }

    // ============================================================
    // HELPER METHOD - GET BOOKING
    // ============================================================
    private static Booking__c getBooking() {
        return [SELECT Id, Name, Cancellation_Charges__c, Refundable_Amount__c, Refundable_Status__c, Cancel_Finance_Initiated_By__c, Cancel_Finance_DateTime__c, Finance_Remarks__c FROM Booking__c LIMIT 1];
    }

    // ============================================================
    // HELPER METHOD - CREATE LINE
    // ============================================================
    private static BookingCancelCalculatorController.LineInput createLine(String lineType, String particulars, Decimal baseAmount, Decimal ratePercent, Boolean waived, Decimal finalDeduction) {
        BookingCancelCalculatorController.LineInput line = new BookingCancelCalculatorController.LineInput();
        line.lineType = lineType;
        line.particulars = particulars;
        line.baseAmount = baseAmount;
        line.ratePercent = ratePercent;
        line.waived = waived;
        line.finalDeduction = finalDeduction;
        return line;
    }

    // ============================================================
    // TEST SAVE CANCELLATION - REFUND > 0
    // ============================================================
    @IsTest
    static void testSaveCancellationWithRefund() {

        Booking__c booking = getBooking();

        List<BookingCancelCalculatorController.LineInput> lines = new List<BookingCancelCalculatorController.LineInput>();
        lines.add(createLine('Cancellation Charge', 'Processing Charge', 10000, 10, false, 1000));
        lines.add(createLine('Administrative Charge', 'Administrative Fee', 5000, 5, false, 250));

        BookingCancelCalculatorController.CancellationInput payload = new BookingCancelCalculatorController.CancellationInput();
        payload.bookingId = booking.Id;
        payload.totalCancellationCharges = 1250;
        payload.refundableAmount = 8750;
        payload.financeRemark = 'Cancellation calculation completed';
        payload.lines = lines;

        Test.startTest();
        Booking__c result = BookingCancelCalculatorController.saveCancellation(payload);
        Test.stopTest();

        System.assertNotEquals(null, result, 'Booking should be returned');
        System.assertEquals(booking.Id, result.Id, 'Returned booking should be the same booking');
        System.assertEquals(1250, result.Cancellation_Charges__c, 'Cancellation charges should be saved');
        System.assertEquals(8750, result.Refundable_Amount__c, 'Refundable amount should be saved');
        System.assertEquals('Pending', result.Refundable_Status__c, 'Refundable status should be Pending when refund is greater than zero');
        System.assertEquals('Cancellation calculation completed', result.Finance_Remarks__c, 'Finance remark should be saved');
        System.assertNotEquals(null, result.Cancel_Finance_DateTime__c, 'Finance date/time should be populated');
        System.assertNotEquals(null, result.Cancel_Finance_Initiated_By__c, 'Finance initiated by should be populated');

        List<Cancellation_Charge_Line__c> savedLines = [SELECT Id, Booking__c, Line_Type__c, Particulars__c, Base_Amount__c, Rate_Percent__c, Waived__c, Final_Deduction__c, Computation_Batch__c FROM Cancellation_Charge_Line__c WHERE Booking__c = :booking.Id ORDER BY CreatedDate ASC];

        System.assertEquals(2, savedLines.size(), 'Two cancellation charge lines should be created');
        System.assertEquals('Processing Charge', savedLines[0].Particulars__c, 'First line particulars should match');
        System.assertEquals(10000, savedLines[0].Base_Amount__c, 'First line base amount should match');
        System.assertEquals(10, savedLines[0].Rate_Percent__c, 'First line rate should match');
        System.assertEquals(false, savedLines[0].Waived__c, 'First line should not be waived');
        System.assertEquals(1000, savedLines[0].Final_Deduction__c, 'First line final deduction should match');
        System.assertNotEquals(null, savedLines[0].Computation_Batch__c, 'Computation batch should be populated');
        System.assertEquals(savedLines[0].Computation_Batch__c, savedLines[1].Computation_Batch__c, 'All lines from one save should have the same computation batch');
    }

    // ============================================================
    // TEST SAVE CANCELLATION - REFUND = 0
    // ============================================================
    @IsTest
    static void testSaveCancellationWithoutRefund() {

        Booking__c booking = getBooking();

        BookingCancelCalculatorController.CancellationInput payload = new BookingCancelCalculatorController.CancellationInput();
        payload.bookingId = booking.Id;
        payload.totalCancellationCharges = 10000;
        payload.refundableAmount = 0;
        payload.financeRemark = 'No refund applicable';
        payload.lines = new List<BookingCancelCalculatorController.LineInput>();
        payload.lines.add(createLine('Cancellation Charge', 'Full Cancellation Charge', 10000, 100, false, 10000));

        Test.startTest();
        Booking__c result = BookingCancelCalculatorController.saveCancellation(payload);
        Test.stopTest();

        System.assertEquals(10000, result.Cancellation_Charges__c, 'Cancellation charges should be saved');
        System.assertEquals(0, result.Refundable_Amount__c, 'Refundable amount should be zero');
        System.assertEquals('Not Applicable', result.Refundable_Status__c, 'Status should be Not Applicable when refund is zero');
    }

    // ============================================================
    // TEST EXISTING LINES ARE REPLACED
    // ============================================================
    @IsTest
    static void testExistingLinesAreReplaced() {

        Booking__c booking = getBooking();

        BookingCancelCalculatorController.CancellationInput firstPayload = new BookingCancelCalculatorController.CancellationInput();
        firstPayload.bookingId = booking.Id;
        firstPayload.totalCancellationCharges = 500;
        firstPayload.refundableAmount = 9500;
        firstPayload.financeRemark = 'First calculation';
        firstPayload.lines = new List<BookingCancelCalculatorController.LineInput>();
        firstPayload.lines.add(createLine('Old Charge', 'Old Cancellation Charge', 5000, 10, false, 500));

        Test.startTest();
        BookingCancelCalculatorController.saveCancellation(firstPayload);
        Test.stopTest();

        List<Cancellation_Charge_Line__c> oldLines = [SELECT Id, Particulars__c, Computation_Batch__c FROM Cancellation_Charge_Line__c WHERE Booking__c = :booking.Id];

        System.assertEquals(1, oldLines.size(), 'First save should create one line');

        Id oldLineId = oldLines[0].Id;
        String oldBatchId = oldLines[0].Computation_Batch__c;

        BookingCancelCalculatorController.CancellationInput secondPayload = new BookingCancelCalculatorController.CancellationInput();
        secondPayload.bookingId = booking.Id;
        secondPayload.totalCancellationCharges = 1200;
        secondPayload.refundableAmount = 8800;
        secondPayload.financeRemark = 'Updated calculation';
        secondPayload.lines = new List<BookingCancelCalculatorController.LineInput>();
        secondPayload.lines.add(createLine('New Charge', 'New Cancellation Charge', 12000, 10, false, 1200));
        secondPayload.lines.add(createLine('Admin Charge', 'New Administrative Charge', 2000, 5, true, 0));

        BookingCancelCalculatorController.saveCancellation(secondPayload);
     
        Integer oldLineCount = [SELECT COUNT() FROM Cancellation_Charge_Line__c WHERE Id = :oldLineId];
        System.assertEquals(0, oldLineCount, 'Old cancellation line should be deleted');

        List<Cancellation_Charge_Line__c> newLines = [SELECT Id, Particulars__c, Final_Deduction__c, Waived__c, Computation_Batch__c FROM Cancellation_Charge_Line__c WHERE Booking__c = :booking.Id ORDER BY CreatedDate ASC];

        System.assertEquals(2, newLines.size(), 'Second save should contain only the new two lines');
        System.assertEquals('New Cancellation Charge', newLines[0].Particulars__c, 'First new line should be saved');
        System.assertEquals('New Administrative Charge', newLines[1].Particulars__c, 'Second new line should be saved');
        System.assertEquals(true, newLines[1].Waived__c, 'Waived value should be saved');
        System.assertNotEquals(oldBatchId, newLines[0].Computation_Batch__c, 'New save should generate a new computation batch');
    }

    // ============================================================
    // TEST BLANK PARTICULARS ARE SKIPPED
    // ============================================================
    @IsTest
    static void testBlankParticularsAreSkipped() {

        Booking__c booking = getBooking();

        BookingCancelCalculatorController.CancellationInput payload = new BookingCancelCalculatorController.CancellationInput();
        payload.bookingId = booking.Id;
        payload.totalCancellationCharges = 500;
        payload.refundableAmount = 9500;
        payload.financeRemark = 'Testing blank particulars';
        payload.lines = new List<BookingCancelCalculatorController.LineInput>();

        payload.lines.add(createLine('Charge', '', 1000, 10, false, 100));
        payload.lines.add(createLine('Charge', '     ', 2000, 10, false, 200));
        payload.lines.add(createLine('Charge', 'Valid Charge', 5000, 10, false, 500));

        Test.startTest();
        BookingCancelCalculatorController.saveCancellation(payload);
        Test.stopTest();

        List<Cancellation_Charge_Line__c> savedLines = [SELECT Id, Particulars__c FROM Cancellation_Charge_Line__c WHERE Booking__c = :booking.Id];

        System.assertEquals(1, savedLines.size(), 'Only the line with valid particulars should be saved');
        System.assertEquals('Valid Charge', savedLines[0].Particulars__c, 'Valid line should be saved');
    }

    // ============================================================
    // TEST NULL LINES
    // ============================================================
    @IsTest
    static void testNullLines() {

        Booking__c booking = getBooking();

        BookingCancelCalculatorController.CancellationInput payload = new BookingCancelCalculatorController.CancellationInput();
        payload.bookingId = booking.Id;
        payload.totalCancellationCharges = 1000;
        payload.refundableAmount = 9000;
        payload.financeRemark = 'No line items';
        payload.lines = null;

        Test.startTest();
        Booking__c result = BookingCancelCalculatorController.saveCancellation(payload);
        Test.stopTest();

        System.assertEquals(1000, result.Cancellation_Charges__c, 'Cancellation charges should be saved');
        System.assertEquals(9000, result.Refundable_Amount__c, 'Refundable amount should be saved');
        System.assertEquals('Pending', result.Refundable_Status__c, 'Refund status should be Pending');

        Integer lineCount = [SELECT COUNT() FROM Cancellation_Charge_Line__c WHERE Booking__c = :booking.Id];
        System.assertEquals(0, lineCount, 'No cancellation lines should be created');
    }

    // ============================================================
    // TEST GET SAVED LINES
    // ============================================================
    @IsTest
    static void testGetSavedLines() {

        Booking__c booking = getBooking();

        BookingCancelCalculatorController.CancellationInput payload = new BookingCancelCalculatorController.CancellationInput();
        payload.bookingId = booking.Id;
        payload.totalCancellationCharges = 1500;
        payload.refundableAmount = 8500;
        payload.financeRemark = 'Testing saved lines';
        payload.lines = new List<BookingCancelCalculatorController.LineInput>();

        payload.lines.add(createLine('Charge', 'Processing Fee', 10000, 10, false, 1000));
        payload.lines.add(createLine('Charge', 'Admin Fee', 5000, 10, true, 500));

        Test.startTest();
        BookingCancelCalculatorController.saveCancellation(payload);
        List<Cancellation_Charge_Line__c> result = BookingCancelCalculatorController.getSavedLines(booking.Id);
        Test.stopTest();

        System.assertEquals(2, result.size(), 'getSavedLines should return two lines');
        System.assertEquals('Processing Fee', result[0].Particulars__c, 'First line particulars should match');
        System.assertEquals('Admin Fee', result[1].Particulars__c, 'Second line particulars should match');
        System.assertNotEquals(null, result[0].Computation_Batch__c, 'Batch ID should be returned');
        System.assertEquals(false, result[0].Waived__c, 'First line should not be waived');
        System.assertEquals(true, result[1].Waived__c, 'Second line should be waived');
    }

    // ============================================================
    // TEST TRIM AND 255 CHARACTER LIMIT
    // ============================================================
    @IsTest
    static void testTrimAndLimitLength() {

        Booking__c booking = getBooking();

        String longParticulars = '';
        for (Integer i = 0; i < 300; i++) {
            longParticulars += 'A';
        }

        String longRemark = '';
        for (Integer i = 0; i < 300; i++) {
            longRemark += 'B';
        }

        BookingCancelCalculatorController.CancellationInput payload = new BookingCancelCalculatorController.CancellationInput();
        payload.bookingId = booking.Id;
        payload.totalCancellationCharges = 1000;
        payload.refundableAmount = 9000;
        payload.financeRemark = '   ' + longRemark + '   ';
        payload.lines = new List<BookingCancelCalculatorController.LineInput>();
        payload.lines.add(createLine('Charge', '   ' + longParticulars + '   ', 1000.456, 10, false, 100.456));

        Test.startTest();
        BookingCancelCalculatorController.saveCancellation(payload);
        Test.stopTest();

        Booking__c updatedBooking = [SELECT Id, Finance_Remarks__c, Cancellation_Charges__c, Refundable_Amount__c FROM Booking__c WHERE Id = :booking.Id];

        List<Cancellation_Charge_Line__c> lines = [SELECT Id, Particulars__c, Base_Amount__c, Final_Deduction__c FROM Cancellation_Charge_Line__c WHERE Booking__c = :booking.Id];

        System.assertEquals(255, updatedBooking.Finance_Remarks__c.length(), 'Finance remark should be limited to 255 characters');
        System.assertEquals(255, lines[0].Particulars__c.length(), 'Particulars should be limited to 255 characters');
        System.assertEquals(1000.46, lines[0].Base_Amount__c, 'Base amount should be rounded to two decimals');
        System.assertEquals(100.46, lines[0].Final_Deduction__c, 'Final deduction should be rounded to two decimals');
    }

    // ============================================================
    // TEST NULL PAYLOAD
    // ============================================================
    @IsTest
    static void testNullPayload() {

        Boolean exceptionThrown = false;

        Test.startTest();

        try {
            BookingCancelCalculatorController.saveCancellation(null);
        } catch (AuraHandledException e) {
            exceptionThrown = true;
        }

        Test.stopTest();

        System.assertEquals(true, exceptionThrown, 'Exception should be thrown when payload is null');
    }

    // ============================================================
    // TEST MISSING BOOKING ID
    // ============================================================
    @IsTest
    static void testMissingBookingId() {

        BookingCancelCalculatorController.CancellationInput payload = new BookingCancelCalculatorController.CancellationInput();
        payload.financeRemark = 'Test remark';
        payload.totalCancellationCharges = 1000;
        payload.refundableAmount = 9000;

        Boolean exceptionThrown = false;

        Test.startTest();

        try {
            BookingCancelCalculatorController.saveCancellation(payload);
        } catch (AuraHandledException e) {
            exceptionThrown = true;
        }

        Test.stopTest();

        System.assertEquals(true, exceptionThrown, 'Exception should be thrown when Booking Id is missing');
    }

    // ============================================================
    // TEST BLANK FINANCE REMARK
    // ============================================================
    @IsTest
    static void testBlankFinanceRemark() {

        Booking__c booking = getBooking();

        BookingCancelCalculatorController.CancellationInput payload = new BookingCancelCalculatorController.CancellationInput();
        payload.bookingId = booking.Id;
        payload.totalCancellationCharges = 1000;
        payload.refundableAmount = 9000;
        payload.financeRemark = '   ';

        Boolean exceptionThrown = false;

        Test.startTest();

        try {
            BookingCancelCalculatorController.saveCancellation(payload);
        } catch (AuraHandledException e) {
            exceptionThrown = true;
        }

        Test.stopTest();

        System.assertEquals(true, exceptionThrown, 'Exception should be thrown when finance remark is blank');
    }

    // ============================================================
    // TEST NULL DECIMAL VALUES
    // ============================================================
    @IsTest
    static void testNullDecimalValues() {

        Booking__c booking = getBooking();

        BookingCancelCalculatorController.CancellationInput payload = new BookingCancelCalculatorController.CancellationInput();
        payload.bookingId = booking.Id;
        payload.totalCancellationCharges = null;
        payload.refundableAmount = null;
        payload.financeRemark = 'Testing null decimal values';
        payload.lines = new List<BookingCancelCalculatorController.LineInput>();
        payload.lines.add(createLine('Charge', 'Null Decimal Test', null, null, null, null));

        Test.startTest();
        BookingCancelCalculatorController.saveCancellation(payload);
        Test.stopTest();

        Booking__c updatedBooking = [SELECT Id, Cancellation_Charges__c, Refundable_Amount__c, Refundable_Status__c FROM Booking__c WHERE Id = :booking.Id];

        System.assertEquals(0, updatedBooking.Cancellation_Charges__c, 'Null cancellation charges should become zero');
        System.assertEquals(0, updatedBooking.Refundable_Amount__c, 'Null refundable amount should become zero');
        System.assertEquals('Not Applicable', updatedBooking.Refundable_Status__c, 'Zero refund should result in Not Applicable');

        Cancellation_Charge_Line__c line = [SELECT Id, Base_Amount__c, Final_Deduction__c, Waived__c FROM Cancellation_Charge_Line__c WHERE Booking__c = :booking.Id LIMIT 1];

        System.assertEquals(0, line.Base_Amount__c, 'Null base amount should become zero');
        System.assertEquals(0, line.Final_Deduction__c, 'Null final deduction should become zero');
        System.assertEquals(false, line.Waived__c, 'Null waived value should become false');
    }
}