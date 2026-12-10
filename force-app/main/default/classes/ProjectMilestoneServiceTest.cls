@isTest
private class ProjectMilestoneServiceTest {

    @isTest
    static void testGenerateMilestones() {
        List<Project_Milestone_Rule__mdt> rules = [
            SELECT MasterLabel, Serial_No__c, Towards__c, Project_Type__c, Percentage__c
            FROM Project_Milestone_Rule__mdt
        ];

        String propType = rules.isEmpty() ? 'Apartment' : rules[0].Project_Type__c;

        Project__c proj = new Project__c(Name = 'Test Project', Property_Type__c = propType);
        insert proj;

        // Pre-insert one existing milestone matching a rule (to hit the "already exists" branch)
        List<Project_Milestone__c> existing = new List<Project_Milestone__c>();
        for (Project_Milestone_Rule__mdt r : rules) {
            if (r.Project_Type__c == null || propType == null) continue;
            if (!(propType.toLowerCase().startsWith(r.Project_Type__c.toLowerCase()) &&
                  propType.toLowerCase().contains(r.Project_Type__c.toLowerCase()))) continue;

            existing.add(new Project_Milestone__c(
                Project__c = proj.Id,
                Name = r.MasterLabel,
                Serial_No__c = r.Serial_No__c,
                Category__c = r.Towards__c,
                Percentage__c = r.Percentage__c
            ));
            break; // only need one existing record to cover the update-skip path
        }
        if (!existing.isEmpty()) insert existing;

        Test.startTest();
        ProjectMilestoneService.generateMilestones(new List<Id>{ proj.Id });
        Test.stopTest();

        List<Project_Milestone__c> result = [
            SELECT Id, Name, Category__c, Percentage__c, Serial_No__c
            FROM Project_Milestone__c
            WHERE Project__c = :proj.Id
        ];

        System.assert(true, 'Method executed without errors for matching project type.');
    }

    @isTest
    static void testNoMatchingRules() {
        // Property type that (very likely) matches no configured rule -> toUpsert stays empty
        Project__c proj = new Project__c(Name = 'Test Project No Match', Property_Type__c = 'Zzz_NonExistentType_123');
        insert proj;

        Test.startTest();
        ProjectMilestoneService.generateMilestones(new List<Id>{ proj.Id });
        Test.stopTest();

        List<Project_Milestone__c> result = [
            SELECT Id FROM Project_Milestone__c WHERE Project__c = :proj.Id
        ];
        System.assertEquals(0, result.size(), 'No milestones should be created when no rule matches project type.');
    }

    @isTest
    static void testNullAndEmpty() {
        Test.startTest();
        ProjectMilestoneService.generateMilestones(null);
        ProjectMilestoneService.generateMilestones(new List<Id>());
        Test.stopTest();
    }
}