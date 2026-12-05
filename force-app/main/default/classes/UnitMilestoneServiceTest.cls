@isTest
private class UnitMilestoneServiceTest {

@isTest
static void testGenerateMilestones() {
    List<Project_Milestone_Rule__mdt> rules = [
        SELECT MasterLabel, Serial_No__c, Towards__c, Project_Type__c,
               Field_API_Name__c, Base_Field_API_Names__c
        FROM Project_Milestone_Rule__mdt
    ];

    String projType = rules.isEmpty() ? 'Apartment' : rules[0].Project_Type__c;

    // Build Project -> Block -> Floor -> Unit hierarchy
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

    List<Unit_Milestone__c> existing = new List<Unit_Milestone__c>();
    for (Project_Milestone_Rule__mdt r : rules) {
        if (r.Project_Type__c != projType) continue;
        existing.add(new Unit_Milestone__c(
            Unit__c = u.Id,
            Name = r.MasterLabel,
            Amount__c = 0,
            Before_Discount__c = 0,
            Serial_No__c = r.Serial_No__c,
            Due__c = 0
        ));
    }
    if (!existing.isEmpty()) insert existing;

    Test.startTest();
    UnitMilestoneService.generateMilestones(new List<Id>{ u.Id });
    Test.stopTest();

    List<Unit_Milestone__c> result = [
        SELECT Id, Name, Amount__c, Before_Discount__c, Category__c, Due__c, Serial_No__c
        FROM Unit_Milestone__c
        WHERE Unit__c = :u.Id
    ];
}

    @isTest
    static void testNullAndEmpty() {
        Test.startTest();
        UnitMilestoneService.generateMilestones(null);
        UnitMilestoneService.generateMilestones(new List<Id>());
        Test.stopTest();
    }
}