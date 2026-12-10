@isTest
private class H4AllotmentLetterControllerTest {

    private static Booking__c createFullBooking() {
        Booking__c b = new Booking__c(
            Salutation_secondbookingform__c             = 'Mr',   // No dot!
            Full_Name_secondbookingform__c              = 'John Doe',
            Address_Line_1__c                           = '123 Main Street',
            Address_Line_2__c                           = 'Apt 4B',
            Address_Line_3__c                           = 'Near Central Park',
            City_Town__c                                = 'Mumbai',
            PIN__c                                      = '400001',
            Super_Built_up_Area__c                      = '1250',
            Unit_No__c                                  = 'H4-101',
            Booking_Form_No__c                          = 'BF-2024-001',
            Declaration_Confirmation__c                 = false,
            TDS_Declaration_194IA__c                    = false,
            Address_Change_Notification_Undertaking__c  = false,
            NRI_PIO_OCI_Declaration__c                  = false,
            I_confirm_the_source_of_enquiry_as_menti__c = false,
            Newspaper_Magazine__c                       = false,
            Hoarding__c                                 = false,
            Internet_Advertisement__c                   = false,
            Website__c                                  = false,
            Email_Referred__c                           = false,
            Events_Exhibition__c                        = false,
            Corporate_Community_Activity__c             = false,
            Radio__c                                    = false,
            TV__c                                       = false,
            Goodies_Shared_at_Booking__c                = false,
            Goodies_Shared_at_Handover__c               = false
        );
        insert b;
        return b;
    }

    private static Booking__c createEmptyBooking() {
        Booking__c b = new Booking__c(
            Declaration_Confirmation__c                 = false,
            TDS_Declaration_194IA__c                    = false,
            Address_Change_Notification_Undertaking__c  = false,
            NRI_PIO_OCI_Declaration__c                  = false,
            I_confirm_the_source_of_enquiry_as_menti__c = false,
            Newspaper_Magazine__c                       = false,
            Hoarding__c                                 = false,
            Internet_Advertisement__c                   = false,
            Website__c                                  = false,
            Email_Referred__c                           = false,
            Events_Exhibition__c                        = false,
            Corporate_Community_Activity__c             = false,
            Radio__c                                    = false,
            TV__c                                       = false,
            Goodies_Shared_at_Booking__c                = false,
            Goodies_Shared_at_Handover__c               = false
        );
        insert b;
        return b;
    }

    private static ApexPages.StandardController buildStdController(Booking__c b) {
        return new ApexPages.StandardController(b);
    }

    @isTest
    static void testControllerWithAllFields() {
        Booking__c b = createFullBooking();

        Test.startTest();
        H4AllotmentLetterController ctrl =
            new H4AllotmentLetterController(buildStdController(b));
        Test.stopTest();

        System.assertEquals('Mr',               ctrl.primarySalutation,    'Salutation mismatch');
        System.assertEquals('John Doe',          ctrl.primaryApplicantName, 'Name mismatch');
        System.assertEquals('123 Main Street',   ctrl.addressLine1,         'Address1 mismatch');
        System.assertEquals('Apt 4B',            ctrl.addressLine2,         'Address2 mismatch');
        System.assertEquals('Near Central Park', ctrl.addressLine3,         'Address3 mismatch');
        System.assertEquals('Mumbai',            ctrl.city,                 'City mismatch');
        System.assertEquals('400001',            ctrl.pin,                  'PIN mismatch');
        System.assertEquals('1250',              ctrl.superBuiltUpArea,     'Area mismatch');
        System.assertEquals('H4-101',            ctrl.unitNo,               'UnitNo mismatch');
        System.assertEquals('MKIHPL/H4/BF-2024-001/CB', ctrl.refNumber,    'RefNumber mismatch');
        System.assertNotEquals('', ctrl.todayDate, 'Today date should not be empty');
    }

