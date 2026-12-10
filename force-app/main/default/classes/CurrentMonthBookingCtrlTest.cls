@isTest
private class CurrentMonthBookingCtrlTest {

    @TestSetup
    static void setup() {

        Date monthStart = Date.newInstance(
            Date.today().year(),
            Date.today().month(),
            1
        );

        // ============================================================
        // PRE BOOKING APPROVAL RECORD
        // ============================================================
        Booking__c booking = new Booking__c(
            Stage__c = 'Pre Booking Approval',
            Booking_Date__c = monthStart,

            Employee_Name__c = 'Test Sales Rep',
            Unit_No__c = 'UNIT-001',
            Customer_Name__c = 'Test Customer',

            Total_Consideration_Value__c = 5000000,
            Booking_Amount__c = 500000,
            Agreement_Value__c = 1000000,
            Total_Amount_Paid__c = 300000,
            Total_MileStone_Pending_Amount__c = 200000,

            Booking_Form_Submitted__c = true,
            Agreement_Signed__c = true
        );

        insert booking;


        // ============================================================
        // BOOKED RECORD
        // This should NOT be returned because Stage !=
        // 'Pre Booking Approval'
        // ============================================================
        Booking__c bookedBooking = new Booking__c(
            Stage__c = 'Booked',
            Booking_Date__c = monthStart,

            Employee_Name__c = 'Another Sales Rep',
            Unit_No__c = 'UNIT-002',
            Customer_Name__c = 'Another Customer',

            Total_Consideration_Value__c = 6000000,
            Booking_Amount__c = 600000,
            Agreement_Value__c = 1200000,
            Total_Amount_Paid__c = 400000,
            Total_MileStone_Pending_Amount__c = 250000,

            Booking_Form_Submitted__c = false,
            Agreement_Signed__c = false
        );

        insert bookedBooking;
    }


    // ================================================================
    // TEST 1
    // Current Month - Pre Booking Approval
    // ================================================================
    @isTest
    static void testGetPreBookingsForCurrentMonth() {

        Test.startTest();

        List<CurrentMonthBookingCtrl.BookingRow> rows =
            CurrentMonthBookingCtrl.getPreBookingsForMonth(
                Date.today().month(),
                Date.today().year()
            );

        Test.stopTest();


        // Should return only Pre Booking Approval record
        System.assertEquals(
            1,
            rows.size(),
            'Only one Pre Booking Approval record should be returned'
        );


        CurrentMonthBookingCtrl.BookingRow row = rows[0];


        // ============================================================
        // BASIC FIELDS
        // ============================================================
        System.assertNotEquals(
            null,
            row.id,
            'Booking Id should not be null'
        );

        System.assertEquals(
            'Test Sales Rep',
            row.sr,
            'Sales Rep should match'
        );

        System.assertEquals(
            'UNIT-001',
            row.unitNo,
            'Unit number should match'
        );

        System.assertEquals(
            'Test Customer',
            row.customerName,
            'Customer name should match'
        );

        System.assertEquals(
            Date.newInstance(
                Date.today().year(),
                Date.today().month(),
                1
            ),
            row.bookingDate,
            'Booking date should match'
        );


        // ============================================================
        // VALUE
        // ============================================================
        System.assertEquals(
            Decimal.valueOf(5000000),
            row.value,
            'Total consideration value should match'
        );


        // ============================================================
        // RECEIVABLE
        // ============================================================
        System.assertEquals(
            Decimal.valueOf(500000),
            row.receivableOnBooking,
            'Receivable on booking should match Booking Amount'
        );

        System.assertEquals(
            Decimal.valueOf(1000000),
            row.receivableOnSA,
            'Receivable on SA should match Agreement Value'
        );


        // ============================================================
        // RECEIVED
        // ============================================================
        System.assertEquals(
            Decimal.valueOf(300000),
            row.receivedOnBooking,
            'Received on booking should match Total Amount Paid'
        );

        System.assertEquals(
            Decimal.valueOf(0),
            row.receivedOnSA,
            'Received on SA is currently hardcoded to 0'
        );


        // ============================================================
        // BALANCE
        // ============================================================
        System.assertEquals(
            Decimal.valueOf(200000),
            row.balanceOnBooking,
            'Balance on booking should be Booking Amount - Paid Amount'
        );

        System.assertEquals(
            Decimal.valueOf(200000),
            row.balanceOnSA,
            'Balance on SA should match pending milestone amount'
        );


        // ============================================================
        // CHECKBOX FIELDS
        // ============================================================
        System.assertEquals(
            false,
            row.kycReceived,
            'KYC is currently hardcoded to false'
        );

        System.assertEquals(
            true,
            row.bookingFormReceived,
            'Booking Form Received should match Booking_Form_Submitted__c'
        );

        System.assertEquals(
            false,
            row.bookingAmountReceived,
            'Booking Amount Received is currently hardcoded to false'
        );

        System.assertEquals(
            false,
            row.saAmountReceived,
            'SA Amount Received is currently hardcoded to false'
        );

        System.assertEquals(
            false,
            row.agreementPrepared,
            'Agreement Prepared is currently hardcoded to false'
        );

        System.assertEquals(
            false,
            row.agreementSent,
            'Agreement Sent is currently hardcoded to false'
        );

        System.assertEquals(
            true,
            row.agreementSigned,
            'Agreement Signed should match Agreement_Signed__c'
        );
    }


    // ================================================================
    // TEST 2
    // Null month/year -> Current Month
    // ================================================================
    @isTest
    static void testGetPreBookingsWithNullMonthAndYear() {

        Test.startTest();

        List<CurrentMonthBookingCtrl.BookingRow> rows =
            CurrentMonthBookingCtrl.getPreBookingsForMonth(
                null,
                null
            );

        Test.stopTest();

        System.assertEquals(
            1,
            rows.size(),
            'Null month/year should default to current month'
        );
    }


    // ================================================================
    // TEST 3
    // Different Month -> No Records
    // ================================================================
    @isTest
    static void testGetPreBookingsDifferentMonth() {

        Date differentMonth = Date.today().addMonths(-1);

        Test.startTest();

        List<CurrentMonthBookingCtrl.BookingRow> rows =
            CurrentMonthBookingCtrl.getPreBookingsForMonth(
                differentMonth.month(),
                differentMonth.year()
            );

        Test.stopTest();

        System.assertEquals(
            0,
            rows.size(),
            'No booking should be returned for a different month'
        );
    }


    // ================================================================
    // TEST 4
    // Different Year -> No Records
    // ================================================================
    @isTest
    static void testGetPreBookingsDifferentYear() {

        Integer differentYear = Date.today().year() - 1;

        Test.startTest();

        List<CurrentMonthBookingCtrl.BookingRow> rows =
            CurrentMonthBookingCtrl.getPreBookingsForMonth(
                Date.today().month(),
                differentYear
            );

        Test.stopTest();

        System.assertEquals(
            0,
            rows.size(),
            'No booking should be returned for a different year'
        );
    }
}