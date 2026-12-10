@isTest
private class SignedBookingFormEmailServiceTest {

    /* ---------------- Helpers ----------------
     * Bookings are owned by the running (test) user, who has full access to
     * Booking__c and a valid email — so the Booking-Owner CC resolves without
     * creating a custom User (which would hit "Access to entity 'Booking__c'
     * denied" on restricted profiles).
     */

    private static void makeESignConfig() {
        insert new Esigning_User__c(
            Name             = 'Booking Form',
            Business_Head__c = UserInfo.getUserId(),   // has email -> Business Head CC
            Finance_Head__c  = UserInfo.getUserId()    // has email -> Finance Head To
        );
    }

    private static void makeESignConfigFinanceOnly() {
        insert new Esigning_User__c(
            Name            = 'Booking Form',
            Finance_Head__c = UserInfo.getUserId()     // only Finance Head set
        );
    }

    private static Booking__c makeBooking() {
        Booking__c b = new Booking__c(Full_Name__c = 'Revati');
        insert b;   // owned by running user
        return b;
    }

    private static ContentVersion attach(Id parentId, String title) {
        ContentVersion cv = new ContentVersion(
            Title        = title,
            PathOnClient = title + '.pdf',
            VersionData  = Blob.valueOf('%PDF-1.4 signed booking form'),
            FirstPublishLocationId = parentId
        );
        insert cv;
        return cv;
    }

    /* ---------------- Tests ---------------- */

    @isTest
    static void testSignedFormSendsEmail() {
        makeESignConfig();
        Booking__c b = makeBooking();

        Test.startTest();
        attach(b.Id, 'Signed_BookingForm_01KY_TEST');
        Integer sent = Limits.getEmailInvocations();
        Test.stopTest();

        System.assertEquals(1, sent,
            'Exactly one email should be sent for a Signed_BookingForm upload');
    }

    @isTest
    static void testUnsignedFormSendsNothing() {
        makeESignConfig();
        Booking__c b = makeBooking();

        Test.startTest();
        attach(b.Id, 'BookingForm_Revati_2026_07_09');   // wrong prefix
        Integer sent = Limits.getEmailInvocations();
        Test.stopTest();

        System.assertEquals(0, sent,
            'Unsigned BookingForm_* must not trigger an email');
    }

    @isTest
    static void testAuditTrailSendsNothing() {
        makeESignConfig();
        Booking__c b = makeBooking();

        Test.startTest();
        attach(b.Id, 'AuditTrail_01KWYSQW');             // wrong prefix
        Integer sent = Limits.getEmailInvocations();
        Test.stopTest();

        System.assertEquals(0, sent,
            'AuditTrail_* must not trigger an email');
    }

    @isTest
    static void testSignedFormOnNonBookingSendsNothing() {
        makeESignConfig();
        Account a = new Account(Name = 'Not A Booking');
        insert a;

        Test.startTest();
        attach(a.Id, 'Signed_BookingForm_NotABooking');
        Integer sent = Limits.getEmailInvocations();
        Test.stopTest();

        System.assertEquals(0, sent,
            'Signed form linked to a non-Booking record must not email');
    }

    @isTest
    static void testSendsEvenWhenNoBusinessHead() {
        // Business Head blank -> CC still has Booking Owner; email still goes out.
        makeESignConfigFinanceOnly();
        Booking__c b = makeBooking();

        Test.startTest();
        attach(b.Id, 'Signed_BookingForm_NoBH');
        Integer sent = Limits.getEmailInvocations();
        Test.stopTest();

        System.assertEquals(1, sent,
            'Email must still send when Business Head is not configured');
    }

    @isTest
    static void testMissingESignConfigThrows() {
        Booking__c b = makeBooking();

        Test.startTest();
        Boolean threw = false;
        try {
            attach(b.Id, 'Signed_BookingForm_NoConfig');
        } catch (Exception e) {
            threw = true;
            System.assert(e.getMessage().contains('Booking Form'),
                'Should name the missing Esigning User record: ' + e.getMessage());
        }
        Test.stopTest();

        System.assert(threw, 'Missing Esigning User config must surface as an exception');
    }
}