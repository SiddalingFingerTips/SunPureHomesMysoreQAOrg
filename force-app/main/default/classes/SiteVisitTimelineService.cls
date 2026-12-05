/**
 * SiteVisitTimelineService
 * ------------------------
 * Backs the "siteVisitStatusPath" component on the Site Visit record page: for each
 * Status the visit went through - when, by whom, how long - from Site Visit field
 * history (Status__c is tracked), plus the visit details that belong to a step:
 *   first (new-visit) status : the visit date / time
 *   Rescheduled status       : the new date / time and the reason
 *   Completed status         : completed time, customer checked in by QR
 *   Cancelled (any other end): the cancellation reason
 * Step order = Status__c picklist order (Setup); status names from Site Visit Setting.
 */
public with sharing class SiteVisitTimelineService {

    public class Result {
        @AuraEnabled public List<LeadStageTimelineService.Stage> stages;
        @AuraEnabled public Map<String, List<String>> notes = new Map<String, List<String>>();
    }

    @AuraEnabled(cacheable=false)
    public static Result getTimeline(Id visitId) {
        Site_Visit__c v = [SELECT Id, Status__c, CreatedDate, CreatedBy.Name, Scheduled_Date_Time__c,
                                  Re_scheduled_Date_Time__c, Reason_for_Rescheduling__c, Cancellation_Reason__c,
                                  Cancelled_Reason__c, Completed_Date_Time__c, Completed_By_Scan__c, Scanned_At__c
                           FROM Site_Visit__c WHERE Id = :visitId];
        List<LeadStageTimelineService.Change> changes = new List<LeadStageTimelineService.Change>();
        for (Site_Visit__History h : [SELECT Field, OldValue, NewValue, CreatedDate, CreatedBy.Name
                                      FROM Site_Visit__History
                                      WHERE ParentId = :visitId AND Field = 'Status__c'
                                      ORDER BY CreatedDate ASC, Id ASC]) {
            changes.add(new LeadStageTimelineService.Change('Status', h.CreatedDate,
                h.OldValue == null ? null : String.valueOf(h.OldValue),
                h.NewValue == null ? null : String.valueOf(h.NewValue), h.CreatedBy.Name));
        }
        return build(v, changes, System.now(), statusOrder());
    }

    @TestVisible
    private static Result build(Site_Visit__c v, List<LeadStageTimelineService.Change> changes,
                                Datetime now, List<List<String>> order) {
        Result r = new Result();
        r.stages = LeadStageTimelineService.build(v.Status__c, v.CreatedDate,
            v.CreatedBy == null ? null : v.CreatedBy.Name, changes, now, order).stages;

        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        String tz = LeadSlaService.timeZoneFor(null);
        if (String.isNotBlank(s.New_Visit_Status__c) && v.Scheduled_Date_Time__c != null) {
            add(r, s.New_Visit_Status__c, String.format(Label.SV_Path_Visit_On, new List<Object>{ fmt(v.Scheduled_Date_Time__c, tz) }));
        }
        if (String.isNotBlank(s.Rescheduled_Status__c)) {
            if (v.Re_scheduled_Date_Time__c != null) {
                add(r, s.Rescheduled_Status__c, String.format(Label.SV_Path_New_Time, new List<Object>{ fmt(v.Re_scheduled_Date_Time__c, tz) }));
            }
            if (String.isNotBlank(v.Reason_for_Rescheduling__c)) {
                add(r, s.Rescheduled_Status__c, String.format(Label.SV_Path_Reason, new List<Object>{ v.Reason_for_Rescheduling__c }));
            }
        }
        if (String.isNotBlank(s.Completed_Status__c)) {
            if (v.Completed_Date_Time__c != null) {
                add(r, s.Completed_Status__c, String.format(Label.SV_Path_Completed_At, new List<Object>{ fmt(v.Completed_Date_Time__c, tz) }));
            }
            if (v.Completed_By_Scan__c == true) {
                add(r, s.Completed_Status__c, String.format(Label.SV_Path_Checked_In,
                    new List<Object>{ v.Scanned_At__c == null ? '' : fmt(v.Scanned_At__c, tz) }));
            }
        }
        // Cancelled: the current end status that is neither open, rescheduled nor completed
        Set<String> known = SiteVisitNotificationService.csv(s.Open_Visit_Statuses__c);
        known.add(s.Rescheduled_Status__c);
        known.add(s.Completed_Status__c);
        String reason = String.isNotBlank(v.Cancellation_Reason__c) ? v.Cancellation_Reason__c : v.Cancelled_Reason__c;
        if (String.isNotBlank(v.Status__c) && !known.contains(v.Status__c) && String.isNotBlank(reason)) {
            add(r, v.Status__c, String.format(Label.SV_Path_Reason, new List<Object>{ reason }));
        }
        return r;
    }

    /** Status__c values -> labels in picklist (Setup) order. */
    @TestVisible
    private static List<List<String>> statusOrder() {
        List<List<String>> order = new List<List<String>>();
        for (Schema.PicklistEntry e : Site_Visit__c.Status__c.getDescribe().getPicklistValues()) {
            if (e.isActive()) order.add(new List<String>{ e.getValue(), e.getLabel() });
        }
        return order;
    }

    private static void add(Result r, String status, String line) {
        if (!r.notes.containsKey(status)) r.notes.put(status, new List<String>());
        r.notes.get(status).add(line);
    }

    private static String fmt(Datetime d, String tz) {
        return d.format(Label.SV_Date_Format, tz);
    }
}