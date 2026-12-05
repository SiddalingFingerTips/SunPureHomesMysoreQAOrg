/**
 * OpportunityStageService
 * -----------------------
 * Moves the Lead's Opportunity FORWARD along its stages as the sales work happens:
 *  - Site Visit open (Site Visit Setting.Open_Visit_Statuses__c)  -> Opportunity_Stage_Scheduled__c
 *  - Site Visit completed (Completed_Status__c)                   -> Opportunity_Stage_Completed__c
 *  - a Revisit (Visit Type = Revisit_Type__c) uses Opportunity_Stage_Revisit_Scheduled__c /
 *    Opportunity_Stage_Revisit_Completed__c instead (when set)
 *  - call outcome option with Call Response Option.Opportunity_Stage__c (e.g. Follow Up -> Follow-Up)
 * Never moves a stage backward (OpportunityStage.SortOrder), never touches a closed (Lost /
 * Booked) Opportunity; the Sales Manager can still change the stage by hand.
 */
public without sharing class OpportunityStageService {

    /** SiteVisitTrigger after insert / update. */
    public static void fromSiteVisits(List<Site_Visit__c> visits, Map<Id, Site_Visit__c> oldMap) {
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        if (s.Active__c != true) return;
        Set<String> open = LeadSlaService.csv(s.Open_Visit_Statuses__c);
        Map<Id, String> target = new Map<Id, String>();
        for (Site_Visit__c v : visits) {
            if (v.Opportunity__c == null) continue;
            Site_Visit__c old = oldMap == null ? null : oldMap.get(v.Id);
            Boolean changed = old == null || v.Status__c != old.Status__c || v.Opportunity__c != old.Opportunity__c;
            if (!changed) continue;
            Boolean revisit = String.isNotBlank(s.Revisit_Type__c) && v.Visit_Type__c == s.Revisit_Type__c;
            String doneStage = revisit && String.isNotBlank(s.Opportunity_Stage_Revisit_Completed__c)
                ? s.Opportunity_Stage_Revisit_Completed__c : s.Opportunity_Stage_Completed__c;
            String openStage = revisit && String.isNotBlank(s.Opportunity_Stage_Revisit_Scheduled__c)
                ? s.Opportunity_Stage_Revisit_Scheduled__c : s.Opportunity_Stage_Scheduled__c;
            String stage = v.Status__c == s.Completed_Status__c ? doneStage
                         : open.contains(v.Status__c) ? openStage : null;
            if (String.isBlank(stage)) continue;
            String current = target.get(v.Opportunity__c);
            if (current == null || order(stage) > order(current)) target.put(v.Opportunity__c, stage);
        }
        advance(target);
    }

    /** Call outcome: the open Opportunity of the Lead moves to the option's stage. */
    public static void fromCall(Id leadId, String stage) {
        if (leadId == null || String.isBlank(stage)) return;
        Map<Id, String> target = new Map<Id, String>();
        // several projects: only the deal of the Lead's current project moves (else all open ones)
        Id project = [SELECT Project__c FROM Lead WHERE Id = :leadId].Project__c;
        List<Opportunity> open = [SELECT Id, Project__c FROM Opportunity WHERE Lead__c = :leadId AND IsClosed = false];
        Boolean hasProjectDeal = false;
        for (Opportunity o : open) if (project != null && o.Project__c == project) hasProjectDeal = true;
        for (Opportunity o : open) if (!hasProjectDeal || o.Project__c == project) target.put(o.Id, stage);
        advance(target);
    }

    /** Sets each Opportunity to its target stage when that is further along. */
    public static void advance(Map<Id, String> target) {
        target.remove(null);
        if (target.isEmpty()) return;
        List<Opportunity> updates = new List<Opportunity>();
        for (Opportunity o : [SELECT Id, StageName, IsClosed FROM Opportunity WHERE Id IN :target.keySet()]) {
            String want = target.get(o.Id);
            if (o.IsClosed || order(want) == null || !canMove(o.StageName, want)) continue;
            updates.add(new Opportunity(Id = o.Id, StageName = want));
        }
        if (updates.isEmpty()) return;
        List<String> errors = new List<String>();
        Database.SaveResult[] res = Database.update(updates, false);
        for (Integer i = 0; i < res.size(); i++) {
            if (!res[i].isSuccess()) errors.add(updates[i].Id + ': ' + res[i].getErrors()[0].getMessage());
        }
        if (!errors.isEmpty()) {
            Database.insert(new Integration_Log__c(Apex_Class__c = 'OpportunityStageService', Status_Code__c = 'WARN',
                Error_Message__c = String.join(errors, '\n').abbreviate(32000)), false);
        }
    }

    private static Map<String, Integer> sortOrder;

    /** Position of an open stage; null for an unknown or closed stage. */
    @TestVisible
    private static Integer order(String stage) {
        if (sortOrder == null) {
            sortOrder = new Map<String, Integer>();
            for (OpportunityStage st : [SELECT ApiName, SortOrder FROM OpportunityStage WHERE IsActive = true AND IsClosed = false]) {
                sortOrder.put(st.ApiName, st.SortOrder);
            }
        }
        return stage == null ? null : sortOrder.get(stage);
    }

    /** True when a call would really change the stage: a later open stage, or a closed stage (Lost). */
    public static Boolean movesForward(String current, String want) {
        if (String.isBlank(want) || want == current) return false;
        if (order(want) == null) return true;   // closed stage (e.g. Lost from Not Interested)
        return canMove(current, want);
    }

    /**
     * Forward only - except the revisit loop: another revisit after a completed one takes the
     * Opportunity from Revisit Completed back to Revisit Scheduled (Site Visit Setting stages).
     */
    private static Boolean canMove(String current, String want) {
        if (order(want) > nvl(order(current))) return true;
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        return String.isNotBlank(s.Opportunity_Stage_Revisit_Scheduled__c)
            && want == s.Opportunity_Stage_Revisit_Scheduled__c
            && current == s.Opportunity_Stage_Revisit_Completed__c;
    }

    private static Integer nvl(Integer i) { return i == null ? 0 : i; }
}