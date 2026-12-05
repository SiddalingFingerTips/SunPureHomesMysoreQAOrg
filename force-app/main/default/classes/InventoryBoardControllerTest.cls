@isTest
private class InventoryBoardControllerTest {

    @testSetup
    static void setupData() {
        Project__c proj = new Project__c(Name = 'Inventory Board Project');
        insert proj;
        Block__c block = new Block__c(Name = 'Block A', Project__c = proj.Id);
        insert block;
        Floor__c floor = new Floor__c(Name = 'Ground', Block__c = block.Id);
        insert floor;
        insert new List<Unit__c>{
            new Unit__c(Name = '1', Floor__c = floor.Id, Booking_Status__c = Label.Inventory_Available_Status, Facing__c = 'East', Site_Area__c = 1200),
            new Unit__c(Name = '2', Floor__c = floor.Id, Booking_Status__c = Label.Inventory_Available_Status),
            new Unit__c(Name = '3', Floor__c = floor.Id, Booking_Status__c = Label.Inventory_Booked_Status)
        };
    }

    @isTest
    static void boardCountsUnitsPerProject() {
        Id pid = [SELECT Id FROM Project__c WHERE Name = 'Inventory Board Project'].Id;
        Test.startTest();
        InventoryBoardController.Board b = InventoryBoardController.getBoard();
        Test.stopTest();

        System.assert(!b.statuses.isEmpty(), 'statuses come from the picklist');
        InventoryBoardController.ProjectCard card;
        for (InventoryBoardController.ProjectCard c : b.projects) if (c.id == pid) card = c;
        System.assertNotEquals(null, card);
        System.assertEquals(3, card.total);
        System.assertEquals(2, card.available);
        System.assertEquals(1, card.booked);
        System.assertEquals('Inventory Board Project', card.name);
    }

    @isTest
    static void unitsCarryBlockFloorAndCardDetails() {
        Id pid = [SELECT Id FROM Project__c WHERE Name = 'Inventory Board Project'].Id;
        Test.startTest();
        List<InventoryBoardController.UnitRow> rows = InventoryBoardController.getUnits(pid);
        Test.stopTest();

        System.assertEquals(3, rows.size());
        InventoryBoardController.UnitRow first = rows[0];
        System.assertEquals('1', first.name);
        System.assertEquals('Block A', first.block);
        System.assertEquals('Ground', first.floor);
        System.assertEquals(Label.Inventory_Available_Status, first.status);
        Boolean facingShown = false;
        for (InventoryBoardController.Detail d : first.details) if (d.value == 'East') facingShown = true;
        System.assert(facingShown, 'field set values are on the card');
        System.assert(rows[1].details.isEmpty() || rows[1].details.size() < first.details.size(), 'empty values skipped');
    }

    @isTest
    static void priceFieldFollowsPropertyType() {
        List<Unit_Price_Setting__mdt> settings = Unit_Price_Setting__mdt.getAll().values();
        if (settings.isEmpty()) return; // nothing configured in this org
        Unit_Price_Setting__mdt s = settings[0];
        // the project type may be longer than the setting ("Plotted Development" -> "Plot")
        System.assertEquals(s.Id, InventoryBoardController.settingFor(s.Property_Type__c + ' Development', settings).Id);
        System.assertEquals(null, InventoryBoardController.settingFor(null, settings));
        System.assertEquals(null, InventoryBoardController.settingFor('zz-no-such-type', settings));

        // a unit of that type shows the configured price field, marked as the price
        Floor__c floor = [SELECT Id FROM Floor__c LIMIT 1];
        Unit__c u = new Unit__c(Name = '9', Floor__c = floor.Id, Booking_Status__c = Label.Inventory_Available_Status);
        Schema.DescribeFieldResult typeField = Unit__c.Project_Type__c.getDescribe();
        for (Schema.PicklistEntry e : typeField.getPicklistValues()) {
            if (e.getValue().toLowerCase().startsWith(s.Property_Type__c.toLowerCase())) u.Project_Type__c = e.getValue();
        }
        if (u.Project_Type__c == null) return;
        insert u;
        Id pid = [SELECT Id FROM Project__c WHERE Name = 'Inventory Board Project'].Id;
        for (InventoryBoardController.UnitRow r : InventoryBoardController.getUnits(pid)) {
            if (r.id != u.Id) continue;
            System.assertEquals(u.Project_Type__c, r.propertyType);
            for (InventoryBoardController.Detail d : r.details) {
                if (d.isPrice) System.assertEquals(Schema.SObjectType.Unit__c.fields.getMap().get(s.Price_Field__c).getDescribe().getLabel(), d.label);
            }
        }
    }
}