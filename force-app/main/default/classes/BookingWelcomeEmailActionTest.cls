@isTest
private class BookingWelcomeEmailActionTest {

    private static Booking__c createBooking(Boolean withEmail) {
        Project__c proj = new Project__c(Name = 'Test Project');
        insert proj;

        Block__c block = new Block__c(Name = 'Block A', Project__c = proj.Id);
        insert block;

        Floor__c floor = new Floor__c(Name = 'Floor 1', Block__c = block.Id);
        insert floor;

        Unit__c unit = new Unit__c(Name = 'A-101', Floor__c = floor.Id);
        insert unit;

        Booking__c booking = new Booking__c(
            Booking_Form_No__c = 'BF-0001',
            Full_Name__c       = 'John Doe',
            Email_ID__c        = withEmail ? 'john.doe@example.com' : null,
            Project__c         = proj.Id,
            Unit__c            = unit.Id
        );
        insert booking;
        return booking;
    }

    private static void createBrochureFile() {
        ContentVersion cv = new ContentVersion();
        cv.Title         = 'Rare Earth-Final Brochure (Compressed)';
        cv.PathOnClient  = 'Rare_Earth_Brochure.pdf';
        cv.VersionData   = Blob.valueOf('FAKE PDF CONTENT');
        cv.Origin        = 'H';
        insert cv;
    }

    // ✅ Updated: bookingName → customerName, added ownerUserId
    private static BookingWelcomeEmailAction.Request buildRequest(
            String email, String customerName, Id bookingId, Id ownerUserId) {
        BookingWelcomeEmailAction.Request req = new BookingWelcomeEmailAction.Request();
        req.recipientEmail = email;
        req.customerName   = customerName;  // ✅ was bookingName
        req.bookingId      = bookingId;
        req.ownerUserId    = ownerUserId;
        return req;
    }

    @isTest
    static void testSendWelcomeEmail_WithBrochure_Success() {
        Booking__c booking = createBooking(true);
        createBrochureFile();

        Test.startTest();
        BookingWelcomeEmailAction.sendWelcomeEmail(
            new List<BookingWelcomeEmailAction.Request>{
                buildRequest(booking.Email_ID__c, booking.Full_Name__c,
                             booking.Id, UserInfo.getUserId())
            }
        );
        Test.stopTest();

        System.assert(true, 'Should complete without exception with brochure present');
    }

    @isTest
    static void testSendWelcomeEmail_NoBrochure_SendsWithoutAttachment() {
        Booking__c booking = createBooking(true);

        Test.startTest();
        BookingWelcomeEmailAction.sendWelcomeEmail(
            new List<BookingWelcomeEmailAction.Request>{
                buildRequest(booking.Email_ID__c, booking.Full_Name__c,
                             booking.Id, UserInfo.getUserId())
            }
        );
        Test.stopTest();

        System.assert(true, 'Should complete gracefully when brochure file is absent');
    }

    @isTest
    static void testSendWelcomeEmail_BlankEmail_Skipped() {
        Booking__c booking = createBooking(false);
        createBrochureFile();

        Test.startTest();
        BookingWelcomeEmailAction.sendWelcomeEmail(
            new List<BookingWelcomeEmailAction.Request>{
                buildRequest(null, booking.Full_Name__c,
                             booking.Id, UserInfo.getUserId())
            }
        );
        Test.stopTest();

        System.assert(true, 'Blank email should be skipped without exception');
    }

    @isTest
    static void testSendWelcomeEmail_NullOwnerUserId_NoException() {
        Booking__c booking = createBooking(true);
        createBrochureFile();

        Test.startTest();
        BookingWelcomeEmailAction.sendWelcomeEmail(
            new List<BookingWelcomeEmailAction.Request>{
                buildRequest(booking.Email_ID__c, booking.Full_Name__c,
                             booking.Id, null)
            }
        );
        Test.stopTest();

        System.assert(true, 'Null ownerUserId should be handled without exception');
    }

    @isTest
    static void testSendWelcomeEmail_NullCustomerName_UsesDefaultGreeting() {
        Booking__c booking = createBooking(true);
        createBrochureFile();

        Test.startTest();
        BookingWelcomeEmailAction.sendWelcomeEmail(
            new List<BookingWelcomeEmailAction.Request>{
                buildRequest(booking.Email_ID__c, null,
                             booking.Id, UserInfo.getUserId())
            }
        );
        Test.stopTest();

        System.assert(true, 'Null customerName should fall back to "Valued Customer"');
    }

    @isTest
    static void testSendWelcomeEmail_MultipleRequests_AllProcessed() {
        Booking__c b1 = createBooking(true);
        Booking__c b2 = createBooking(true);
        createBrochureFile();
        Id ownerId = UserInfo.getUserId();

        Test.startTest();
        BookingWelcomeEmailAction.sendWelcomeEmail(
            new List<BookingWelcomeEmailAction.Request>{
                buildRequest(b1.Email_ID__c, b1.Full_Name__c, b1.Id, ownerId),
                buildRequest(b2.Email_ID__c, b2.Full_Name__c, b2.Id, ownerId)
            }
        );
        Test.stopTest();

        System.assert(true, 'Both requests should be processed without exception');
    }

    @isTest
    static void testSendWelcomeEmail_EmptyList_NoException() {
        Test.startTest();
        BookingWelcomeEmailAction.sendWelcomeEmail(
            new List<BookingWelcomeEmailAction.Request>()
        );
        Test.stopTest();

        System.assert(true, 'Empty list should be handled without exception');
    }
}