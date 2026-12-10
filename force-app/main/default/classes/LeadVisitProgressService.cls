/**
 * LeadVisitProgressService
 * ------------------------
 * A customer can deal with several projects (one Opportunity per project). The Lead status shows
 * the BEST progress across all projects and never goes back because of one project's visit:
 *  - any visit completed (any project)      -> the Lead stays at least Site Visit Completed
 *  - else any visit still open (scheduled)  -> at least Site Visit Scheduled
 * Applied (LeadTrigger before update) when something sets the status to Interested or Site Visit
 * Scheduled - e.g. the visit flows when another project's visit is created / cancelled, or a
 * re-schedule (old visit cancelled, then the new one created). Status names: Custom Labels
 * Lead_Status_Interested / Lead_Status_Visit_Scheduled / Lead_Status_Visit_Completed;
 * visit statuses: Site Visit Setting (Completed_Status__c, Open_Visit_Statuses__c).
 */
public without sharing class LeadVisitProgressService {

    /** Set while the call popup re-schedules a visit (cancel + create): no flip to Interested. */
    public static Boolean rescheduling = false;

    public static void keepBestProgress(List<Lead> leads, Map<Id, Lead> oldMap) {
        String interested = Label.Lead_Status_Interested;
        String scheduled = Label.Lead_Status_Visit_Scheduled;
        String completed = Label.Lead_Status_Visit_Completed;
        List<Lead> check = new List<Lead>();
        for (Lead l : leads) {
            Lead old = oldMap.get(l.Id);
            if (l.Status == old.Status) continue;
            if (l.Status == interested || l.Status == scheduled) check.add(l);
        }
        if (check.isEmpty()) return;

        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        Set<String> open = LeadSlaService.csv(s.Open_Visit_Statuses__c);
        Set<Id> hasCompleted = new Set<Id>(), hasOpen = new Set<Id>();
        for (Site_Visit__c v : [SELECT Lead__c, Status__c FROM Site_Visit__c WHERE Lead__c IN :new Map<Id, Lead>(check).keySet()]) {
            if (String.isNotBlank(s.Completed_Status__c) && v.Status__c == s.Completed_Status__c) hasCompleted.add(v.Lead__c);
            else if (open.contains(v.Status__c)) hasOpen.add(v.Lead__c);
        }
        for (Lead l : check) {
            Lead old = oldMap.get(l.Id);
            if (hasCompleted.contains(l.Id)) {
                l.Status = completed;                                   // a project's visit is done
            } else if (hasOpen.contains(l.Id) && l.Status == interested) {
                l.Status = scheduled;                                   // another visit is still coming
            } else if (rescheduling && l.Status == interested) {
                l.Status = old.Status;                                  // old visit cancelled, new one follows
            }
        }
    }

    /**
     * A booked customer reopened by a new enquiry (Lead.Reopened_From_Booking_On__c filled, cleared
     * when a NEW visit is completed - LeadOpportunityService.resumeAfterNewVisit) needs a new site
     * visit: its older completed visits do not count. While the field is filled, Site Visit Completed
     * is held back:
     *  - a visit is still open (scheduled)  -> Site Visit Scheduled (e.g. keepBestProgress found an
     *    older completed visit when the new visit was scheduled)
     *  - no open visit                      -> error (Custom Label Lead_New_Visit_Required)
     * LeadTrigger before update, right after keepBestProgress.
     */
    public static void holdForNewVisit(List<Lead> leads, Map<Id, Lead> oldMap) {
        String completed = Label.Lead_Status_Visit_Completed;
        List<Lead> check = new List<Lead>();
        for (Lead l : leads) {
            if (l.Reopened_From_Booking_On__c == null || l.Status != completed) continue;
            if (oldMap.get(l.Id).Status == completed) continue;
            check.add(l);
        }
        if (check.isEmpty()) return;

        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        Set<String> open = LeadSlaService.csv(s == null ? null : s.Open_Visit_Statuses__c);
        Set<Id> hasOpen = new Set<Id>();
        if (!open.isEmpty()) {
            for (Site_Visit__c v : [SELECT Lead__c FROM Site_Visit__c
                                    WHERE Lead__c IN :new Map<Id, Lead>(check).keySet() AND Status__c IN :open]) {
                hasOpen.add(v.Lead__c);
            }
        }
        for (Lead l : check) {
            if (hasOpen.contains(l.Id)) {
                l.Status = Label.Lead_Status_Visit_Scheduled;          // the new visit is still to come
            } else {
                l.Status.addError(Label.Lead_New_Visit_Required);
            }
        }
    }
}