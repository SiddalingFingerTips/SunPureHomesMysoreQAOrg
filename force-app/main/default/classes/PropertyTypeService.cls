/**
 * Property type follows the Project (Project__c.Property_Type__c):
 *  - Opportunity.Property_Type__c and Lead.Interested_In__c are set from the record's Project
 *    on create and whenever the Project changes (the fields are read-only on the pages).
 * The Project value is matched to the target picklist by its start, case-insensitive
 * (e.g. "Plotted Development" -> "Plot", "Villa" -> "Villa") - no value is hard-coded.
 * A Project without a type leaves the field as it is.
 */
public without sharing class PropertyTypeService {

    public static void forOpportunities(List<Opportunity> recs, Map<Id, Opportunity> oldMap) {
        apply(recs, oldMap, Opportunity.Project__c, Opportunity.Property_Type__c);
    }

    public static void forLeads(List<Lead> recs, Map<Id, Lead> oldMap) {
        apply(recs, oldMap, Lead.Project__c, Lead.Interested_In__c);
    }

    /** Only records that need it (new, Project changed, type changed or blank): no query on other saves. */
    private static void apply(List<SObject> recs, Map<Id, SObject> oldMap, Schema.SObjectField projectField, Schema.SObjectField target) {
        Set<Id> projectIds = new Set<Id>();
        List<SObject> todo = new List<SObject>();
        for (SObject r : recs) {
            Id p = (Id) r.get(projectField);
            if (p == null) continue;
            SObject old = oldMap == null ? null : oldMap.get(r.Id);
            Boolean needed = old == null || p != (Id) old.get(projectField) || r.get(target) != old.get(target);
            if (!needed) continue;
            todo.add(r);
            if (!projectTypes.containsKey(p)) projectIds.add(p);
        }
        if (todo.isEmpty()) return;
        if (!projectIds.isEmpty()) {
            for (Id p : projectIds) projectTypes.put(p, null);   // remembered even without a type
            for (Project__c p : [SELECT Id, Property_Type__c FROM Project__c WHERE Id IN :projectIds]) projectTypes.put(p.Id, p.Property_Type__c);
        }
        for (SObject r : todo) {
            String v = match(projectTypes.get((Id) r.get(projectField)), target);
            if (v != null && v != (String) r.get(target)) r.put(target, v);
        }
    }

    /** Project type per Project, cached for the transaction (a save can update the same record many times). */
    private static Map<Id, String> projectTypes = new Map<Id, String>();

    /** Target picklist value the Project type starts with (longest match wins). */
    @TestVisible
    private static String match(String projectType, Schema.SObjectField target) {
        if (String.isBlank(projectType)) return null;
        String t = projectType.trim().toLowerCase();
        String best;
        for (Schema.PicklistEntry e : target.getDescribe().getPicklistValues()) {
            if (!e.isActive()) continue;
            String v = e.getValue();
            if (t.startsWith(v.toLowerCase()) && (best == null || v.length() > best.length())) best = v;
        }
        return best;
    }
}