    @isTest
    static void testControllerWithNullFields() {
        Booking__c b = createEmptyBooking();

        Test.startTest();
        H4AllotmentLetterController ctrl =
            new H4AllotmentLetterController(buildStdController(b));
        Test.stopTest();

        System.assertEquals('', ctrl.primarySalutation,    'Salutation should default to empty');
        System.assertEquals('', ctrl.primaryApplicantName, 'Name should default to empty');
        System.assertEquals('', ctrl.addressLine1,         'Address1 should default to empty');
        System.assertEquals('', ctrl.addressLine2,         'Address2 should default to empty');
        System.assertEquals('', ctrl.addressLine3,         'Address3 should default to empty');
        System.assertEquals('', ctrl.city,                 'City should default to empty');
        System.assertEquals('', ctrl.pin,                  'PIN should default to empty');
        System.assertEquals('', ctrl.superBuiltUpArea,     'Area should default to empty');
        System.assertEquals('MKIHPL/H4//CB', ctrl.refNumber, 'RefNumber fallback mismatch');
    }

    @isTest
    static void testRefNumberFallsBackToUnitNo() {
        Booking__c b = createEmptyBooking();
        b.Unit_No__c = 'H4-202';
        update b;

        Test.startTest();
        H4AllotmentLetterController ctrl =
            new H4AllotmentLetterController(buildStdController(b));
        Test.stopTest();

        System.assertEquals('MKIHPL/H4/H4-202/CB', ctrl.refNumber,
            'RefNumber should fall back to Unit_No__c');
    }

    @isTest
    static void testTodayDateFormat() {
        Booking__c b = createEmptyBooking();

        Test.startTest();
        H4AllotmentLetterController ctrl =
            new H4AllotmentLetterController(buildStdController(b));
        Test.stopTest();

        System.assertNotEquals(null, ctrl.todayDate, 'todayDate should not be null');
        System.assertNotEquals('',   ctrl.todayDate, 'todayDate should not be empty');

        // Format: DDxx Mon YYYY = 13 chars e.g. "30th Apr 2026"
        System.assertEquals(13, ctrl.todayDate.length(),
            'todayDate length mismatch: ' + ctrl.todayDate);

        // Valid ordinal suffix
        String suffix = ctrl.todayDate.substring(2, 4);
        System.assert(
            new List<String>{'st','nd','rd','th'}.contains(suffix),
            'Invalid ordinal suffix: ' + suffix
        );

        // Year must match today
        System.assertEquals(
            String.valueOf(Date.today().year()),
            ctrl.todayDate.substring(9, 13),
            'Year mismatch: ' + ctrl.todayDate
        );
    }

    @isTest
    static void testOrdinalSuffixLogic() {
        Booking__c b = createEmptyBooking();

        Test.startTest();
        H4AllotmentLetterController ctrl =
            new H4AllotmentLetterController(buildStdController(b));
        Test.stopTest();

        Integer day = Date.today().day();
        String expectedSuffix;
        if      (day == 1 || day == 21 || day == 31) expectedSuffix = 'st';
        else if (day == 2 || day == 22)              expectedSuffix = 'nd';
        else if (day == 3 || day == 23)              expectedSuffix = 'rd';
        else                                         expectedSuffix = 'th';

        String actualSuffix = ctrl.todayDate.substring(2, 4);
        System.assertEquals(expectedSuffix, actualSuffix,
            'Wrong suffix for day ' + day + ': ' + ctrl.todayDate);
    }

    @isTest
    static void testNullBookingId() {
        Booking__c b = new Booking__c();

        Test.startTest();
        H4AllotmentLetterController ctrl =
            new H4AllotmentLetterController(new ApexPages.StandardController(b));
        Test.stopTest();

        System.assertEquals(null, ctrl.primaryApplicantName,
            'Name should be null when no bookingId');
        System.assertNotEquals('', ctrl.todayDate,
            'todayDate should be formatted even with no bookingId');
    }
}