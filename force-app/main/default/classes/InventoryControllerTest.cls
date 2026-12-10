@isTest
private class InventoryControllerTest {

    // Test Data Setup
    @testSetup
    static void setupData() {

        // Project
        Project__c proj = new Project__c(
            Name = 'Test Project'
        );
        insert proj;

        // Block
        Block__c block = new Block__c(
            Name = 'Test Block',
            Project__c = proj.Id
        );
        insert block;

        // Floor
        Floor__c floor = new Floor__c(
            Name = 'Test Floor',
            Block__c = block.Id
        );
        insert floor;

      Unit__c unit = new Unit__c(
    Name = 'Unit 1',
    Floor__c = floor.Id,
    Booking_Status__c = 'Available',
    Facing__c = 'East',
    Site_Area__c = 1200,
    Unit_Type__c = '1 Bed'
);
insert unit;

        // Opportunity (add required fields if any exist)
        Opportunity opp = new Opportunity(
            Name = 'Test Opp',
            StageName = 'Prospecting',
            CloseDate = Date.today().addDays(30),
            Project__c = proj.Id
        );
        insert opp;
    }

    @isTest
    static void testGetProjects() {
        Test.startTest();
        List<Project__c> res = InventoryController.getProjects();
        Test.stopTest();

        System.assert(res.size() > 0);
    }

    @isTest
    static void testGetBlocks() {
        Project__c proj = [SELECT Id FROM Project__c LIMIT 1];

        Test.startTest();
        List<Block__c> res = InventoryController.getBlocks(proj.Id);
        Test.stopTest();

        System.assert(res.size() > 0);
    }

    @isTest
    static void testGetFloors() {
        Block__c block = [SELECT Id FROM Block__c LIMIT 1];

        Test.startTest();
        List<Floor__c> res = InventoryController.getFloors(block.Id);
        Test.stopTest();

        System.assert(res.size() > 0);
    }

    @isTest
    static void testGetUnitsByBlock() {
        Block__c block = [SELECT Id FROM Block__c LIMIT 1];

        Test.startTest();
        List<Unit__c> res = InventoryController.getUnitsByBlock(block.Id);
        Test.stopTest();

        System.assert(res.size() > 0);
    }

    @isTest
    static void testGetOpportunityProject() {
        Opportunity opp = [SELECT Id FROM Opportunity LIMIT 1];

        Test.startTest();
        Opportunity res = InventoryController.getOpportunityProject(opp.Id);
        Test.stopTest();

        System.assertNotEquals(null, res);
    }

    @isTest
    static void testAssignUnitToOpportunity() {
        Opportunity opp = [SELECT Id FROM Opportunity LIMIT 1];
        Project__c proj = [SELECT Id FROM Project__c LIMIT 1];
        Block__c block = [SELECT Id FROM Block__c LIMIT 1];
        Floor__c floor = [SELECT Id FROM Floor__c LIMIT 1];
        Unit__c unit = [SELECT Id FROM Unit__c LIMIT 1];

        Test.startTest();
        InventoryController.assignUnitToOpportunity(
            opp.Id,
            proj.Id,
            block.Id,
            floor.Id,
            unit.Id
        );
        Test.stopTest();

        Opportunity updatedOpp = [
            SELECT Project__c, Block__c, Floor__c, Unit__c
            FROM Opportunity
            WHERE Id = :opp.Id
        ];

        System.assertEquals(unit.Id, updatedOpp.Unit__c);
    }
}