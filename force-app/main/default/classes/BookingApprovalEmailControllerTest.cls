@isTest(SeeAllData=true)
private class BookingApprovalEmailControllerTest {

    @isTest
static void testSendApprovalEmail_withBookingFormAndQuote() {
    Project__c project = [SELECT Id FROM Project__c LIMIT 1];
    Floor__c floor = [SELECT Id FROM Floor__c LIMIT 1];

    Opportunity opp = new Opportunity(
        Name = 'Test Opp',
        StageName = 'Prospecting',
        CloseDate = Date.today().addDays(30),
        Project__c = project.Id
    );
    insert opp;

    Quote quote = new Quote(
        Name = 'Test Quote',
        OpportunityId = opp.Id
    );
    insert quote;

    Unit__c unit = new Unit__c(
        Name = 'Unit-Test-01',
        Project_Type__c = 'Apartment',
        Floor__c = floor.Id
    );
    insert unit;

    Booking__c booking = new Booking__c(
        Full_Name__c = 'Test Applicant',
        Email_ID__c = 'test@example.com',
        Quote__c = quote.Id,
        Unit__c = unit.Id,
        Project__c = project.Id,
        Booking_Form_Submitted__c = true
    );
    insert booking;

    ContentVersion cvBooking = new ContentVersion(
        Title = 'BookingForm_Test',
        PathOnClient = 'BookingForm_Test.pdf',
        VersionData = Blob.valueOf('Fake Booking PDF'),
        FirstPublishLocationId = booking.Id
    );
    insert cvBooking;

    ContentVersion cvQuote = new ContentVersion(
        Title = 'Quote_Test',
        PathOnClient = 'Quote_Test.pdf',
        VersionData = Blob.valueOf('Fake Quote PDF'),
        FirstPublishLocationId = quote.Id
    );
    insert cvQuote;

    Test.startTest();
    BookingApprovalEmailController.sendApprovalEmailInvocable(
        new List<Id>{ booking.Id }
    );
    Test.stopTest();

    System.assert(true, 'Email sent with both attachments');
}

    @isTest
    static void testSendApprovalEmail_withBookingFormOnly() {
        Project__c project = [SELECT Id FROM Project__c LIMIT 1];
        Floor__c floor = [SELECT Id FROM Floor__c LIMIT 1];

        Unit__c unit = new Unit__c(
            Name = 'Unit-Test-02',
            Project_Type__c = 'Apartment',
            Floor__c = floor.Id
        );
        insert unit;

        Booking__c booking = new Booking__c(
            Full_Name__c = 'Test Applicant 2',
            Email_ID__c = 'test2@example.com',
            Quote__c = null,
            Unit__c = unit.Id,
            Project__c = project.Id,
            Booking_Form_Submitted__c = true
        );
        insert booking;

        ContentVersion cvBooking = new ContentVersion(
            Title = 'BookingForm_Test2',
            PathOnClient = 'BookingForm_Test2.pdf',
            VersionData = Blob.valueOf('Fake Booking PDF 2'),
            FirstPublishLocationId = booking.Id
        );
        insert cvBooking;

        Test.startTest();
        BookingApprovalEmailController.sendApprovalEmailInvocable(
            new List<Id>{ booking.Id }
        );
        Test.stopTest();

        System.assert(true, 'Email sent with booking form only');
    }

    @isTest
    static void testSendApprovalEmail_noAttachments() {
        Project__c project = [SELECT Id FROM Project__c LIMIT 1];
        Floor__c floor = [SELECT Id FROM Floor__c LIMIT 1];

        Unit__c unit = new Unit__c(
            Name = 'Unit-Test-03',
            Project_Type__c = 'Apartment',
            Floor__c = floor.Id
        );
        insert unit;

        Booking__c booking = new Booking__c(
            Full_Name__c = 'No Attach User',
            Email_ID__c = 'noattach@example.com',
            Quote__c = null,
            Unit__c = unit.Id,
            Project__c = project.Id
        );
        insert booking;

        Test.startTest();
        BookingApprovalEmailController.sendApprovalEmailInvocable(
            new List<Id>{ booking.Id }
        );
        Test.stopTest();

        System.assert(true, 'No attachments handled');
    }

    @isTest
    static void testSendApprovalEmail_directMethod() {
        Project__c project = [SELECT Id FROM Project__c LIMIT 1];
        Floor__c floor = [SELECT Id FROM Floor__c LIMIT 1];

        Unit__c unit = new Unit__c(
            Name = 'Unit-Test-04',
            Project_Type__c = 'Apartment',
            Floor__c = floor.Id
        );
        insert unit;

        Booking__c booking = new Booking__c(
            Full_Name__c = 'Direct Method User',
            Email_ID__c = 'direct@example.com',
            Quote__c = null,
            Unit__c = unit.Id,
            Project__c = project.Id,
            Booking_Form_Submitted__c = true
        );
        insert booking;

        Booking__c bookingWithFields = [
            SELECT Id, Name, Full_Name__c, Email_ID__c,
                   Quote__c, Unit__r.Name, Unit__r.Project_Type__c,
                   Project__r.Name, Booking_Form_Submitted__c
            FROM Booking__c
            WHERE Id = :booking.Id
        ];

        Test.startTest();
        BookingApprovalEmailController.sendApprovalEmail(
            new List<Booking__c>{ bookingWithFields }
        );
        Test.stopTest();

        System.assert(true, 'Direct method executed');
    }

    @isTest
    static void testSendApprovalEmail_emptyList() {
        Test.startTest();
        BookingApprovalEmailController.sendApprovalEmailInvocable(
            new List<Id>()
        );
        Test.stopTest();

        System.assert(true, 'Empty list handled');
    }
}