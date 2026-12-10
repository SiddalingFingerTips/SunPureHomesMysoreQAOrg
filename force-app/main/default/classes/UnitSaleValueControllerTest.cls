@isTest
private class UnitSaleValueControllerTest {

    @isTest
    static void testController() {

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
        // actually returns Plot / Construction rows for this unit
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

        // NOTE: No Unit_Milestone__c records are inserted for this unit,
        // so the controller falls through to the MilestoneService preview
        // (plotMilestonesProject / constructionMilestonesProject),
        // and hasUnitMilestones should be false.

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
        UnitSaleValueController ctrl = new UnitSaleValueController(sc);
        Test.stopTest();

        System.assertNotEquals(null, ctrl.quoteRec);
        System.assertNotEquals(null, ctrl.unitRec);
        System.assertEquals(unit.Id, ctrl.unitRec.Id);

        // Since no Unit_Milestone__c records exist, controller should have
        // fallen back to the MilestoneService preview data
        System.assertEquals(false, ctrl.hasUnitMilestones);
        System.assertEquals(0, ctrl.plotMilestonesUnit.size());
        System.assertEquals(0, ctrl.constructionMilestonesUnit.size());

        // Partitioning + running-total invariants (Project/preview branch)
        Decimal expectedPlotTotal = 0;
        for (MilestoneService.UnitMilestoneWrapper w : ctrl.plotMilestonesProject) {
            System.assertEquals('Plot', w.category);
            expectedPlotTotal += (w.amount == null ? 0 : w.amount);
        }
        System.assertEquals(expectedPlotTotal, ctrl.totalTowardPlot);

        Decimal expectedConstructionTotal = 0;
        for (MilestoneService.UnitMilestoneWrapper w : ctrl.constructionMilestonesProject) {
            System.assertEquals('Construction', w.category);
            expectedConstructionTotal += (w.amount == null ? 0 : w.amount);
        }
        System.assertEquals(expectedConstructionTotal, ctrl.totalTowardConstruction);
    }

    @isTest
    static void testUnitMilestones() {
        // Same setup as testController, but this time we insert actual
        // Unit_Milestone__c records so the controller should use the
        // "Unit" branch (plotMilestonesUnit / constructionMilestonesUnit)
        // instead of falling back to the preview.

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

        Unit__c unit = new Unit__c(Name = 'Unit 201', Project_Type__c = projType, Floor__c = flr.Id);
        insert unit;

        List<Unit_Milestone__c> unitMilestones = new List<Unit_Milestone__c>{
            new Unit_Milestone__c(
                Unit__c = unit.Id,
                Name = 'On Booking',
                Category__c = 'Plot',
                Due__c = 0.10,
                Amount__c = 100000,
                Serial_No__c = 1
            ),
            new Unit_Milestone__c(
                Unit__c = unit.Id,
                Name = 'On Foundation',
                Category__c = 'Construction',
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
        UnitSaleValueController ctrl = new UnitSaleValueController(sc);
        Test.stopTest();

        System.assertEquals(true, ctrl.hasUnitMilestones);
        System.assertEquals(1, ctrl.plotMilestonesUnit.size());
        System.assertEquals(1, ctrl.constructionMilestonesUnit.size());
        System.assertEquals(0, ctrl.plotMilestonesProject.size());
        System.assertEquals(0, ctrl.constructionMilestonesProject.size());

        System.assertEquals('On Booking', ctrl.plotMilestonesUnit[0].name);
        System.assertEquals(10, ctrl.plotMilestonesUnit[0].duePercent);
        System.assertEquals(100000, ctrl.plotMilestonesUnit[0].amount);
        System.assertEquals(100000, ctrl.totalTowardPlot);

        System.assertEquals('On Foundation', ctrl.constructionMilestonesUnit[0].name);
        System.assertEquals(20, ctrl.constructionMilestonesUnit[0].duePercent);
        System.assertEquals(200000, ctrl.constructionMilestonesUnit[0].amount);
        System.assertEquals(200000, ctrl.totalTowardConstruction);
    }

    @isTest
    static void testNoUnit() {
        // Quote WITHOUT Unit__c -> early return right after quoteRec re-query,
        // unitRec / all milestone lists / totals stay at their default
        // (null) since init block after "if (quoteRec.Unit__c == null) return;"
        // never runs
        Project__c proj = new Project__c(Name = 'Test Project 2');
        insert proj;

        Account acc = new Account(Name = 'A');
        insert acc;

        Opportunity opp = new Opportunity(
            Name = 'O',
            StageName = 'Prospecting',
            CloseDate = Date.today(),
            AccountId = acc.Id,
            Project__c = proj.Id
        );
        insert opp;

        Quote q = new Quote(
            Name = 'Q2',
            Status = 'Draft',
            OpportunityId = opp.Id,
            Project__c = proj.Id
        );
        insert q;

        Test.startTest();
        ApexPages.StandardController sc = new ApexPages.StandardController(q);
        UnitSaleValueController ctrl = new UnitSaleValueController(sc);
        Test.stopTest();

        System.assertNotEquals(null, ctrl.quoteRec);
        System.assertEquals(null, ctrl.quoteRec.Unit__c);
        System.assertEquals(null, ctrl.unitRec);
        System.assertEquals(null, ctrl.plotMilestonesUnit);
        System.assertEquals(null, ctrl.constructionMilestonesUnit);
        System.assertEquals(null, ctrl.plotMilestonesProject);
        System.assertEquals(null, ctrl.constructionMilestonesProject);
    }

    @isTest
    static void testNullQuoteId() {
        // stdController.getRecord() on an unsaved Quote -> quoteRec.Id == null
        // -> constructor returns immediately before the requery
        Test.startTest();
        ApexPages.StandardController sc = new ApexPages.StandardController(new Quote());
        UnitSaleValueController ctrl = new UnitSaleValueController(sc);
        Test.stopTest();

        System.assertNotEquals(null, ctrl.quoteRec);
        System.assertEquals(null, ctrl.quoteRec.Id);
        System.assertEquals(null, ctrl.unitRec);
        System.assertEquals(null, ctrl.plotMilestonesUnit);
        System.assertEquals(null, ctrl.plotMilestonesProject);
    }
}