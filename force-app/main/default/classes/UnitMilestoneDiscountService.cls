public with sharing class UnitMilestoneDiscountService {
 
    /**
     * Entry point from QuoteDiscountTrigger.
     * Recalculates existing Unit_Milestone__c records using the "after discount"
     * field references when Discount_Amount__c is populated or changed on the Quote.
     *
     * - Fixed-price milestones      : amount unchanged (recomputed identically).
     * - Other (non-handover) rules  : base comes from Field_API_Name_After_Disc__c
     *                                 on Object_API_Name_After_Disc__c (Unit__c or Quote).
     * - Handover rule               : base = sum of fields in
     *                                 Base_Field_API_Names_on_Discount__c, each encoded as
     *                                 Field__c(Object__c); subtract sum of milestones in
     *                                 Subtract_Category__c.
     *
     * Only updates milestones that already exist for the Unit (matched by Unit + MasterLabel).
     */
    public static void handleQuoteDiscount(List<Quote> newQuotes, Map<Id, Quote> oldMap) {
 
        // Step 1: Collect quotes whose Discount_Amount__c was populated or changed.
        // Map keyed by Unit Id -> the Quote driving that unit's recalc.
        Map<Id, Quote> unitIdToQuote = new Map<Id, Quote>();
 
        for (Quote q : newQuotes) {
 
            if (q.Unit__c == null) continue;
 
            Boolean discountChanged;
            if (oldMap == null) {
                // insert context
                discountChanged = (q.Discount_Amount__c != null);
            } else {
                Quote oldQ = oldMap.get(q.Id);
                discountChanged = (q.Discount_Amount__c != oldQ.Discount_Amount__c);
            }
 
            if (discountChanged) {
                // One unit per quote; if multiple quotes target the same unit in one
                // transaction, last one wins (consistent with single-unit-per-quote rule).
                unitIdToQuote.put(q.Unit__c, q);
            }
        }
 
        if (unitIdToQuote.isEmpty()) return;
 
        Set<Id> unitIds = unitIdToQuote.keySet();
 
        // Step 2: Fetch Units (for Project_Type__c and as the dynamic-query base).
        Map<Id, Unit__c> unitMap = new Map<Id, Unit__c>(
            [SELECT Id, Project_Type__c FROM Unit__c WHERE Id IN :unitIds]
        );
 
        // Step 3: Fetch Metadata.
        List<Project_Milestone_Rule__mdt> rules = [
            SELECT MasterLabel, Calculate_Percentage__c, Field_API_Name__c,
                   Fixed_Amount__c, Handover_Milestone__c, Is_Fixed__c,
                   Minus_Amount__c, Object_Name__c, Percentage__c,
                   Project_Type__c, Towards__c,
                   Base_Field_API_Names__c, Subtract_Category__c,
                   Field_API_Name_After_Disc__c, Object_API_Name_After_Disc__c,
                   Base_Field_API_Names_on_Discount__c
            FROM Project_Milestone_Rule__mdt
        ];
 
        // Step 4: Existing milestones for these units, keyed by Unit + Name.
        Map<String, Unit_Milestone__c> existingMap = new Map<String, Unit_Milestone__c>();
        for (Unit_Milestone__c um : [
            SELECT Id, Name, Unit__c, Amount__c, Category__c, Due__c
            FROM Unit_Milestone__c
            WHERE Unit__c IN :unitIds
        ]) {
            existingMap.put(um.Unit__c + '-' + um.Name, um);
        }
 
        // Step 5: Determine which Unit__c fields and which Quote fields we must query.
        // Across all applicable rules for all project types in scope.
        Set<String> projectTypesInScope = new Set<String>();
        for (Unit__c u : unitMap.values()) projectTypesInScope.add(u.Project_Type__c);
 
        Set<String> unitFields = new Set<String>{'Id', 'Project_Type__c'};
        Set<String> quoteFields = new Set<String>{'Id', 'Unit__c'};
 
        for (Project_Milestone_Rule__mdt r : rules) {
            if (!projectTypesInScope.contains(r.Project_Type__c)) continue;
 
            // After-discount primary field for non-fixed, non-handover rules.
            if (String.isNotBlank(r.Field_API_Name_After_Disc__c)
&& String.isNotBlank(r.Object_API_Name_After_Disc__c)) {
                addField(r.Object_API_Name_After_Disc__c, r.Field_API_Name_After_Disc__c,
                         unitFields, quoteFields);
            }
 
            // Handover after-discount base: Field__c(Object__c) comma-separated.
            if (String.isNotBlank(r.Base_Field_API_Names_on_Discount__c)) {
                for (FieldRef ref : parseFieldRefs(r.Base_Field_API_Names_on_Discount__c)) {
                    addField(ref.objectName, ref.fieldName, unitFields, quoteFields);
                }
            }
        }
 
        // Step 6: Query Unit fields dynamically (bulk).
        String unitQuery = 'SELECT ' + String.join(new List<String>(unitFields), ',')
                         + ' FROM Unit__c WHERE Id IN :unitIds';
        Map<Id, Unit__c> dynamicUnitMap = new Map<Id, Unit__c>(
            (List<Unit__c>) Database.query(unitQuery)
        );
 
        // Step 7: Query the driving Quotes dynamically (bulk), keyed by Unit Id.
        Set<Id> quoteIds = new Set<Id>();
        for (Quote q : unitIdToQuote.values()) quoteIds.add(q.Id);
 
        Map<Id, Quote> dynamicQuoteByUnit = new Map<Id, Quote>();
        if (!quoteFields.isEmpty()) {
            String quoteQuery = 'SELECT ' + String.join(new List<String>(quoteFields), ',')
                              + ' FROM Quote WHERE Id IN :quoteIds';
            for (Quote q : (List<Quote>) Database.query(quoteQuery)) {
                if (q.Unit__c != null) dynamicQuoteByUnit.put(q.Unit__c, q);
            }
        }
 
        List<Unit_Milestone__c> toUpdate = new List<Unit_Milestone__c>();
 
        // Step 8: Per-unit recalculation.
        for (Id unitId : unitMap.keySet()) {
 
            Unit__c unitRec = unitMap.get(unitId);
            Unit__c dynamicUnit = dynamicUnitMap.get(unitId);
            Quote dynamicQuote = dynamicQuoteByUnit.get(unitId);
 
            // Applicable rules for this project type.
            List<Project_Milestone_Rule__mdt> applicableRules = new List<Project_Milestone_Rule__mdt>();
            for (Project_Milestone_Rule__mdt r : rules) {
                if (r.Project_Type__c == unitRec.Project_Type__c) applicableRules.add(r);
            }
 
            Map<String, Decimal> categoryTotals = new Map<String, Decimal>();
            Map<Project_Milestone_Rule__mdt, Decimal> tempAmounts = new Map<Project_Milestone_Rule__mdt, Decimal>();
            List<Project_Milestone_Rule__mdt> handoverRules = new List<Project_Milestone_Rule__mdt>();
 
            // ------------------------
            // Phase 1: Non-handover
            // ------------------------
            for (Project_Milestone_Rule__mdt rule : applicableRules) {
 
                if (rule.Handover_Milestone__c) {
                    handoverRules.add(rule);
                    continue;
                }
 
                Decimal amount = 0;
                Decimal percentValue = rule.Percentage__c != null ? rule.Percentage__c / 100 : 0;
 
                if (rule.Is_Fixed__c) {
                    // Fixed price: no difference after discount.
                    amount = rule.Fixed_Amount__c != null ? rule.Fixed_Amount__c : 0;
                } else {
                    // Use AFTER-DISCOUNT field reference (Unit__c or Quote).
                    Decimal baseValue = getFieldValue(
                        rule.Object_API_Name_After_Disc__c,
                        rule.Field_API_Name_After_Disc__c,
                        dynamicUnit, dynamicQuote
                    );
 
                    Decimal minusVal = rule.Minus_Amount__c != null ? rule.Minus_Amount__c : 0;
                    amount = (percentValue * baseValue) - minusVal;
                }
 
                tempAmounts.put(rule, amount);
                categoryTotals.put(
                    rule.Towards__c,
                    (categoryTotals.containsKey(rule.Towards__c) ? categoryTotals.get(rule.Towards__c) : 0) + amount
                );
            }
 
            // ------------------------
            // Phase 2: Handover
            // ------------------------
            for (Project_Milestone_Rule__mdt rule : handoverRules) {
 
                // Base = sum of AFTER-DISCOUNT base fields, each Field__c(Object__c).
                Decimal baseValue = 0;
                if (String.isNotBlank(rule.Base_Field_API_Names_on_Discount__c)) {
                    for (FieldRef ref : parseFieldRefs(rule.Base_Field_API_Names_on_Discount__c)) {
                        baseValue += getFieldValue(ref.objectName, ref.fieldName, dynamicUnit, dynamicQuote);
                    }
                }
 
                String subtractCat = String.isNotBlank(rule.Subtract_Category__c)
                    ? rule.Subtract_Category__c
                    : rule.Towards__c;
 
                Decimal categorySum = categoryTotals.containsKey(subtractCat)
                    ? categoryTotals.get(subtractCat)
                    : 0;
 
                Decimal amount = baseValue - categorySum;
 
                tempAmounts.put(rule, amount);
                categoryTotals.put(
                    rule.Towards__c,
                    (categoryTotals.containsKey(rule.Towards__c) ? categoryTotals.get(rule.Towards__c) : 0) + amount
                );
            }
 
            // ------------------------
            // Final pass: UPDATE existing milestones only.
            // ------------------------
            for (Project_Milestone_Rule__mdt rule : applicableRules) {
 
                String key = unitId + '-' + rule.MasterLabel;
                if (!existingMap.containsKey(key)) continue; // only update if already created
 
                Decimal amount = tempAmounts.get(rule);
                Decimal percentage;
 
                if (!rule.Calculate_Percentage__c) {
                    percentage = rule.Percentage__c != null ? rule.Percentage__c / 100 : 0;
                } else {
                    Decimal total = categoryTotals.get(rule.Towards__c);
                    percentage = (total != null && total != 0) ? amount / total : 0;
                }
 
                Unit_Milestone__c rec = existingMap.get(key);
                rec.Amount__c = (amount != null ? amount : 0).setScale(2);
                rec.Due__c = percentage;
                toUpdate.add(rec);
            }
        }
 
        if (!toUpdate.isEmpty()) {
            update toUpdate;
        }
    }
 
    /**
     * Reads a field value from the correct queried record based on the object token.
     * Returns 0 when the object/field is blank or the value is null.
     */
    private static Decimal getFieldValue(String objectName, String fieldName,
                                         Unit__c dynamicUnit, Quote dynamicQuote) {
        if (String.isBlank(objectName) || String.isBlank(fieldName)) return 0;
 
        String obj = objectName.trim().toLowerCase();
        String fld = fieldName.trim();
        Object val;
 
        if (obj == 'unit__c') {
            val = (dynamicUnit != null) ? dynamicUnit.get(fld) : null;
        } else if (obj == 'quote') {
            val = (dynamicQuote != null) ? dynamicQuote.get(fld) : null;
        } else {
            val = null;
        }
 
        return (val != null) ? (Decimal) val : 0;
    }
 
    /**
     * Adds a field to the correct query set based on its object token.
     */
    private static void addField(String objectName, String fieldName,
                                 Set<String> unitFields, Set<String> quoteFields) {
        if (String.isBlank(objectName) || String.isBlank(fieldName)) return;
        String obj = objectName.trim().toLowerCase();
        String fld = fieldName.trim();
        if (obj == 'unit__c') {
            unitFields.add(fld);
        } else if (obj == 'quote') {
            quoteFields.add(fld);
        }
    }
 
    /**
     * Parses a string of the form:
     *   Field1__c(Unit__c),Field2__c(Quote),Field3__c(Unit__c)
     * into a list of FieldRef(fieldName, objectName).
     */
    private static List<FieldRef> parseFieldRefs(String raw) {
        List<FieldRef> refs = new List<FieldRef>();
        if (String.isBlank(raw)) return refs;
 
        for (String token : raw.split(',')) {
            String t = token.trim();
            if (String.isBlank(t)) continue;
 
            Integer open = t.indexOf('(');
            Integer close = t.indexOf(')');
            if (open > 0 && close > open) {
                String fieldName = t.substring(0, open).trim();
                String objectName = t.substring(open + 1, close).trim();
                if (String.isNotBlank(fieldName) && String.isNotBlank(objectName)) {
                    refs.add(new FieldRef(fieldName, objectName));
                }
            }
        }
        return refs;
    }
 
    private class FieldRef {
        String fieldName;
        String objectName;
        FieldRef(String fieldName, String objectName) {
            this.fieldName = fieldName;
            this.objectName = objectName;
        }
    }
}