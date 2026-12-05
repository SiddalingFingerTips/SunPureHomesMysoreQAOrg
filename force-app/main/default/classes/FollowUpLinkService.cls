/**
 * FollowUpLinkService
 * -------------------
 * A follow-up on a Lead also points to the Lead's Opportunity and Site Visit, so it shows
 * on those records too:
 *  - fill (FollowUpTrigger before insert / update): blank Lead__c is taken from the
 *    follow-up's Opportunity / Site Visit; blank Opportunity__c / Site_Visit__c from its Lead.
 *  - linkLeads (SiteVisitTrigger / OpportunityTrigger after insert): when a Lead gets a new
 *    visit or Opportunity, ALL its follow-ups - open, completed and cancelled - point to the
 *    Lead's current visit and Opportunity (earlier links are replaced).
 * Opportunity = the Lead's open Opportunity, else its latest. Site Visit = the Lead's open
 * visit (Site Visit Setting open statuses), else its latest.
 * Help text on both lookups explains a blank value (not created yet for the Lead).
 */
public without sharing class FollowUpLinkService {

    private class Links {
        Id opportunityId;
        Id visitId;
        String opportunityName;
        String visitName;
    }

    public static void fill(List<Follow_Up__c> records) {
        leadFromParent(records);
        projectFromParent(records);
        Set<Id> leadIds = new Set<Id>();
        for (Follow_Up__c f : records) {
            if (f.Lead__c != null && (f.Opportunity__c == null || f.Site_Visit__c == null)) leadIds.add(f.Lead__c);
        }
        if (leadIds.isEmpty()) return;
        Map<Id, Links> links = linksFor(leadIds);
        // the Opportunity of the follow-up's own project (one deal per Lead + Project)
        Map<String, Id> dealOpp = new Map<String, Id>();
        for (Opportunity o : [SELECT Id, Lead__c, Project__c, IsClosed FROM Opportunity WHERE Lead__c IN :leadIds
                              ORDER BY IsClosed ASC, CreatedDate DESC]) {
            String k = LeadOpportunityService.dealKey(o.Lead__c, o.Project__c);
            if (!dealOpp.containsKey(k)) dealOpp.put(k, o.Id);
        }
        for (Follow_Up__c f : records) {
            Links l = f.Lead__c == null ? null : links.get(f.Lead__c);
            if (l == null) continue;
            if (f.Opportunity__c == null && f.Project__c != null) {
                Id byProject = dealOpp.get(LeadOpportunityService.dealKey(f.Lead__c, f.Project__c));
                if (byProject != null) f.Opportunity__c = byProject;
            }
            if (f.Opportunity__c == null && l.opportunityId != null) f.Opportunity__c = l.opportunityId;
            if (f.Site_Visit__c == null && l.visitId != null) f.Site_Visit__c = l.visitId;
        }
    }

    /**
     * A follow-up created from an Opportunity or a Site Visit (New Follow-Up there) belongs to
     * the same Lead: blank Lead__c is taken from them.
     */
    private static void leadFromParent(List<Follow_Up__c> records) {
        Set<Id> oppIds = new Set<Id>(), visitIds = new Set<Id>();
        for (Follow_Up__c f : records) {
            if (f.Lead__c != null) continue;
            if (f.Opportunity__c != null) oppIds.add(f.Opportunity__c);
            if (f.Site_Visit__c != null) visitIds.add(f.Site_Visit__c);
        }
        if (oppIds.isEmpty() && visitIds.isEmpty()) return;
        Map<Id, Id> leadOf = new Map<Id, Id>();
        if (!oppIds.isEmpty()) for (Opportunity o : [SELECT Id, Lead__c FROM Opportunity WHERE Id IN :oppIds]) leadOf.put(o.Id, o.Lead__c);
        if (!visitIds.isEmpty()) for (Site_Visit__c v : [SELECT Id, Lead__c FROM Site_Visit__c WHERE Id IN :visitIds]) leadOf.put(v.Id, v.Lead__c);
        for (Follow_Up__c f : records) {
            if (f.Lead__c != null) continue;
            Id l = f.Site_Visit__c != null ? leadOf.get(f.Site_Visit__c) : null;
            if (l == null && f.Opportunity__c != null) l = leadOf.get(f.Opportunity__c);
            if (l != null) f.Lead__c = l;
        }
    }

    /** Blank Project: from the follow-up's Opportunity, else its Site Visit, else its Lead. */
    private static void projectFromParent(List<Follow_Up__c> records) {
        Set<Id> oppIds = new Set<Id>(), visitIds = new Set<Id>(), leadIds = new Set<Id>();
        for (Follow_Up__c f : records) {
            if (f.Project__c != null) continue;
            if (f.Opportunity__c != null) oppIds.add(f.Opportunity__c);
            if (f.Site_Visit__c != null) visitIds.add(f.Site_Visit__c);
            if (f.Lead__c != null) leadIds.add(f.Lead__c);
        }
        if (oppIds.isEmpty() && visitIds.isEmpty() && leadIds.isEmpty()) return;
        Map<Id, Id> projectOf = new Map<Id, Id>();
        if (!oppIds.isEmpty()) for (Opportunity o : [SELECT Id, Project__c FROM Opportunity WHERE Id IN :oppIds]) projectOf.put(o.Id, o.Project__c);
        if (!visitIds.isEmpty()) for (Site_Visit__c v : [SELECT Id, Project__c FROM Site_Visit__c WHERE Id IN :visitIds]) projectOf.put(v.Id, v.Project__c);
        if (!leadIds.isEmpty()) for (Lead l : [SELECT Id, Project__c FROM Lead WHERE Id IN :leadIds]) projectOf.put(l.Id, l.Project__c);
        for (Follow_Up__c f : records) {
            if (f.Project__c != null) continue;
            Id p = f.Opportunity__c != null ? projectOf.get(f.Opportunity__c) : null;
            if (p == null && f.Site_Visit__c != null) p = projectOf.get(f.Site_Visit__c);
            if (p == null && f.Lead__c != null) p = projectOf.get(f.Lead__c);
            if (p != null) f.Project__c = p;
        }
    }

    /** Every follow-up of these Leads (any status) -> the Lead's current Opportunity and visit. */
    public static void linkLeads(Set<Id> leadIds) {
        leadIds.remove(null);
        if (leadIds.isEmpty()) return;
        Map<Id, Links> links = linksFor(leadIds);
        // a Lead with deals in several projects: a follow-up keeps its own deal / visit (only blanks are filled)
        Set<Id> multiDeal = new Set<Id>();
        for (AggregateResult ar : [SELECT Lead__c l FROM Opportunity WHERE Lead__c IN :leadIds GROUP BY Lead__c HAVING COUNT(Id) > 1]) {
            multiDeal.add((Id) ar.get('l'));
        }
        List<Follow_Up__c> updates = new List<Follow_Up__c>();
        for (Follow_Up__c f : [SELECT Id, Lead__c, Opportunity__c, Site_Visit__c, CreatedDate FROM Follow_Up__c WHERE Lead__c IN :leadIds]) {
            Links l = links.get(f.Lead__c);
            if (l == null) continue;
            Boolean keep = multiDeal.contains(f.Lead__c);
            Follow_Up__c u = new Follow_Up__c(Id = f.Id);
            Boolean changed = false;
            if (l.opportunityId != null && f.Opportunity__c != l.opportunityId && (!keep || f.Opportunity__c == null)) {
                u.Opportunity__c = l.opportunityId; changed = true;
            }
            if (l.visitId != null && f.Site_Visit__c != l.visitId && (!keep || f.Site_Visit__c == null)) {
                u.Site_Visit__c = l.visitId; changed = true;
            }
            if (changed) updates.add(u);
        }
        if (updates.isEmpty()) return;
        for (Database.SaveResult r : Database.update(updates, false)) {
            if (!r.isSuccess()) System.debug(LoggingLevel.ERROR, 'Follow-up link failed: ' + r.getErrors()[0].getMessage());
        }
    }

    public static void linkLeadsOf(List<SObject> records) {
        Set<Id> leadIds = new Set<Id>();
        for (SObject r : records) leadIds.add((Id) r.get('Lead__c'));
        linkLeads(leadIds);
    }

    private static Map<Id, Links> linksFor(Set<Id> leadIds) {
        Map<Id, Links> out = new Map<Id, Links>();
        for (Id i : leadIds) out.put(i, new Links());
        // open Opportunity first, then the latest
        for (Opportunity o : [SELECT Id, Name, Lead__c, IsClosed FROM Opportunity WHERE Lead__c IN :leadIds ORDER BY IsClosed ASC, CreatedDate DESC]) {
            if (out.get(o.Lead__c).opportunityId == null) { out.get(o.Lead__c).opportunityId = o.Id; out.get(o.Lead__c).opportunityName = o.Name; }
        }
        Set<String> open = LeadSlaService.csv(SiteVisitNotificationService.setting().Open_Visit_Statuses__c);
        Map<Id, Site_Visit__c> latestVisit = new Map<Id, Site_Visit__c>();
        for (Site_Visit__c v : [SELECT Id, Name, Lead__c, Status__c FROM Site_Visit__c WHERE Lead__c IN :leadIds ORDER BY CreatedDate DESC]) {
            Links l = out.get(v.Lead__c);
            if (l.visitId == null && open.contains(v.Status__c)) { l.visitId = v.Id; l.visitName = v.Name; }
            if (!latestVisit.containsKey(v.Lead__c)) latestVisit.put(v.Lead__c, v);
        }
        for (Id leadId : latestVisit.keySet()) {
            Links l = out.get(leadId);
            if (l.visitId == null) { l.visitId = latestVisit.get(leadId).Id; l.visitName = latestVisit.get(leadId).Name; }
        }
        return out;
    }
}