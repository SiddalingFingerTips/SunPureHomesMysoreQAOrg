@isTest
private class ReceiptMatrixControllerTest {

    @TestSetup
    static void setup() {

        Date monthStart = Date.newInstance(
            Date.today().year(),
            Date.today().month(),
            1
        );

        // ============================================================
        // BOOKING 1
        // ============================================================
        Booking__c booking1 = new Booking__c(
            Employee_Name__c = 'Test Sales Rep',
            Unit_No__c = 'UNIT-001',
            Customer_Name__c = 'Test Customer 1',
            Email_ID__c = 'test@example.com'
        );

        insert booking1;


        // ============================================================
        // BOOKING 2
        // No receipts
        // ============================================================
        Booking__c booking2 = new Booking__c(
            Employee_Name__c = 'Test Sales Rep 2',
            Unit_No__c = 'UNIT-002',
            Customer_Name__c = 'Test Customer 2',
            Email_ID__c = 'test2@example.com'
        );

        insert booking2;


        // ============================================================
        // BOOKING MILESTONE
        // Receipt__c.Milestone__c is required
        // ============================================================
        Booking_Milestone__c milestone = new Booking_Milestone__c(
            Booking__c = booking1.Id,
            Amount__c = 500000,
            Paid_Amount__c = 225000,
            Milestone_Phase_Completed__c = true,
            Payment_Date__c = monthStart
        );

        insert milestone;


        // ============================================================
        // RECEIPT 1
        // Day 5 = 100000
        // ============================================================
        Receipt__c receipt1 = new Receipt__c(
            Booking__c = booking1.Id,
            Milestone__c = milestone.Id,
            Amount__c = 100000,
            Receipt_Date__c = monthStart.addDays(4)
        );

        insert receipt1;


        // ============================================================
        // RECEIPT 2
        // Same booking + same date
        // Day 5 = 50000
        //
        // Expected Day 5 total = 150000
        // ============================================================
        Receipt__c receipt2 = new Receipt__c(
            Booking__c = booking1.Id,
            Milestone__c = milestone.Id,
            Amount__c = 50000,
            Receipt_Date__c = monthStart.addDays(4)
        );

        insert receipt2;


        // ============================================================
        // RECEIPT 3
        // Different date
        // Day 10 = 75000
        // ============================================================
        Receipt__c receipt3 = new Receipt__c(
            Booking__c = booking1.Id,
            Milestone__c = milestone.Id,
            Amount__c = 75000,
            Receipt_Date__c = monthStart.addDays(9)
        );

        insert receipt3;


        // ============================================================
        // RECEIPT 4
        // Null amount
        // Controller converts null amount to 0
        // ============================================================
        Receipt__c receipt4 = new Receipt__c(
            Booking__c = booking1.Id,
            Milestone__c = milestone.Id,
            Amount__c = null,
            Receipt_Date__c = monthStart.addDays(14)
        );

        insert receipt4;
    }


    // ================================================================
    // TEST 1
    // Current Month
    // ================================================================
    @isTest
    static void testGetReceiptMatrixCurrentMonth() {

        Test.startTest();

        ReceiptMatrixController.MatrixResult result =
            ReceiptMatrixController.getReceiptMatrix(
                Date.today().month(),
                Date.today().year()
            );

        Test.stopTest();


        Date monthStart = Date.newInstance(
            Date.today().year(),
            Date.today().month(),
            1
        );

        Date monthEnd = monthStart.addMonths(1).addDays(-1);

        Integer expectedDays = monthEnd.day();


        // ============================================================
        // MATRIX
        // ============================================================
        System.assertNotEquals(
            null,
            result,
            'Matrix result should not be null'
        );

        System.assertEquals(
            expectedDays,
            result.days.size(),
            'Days should contain all days of the selected month'
        );


        // ============================================================
        // BOOKINGS
        // ============================================================
        System.assertEquals(
            2,
            result.rows.size(),
            'All bookings should be returned'
        );


        // ============================================================
        // FIND BOOKINGS
        // ============================================================
        ReceiptMatrixController.BookingReceiptRow receiptBookingRow;
        ReceiptMatrixController.BookingReceiptRow noReceiptRow;

        for (
            ReceiptMatrixController.BookingReceiptRow row :
            result.rows
        ) {

            if (row.customerName == 'Test Customer 1') {
                receiptBookingRow = row;
            }

            if (row.customerName == 'Test Customer 2') {
                noReceiptRow = row;
            }
        }


        System.assertNotEquals(
            null,
            receiptBookingRow,
            'Booking with receipts should be returned'
        );

        System.assertNotEquals(
            null,
            noReceiptRow,
            'Booking without receipts should also be returned'
        );


        // ============================================================
        // BOOKING DETAILS
        // ============================================================
        System.assertEquals(
            'Test Sales Rep',
            receiptBookingRow.sr,
            'Sales Rep should match'
        );

        System.assertEquals(
            'UNIT-001',
            receiptBookingRow.unitNo,
            'Unit number should match'
        );

        System.assertEquals(
            'Test Customer 1',
            receiptBookingRow.customerName,
            'Customer name should match'
        );


        // ============================================================
        // DAILY AMOUNTS
        // ============================================================
        System.assertEquals(
            expectedDays,
            receiptBookingRow.dailyAmounts.size(),
            'Daily amounts should have one value for every day'
        );


        // ============================================================
        // DAY 5
        //
        // 100000 + 50000 = 150000
        // ============================================================
        Decimal day5Amount =
            receiptBookingRow.dailyAmounts[4];

        System.assertEquals(
            Decimal.valueOf(150000),
            day5Amount,
            'Day 5 should contain combined receipt amount'
        );


        // ============================================================
        // DAY 10
        // ============================================================
        Decimal day10Amount =
            receiptBookingRow.dailyAmounts[9];

        System.assertEquals(
            Decimal.valueOf(75000),
            day10Amount,
            'Day 10 should contain 75000'
        );


        // ============================================================
        // DAY 15
        // Null amount -> 0
        // ============================================================
        Decimal day15Amount =
            receiptBookingRow.dailyAmounts[14];

        System.assertEquals(
            Decimal.valueOf(0),
            day15Amount,
            'Null receipt amount should be treated as 0'
        );


        // ============================================================
        // DAY 1
        // No receipt
        // ============================================================
        Decimal day1Amount =
            receiptBookingRow.dailyAmounts[0];

        System.assertEquals(
            Decimal.valueOf(0),
            day1Amount,
            'Day without receipt should be 0'
        );


        // ============================================================
        // RECEIVED TOTAL
        //
        // 100000 + 50000 + 75000 + 0
        // = 225000
        // ============================================================
        System.assertEquals(
            Decimal.valueOf(225000),
            receiptBookingRow.receivedTotal,
            'Received total should be 225000'
        );


        // ============================================================
        // BOOKING WITHOUT RECEIPTS
        // ============================================================
        System.assertEquals(
            Decimal.valueOf(0),
            noReceiptRow.receivedTotal,
            'Booking without receipts should have total 0'
        );

        System.assertEquals(
            expectedDays,
            noReceiptRow.dailyAmounts.size(),
            'No-receipt booking should still have daily columns'
        );
    }


