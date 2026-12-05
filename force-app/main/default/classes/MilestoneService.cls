public class MilestoneService {
    public class UnitMilestoneWrapper {
        public String name { get; set; }
        public Id unitId { get; set; }
        public Decimal serialNo { get; set; }
        public String category { get; set; }
        public Decimal beforeDiscount { get; set; }
        public Decimal amount { get; set; }
        public Decimal due { get; set; }
        public Decimal duePercent { get; set; }
    }
    
    public static List<UnitMilestoneWrapper> getUnitMilestonePreview(Id unitId) {
        
        List<UnitMilestoneWrapper> result = new List<UnitMilestoneWrapper>();
        
        if (unitId == null) return result;
        
        List<Id> unitIds = new List<Id>{ unitId };
            
            // Step 1: Fetch Units
            Map<Id, Unit__c> unitMap = new Map<Id, Unit__c>(
                [SELECT Id, Project_Type__c,Floor__r.Block__r.Project__c FROM Unit__c WHERE Id IN :unitIds]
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
        
        for (Unit__c unitRec : unitMap.values()) {
            
            String projectId = unitRec.Floor__r.Block__r.Project__c;
            List<String> milestoneNames = new List<String>();
            Map<String, Decimal> milestonePercentMap = new Map<String, Decimal>();
            if (String.isNotBlank(projectId)) {
                List<Project_Milestone__c> milestoneList = [SELECT Name,Percentage__c FROM Project_Milestone__c WHERE Project__c = :projectId];
                if(milestoneList.isEmpty()){
                    continue;
                }             
                for (Project_Milestone__c pm : milestoneList) {
                    milestoneNames.add(pm.Name);
                    milestonePercentMap.put(pm.Name, pm.Percentage__c);
                }
            }else {
                continue;
            }

            // Filter rules for project type
            List<Project_Milestone_Rule__mdt> applicableRules = new List<Project_Milestone_Rule__mdt>();
            List<String> skippedRuleNotes = new List<String>();
            
            for (Project_Milestone_Rule__mdt r : rules) {
                if (r.Project_Type__c == unitRec.Project_Type__c && milestoneNames.contains(r.MasterLabel)) {
                    Decimal actualPercent = milestonePercentMap.get(r.MasterLabel);
                    if (actualPercent != null) {
                        Project_Milestone_Rule__mdt ruleWithActualPercent = r.clone(true, true, true, true);
                    	ruleWithActualPercent.Percentage__c = milestonePercentMap.get(r.MasterLabel);
                    	applicableRules.add(ruleWithActualPercent);
                    }else {
                        applicableRules.add(r);
                    }
                    
                } else if (r.Project_Type__c == unitRec.Project_Type__c) {
                    // project type matches but milestone name doesn't exist for this project
                    skippedRuleNotes.add('Milestone "' + r.MasterLabel + '" not found for project ' + projectId);
                }
            }
            if(applicableRules.isEmpty()){
                    continue;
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
            // Final pass: Build wrapper records (no DML)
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
                
                UnitMilestoneWrapper wrapper = new UnitMilestoneWrapper();
                wrapper.name = rule.MasterLabel;
                wrapper.unitId = unitRec.Id;
                wrapper.serialNo = rule.Serial_No__c;
                wrapper.category = rule.Towards__c;
                wrapper.beforeDiscount = (amount != null ? amount : 0).setScale(2);
                wrapper.amount = (amount != null ? amount : 0).setScale(2);
                wrapper.due = percentage;
                wrapper.duePercent = percentage;
                result.add(wrapper);
            }
        }
        if(result.size() > 0){
            for (Integer i = 0; i < result.size() - 1; i++) {
                for (Integer j = 0; j < result.size() - i - 1; j++) {
                    if (result[j].serialNo > result[j + 1].serialNo) {
                        UnitMilestoneWrapper temp = result[j];
                        result[j] = result[j + 1];
                        result[j + 1] = temp;
                    }
                }
            }
        }
        return result;
    }
}