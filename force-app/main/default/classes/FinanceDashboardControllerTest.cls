@isTest
private class FinanceDashboardControllerTest {

    @TestSetup
    static void setup() {

        Date monthStart = Date.newInstance(
            Date.today().year(),
            Date.today().month(),
            1
        );

        Id currentUserId = UserInfo.getUserId();

        // ============================================================
        // PROJECT TARGET
        // ============================================================
        Project_Target__c target = new Project_Target__c(
            Sales_Rep__c = currentUserId,
            Target_Month__c = monthStart,
            Closures_Target_Count__c = 5,
            Closures_Target_Value__c = 1000000,
            Collections_Target__c = 70000
        );

        insert target;


        // ============================================================
        // BOOKED BOOKING
        // Used for:
        // - Closures
        // - Collections
        // - Closure Booking Details
        // - Collection Booking Details
        // - Closure Project Breakdown
        // ============================================================
        Booking__c bookedBooking = new Booking__c(
            Stage__c = 'Booked',
            Booking_Date__c = monthStart,
            Booking_Amount__c = 2000000,
            OwnerId = currentUserId,
            Is_old_data__c = false,
            Full_Name__c = 'Test Customer'
        );

        insert bookedBooking;


        // ============================================================
        // BOOKING MILESTONE
        // Used for Collections
        // ============================================================
        Booking_Milestone__c milestone = new Booking_Milestone__c(
            Booking__c = bookedBooking.Id,
            Amount__c = 100000,
            Paid_Amount__c = 30000,
            Milestone_Phase_Completed__c = true,
            Payment_Date__c = monthStart
        );

        insert milestone;


        // ============================================================
        // PRE BOOKING APPROVAL BOOKING
        // Used for:
        // - Collection Booking Details
        // - Closure Project Breakdown
        // ============================================================
        Booking__c preBooking = new Booking__c(
            Stage__c = 'Pre Booking Approval',
            Booking_Date__c = monthStart,
            Booking_Amount__c = 1500000,
            OwnerId = currentUserId,
            Is_old_data__c = false,
            Full_Name__c = 'Pre Booking Customer'
        );

        insert preBooking;
    }


    // ================================================================
    // TEST 1
    // getClosuresData()
    // ================================================================
    @isTest
    static void testGetClosuresDataMonth() {

        Date monthStart = Date.newInstance(
            Date.today().year(),
            Date.today().month(),
            1
        );

        Test.startTest();

        List<FinanceDashboardController.ClosureRow> rows =
            FinanceDashboardController.getClosuresData(
                monthStart,
                1
            );

        Test.stopTest();

        System.assert(!rows.isEmpty(),
            'Expected at least one closure row');

        Boolean foundCurrentUser = false;

        for (FinanceDashboardController.ClosureRow row : rows) {

            if (row.ownerId == UserInfo.getUserId()) {

                foundCurrentUser = true;

                System.assertEquals(
                    5,
                    row.targetCount,
                    'Target count should be 5'
                );

                System.assertEquals(
                    1,
                    row.actualCount,
                    'Should count the one Booked booking'
                );

                System.assertEquals(
                    Decimal.valueOf(1000000),
                    row.targetValue,
                    'Target value should be 1000000'
                );

                System.assertEquals(
                    Decimal.valueOf(2000000),
                    row.actualValue,
                    'Actual booking value should be 2000000'
                );

                System.assertEquals(
                    4,
                    row.diffCount,
                    'Difference should be Target - Actual'
                );

                System.assertEquals(
                    Decimal.valueOf(-1000000),
                    row.diffValue,
                    'Difference value should be Target - Actual'
                );
            }
        }

        System.assert(
            foundCurrentUser,
            'Current user should be present in closure rows'
        );
    }


    // ================================================================
    // TEST 2
    // getClosuresData() - Quarter
    // ================================================================
    @isTest
    static void testGetClosuresDataQuarter() {

        Date monthStart = Date.newInstance(
            Date.today().year(),
            Date.today().month(),
            1
        );

        Test.startTest();

        List<FinanceDashboardController.ClosureRow> rows =
            FinanceDashboardController.getClosuresData(
                monthStart,
                3
            );

        Test.stopTest();

        System.assert(
            !rows.isEmpty(),
            'Expected at least one closure row for the quarter'
        );
    }


    // ================================================================
    // TEST 3
    // getCollectionsData()
    // ================================================================
    @isTest
    static void testGetCollectionsData() {

        Date monthStart = Date.newInstance(
            Date.today().year(),
            Date.today().month(),
            1
        );

        Test.startTest();

        List<FinanceDashboardController.CollectionRow> rows =
            FinanceDashboardController.getCollectionsData(
                monthStart
            );

        Test.stopTest();

        System.assert(
            !rows.isEmpty(),
            'Expected at least one collection row'
        );

        Boolean foundCurrentUser = false;

        for (FinanceDashboardController.CollectionRow row : rows) {

            if (row.ownerId == UserInfo.getUserId()) {

                foundCurrentUser = true;

                System.assertEquals(
                    Decimal.valueOf(70000),
                    row.targetTotal,
                    'Collection target should be 70000'
                );

                System.assertEquals(
                    Decimal.valueOf(0),
                    row.actualOld,
                    'Booking is not old data'
                );

                System.assertEquals(
                    Decimal.valueOf(30000),
                    row.actualNew,
                    'Paid amount should be 30000'
                );

                System.assertEquals(
                    Decimal.valueOf(30000),
                    row.actualTotal,
                    'Actual total should be 30000'
                );

                System.assertEquals(
                    Decimal.valueOf(-40000),
                    row.diffTotal,
                    'Difference should be Actual - Target'
                );
            }
        }

        System.assert(
            foundCurrentUser,
            'Current user should be present in collection rows'
        );
    }


