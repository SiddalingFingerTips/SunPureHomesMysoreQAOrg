/**
 * Steps for the Opportunity stage path (c/opportunityStagePath).
 * Active stages in Setup order; the closed stages are shown as their own steps
 * (Closed Won / Closed Lost) instead of the standard single "Closed" step.
 */
public with sharing class OpportunityStagePathService {

    public class Step {
        @AuraEnabled public String value;
        @AuraEnabled public String label;
        @AuraEnabled public Boolean closed;
        @AuraEnabled public Boolean won;
    }

    @AuraEnabled(cacheable=true)
    public static List<Step> getStages() {
        List<Step> open = new List<Step>();
        List<Step> wonSteps = new List<Step>();
        List<Step> lostSteps = new List<Step>();
        for (OpportunityStage s : [SELECT ApiName, MasterLabel, IsClosed, IsWon
                                   FROM OpportunityStage WHERE IsActive = true ORDER BY SortOrder]) {
            Step st = new Step();
            st.value = s.ApiName;
            st.closed = s.IsClosed;
            st.won = s.IsWon;
            if (!s.IsClosed) {
                st.label = s.MasterLabel;
                open.add(st);
            } else if (s.IsWon) {
                st.label = Label.Opp_Path_Closed_Won;
                wonSteps.add(st);
            } else {
                st.label = Label.Opp_Path_Closed_Lost;
                lostSteps.add(st);
            }
        }
        open.addAll(wonSteps);
        open.addAll(lostSteps);
        return open;
    }

    /** Steps for one Opportunity: the same full path for every Opportunity (revisit steps always shown). */
    @AuraEnabled(cacheable=false)
    public static List<Step> getPath(Id opportunityId) {
        return getStages();
    }

    /**
     * Hover history per stage (entered on / by / time in stage) from the standard
     * Opportunity stage history; same logic as the Lead path (LeadStageTimelineService).
     */
    @AuraEnabled(cacheable=false)
    public static LeadStageTimelineService.Timeline getTimeline(Id opportunityId) {
        Opportunity o = [SELECT StageName, CreatedDate, CreatedBy.Name FROM Opportunity WHERE Id = :opportunityId];
        List<OpportunityHistory> rows = [SELECT StageName, CreatedDate, CreatedBy.Name FROM OpportunityHistory
                                         WHERE OpportunityId = :opportunityId ORDER BY CreatedDate ASC, Id ASC];
        return buildTimeline(o.StageName, o.CreatedDate, o.CreatedBy.Name, rows, System.now());
    }

    @TestVisible
    private static LeadStageTimelineService.Timeline buildTimeline(String currentStage, Datetime createdAt,
            String createdBy, List<OpportunityHistory> rows, Datetime now) {
        // History has a row per save (amount, date...): keep only the rows where the stage changed.
        List<LeadStageTimelineService.Change> changes = new List<LeadStageTimelineService.Change>();
        String previous;
        for (Integer i = 0; i < rows.size(); i++) {
            OpportunityHistory h = rows[i];
            if (i == 0) { previous = h.StageName; continue; }   // first row = stage at creation
            if (h.StageName == previous) continue;
            changes.add(new LeadStageTimelineService.Change('Status', h.CreatedDate, previous, h.StageName,
                    h.CreatedBy == null ? null : h.CreatedBy.Name));
            previous = h.StageName;
        }
        List<List<String>> order = new List<List<String>>();
        for (Step s : getStages()) order.add(new List<String>{ s.value, s.label });
        return LeadStageTimelineService.build(currentStage, createdAt, createdBy, changes, now, order);
    }
}