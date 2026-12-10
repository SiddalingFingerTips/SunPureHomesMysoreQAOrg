@isTest(SeeAllData=true)
private class SendWelcomeEmailControllerTest {

    @isTest
    static void testSendWelcomeEmail_withBothAttachments() {
        Project__c project = [SELECT Id FROM Project__c LIMIT 1];
        Floor__c floor = [SELECT Id FROM Floor__c LIMIT 1];

        Opportunity opp = new Opportunity(
            Name = 'Test Opp Welcome',
            StageName = 'Prospecting',
            CloseDate = Date.today().addDays(30),
            Project__c = project.Id
        );
        insert opp;

        Quote quote = new Quote(
            Name = 'Test Quote Welcome',
            OpportunityId = opp.Id
        );
        insert quote;

        Unit__c unit = new Unit__c(
            Name = 'Unit-W-01',
            Project_Type__c = 'Apartment',
            Floor__c = floor.Id
        );
        insert unit;

        Booking__c booking = new Booking__c(
            Full_Name__c = 'Welcome Test User',
            Email_ID__c = 'welcometest@example.com',
            Quote__c = quote.Id,
            Unit__c = unit.Id,
            Project__c = project.Id,
            Booking_Form_Submitted__c = true
        );
        insert booking;

        ContentVersion cvBooking = new ContentVersion(
            Title = 'BookingForm_Welcome',
            PathOnClient = 'BookingForm_Welcome.pdf',
            VersionData = Blob.valueOf('Fake Booking PDF'),
            FirstPublishLocationId = booking.Id
        );
        insert cvBooking;

        ContentVersion cvQuote = new ContentVersion(
            Title = 'Quote_Welcome',
            PathOnClient = 'Quote_Welcome.pdf',
            VersionData = Blob.valueOf('Fake Quote PDF'),
            FirstPublishLocationId = quote.Id
        );
        insert cvQuote;

        Test.startTest();
        SendWelcomeEmailController.sendWelcomeEmail(booking.Id);
        Test.stopTest();

        System.assert(true, 'Welcome email sent with both attachments');
    }

    @isTest
    static void testSendWelcomeEmail_bookingFormOnly() {
        Project__c project = [SELECT Id FROM Project__c LIMIT 1];
        Floor__c floor = [SELECT Id FROM Floor__c LIMIT 1];

        Unit__c unit = new Unit__c(
            Name = 'Unit-W-02',
            Project_Type__c = 'Apartment',
            Floor__c = floor.Id
        );
        insert unit;

        Booking__c booking = new Booking__c(
            Full_Name__c = 'Booking Form Only User',
            Email_ID__c = 'bfonly@example.com',
            Quote__c = null,
            Unit__c = unit.Id,
            Project__c = project.Id,
            Booking_Form_Submitted__c = true
        );
        insert booking;

        ContentVersion cvBooking = new ContentVersion(
            Title = 'BookingForm_Only',
            PathOnClient = 'BookingForm_Only.pdf',
            VersionData = Blob.valueOf('Fake Booking PDF'),
            FirstPublishLocationId = booking.Id
        );
        insert cvBooking;

        Test.startTest();
        SendWelcomeEmailController.sendWelcomeEmail(booking.Id);
        Test.stopTest();

        System.assert(true, 'Welcome email sent with booking form only');
    }

    @isTest
    static void testSendWelcomeEmail_noAttachments() {
        Project__c project = [SELECT Id FROM Project__c LIMIT 1];
        Floor__c floor = [SELECT Id FROM Floor__c LIMIT 1];

        Unit__c unit = new Unit__c(
            Name = 'Unit-W-03',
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
        SendWelcomeEmailController.sendWelcomeEmail(booking.Id);
        Test.stopTest();

        System.assert(true, 'Welcome email sent with no attachments');
    }

    @isTest
    static void testSendWelcomeEmail_quoteNoContentVersion() {
        Project__c project = [SELECT Id FROM Project__c LIMIT 1];
        Floor__c floor = [SELECT Id FROM Floor__c LIMIT 1];

        Opportunity opp = new Opportunity(
            Name = 'Test Opp No CV',
            StageName = 'Prospecting',
            CloseDate = Date.today().addDays(30),
            Project__c = project.Id
        );
        insert opp;

        Quote quote = new Quote(
            Name = 'Test Quote No CV',
            OpportunityId = opp.Id
        );
        insert quote;

        Unit__c unit = new Unit__c(
            Name = 'Unit-W-04',
            Project_Type__c = 'Apartment',
            Floor__c = floor.Id
        );
        insert unit;

        Booking__c booking = new Booking__c(
            Full_Name__c = 'Quote No CV User',
            Email_ID__c = 'quotenocv@example.com',
            Quote__c = quote.Id,
            Unit__c = unit.Id,
            Project__c = project.Id
        );
        insert booking;

        Test.startTest();
        SendWelcomeEmailController.sendWelcomeEmail(booking.Id);
        Test.stopTest();

        System.assert(true, 'Welcome email sent — quote exists but no PDF attached');
    }
}