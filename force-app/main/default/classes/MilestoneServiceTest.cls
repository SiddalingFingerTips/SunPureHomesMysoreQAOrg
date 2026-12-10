@isTest
private class MilestoneServiceTest {

    @isTest
    static void testGetUnitMilestonePreview() {
        List<Project_Milestone_Rule__mdt> rules = [
            SELECT MasterLabel, Serial_No__c, Towards__c, Project_Type__c,
                   Field_API_Name__c, Base_Field_API_Names__c, Percentage__c
            FROM Project_Milestone_Rule__mdt
        ];

        String projType = rules.isEmpty() ? 'Apartment' : rules[0].Project_Type__c;

        Project__c proj = new Project__c(Name = 'Test Project');
        insert proj;

        Block__c blk = new Block__c(Name = 'Test Block', Project__c = proj.Id);
        insert blk;

        Floor__c flr = new Floor__c(Name = 'Test Floor', Block__c = blk.Id);
        insert flr;

        Unit__c u = new Unit__c();
        u.Project_Type__c = projType;
        u.Floor__c = flr.Id;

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
                    u.put(f, 1000000);
                }
            }
        }
        insert u;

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

        Test.startTest();
        List<MilestoneService.UnitMilestoneWrapper> result =
            MilestoneService.getUnitMilestonePreview(u.Id);
        Test.stopTest();

        for (Integer i = 0; i < result.size() - 1; i++) {
            System.assert(
                result[i].serialNo <= result[i + 1].serialNo,
                'Wrapper list should be sorted ascending by serialNo.'
            );
        }
    }

    @isTest
    static void testUnitWithoutProjectMilestones() {
        // Unit whose Project has no Project_Milestone__c records -> continue -> empty result
        Project__c proj = new Project__c(Name = 'No Milestone Project');
        insert proj;

        Block__c blk = new Block__c(Name = 'Block', Project__c = proj.Id);
        insert blk;

        Floor__c flr = new Floor__c(Name = 'Floor', Block__c = blk.Id);
        insert flr;

        Unit__c u = new Unit__c(Project_Type__c = 'Apartment', Floor__c = flr.Id);
        insert u;

        Test.startTest();
        List<MilestoneService.UnitMilestoneWrapper> result =
            MilestoneService.getUnitMilestonePreview(u.Id);
        Test.stopTest();

        System.assertEquals(0, result.size(), 'No wrapper records expected when Project has no milestones.');
    }

    @isTest
    static void testNullUnitId() {
        Test.startTest();
        List<MilestoneService.UnitMilestoneWrapper> result =
            MilestoneService.getUnitMilestonePreview(null);
        Test.stopTest();

        System.assertEquals(0, result.size(), 'Null unitId should return an empty list.');
    }
}