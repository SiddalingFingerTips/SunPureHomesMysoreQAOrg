@isTest
private class BookingMilestoneServiceTest {

    @isTest
    static void testGenerateMilestones() {
        List<Project_Milestone_Rule__mdt> rules = [
            SELECT MasterLabel, Serial_No__c, Towards__c, Project_Type__c,
                   Field_API_Name__c, Base_Field_API_Names__c, Percentage__c
            FROM Project_Milestone_Rule__mdt
        ];

        String projType = rules.isEmpty() ? 'Apartment' : rules[0].Project_Type__c;

        // Build Project -> Block -> Floor -> Unit -> Booking hierarchy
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

        // Project_Milestone__c records are required by BookingMilestoneService -
        // it skips units whose Project has none, and only processes rules
        // whose MasterLabel matches an existing Project_Milestone__c Name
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

        Booking__c bk = new Booking__c(Unit__c = u.Id);
        insert bk;

        // Pre-insert one existing Booking_Milestone__c to hit the update branch
        List<Booking_Milestone__c> existing = new List<Booking_Milestone__c>();
        for (Project_Milestone_Rule__mdt r : rules) {
            if (r.Project_Type__c != projType) continue;
            existing.add(new Booking_Milestone__c(
                Booking__c = bk.Id,
                Name = r.MasterLabel,
                Amount__c = 0,
                Amount_with_Interest__c = 0,
                S_No__c = r.Serial_No__c
            ));
            break; // only need one to cover the "already exists" branch
        }
        if (!existing.isEmpty()) insert existing;

        Test.startTest();
        BookingMilestoneService.generateMilestones(new List<Id>{ bk.Id });
        Test.stopTest();

        List<Booking_Milestone__c> result = [
            SELECT Id, Name, Amount__c, Amount_with_Interest__c, S_No__c
            FROM Booking_Milestone__c
            WHERE Booking__c = :bk.Id
        ];
    }

    @isTest
    static void testBookingWithoutUnit() {
        // Booking with no Unit__c -> unitIds stays empty -> early return, no error
        Booking__c bk = new Booking__c();
        insert bk;

        Test.startTest();
        BookingMilestoneService.generateMilestones(new List<Id>{ bk.Id });
        Test.stopTest();

        List<Booking_Milestone__c> result = [
            SELECT Id FROM Booking_Milestone__c WHERE Booking__c = :bk.Id
        ];
        System.assertEquals(0, result.size(), 'No milestones should be created for a booking without a Unit.');
    }

    @isTest
    static void testUnitWithoutProjectMilestones() {
        // Unit whose Project has no Project_Milestone__c records -> service should skip (continue) with no error
        Project__c proj = new Project__c(Name = 'No Milestone Project');
        insert proj;

        Block__c blk = new Block__c(Name = 'Block', Project__c = proj.Id);
        insert blk;

        Floor__c flr = new Floor__c(Name = 'Floor', Block__c = blk.Id);
        insert flr;

        Unit__c u = new Unit__c(Project_Type__c = 'Apartment', Floor__c = flr.Id);
        insert u;

        Booking__c bk = new Booking__c(Unit__c = u.Id);
        insert bk;

        Test.startTest();
        BookingMilestoneService.generateMilestones(new List<Id>{ bk.Id });
        Test.stopTest();

        List<Booking_Milestone__c> result = [
            SELECT Id FROM Booking_Milestone__c WHERE Booking__c = :bk.Id
        ];
        System.assertEquals(0, result.size(), 'No milestones should be created when Project has no Project_Milestone__c records.');
    }

    @isTest
    static void testNullAndEmpty() {
        Test.startTest();
        BookingMilestoneService.generateMilestones(null);
        BookingMilestoneService.generateMilestones(new List<Id>());
        Test.stopTest();
    }
}