    // ================================================================
    // TEST 4
    // getClosureBookingDetails()
    // ================================================================
    @isTest
    static void testGetClosureBookingDetails() {

        Date monthStart = Date.newInstance(
            Date.today().year(),
            Date.today().month(),
            1
        );

        Id currentUserId = UserInfo.getUserId();

        Test.startTest();

        List<FinanceDashboardController.BookingDetailRow> rows =
            FinanceDashboardController.getClosureBookingDetails(
                monthStart,
                currentUserId
            );

        Test.stopTest();

        System.assert(
            !rows.isEmpty(),
            'Expected at least one booking detail row'
        );

        System.assertEquals(
            1,
            rows.size(),
            'Expected one booked booking'
        );

        System.assertEquals(
            Decimal.valueOf(2000000),
            rows[0].bookingAmount,
            'Booking amount should be 2000000'
        );

        System.assertEquals(
            monthStart,
            rows[0].bookingDate,
            'Booking date should match month start'
        );

        System.assertEquals(
            'Test Customer',
            rows[0].applicantName,
            'Customer name should match booking'
        );
    }


    // ================================================================
    // TEST 5
    // getCollectionsBookingDetails()
    // ================================================================
    @isTest
    static void testGetCollectionsBookingDetails() {

        Date monthStart = Date.newInstance(
            Date.today().year(),
            Date.today().month(),
            1
        );

        Id currentUserId = UserInfo.getUserId();

        Test.startTest();

        List<FinanceDashboardController.CollectionProjectRow> rows =
            FinanceDashboardController.getCollectionsBookingDetails(
                monthStart,
                currentUserId,
                1
            );

        Test.stopTest();

        System.assert(
            !rows.isEmpty(),
            'Expected collection booking detail rows'
        );

        Boolean foundBooked = false;
        Boolean foundPreBooking = false;

        for (
            FinanceDashboardController.CollectionProjectRow row :
            rows
        ) {

            // Booked booking
            if (
                row.customerName == 'Test Customer'
            ) {

                foundBooked = true;

                System.assertEquals(
                    1,
                    row.targetOldOs,
                    'Booked booking should have one old O/S target'
                );

                System.assertEquals(
                    1,
                    row.actualOldOs,
                    'Booked booking should have one actual old O/S'
                );

                System.assertEquals(
                    0,
                    row.targetNewBooking,
                    'Booked booking should not have new booking target'
                );

                System.assertEquals(
                    1,
                    row.targetTotal,
                    'Total target should be 1'
                );

                System.assertEquals(
                    1,
                    row.actualTotal,
                    'Total actual should be 1'
                );
            }


            // Pre Booking Approval
            if (
                row.customerName == 'Pre Booking Customer'
            ) {

                foundPreBooking = true;

                System.assertEquals(
                    1,
                    row.targetNewBooking,
                    'Pre booking should have new booking target'
                );

                System.assertEquals(
                    1,
                    row.actualNewBooking,
                    'Pre booking should have actual new booking'
                );

                System.assertEquals(
                    1,
                    row.targetTotal,
                    'Total target should be 1'
                );

                System.assertEquals(
                    1,
                    row.actualTotal,
                    'Total actual should be 1'
                );
            }
        }

        System.assert(
            foundBooked,
            'Booked booking should be present'
        );

        System.assert(
            foundPreBooking,
            'Pre Booking Approval booking should be present'
        );
    }


    // ================================================================
    // TEST 6
    // getClosureProjectBreakdown()
    // ================================================================
    @isTest
    static void testGetClosureProjectBreakdown() {

        Date monthStart = Date.newInstance(
            Date.today().year(),
            Date.today().month(),
            1
        );

        Id currentUserId = UserInfo.getUserId();

        Test.startTest();

        List<FinanceDashboardController.ClosureProjectRow> rows =
            FinanceDashboardController.getClosureProjectBreakdown(
                monthStart,
                currentUserId
            );

        Test.stopTest();

        System.assert(
            !rows.isEmpty(),
            'Expected at least one project breakdown row'
        );

        Integer totalOldOs = 0;
        Integer totalNewBooking = 0;
        Integer totalCount = 0;

        for (
            FinanceDashboardController.ClosureProjectRow row :
            rows
        ) {

            totalOldOs += row.oldOsCount;
            totalNewBooking += row.newBookingCount;
            totalCount += row.totalCount;
        }

        System.assertEquals(
            1,
            totalOldOs,
            'Expected one Booked record'
        );

        System.assertEquals(
            1,
            totalNewBooking,
            'Expected one Pre Booking Approval record'
        );

        System.assertEquals(
            2,
            totalCount,
            'Expected total count of 2'
        );
    }
}