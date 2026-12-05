@IsTest
private class CreateSwapBookingTest { 

    @TestSetup
    static void setupData() {

        // --------------------------------
        // Project
        // --------------------------------
        Project__c project = new Project__c(
            Name = 'Test Project'
        );
        insert project;


        // --------------------------------
        // Block
        // --------------------------------
        Block__c block = new Block__c(
            Name = 'Test Block',
            Project__c = project.Id
        );
        insert block;


        // --------------------------------
        // Floor
        // --------------------------------
        Floor__c floor = new Floor__c(
            Name = 'Test Floor',
            Block__c = block.Id
        );
        insert floor;


        // --------------------------------
        // Old Unit
        // --------------------------------
        Unit__c oldUnit = new Unit__c(
            Name = 'Old Unit',
            Floor__c = floor.Id,
            Booking_Status__c = 'Booked'
        );
        insert oldUnit;


        // --------------------------------
        // Swap Unit
        // --------------------------------
        Unit__c swapUnit = new Unit__c(
            Name = 'Swap Unit',
            Floor__c = floor.Id,
            Booking_Status__c = 'Available'
        );
        insert swapUnit;


        // --------------------------------
        // Opportunity
        // --------------------------------
        Opportunity opp = new Opportunity(
            Name = 'Test Opportunity',
            StageName = 'Prospecting',
            CloseDate = Date.today().addDays(30),
            Project__c = project.Id
        );
        insert opp;


        // --------------------------------
        // Quote
        // --------------------------------
        Quote quote = new Quote(
            Name = 'Original Quote',
            OpportunityId = opp.Id,
            ExpirationDate = Date.today().addDays(30),
            Description = 'Original Quote',

            Project__c = project.Id,
            Block__c = block.Id,
            Floor__c = floor.Id,
            Unit__c = oldUnit.Id,

            Swap_Quote__c = false,

            Discount_Amount__c = 1000,
            Final_Amount_after_Discount__c = 9000,
            FINAL_PRICE__c = 10000,
            Discount_Price__c = 9000,
            Base_Price_per_SFT__c = 500
        );
        insert quote;


        // --------------------------------
        // Old Booking
        // --------------------------------
        Booking__c booking = new Booking__c(
            Opportunity__c = opp.Id,
            Quote__c = quote.Id,

            Project__c = project.Id,

            // Swap details
            Swap_Project__c = project.Id,
            Swap_Block__c = block.Id,
            Swap_Floor__c = floor.Id,
            Swap_Unit__c = swapUnit.Id,

            // Applicant details
            Full_Name__c = 'Test Applicant',
            Email_ID__c = 'test@example.com',
            Mobile_No__c = '9876543210',
            PAN__c = 'ABCDE1234F',

            // Address
            Full_Name_Correspondence__c = 'Test Applicant',
            Address_Line_1__c = 'Test Address',
            City_Town__c = 'Jaipur',
            District__c = 'Jaipur',
            State__c = 'Rajasthan',
            Country__c = 'India',
            PIN__c = '302001',

            // Stage
            Stage__c = 'Pre Booking Approval'
        );
        insert booking;


        // --------------------------------
        // Create File on Old Booking
        // --------------------------------
        ContentVersion cv = new ContentVersion(
            Title = 'Test Booking File',
            PathOnClient = 'TestBookingFile.txt',
            VersionData = Blob.valueOf('Test file content'),
            FirstPublishLocationId = booking.Id
        );
        insert cv;
    }


