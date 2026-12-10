@isTest
private class CurveQuotePriceListControllerTest {

    @isTest
    static void testControllerWithUnit() {

        List<Project_Milestone_Rule__mdt> rules = [
            SELECT MasterLabel, Serial_No__c, Towards__c, Project_Type__c,
                   Field_API_Name__c, Base_Field_API_Names__c, Percentage__c
            FROM Project_Milestone_Rule__mdt
        ];

        String projType = rules.isEmpty() ? 'Apartment' : rules[0].Project_Type__c;

        // Project -> Block -> Floor -> Unit
        Project__c proj = new Project__c(Name = 'Test Project');
        insert proj;

        Block__c blk = new Block__c(Name = 'Block A', Project__c = proj.Id);
        insert blk;

        Floor__c flr = new Floor__c(Name = '1st Floor', Block__c = blk.Id);
        insert flr;

        Unit__c unit = new Unit__c(Name = 'Unit 101', Project_Type__c = projType, Floor__c = flr.Id);

        Set<String> baseFields = new Set<String>();
        for (Project_Milestone_Rule__mdt r : rules) {
            if (r.Project_Type__c != projType) continue;
            if (String.isNotBlank(r.Field_API_Name__c)) {
                baseFields.add(r.Field_API_Name__c.trim());
            }
            if (String.isNotBlank(r.Base_Field_API_Names__c)) {
                for (String f : r.Base_Field_API_Names__c.split(',')) {
                    if (String.isNotBlank(f)) baseFields.add(f.trim());
                }
            }
        }

        Map<String, Schema.SObjectField> unitFields =
            Unit__c.SObjectType.getDescribe().fields.getMap();

        for (String f : baseFields) {
            String key = f.toLowerCase();
            if (unitFields.containsKey(key) &&
                unitFields.get(key).getDescribe().isUpdateable()) {
                Schema.DisplayType t = unitFields.get(key).getDescribe().getType();
                if (t == Schema.DisplayType.CURRENCY ||
                    t == Schema.DisplayType.DOUBLE ||
                    t == Schema.DisplayType.PERCENT) {
                    unit.put(f, 1000000);
                }
            }
        }
        insert unit;

        // Project_Milestone__c required so MilestoneService.getUnitMilestonePreview
        // actually returns rows for this unit's project/type
        List<Project_Milestone__c> projectMilestones = new List<Project_Milestone__c>();
        for (Project_Milestone_Rule__mdt r : rules) {
            if (r.Project_Type__c != projType) continue;
            projectMilestones.add(new Project_Milestone__c(
                Project__c = proj.Id,
                Name = r.MasterLabel,
                Serial_No__c = r.Serial_No__c,
                Category__c = r.Towards__c,
                Percentage__c = r.Percentage__c
            ));
        }
        if (!projectMilestones.isEmpty()) insert projectMilestones;

        // NOTE: No Unit_Milestone__c records inserted for this unit, so the
        // controller should fall back to the MilestoneService preview
        // (milestonesProject), and hasUnitMilestones should be false.

        Account acc = new Account(Name = 'Test Account');
        insert acc;

        Opportunity opp = new Opportunity(
            Name = 'Test Opp',
            StageName = 'Prospecting',
            CloseDate = Date.today().addDays(10),
            AccountId = acc.Id,
            Project__c = proj.Id
        );
        insert opp;

        Quote q = new Quote(
            Name = 'Test Quote',
            Status = 'Draft',
            OpportunityId = opp.Id,
            Project__c = proj.Id,
            Unit__c = unit.Id
        );
        insert q;

        Test.startTest();
        ApexPages.StandardController sc = new ApexPages.StandardController(q);
        CurveQuotePriceListController ctrl = new CurveQuotePriceListController(sc);
        Test.stopTest();

        System.assertNotEquals(null, ctrl.quoteRec);
        System.assertNotEquals(null, ctrl.unitRec);
        System.assertEquals(unit.Id, ctrl.unitRec.Id);

        // No Unit_Milestone__c records exist, so controller falls back to preview
        System.assertEquals(false, ctrl.hasUnitMilestones);
        System.assertEquals(0, ctrl.milestonesUnit.size());
        System.assertNotEquals(null, ctrl.milestonesProject);

        // Sort-order invariant from MilestoneService (ascending Serial_No__c)
        for (Integer i = 0; i < ctrl.milestonesProject.size() - 1; i++) {
            System.assert(
                ctrl.milestonesProject[i].serialNo <= ctrl.milestonesProject[i + 1].serialNo,
                'Milestones should be sorted ascending by serialNo.'
            );
        }
    }