    // ================================================================
    // TEST 2
    // Null Month + Null Year
    // ================================================================
    @isTest
    static void testGetReceiptMatrixNullParameters() {

        Test.startTest();

        ReceiptMatrixController.MatrixResult result =
            ReceiptMatrixController.getReceiptMatrix(
                null,
                null
            );

        Test.stopTest();


        Date monthStart = Date.newInstance(
            Date.today().year(),
            Date.today().month(),
            1
        );

        Date monthEnd = monthStart.addMonths(1).addDays(-1);

        Integer expectedDays = monthEnd.day();


        System.assertEquals(
            expectedDays,
            result.days.size(),
            'Null month/year should default to current month'
        );

        System.assertEquals(
            2,
            result.rows.size(),
            'All bookings should be returned'
        );
    }


    // ================================================================
    // TEST 3
    // Different Month
    // ================================================================
    @isTest
    static void testGetReceiptMatrixDifferentMonth() {

        Date previousMonth = Date.today().addMonths(-1);

        Test.startTest();

        ReceiptMatrixController.MatrixResult result =
            ReceiptMatrixController.getReceiptMatrix(
                previousMonth.month(),
                previousMonth.year()
            );

        Test.stopTest();


        Date monthStart = Date.newInstance(
            previousMonth.year(),
            previousMonth.month(),
            1
        );

        Date monthEnd = monthStart.addMonths(1).addDays(-1);

        Integer expectedDays = monthEnd.day();


        System.assertEquals(
            expectedDays,
            result.days.size(),
            'Days should match selected month'
        );


        // Controller intentionally returns all bookings
        System.assertEquals(
            2,
            result.rows.size(),
            'All bookings should still be returned'
        );


        // Current month's receipts should not appear
        for (
            ReceiptMatrixController.BookingReceiptRow row :
            result.rows
        ) {

            System.assertEquals(
                Decimal.valueOf(0),
                row.receivedTotal,
                'Receipts from another month should not be included'
            );
        }
    }


    // ================================================================
    // TEST 4
    // Matrix Structure
    // ================================================================
    @isTest
    static void testMatrixStructure() {

        Test.startTest();

        ReceiptMatrixController.MatrixResult result =
            ReceiptMatrixController.getReceiptMatrix(
                Date.today().month(),
                Date.today().year()
            );

        Test.stopTest();


        System.assertNotEquals(
            null,
            result,
            'Matrix result should not be null'
        );

        System.assertNotEquals(
            null,
            result.days,
            'Days should not be null'
        );

        System.assertNotEquals(
            null,
            result.rows,
            'Rows should not be null'
        );


        System.assert(
            !result.days.isEmpty(),
            'Days should not be empty'
        );

        System.assert(
            !result.rows.isEmpty(),
            'Rows should not be empty'
        );


        for (
            ReceiptMatrixController.BookingReceiptRow row :
            result.rows
        ) {

            System.assertNotEquals(
                null,
                row.bookingId,
                'Booking Id should not be null'
            );

            System.assertNotEquals(
                null,
                row.dailyAmounts,
                'Daily amounts should not be null'
            );

            System.assertEquals(
                result.days.size(),
                row.dailyAmounts.size(),
                'Daily amount count should match number of days'
            );
        }
    }
}