    // ============================================================
    // SUCCESSFUL BOOKING CREATION
    // ============================================================
    @IsTest
    static void testCreateBooking() {

        Booking__c oldBooking = [
            SELECT Id,
                   Opportunity__c,
                   Quote__c,
                   Swap_Project__c,
                   Swap_Block__c,
                   Swap_Floor__c,
                   Swap_Unit__c,
                   Full_Name__c,
                   Email_ID__c,
                   Mobile_No__c,
                   Project__c
            FROM Booking__c
            LIMIT 1
        ];

        Quote oldQuote = [
            SELECT Id,
                   Booking_Created__c
            FROM Quote
            WHERE Id = :oldBooking.Quote__c
            LIMIT 1
        ];


        // --------------------------------
        // Prepare Request
        // --------------------------------
        CreateSwapBooking.Request request =
            new CreateSwapBooking.Request();

        request.opportunityId = oldBooking.Opportunity__c;
        request.quoteId = oldBooking.Quote__c;


        Test.startTest();

        List<CreateSwapBooking.Response> responses =
            CreateSwapBooking.createBooking(
                new List<CreateSwapBooking.Request>{ request }
            );

        Test.stopTest();


        // --------------------------------
        // Verify Response
        // --------------------------------
        System.assertNotEquals(
            null,
            responses,
            'Response should not be null'
        );

        System.assertEquals(
            1,
            responses.size(),
            'One response should be returned'
        );

        System.assertNotEquals(
            null,
            responses[0].bookingId,
            'New Booking Id should be returned'
        );

        System.assertEquals(
            'Booking created successfully',
            responses[0].message,
            'Success message should be returned'
        );


        // --------------------------------
        // Verify New Booking
        // --------------------------------
        Booking__c newBooking = [
            SELECT Id,
                   Opportunity__c,
                   Quote__c,
                   OwnerId,
                   Stage__c,
                   Project__c,
                   Unit__c,
                   Floor__c,
                   Block_Wing_Tower__c,

                   Full_Name__c,
                   Email_ID__c,
                   Mobile_No__c,

                   Swap_Project__c,
                   Swap_Block__c,
                   Swap_Floor__c,
                   Swap_Unit__c
            FROM Booking__c
            WHERE Id = :responses[0].bookingId
            LIMIT 1
        ];


        // --------------------------------
        // Basic Mapping
        // --------------------------------
        System.assertEquals(
            oldBooking.Opportunity__c,
            newBooking.Opportunity__c,
            'Opportunity should be copied'
        );

        System.assertEquals(
            oldBooking.Quote__c,
            newBooking.Quote__c,
            'Quote should be mapped from request'
        );


        // --------------------------------
        // Stage
        // --------------------------------
        System.assertEquals(
            'Pre Booking Approval',
            newBooking.Stage__c,
            'Stage should be Pre Booking Approval'
        );


        // --------------------------------
        // Project / Unit / Floor / Block
        // --------------------------------
        System.assertEquals(
            oldBooking.Swap_Project__c,
            newBooking.Project__c,
            'Project should be copied from Swap Project'
        );

        System.assertEquals(
            oldBooking.Swap_Unit__c,
            newBooking.Unit__c,
            'Unit should be copied from Swap Unit'
        );

        System.assertEquals(
            'Test Floor',
            newBooking.Floor__c,
            'Floor name should be copied'
        );

        System.assertEquals(
            'Test Block',
            newBooking.Block_Wing_Tower__c,
            'Block name should be copied'
        );


        // --------------------------------
        // Applicant Details
        // --------------------------------
        System.assertEquals(
            oldBooking.Full_Name__c,
            newBooking.Full_Name__c,
            'Applicant name should be copied'
        );

        System.assertEquals(
            oldBooking.Email_ID__c,
            newBooking.Email_ID__c,
            'Applicant email should be copied'
        );

        System.assertEquals(
            oldBooking.Mobile_No__c,
            newBooking.Mobile_No__c,
            'Applicant mobile should be copied'
        );


        // --------------------------------
        // Verify Quote
        // --------------------------------
        Quote updatedQuote = [
            SELECT Id,
                   Booking_Created__c
            FROM Quote
            WHERE Id = :oldBooking.Quote__c
            LIMIT 1
        ];

        System.assertEquals(
            true,
            updatedQuote.Booking_Created__c,
            'Quote Booking_Created__c should be true'
        );


        // --------------------------------
        // Verify File Cloning
        // --------------------------------
        List<ContentDocumentLink> newFileLinks = [
            SELECT Id,
                   ContentDocumentId,
                   LinkedEntityId
            FROM ContentDocumentLink
            WHERE LinkedEntityId = :newBooking.Id
        ];

        System.assert(
            newFileLinks.size() > 0,
            'File should be cloned to the new Booking'
        );


        // --------------------------------
        // Verify cloned ContentVersion
        // --------------------------------
        Set<Id> newContentDocumentIds = new Set<Id>();

        for (ContentDocumentLink link : newFileLinks) {
            newContentDocumentIds.add(link.ContentDocumentId);
        }

        List<ContentVersion> clonedVersions = [
            SELECT Id,
                   Title,
                   PathOnClient,
                   Description
            FROM ContentVersion
            WHERE ContentDocumentId IN :newContentDocumentIds
        ];

        System.assert(
            clonedVersions.size() > 0,
            'Cloned ContentVersion should exist'
        );

        System.assertEquals(
            'Test Booking File',
            clonedVersions[0].Title,
            'Cloned file title should match original file'
        );
    }


    // ============================================================
    // NO BOOKING FOUND
    // ============================================================
    @IsTest
    static void testNoBookingFound() {
         
        Project__c pro=[select id from Project__c limit 1];
        
        // Create Opportunity without any Booking
        Opportunity opp = new Opportunity(
            Name = 'Opportunity Without Booking',
            StageName = 'Prospecting',
            CloseDate = Date.today().addDays(30),
            Project__c =pro.id
        );
        insert opp;


        CreateSwapBooking.Request request =
            new CreateSwapBooking.Request();

        request.opportunityId = opp.Id;
        request.quoteId = null;


        Test.startTest();

        List<CreateSwapBooking.Response> responses =
            CreateSwapBooking.createBooking(
                new List<CreateSwapBooking.Request>{ request }
            );

        Test.stopTest();


        // --------------------------------
        // Verify Response
        // --------------------------------
        System.assertEquals(
            1,
            responses.size(),
            'One response should be returned'
        );

        System.assertEquals(
            null,
            responses[0].bookingId,
            'Booking Id should be null'
        );

        System.assert(
            responses[0].message.contains('No Booking found'),
            'No Booking found message should be returned'
        );
    }


    // ============================================================
    // EMPTY REQUEST
    // ============================================================
    @IsTest
    static void testEmptyRequest() {

        Test.startTest();

        List<CreateSwapBooking.Response> responses =
            CreateSwapBooking.createBooking(
                new List<CreateSwapBooking.Request>()
            );

        Test.stopTest();


        System.assertNotEquals(
            null,
            responses,
            'Response should not be null'
        );

        System.assertEquals(
            0,
            responses.size(),
            'Empty request should return empty response'
        );
    }


    // ============================================================
    // NULL REQUEST LIST
    // ============================================================
    @IsTest
    static void testNullRequest() {

        Test.startTest();

        List<CreateSwapBooking.Response> responses =
            CreateSwapBooking.createBooking(null);

        Test.stopTest();


        System.assertNotEquals(
            null,
            responses,
            'Response should not be null'
        );

        System.assertEquals(
            0,
            responses.size(),
            'Null request should return empty response'
        );
    }
}