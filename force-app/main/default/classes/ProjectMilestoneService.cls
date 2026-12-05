public without sharing class ProjectMilestoneService {
    
    @InvocableMethod(label='Generate Project Milestones On Project')
    public static void generateMilestones(List<Id> projectIds) {
        
        if (projectIds == null || projectIds.isEmpty()) return;
        
        // Step 1: Fetch Projects
        Map<Id, Project__c> projectMap = new Map<Id, Project__c>(
            [SELECT Id, Property_Type__c FROM Project__c WHERE Id IN :projectIds]
        );
        
        // Step 2: Fetch Metadata (scoped to Project object)                 
        List<Project_Milestone_Rule__mdt> rules = [
            SELECT DeveloperName, MasterLabel, Object_Name__c,Percentage__c,
            Project_Type__c, Serial_No__c, Towards__c
            FROM Project_Milestone_Rule__mdt
        ];
        
        // Step 3: Existing Milestones
        Map<String, Project_Milestone__c> existingMap = new Map<String, Project_Milestone__c>();
        
        for (Project_Milestone__c pm : [
            SELECT Id, Name, Project__c, Category__c, Serial_No__c
            FROM Project_Milestone__c
            WHERE Project__c IN :projectIds
        ]) {
            existingMap.put(pm.Project__c + '-' + pm.Name, pm);
        }
        
        List<Project_Milestone__c> toUpsert = new List<Project_Milestone__c>();
        
        for (Project__c projectRec : projectMap.values()) {
            
            // Filter rules for this project's type
            for (Project_Milestone_Rule__mdt rule : rules) {
                if (!(projectRec.Property_Type__c != null && rule.Project_Type__c != null &&
                      (projectRec.Property_Type__c.toLowerCase().startsWith(rule.Project_Type__c.toLowerCase()) &&
                       projectRec.Property_Type__c.toLowerCase().contains(rule.Project_Type__c.toLowerCase())))) continue;
                
                String key = projectRec.Id + '-' + rule.MasterLabel;
                
                Boolean isNew = !existingMap.containsKey(key);
                
                Project_Milestone__c rec = isNew
                    ? new Project_Milestone__c()
                    : existingMap.get(key);
                
                if (isNew) {
                    rec.Project__c = projectRec.Id;
                    rec.Name = rule.MasterLabel;
                    rec.Serial_No__c = rule.Serial_No__c;
                    rec.Category__c = rule.Towards__c;
                    rec.Percentage__c = rule.Percentage__c;
                    toUpsert.add(rec);
                }
            }
        }
        
        if (!toUpsert.isEmpty()) {
            upsert toUpsert;
        }
    }
}