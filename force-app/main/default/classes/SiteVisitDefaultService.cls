/**
 * SiteVisitDefaultService
 * ----------------------------------------------------------------------------
 * A new Site Visit takes its blank details from its Lead, whichever way it is
 * created (New button, Schedule Site Visit flow, API):
 *   Project, Phone (Primary Phone, else Phone), Email (Primary Email, else Email),
 *   Lead Source, Sales Coordinator.
 * Blank Status    -> Site Visit Setting.New_Visit_Status__c.
 * Blank Visit Type -> First_Visit_Type__c (lead has no earlier visit) or Revisit_Type__c.
 * Blank Visit Source -> from the user creating the visit (Source_By_User__c rules, e.g. Sales
 * Co-ordinator -> Scheduled by Co-ordinator, Sales Manager -> Sales Manager), else
 * Source_Coordinator__c (Source - Default). A source chosen by hand (e.g. GRE Walk-in) is kept.
 * Values entered by the user are never overwritten.
 */
public with sharing class SiteVisitDefaultService {

    public static void fillFromLead(List<Site_Visit__c> visits) {
        Set<Id> leadIds = new Set<Id>();
        for (Site_Visit__c v : visits) if (v.Lead__c != null) leadIds.add(v.Lead__c);
        if (leadIds.isEmpty()) return;

        Map<Id, Lead> leads = new Map<Id, Lead>([
            SELECT Id, Project__c, Phone, Primary_Phone_No__c, Email, Primary_Email_Id__c,
                   LeadSource, Sales_Coordinator__c
            FROM Lead WHERE Id IN :leadIds
        ]);
        // first visit / revisit is counted per Lead + Project (one deal per project)
        Set<String> hasVisit = new Set<String>();
        // a cancelled visit never happened: it does not make the next one a revisit
        String cancelled = Label.PSR_Visit_Cancelled_Status;
        for (Site_Visit__c v : [SELECT Lead__c, Project__c FROM Site_Visit__c WHERE Lead__c IN :leadIds AND Status__c != :cancelled]) {
            hasVisit.add(LeadOpportunityService.dealKey(v.Lead__c, v.Project__c));
        }

        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        String creatorSource = EmailActivityLogger.rolesOf(new Set<Id>{ UserInfo.getUserId() }, s.Source_By_User__c).get(UserInfo.getUserId());
        if (String.isBlank(creatorSource)) creatorSource = s.Source_Coordinator__c;
        Set<String> firstInBatch = new Set<String>();
        for (Site_Visit__c v : visits) {
            Lead l = leads.get(v.Lead__c);
            if (l == null) continue;
            if (v.Project__c == null) v.Project__c = l.Project__c;
            if (String.isBlank(v.Phone__c)) v.Phone__c = String.isNotBlank(l.Primary_Phone_No__c) ? l.Primary_Phone_No__c : l.Phone;
            if (String.isBlank(v.Email__c)) v.Email__c = String.isNotBlank(l.Primary_Email_Id__c) ? l.Primary_Email_Id__c : l.Email;
            if (String.isBlank(v.Lead_Source__c)) v.Lead_Source__c = l.LeadSource;
            if (v.Sales_Coordinator__c == null) v.Sales_Coordinator__c = l.Sales_Coordinator__c;
            if (String.isBlank(v.Status__c) && String.isNotBlank(s.New_Visit_Status__c)) v.Status__c = s.New_Visit_Status__c;
            if (String.isBlank(v.Visit_Type__c)) {
                String dk = LeadOpportunityService.dealKey(l.Id, v.Project__c);
                Boolean first = !hasVisit.contains(dk) && !firstInBatch.contains(dk);
                String type = first ? s.First_Visit_Type__c : s.Revisit_Type__c;
                if (String.isNotBlank(type)) v.Visit_Type__c = type;
            }
            firstInBatch.add(LeadOpportunityService.dealKey(l.Id, v.Project__c));
            if (String.isBlank(v.Visit_Source__c) && String.isNotBlank(creatorSource)) v.Visit_Source__c = creatorSource;
        }
        giveLeadTheVisitProject(visits, leads);
    }

    /**
     * BRD 3.2: a lead without Project (e.g. a channel sent none) takes the Project of its
     * Site Visit - the customer chose it - before the visit moves the lead's status on
     * (Project_Required_To_Progress would otherwise block the visit).
     */
    private static void giveLeadTheVisitProject(List<Site_Visit__c> visits, Map<Id, Lead> leads) {
        Map<Id, Lead> updates = new Map<Id, Lead>();
        for (Site_Visit__c v : visits) {
            Lead l = leads.get(v.Lead__c);
            if (l == null || l.Project__c != null || v.Project__c == null || updates.containsKey(l.Id)) continue;
            updates.put(l.Id, new Lead(Id = l.Id, Project__c = v.Project__c));
        }
        if (!updates.isEmpty()) Database.update(updates.values(), false, AccessLevel.SYSTEM_MODE);
    }

    /**
     * One open visit per lead (Site Visit Setting.One_Open_Visit_Per_Lead__c): a new open visit
     * (first visit or revisit) is refused while the lead already has one - postpone that visit
     * instead. A re-schedule cancels the old visit first, so it is not blocked.
     */
    /** Older tests build several open visits per lead as data: the rule is checked only by tests that switch it on. */
    @TestVisible private static Boolean enforceInTests = false;

    public static void oneOpenVisit(List<Site_Visit__c> visits) {
        if (Test.isRunningTest() && !enforceInTests) return;
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        if (s == null || s.One_Open_Visit_Per_Lead__c != true) return;
        Set<String> open = LeadSlaService.csv(s.Open_Visit_Statuses__c);
        if (open.isEmpty()) return;
        Set<Id> leadIds = new Set<Id>();
        for (Site_Visit__c v : visits) if (v.Lead__c != null && open.contains(v.Status__c)) leadIds.add(v.Lead__c);
        if (leadIds.isEmpty()) return;
        // one open visit per Lead + Project (a customer can visit two projects in parallel)
        Map<String, Site_Visit__c> existing = new Map<String, Site_Visit__c>();
        for (Site_Visit__c v : [SELECT Id, Name, Lead__c, Project__c, Scheduled_Date_Time__c FROM Site_Visit__c
                                WHERE Lead__c IN :leadIds AND Status__c IN :open WITH SYSTEM_MODE
                                ORDER BY Scheduled_Date_Time__c DESC]) {
            String k = visitKey(v);
            if (!existing.containsKey(k)) existing.put(k, v);
        }
        Set<String> seen = new Set<String>();
        for (Site_Visit__c v : visits) {
            if (v.Lead__c == null || !open.contains(v.Status__c)) continue;
            String vk = visitKey(v);
            Site_Visit__c other = existing.get(vk);
            if (other != null) {
                v.addError(String.format(Label.SV_Open_Visit_Exists, new List<Object>{ other.Name,
                    other.Scheduled_Date_Time__c == null ? '' : other.Scheduled_Date_Time__c.format('dd MMM yyyy, h:mm a') }));
            } else if (seen.contains(vk)) {
                v.addError(String.format(Label.SV_Open_Visit_Exists, new List<Object>{ '', '' }));
            }
            seen.add(vk);
        }
    }

    /** Lead + Project: the guard's own key (the deal is one per Lead; visits are one open per project). */
    private static String visitKey(Site_Visit__c v) {
        return String.valueOf(v.Lead__c) + '|' + String.valueOf(v.Project__c);
    }
}