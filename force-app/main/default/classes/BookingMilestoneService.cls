public without sharing class BookingMilestoneService {
    
    @InvocableMethod(label='Generate Booking Milestones')
    public static void generateMilestones(List<Id> bookingIds) {
        
        if (bookingIds == null || bookingIds.isEmpty()) return;
        
        // Step 1: Fetch Bookings (with related Unit)
        Map<Id, Booking__c> bookingMap = new Map<Id, Booking__c>(
            [SELECT Id, Unit__c, Unit__r.Project_Type__c FROM Booking__c WHERE Id IN :bookingIds]
        );
        
        if (bookingMap.isEmpty()) return;
        
        // Collect distinct Unit Ids referenced by these bookings
        // AND build Unit -> Bookings map (a Unit can have multiple Bookings)
        Set<Id> unitIds = new Set<Id>();
        Map<Id, List<Booking__c>> unitToBookings = new Map<Id, List<Booking__c>>();
        
        for (Booking__c b : bookingMap.values()) {
            if (b.Unit__c == null) continue;
            unitIds.add(b.Unit__c);
            if (!unitToBookings.containsKey(b.Unit__c)) {
                unitToBookings.put(b.Unit__c, new List<Booking__c>());
            }
            unitToBookings.get(b.Unit__c).add(b);
        }
        
        if (unitIds.isEmpty()) return;
        
        // Step 1: Fetch Units
        Map<Id, Unit__c> unitMap = new Map<Id, Unit__c>(
            [SELECT Id, Project_Type__c,Floor__r.Block__r.Project__c FROM Unit__c WHERE Id IN :unitIds]
        );
        
        // Step 2: Fetch Metadata
        List<Project_Milestone_Rule__mdt> rules = [
            SELECT MasterLabel, Calculate_Percentage__c, Field_API_Name__c,
            Fixed_Amount__c, Handover_Milestone__c, Is_Fixed__c,
            Minus_Amount__c, Object_Name__c, Percentage__c, Serial_No__c,
            Project_Type__c, Towards__c,
            Base_Field_API_Names__c, Subtract_Category__c
            FROM Project_Milestone_Rule__mdt
        ];
        
        // Step 3: Existing Booking_Milestone__c records, keyed by Booking__c-MasterLabel
        Map<String, Booking_Milestone__c> existingMap = new Map<String, Booking_Milestone__c>();
        
        for (Booking_Milestone__c bm : [
            SELECT Id, Name, Booking__c, Amount__c, Amount_with_Interest__c, S_No__c
            FROM Booking_Milestone__c
            WHERE Booking__c IN :bookingIds
        ]) {
            existingMap.put(bm.Booking__c + '-' + bm.Name, bm);
        }
        
        List<Booking_Milestone__c> toUpsert = new List<Booking_Milestone__c>();
        
        for (Unit__c unitRec : unitMap.values()) {
            
            // Bookings that reference this Unit
            List<Booking__c> bookingsForUnit = unitToBookings.get(unitRec.Id);
            if (bookingsForUnit == null || bookingsForUnit.isEmpty()) continue;
            
            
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
                    
                }
            }
            if(applicableRules.isEmpty()){
                    continue;
             }  
            // Collect required fields dynamically
            
            // Collect required fields dynamically
            Set<String> fields = new Set<String>{'Id'};
                for (Project_Milestone_Rule__mdt r : applicableRules) {
                    if (String.isNotBlank(r.Field_API_Name__c)) {
                        fields.add(r.Field_API_Name__c.trim());
                    }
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
                
                Decimal baseValue = 0;
                if (String.isNotBlank(rule.Base_Field_API_Names__c)) {
                    for (String f : rule.Base_Field_API_Names__c.split(',')) {
                        String fld = f.trim();
                        if (String.isBlank(fld)) continue;
                        Object val = dynamicUnit.get(fld);
                        if (val != null) baseValue += (Decimal) val;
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
            // Final pass: Create/Update records PER BOOKING
            // ------------------------
            for (Booking__c bookingRec : bookingsForUnit) {
                
                for (Project_Milestone_Rule__mdt rule : applicableRules) {
                    
                    Decimal amount = tempAmounts.get(rule);
                    Decimal percentage;
                    
                    if (!rule.Calculate_Percentage__c) {
                        percentage = rule.Percentage__c != null ? rule.Percentage__c / 100 : 0;
                    } else {
                        Decimal total = categoryTotals.get(rule.Towards__c);
                        percentage = (total != null && total != 0) ? amount / total : 0;
                    }
                    
                    String key = bookingRec.Id + '-' + rule.MasterLabel;
                    
                    Booking_Milestone__c rec = existingMap.containsKey(key)
                        ? existingMap.get(key)
                        : new Booking_Milestone__c();
                    
                    rec.Name = rule.MasterLabel;
                    rec.Booking__c = bookingRec.Id;
                    rec.S_No__c = rule.Serial_No__c;
                    rec.Amount__c = (amount != null ? amount : 0).setScale(2);
                    rec.Amount_with_Interest__c = (amount != null ? amount : 0).setScale(2);
                    rec.Percentage__c = (percentage == null) ? percentage : (percentage * 100).setScale(0, System.RoundingMode.HALF_UP);
                    toUpsert.add(rec);
                }
            }
        }
        
        if (!toUpsert.isEmpty()) {
            System.debug(JSON.serializePretty(toUpsert));
            upsert toUpsert;
        }
    }
    
}