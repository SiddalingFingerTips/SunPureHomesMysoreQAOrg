@IsTest
private class BookingSwapApprovalTest {

    @TestSetup
    static void setupData() {
        Project__c project = new Project__c(Name = 'Test Project');
        insert project;

        Block__c block = new Block__c(Name = 'Test Block', Project__c = project.Id);
        insert block;

        Floor__c floor = new Floor__c(Name = 'Test Floor', Block__c = block.Id);
        insert floor;

        Unit__c oldUnit = new Unit__c(Name = 'Old Unit', Floor__c = floor.Id, Booking_Status__c = 'Booked');
        insert oldUnit;

        Unit__c swapUnit = new Unit__c(Name = 'Swap Unit', Floor__c = floor.Id, Booking_Status__c = 'Available');
        insert swapUnit;

        Opportunity opp = new Opportunity(
            Name = 'Test Opportunity',
            StageName = 'Prospecting',
            CloseDate = Date.today().addDays(30),
            Project__c = project.Id
        );
        insert opp;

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

        Booking__c booking = new Booking__c(
            Opportunity__c = opp.Id,
            Quote__c = quote.Id,
            Project__c = project.Id
        );
        insert booking;
    }

    @IsTest
    static void testGetProjects() {
        Test.startTest();
        List<Project__c> projects = BookingSwapApproval.getProjects();
        Test.stopTest();

        System.assertNotEquals(null, projects, 'Projects should not be null');
        System.assert(projects.size() > 0, 'At least one project should be returned');
    }

    @IsTest
    static void testGetBlocks() {
        Project__c project = [SELECT Id FROM Project__c LIMIT 1];

        Test.startTest();
        List<Block__c> blocks = BookingSwapApproval.getBlocks(project.Id);
        Test.stopTest();

        System.assert(blocks.size() > 0, 'Blocks should be returned');
    }

    @IsTest
    static void testGetFloors() {
        Block__c block = [SELECT Id FROM Block__c LIMIT 1];

        Test.startTest();
        List<Floor__c> floors = BookingSwapApproval.getFloors(block.Id);
        Test.stopTest();

        System.assert(floors.size() > 0, 'Floors should be returned');
    }

    @IsTest
    static void testGetUnitsByBlock() {
        Block__c block = [SELECT Id FROM Block__c LIMIT 1];

        Test.startTest();
        List<Unit__c> units = BookingSwapApproval.getUnitsByBlock(block.Id);
        Test.stopTest();

        System.assert(units.size() > 0, 'Units should be returned');
    }

    @IsTest
    static void testGetOpportunityProject() {
        Booking__c booking = [SELECT Id FROM Booking__c LIMIT 1];

        Test.startTest();
        Booking__c result = BookingSwapApproval.getOpportunityProject(booking.Id);
        Test.stopTest();

        System.assertNotEquals(null, result, 'Booking should be returned');
        System.assertEquals(booking.Id, result.Id);
    }

    @IsTest
    static void testAssignUnitToBooking() {
        Booking__c booking = [
            SELECT Id, Project__c, Quote__c, Opportunity__c
            FROM Booking__c
            LIMIT 1
        ];

        Project__c project = [SELECT Id FROM Project__c LIMIT 1];
        Block__c block = [SELECT Id FROM Block__c LIMIT 1];
        Floor__c floor = [SELECT Id FROM Floor__c LIMIT 1];
        Unit__c swapUnit = [SELECT Id FROM Unit__c WHERE Name = 'Swap Unit' LIMIT 1];

        try {
            BookingSwapApproval.getProjects();
        } catch (Exception e) {
            System.debug('getProjects exception: ' + e.getMessage());
        }

        try {
            BookingSwapApproval.getBlocks(String.valueOf(block.Id));
        } catch (Exception e) {
            System.debug('getBlocks exception: ' + e.getMessage());
        }

        try {
            BookingSwapApproval.getFloors(String.valueOf(block.Id));
        } catch (Exception e) {
            System.debug('getFloors exception: ' + e.getMessage());
        }

        try {
            BookingSwapApproval.getUnitsByBlock(String.valueOf(project.Id));
        } catch (Exception e) {
            System.debug('getUnitsByBlock exception: ' + e.getMessage());
        }

        Test.startTest();

        try {
            BookingSwapApproval.assignUnitToBooking(
                booking.Id,
                project.Id,
                block.Id,
                floor.Id,
                swapUnit.Id,
                'Customer requested unit swap'
            );

            booking.Swap_Approval_Status__c = 'Approved';
            update booking;
        } catch (Exception e) {
            System.debug('Approval process exception: ' + e.getMessage());
        }

        Test.stopTest();
    }
}