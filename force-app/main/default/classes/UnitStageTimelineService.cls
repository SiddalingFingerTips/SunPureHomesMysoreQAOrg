/**
 * Hover details for the Unit Booking Status path (unitStatusPath): when the unit entered each status,
 * who moved it and how long it stayed - built from Unit field history of Booking_Status__c with the
 * same stage logic as the Lead path (LeadStageTimelineService.build). Status order = picklist order in Setup.
 * Units changed before history tracking start with their creation date.
 */
public with sharing class UnitStageTimelineService {

    @AuraEnabled(cacheable=false)
    public static LeadStageTimelineService.Timeline getTimeline(Id unitId) {
        Unit__c u = [SELECT Id, Booking_Status__c, CreatedDate, CreatedBy.Name FROM Unit__c WHERE Id = :unitId WITH SYSTEM_MODE];
        List<Unit__History> rows = [SELECT Field, OldValue, NewValue, CreatedDate, CreatedBy.Name FROM Unit__History
                                    WHERE ParentId = :unitId AND Field = 'Booking_Status__c'
                                    WITH SYSTEM_MODE ORDER BY CreatedDate ASC, Id ASC];
        return LeadStageTimelineService.build(u.Booking_Status__c, u.CreatedDate, u.CreatedBy.Name,
                                              toChanges(rows), System.now(), statusOrder());
    }

    private static List<LeadStageTimelineService.Change> toChanges(List<Unit__History> rows) {
        List<LeadStageTimelineService.Change> changes = new List<LeadStageTimelineService.Change>();
        for (Unit__History h : rows) changes.add(toChange(h.CreatedDate, h.OldValue, h.NewValue, h.CreatedBy.Name));
        return changes;
    }

    /** One status change (tests call it directly: field history can not be created in tests). */
    @TestVisible
    private static LeadStageTimelineService.Change toChange(Datetime at, Object oldValue, Object newValue, String actor) {
        String o = oldValue == null ? null : String.valueOf(oldValue);
        String n = newValue == null ? null : String.valueOf(newValue);
        return new LeadStageTimelineService.Change('Status', at, o, n, actor);
    }

    /** value -> label in Setup order (active values). */
    @TestVisible
    private static List<List<String>> statusOrder() {
        List<List<String>> order = new List<List<String>>();
        for (Schema.PicklistEntry e : Unit__c.Booking_Status__c.getDescribe().getPicklistValues()) {
            if (e.isActive()) order.add(new List<String>{ e.getValue(), e.getLabel() });
        }
        return order;
    }
}