    @isTest
    static void testControllerWithUnitMilestones() {
        // Same setup as testControllerWithUnit, but this time actual
        // Unit_Milestone__c records exist, so the controller should use
        // the "Unit" branch (milestonesUnit) instead of falling back
        // to the preview.

        List<Project_Milestone_Rule__mdt> rules = [
            SELECT MasterLabel, Serial_No__c, Towards__c, Project_Type__c,
                   Field_API_Name__c, Base_Field_API_Names__c, Percentage__c
            FROM Project_Milestone_Rule__mdt
        ];

        String projType = rules.isEmpty() ? 'Apartment' : rules[0].Project_Type__c;

        Project__c proj = new Project__c(Name = 'Test Project UM');
        insert proj;

        Block__c blk = new Block__c(Name = 'Block A', Project__c = proj.Id);
        insert blk;

        Floor__c flr = new Floor__c(Name = '1st Floor', Block__c = blk.Id);
        insert flr;

        Unit__c unit = new Unit__c(Name = 'Unit 202', Project_Type__c = projType, Floor__c = flr.Id);
        insert unit;

        List<Unit_Milestone__c> unitMilestones = new List<Unit_Milestone__c>{
            new Unit_Milestone__c(
                Unit__c = unit.Id,
                Name = 'On Booking',
                Due__c = 0.10,
                Amount__c = 100000,
                Serial_No__c = 1
            ),
            new Unit_Milestone__c(
                Unit__c = unit.Id,
                Name = 'On Execution',
                Due__c = 0.20,
                Amount__c = 200000,
                Serial_No__c = 2
            )
        };
        insert unitMilestones;

        Account acc = new Account(Name = 'Test Account UM');
        insert acc;

        Opportunity opp = new Opportunity(
            Name = 'Test Opp UM',
            StageName = 'Prospecting',
            CloseDate = Date.today().addDays(10),
            AccountId = acc.Id,
            Project__c = proj.Id
        );
        insert opp;

        Quote q = new Quote(
            Name = 'Test Quote UM',
            Status = 'Draft',
            OpportunityId = opp.Id,
            Project__c = proj.Id,
            Unit__c = unit.Id
        );
        insert q;

        Test.startTest();
        ApexPages.StandardController sc = new ApexPages.StandardController(q);
        CurveQuotePriceListController ctrl = new CurveQuotePriceListController(sc);
        Test.stopTest();

        System.assertEquals(true, ctrl.hasUnitMilestones);
        System.assertEquals(2, ctrl.milestonesUnit.size());
        System.assertEquals(0, ctrl.milestonesProject.size());

        System.assertEquals('On Booking', ctrl.milestonesUnit[0].Name);
        System.assertEquals(100000, ctrl.milestonesUnit[0].Amount__c);
        System.assertEquals('On Execution', ctrl.milestonesUnit[1].Name);
        System.assertEquals(200000, ctrl.milestonesUnit[1].Amount__c);
    }

    @isTest
    static void testControllerWithoutUnit() {
        Project__c proj = new Project__c(Name = 'Test Project 2');
        insert proj;

        Account acc = new Account(Name = 'Test Account 2');
        insert acc;

        Opportunity opp = new Opportunity(
            Name = 'Test Opp 2',
            StageName = 'Prospecting',
            CloseDate = Date.today().addDays(10),
            AccountId = acc.Id,
            Project__c = proj.Id
        );
        insert opp;

        // Quote WITHOUT Unit__c
        Quote q = new Quote(
            Name = 'Test Quote 2',
            Status = 'Draft',
            OpportunityId = opp.Id,
            Project__c = proj.Id
        );
        insert q;

        Test.startTest();
        ApexPages.StandardController sc = new ApexPages.StandardController(q);
        CurveQuotePriceListController ctrl = new CurveQuotePriceListController(sc);
        Test.stopTest();

        System.assertNotEquals(null, ctrl.quoteRec);
        System.assertEquals(null, ctrl.quoteRec.Unit__c);
        System.assertEquals(0, ctrl.milestonesUnit.size());
        System.assertEquals(0, ctrl.milestonesProject.size());
        System.assertEquals(false, ctrl.hasUnitMilestones);
    }

    @isTest
    static void testControllerWithNullId() {
        // Unsaved Quote -> stdController.getId() returns null -> constructor
        // returns immediately before initData(), leaving default empty state
        Test.startTest();
        ApexPages.StandardController sc = new ApexPages.StandardController(new Quote());
        CurveQuotePriceListController ctrl = new CurveQuotePriceListController(sc);
        Test.stopTest();

        System.assertNotEquals(null, ctrl.quoteRec);
        System.assertEquals(null, ctrl.quoteRec.Id);
        System.assertNotEquals(null, ctrl.unitRec);
        System.assertNotEquals(null, ctrl.milestonesUnit);
        System.assertNotEquals(null, ctrl.milestonesProject);
        System.assertEquals(0, ctrl.milestonesUnit.size());
        System.assertEquals(0, ctrl.milestonesProject.size());
        System.assertEquals(false, ctrl.hasUnitMilestones);
    }

    @isTest
    static void testControllerWithQuoteNotFound() {
        // Non-null but non-existent quoteId -> quotes.isEmpty() -> return
        // before quoteRec gets overwritten (distinct from the null-id early return)
        Account acc = new Account(Name = 'Test Account 3');
        insert acc;

        Project__c proj = new Project__c(Name = 'Test Project 3');
        insert proj;

        Opportunity opp = new Opportunity(
            Name = 'Test Opp 3',
            StageName = 'Prospecting',
            CloseDate = Date.today().addDays(10),
            AccountId = acc.Id,
            Project__c = proj.Id
        );
        insert opp;

        Quote q = new Quote(
            Name = 'Test Quote 3',
            Status = 'Draft',
            OpportunityId = opp.Id,
            Project__c = proj.Id
        );
        insert q;
        delete q;

        Test.startTest();
        ApexPages.StandardController sc = new ApexPages.StandardController(q);
        CurveQuotePriceListController ctrl = new CurveQuotePriceListController(sc);
        Test.stopTest();

        System.assertNotEquals(null, ctrl.quoteRec);
        System.assertEquals(null, ctrl.quoteRec.Id);
        System.assertEquals(0, ctrl.milestonesUnit.size());
        System.assertEquals(0, ctrl.milestonesProject.size());
    }
}