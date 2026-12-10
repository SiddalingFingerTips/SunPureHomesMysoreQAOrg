@isTest
private class UserSVBookingConversionControllerTest {

    // ─── Test Data Setup ───────────────────────────────────────────────────────

    @TestSetup
    static void setupTestData() {

        // Insert Site Visits — 2 Completed, 1 Scheduled
        List<Site_Visit__c> svList = new List<Site_Visit__c>{
            new Site_Visit__c(
                Status__c              = 'Completed',
                Completed_Date_Time__c = Datetime.now()
            ),
            new Site_Visit__c(
                Status__c              = 'Completed',
                Completed_Date_Time__c = Datetime.now()
            ),
            new Site_Visit__c(
                Status__c              = 'Scheduled',
                Completed_Date_Time__c = Datetime.now()
            )
        };
        insert svList;

        // Insert 1 Booking
        insert new Booking__c();
    }

    // ─── Helpers ───────────────────────────────────────────────────────────────

    private static List<Site_Visit__c> getTestSVs() {
        return [
            SELECT Id, Status__c
            FROM   Site_Visit__c
            ORDER BY Status__c
        ];
    }

    private static List<Booking__c> getTestBookings() {
        return [SELECT Id FROM Booking__c];
    }

    // ─── Test 1: Happy Path — data exists ─────────────────────────────────────

    @isTest
    static void testGetConversionData_WithData() {
        Test.startTest();
        UserSVBookingConversionController.ConversionData result =
            UserSVBookingConversionController.getConversionData();
        Test.stopTest();

        // Structure must never be null
        System.assertNotEquals(null, result, 'Result should not be null');

        // 2 Completed SVs + 1 Booking inserted in @TestSetup
        // all land in today ⊆ month ⊆ YTD windows
        System.assertEquals(2,  result.todaySVDone,   'today: 2 Completed SVs');
        System.assertEquals(1,  result.todayBookings, 'today: 1 Booking');
        System.assertEquals(50, result.todayRatio,    'today: 1/2 = 50%');

        System.assertEquals(2,  result.monthSVDone,   'month: 2 Completed SVs');
        System.assertEquals(1,  result.monthBookings, 'month: 1 Booking');
        System.assertEquals(50, result.monthRatio,    'month: 50%');

        System.assertEquals(2,  result.ytdSVDone,   'ytd: 2 Completed SVs');
        System.assertEquals(1,  result.ytdBookings, 'ytd: 1 Booking');
        System.assertEquals(50, result.ytdRatio,    'ytd: 50%');
    }

    // ─── Test 2: No SVs and No Bookings — all zeros, no divide-by-zero ────────

    @isTest
    static void testGetConversionData_NoData() {
        delete getTestSVs();
        delete getTestBookings();

        Test.startTest();
        UserSVBookingConversionController.ConversionData result =
            UserSVBookingConversionController.getConversionData();
        Test.stopTest();

        System.assertEquals(0, result.todaySVDone,   'today: SVs should be 0');
        System.assertEquals(0, result.todayBookings, 'today: Bookings should be 0');
        System.assertEquals(0, result.todayRatio,    'today: no divide-by-zero');

        System.assertEquals(0, result.monthSVDone,  'month: SVs should be 0');
        System.assertEquals(0, result.monthRatio,   'month: ratio should be 0');

        System.assertEquals(0, result.ytdSVDone,  'ytd: SVs should be 0');
        System.assertEquals(0, result.ytdRatio,   'ytd: ratio should be 0');
    }

    // ─── Test 3: SVs exist but no Bookings — ratio should be 0 ───────────────

    @isTest
    static void testGetConversionData_NoBookings() {
        delete getTestBookings();

        Test.startTest();
        UserSVBookingConversionController.ConversionData result =
            UserSVBookingConversionController.getConversionData();
        Test.stopTest();

        System.assertEquals(2, result.todaySVDone,   'today: 2 Completed SVs');
        System.assertEquals(0, result.todayBookings, 'today: 0 Bookings');
        System.assertEquals(0, result.todayRatio,    'today: ratio = 0, no divide-by-zero');
    }

    // ─── Test 4: Bookings exist but no Completed SVs ──────────────────────────

    @isTest
    static void testGetConversionData_NoCompletedSVs() {
        // Delete only Completed SVs, leave Scheduled
        delete [
            SELECT Id FROM Site_Visit__c
            WHERE Status__c = 'Completed'
        ];

        Test.startTest();
        UserSVBookingConversionController.ConversionData result =
            UserSVBookingConversionController.getConversionData();
        Test.stopTest();

        System.assertEquals(0, result.todaySVDone, 'today: 0 Completed SVs');
        System.assertEquals(0, result.todayRatio,  'today: ratio = 0 when no completed SVs');
    }

    // ─── Test 5: Non-Completed SVs should NOT be counted ─────────────────────

    @isTest
    static void testGetConversionData_NonCompletedSVExcluded() {
        // Only the 1 Scheduled SV remains
        delete [
            SELECT Id FROM Site_Visit__c
            WHERE Status__c = 'Completed'
        ];

        Test.startTest();
        UserSVBookingConversionController.ConversionData result =
            UserSVBookingConversionController.getConversionData();
        Test.stopTest();

        System.assertEquals(0, result.todaySVDone,
            'Scheduled/Cancelled SVs must not be counted');
    }

    // ─── Test 6: 100% Conversion ──────────────────────────────────────────────

    @isTest
    static void testGetConversionData_FullConversion() {
        // Add a second Booking so Bookings = SVDone = 2
        insert new Booking__c();

        Test.startTest();
        UserSVBookingConversionController.ConversionData result =
            UserSVBookingConversionController.getConversionData();
        Test.stopTest();

        System.assertEquals(2,   result.todaySVDone,   'today: 2 Completed SVs');
        System.assertEquals(2,   result.todayBookings, 'today: 2 Bookings');
        System.assertEquals(100, result.todayRatio,    'today: 100% conversion');
    }

    // ─── Test 7: Other user's data is excluded ────────────────────────────────

    // ─── Test 8: Ratio rounding — 1 Booking / 3 SVs = 33% ───────────────────

    @isTest
    static void testGetConversionData_RatioRounding() {
        // Add a third Completed SV so SVDone = 3, Bookings = 1 → 33.33 → 33
        insert new Site_Visit__c(
            Status__c              = 'Completed',
            Completed_Date_Time__c = Datetime.now()
        );

        Test.startTest();
        UserSVBookingConversionController.ConversionData result =
            UserSVBookingConversionController.getConversionData();
        Test.stopTest();

        System.assertEquals(3,  result.todaySVDone,   '3 Completed SVs');
        System.assertEquals(1,  result.todayBookings, '1 Booking');
        System.assertEquals(33, result.todayRatio,    '1/3 rounds to 33%');
    }
}