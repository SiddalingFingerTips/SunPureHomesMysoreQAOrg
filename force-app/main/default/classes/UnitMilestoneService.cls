public without sharing class UnitMilestoneService {
 
    @InvocableMethod(label='Generate Unit Milestones')
    public static void generateMilestones(List<Id> unitIds) {
 
        if (unitIds == null || unitIds.isEmpty()) return;
 
        // Step 1: Fetch Units
        Map<Id, Unit__c> unitMap = new Map<Id, Unit__c>(
            [SELECT Id, Project_Type__c FROM Unit__c WHERE Id IN :unitIds]
        );
 
        // Step 2: Fetch Metadata
        List<Project_Milestone_Rule__mdt> rules = [
            SELECT MasterLabel, Calculate_Percentage__c, Field_API_Name__c,
                   Fixed_Amount__c, Handover_Milestone__c, Is_Fixed__c,
                   Minus_Amount__c, Object_Name__c, Percentage__c,Serial_No__c,
                   Project_Type__c, Towards__c,
                   Base_Field_API_Names__c, Subtract_Category__c
            FROM Project_Milestone_Rule__mdt
        ];
 
        // Step 3: Existing Milestones
        Map<String, Unit_Milestone__c> existingMap = new Map<String, Unit_Milestone__c>();
 
        for (Unit_Milestone__c um : [
            SELECT Id, Name, Unit__c, Amount__c, Category__c, Before_Discount__c,Serial_No__c
            FROM Unit_Milestone__c
            WHERE Unit__c IN :unitIds
        ]) {
            existingMap.put(um.Unit__c + '-' + um.Name, um);
        }
 
        List<Unit_Milestone__c> toUpsert = new List<Unit_Milestone__c>();
 
        for (Unit__c unitRec : unitMap.values()) {
 
            // Filter rules for project type
            List<Project_Milestone_Rule__mdt> applicableRules = new List<Project_Milestone_Rule__mdt>();
 
            for (Project_Milestone_Rule__mdt r : rules) {
                if (r.Project_Type__c == unitRec.Project_Type__c) {
                    applicableRules.add(r);
                }
            }
 
            // Collect required fields dynamically
            Set<String> fields = new Set<String>{'Id'};
            for (Project_Milestone_Rule__mdt r : applicableRules) {
                if (String.isNotBlank(r.Field_API_Name__c)) {
                    fields.add(r.Field_API_Name__c.trim());
                }
                // Multi-field base (handover rules)
                if (String.isNotBlank(r.Base_Field_API_Names__c)) {
                    for (String f : r.Base_Field_API_Names__c.split(',')) {
                        if (String.isNotBlank(f)) fields.add(f.trim());
                    }
                }
            }
 
            // Dynamic query (bind by Id)
            Id uId = unitRec.Id;
            String query = 'SELECT ' + String.join(new List<String>(fields), ',') +
                           ' FROM Unit__c WHERE Id = :uId';
 
            Unit__c dynamicUnit = Database.query(query);
 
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
 
                // Normalize percentage
                Decimal percentValue = rule.Percentage__c != null ? rule.Percentage__c / 100 : 0;
 
                if (rule.Is_Fixed__c) {
                    amount = rule.Fixed_Amount__c != null ? rule.Fixed_Amount__c : 0;
                } else {
                    Decimal baseValue = 0;
 
                    if (String.isNotBlank(rule.Field_API_Name__c)) {
                        Object val = dynamicUnit.get(rule.Field_API_Name__c.trim());
                        if (val != null) baseValue = (Decimal) val;
                    }
 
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
 
                // Base = sum of configured Unit__c fields
                Decimal baseValue = 0;
                if (String.isNotBlank(rule.Base_Field_API_Names__c)) {
                    for (String f : rule.Base_Field_API_Names__c.split(',')) {
                        String fld = f.trim();
                        if (String.isBlank(fld)) continue;
                        Object val = dynamicUnit.get(fld);
                        if (val != null) baseValue += (Decimal) val;
                    }
                }
 
                // Subtract = sum of milestones in the configured category
                String subtractCat = String.isNotBlank(rule.Subtract_Category__c)
                    ? rule.Subtract_Category__c
                    : rule.Towards__c;
 
                Decimal categorySum = categoryTotals.containsKey(subtractCat)
                    ? categoryTotals.get(subtractCat)
                    : 0;
                System.debug('HANDOVER rule=' + rule.MasterLabel
    + ' base=' + baseValue
    + ' subtractCat=[' + subtractCat + ']'
    + ' categorySum=' + categorySum
    + ' allCategoryTotals=' + categoryTotals);
 
                Decimal amount = baseValue - categorySum;
 
                tempAmounts.put(rule, amount);
 
                // Keep running total under the handover rule's own category
                categoryTotals.put(
                    rule.Towards__c,
                    (categoryTotals.containsKey(rule.Towards__c) ? categoryTotals.get(rule.Towards__c) : 0) + amount
                );
            }
 
            // ------------------------
            // Final pass: Create/Update records
            // ------------------------
            for (Project_Milestone_Rule__mdt rule : applicableRules) {
 
                Decimal amount = tempAmounts.get(rule);
                Decimal percentage;
 
                if (!rule.Calculate_Percentage__c) {
                    percentage = rule.Percentage__c != null ? rule.Percentage__c / 100 : 0;
                } else {
                    Decimal total = categoryTotals.get(rule.Towards__c);
                    percentage = (total != null && total != 0) ? amount / total : 0;
                }
 
                String key = unitRec.Id + '-' + rule.MasterLabel;
 
                Unit_Milestone__c rec = existingMap.containsKey(key)
                    ? existingMap.get(key)
                    : new Unit_Milestone__c();
 
                rec.Name = rule.MasterLabel;
                rec.Unit__c = unitRec.Id;
                rec.Serial_No__c = rule.Serial_No__c;
                rec.Category__c = rule.Towards__c;
                rec.Before_Discount__c = (amount != null ? amount : 0).setScale(2);
                rec.Amount__c = (amount != null ? amount : 0).setScale(2);
                rec.Due__c = percentage;
 
                toUpsert.add(rec);
            }
        }
 
        if (!toUpsert.isEmpty()) {
            upsert toUpsert;
        }
    }
}