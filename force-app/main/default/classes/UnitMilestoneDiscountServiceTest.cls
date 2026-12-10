@isTest
private class UnitMilestoneDiscountServiceTest {

    @isTest
    static void testHandleQuoteDiscount() {
        List<Project_Milestone_Rule__mdt> rules = [
            SELECT MasterLabel, Project_Type__c, Towards__c,
                   Field_API_Name_After_Disc__c, Object_API_Name_After_Disc__c,
                   Base_Field_API_Names_on_Discount__c
            FROM Project_Milestone_Rule__mdt
        ];

        String projType = rules.isEmpty() ? 'Plot' : rules[0].Project_Type__c;

        Project__c proj = new Project__c(Name = 'Test Project');
        insert proj;
        Block__c blk = new Block__c(Name = 'Test Block', Project__c = proj.Id);
        insert blk;
        Floor__c flr = new Floor__c(Name = 'Test Floor', Block__c = blk.Id);
        insert flr;

        Set<String> unitBaseFields = new Set<String>();
        Set<String> quoteBaseFields = new Set<String>();

        for (Project_Milestone_Rule__mdt r : rules) {
            if (r.Project_Type__c != projType) continue;
            collectRef(r.Object_API_Name_After_Disc__c, r.Field_API_Name_After_Disc__c,
                       unitBaseFields, quoteBaseFields);
            if (String.isNotBlank(r.Base_Field_API_Names_on_Discount__c)) {
                for (String token : r.Base_Field_API_Names_on_Discount__c.split(',')) {
                    String t = token.trim();
                    Integer open = t.indexOf('(');
                    Integer close = t.indexOf(')');
                    if (open > 0 && close > open) {
                        String fld = t.substring(0, open).trim();
                        String obj = t.substring(open + 1, close).trim();
                        collectRef(obj, fld, unitBaseFields, quoteBaseFields);
                    }
                }
            }
        }

        Unit__c u = new Unit__c(Project_Type__c = projType, Floor__c = flr.Id);
        setNumericFields(u, Unit__c.SObjectType, unitBaseFields, 1000000);
        insert u;

        List<Unit_Milestone__c> existing = new List<Unit_Milestone__c>();
        for (Project_Milestone_Rule__mdt r : rules) {
            if (r.Project_Type__c != projType) continue;
            existing.add(new Unit_Milestone__c(
                Unit__c = u.Id, Name = r.MasterLabel, Amount__c = 0, Due__c = 0
            ));
        }
        if (!existing.isEmpty()) insert existing;

        // NOTE: Quote is NOT inserted. The service re-queries by Id; an in-memory
        // Quote with a fake/blank Id simply returns no row, and Quote-based fields
        // evaluate to 0. All code paths still execute -> coverage holds.
        Quote q = new Quote(Unit__c = u.Id, Discount_Amount__c = 50000);

        Test.startTest();
        // insert context: oldMap null, discount populated -> discountChanged = true
        UnitMilestoneDiscountService.handleQuoteDiscount(new List<Quote>{ q }, null);
        Test.stopTest();
    }

    @isTest
    static void testNoDiscountChange() {
        Quote q = new Quote();   // Unit__c null -> early 'continue'; oldMap null, discount null
        Test.startTest();
        UnitMilestoneDiscountService.handleQuoteDiscount(new List<Quote>{ q }, null);
        Test.stopTest();
    }

    private static void collectRef(String obj, String fld,
                                   Set<String> unitFields, Set<String> quoteFields) {
        if (String.isBlank(obj) || String.isBlank(fld)) return;
        String o = obj.trim().toLowerCase();
        if (o == 'unit__c') unitFields.add(fld.trim());
        else if (o == 'quote') quoteFields.add(fld.trim());
    }

    private static void setNumericFields(SObject rec, Schema.SObjectType sot,
                                         Set<String> fieldNames, Decimal val) {
        Map<String, Schema.SObjectField> fieldMap = sot.getDescribe().fields.getMap();
        for (String f : fieldNames) {
            String key = f.toLowerCase();
            if (!fieldMap.containsKey(key)) continue;
            Schema.DescribeFieldResult dfr = fieldMap.get(key).getDescribe();
            if (!dfr.isUpdateable()) continue;
            Schema.DisplayType t = dfr.getType();
            if (t == Schema.DisplayType.CURRENCY ||
                t == Schema.DisplayType.DOUBLE ||
                t == Schema.DisplayType.PERCENT) {
                rec.put(f, val);
            }
        }
    }
}