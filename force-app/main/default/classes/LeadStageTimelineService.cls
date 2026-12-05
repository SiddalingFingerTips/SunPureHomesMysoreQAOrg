/**
 * LeadStageTimelineService
 * ------------------------
 * Backs the "leadStageTimeline" component on the Lead record page: when the
 * lead entered each status, who moved it, how long it stayed, plus owner
 * changes - built from Lead field history (Status and Owner are tracked).
 *
 * Stage order and labels come from Setup (LeadStatus.SortOrder), nothing is
 * hard-coded. A lead created before history tracking simply starts with its
 * creation date.
 */
public with sharing class LeadStageTimelineService {

    public class Stage {
        @AuraEnabled public String value;
        @AuraEnabled public String label;
        @AuraEnabled public String state;            // done | current | upcoming | skipped
        @AuraEnabled public Datetime firstEntered;
        @AuraEnabled public String enteredBy;
        @AuraEnabled public Long minutesSpent = 0;   // total time in this stage (all visits)
        @AuraEnabled public Integer visits = 0;
    }

    public class Event {
        @AuraEnabled public String kind;             // Created | Stage | Owner
        @AuraEnabled public Datetime at;
        @AuraEnabled public String fromValue;
        @AuraEnabled public String toValue;
        @AuraEnabled public String actor;
        @AuraEnabled public Long minutesSincePrevious;
    }

    public class Timeline {
        @AuraEnabled public List<Stage> stages = new List<Stage>();
        @AuraEnabled public List<Event> events = new List<Event>();
        @AuraEnabled public Long totalMinutes;
    }

    /** One history row (also used by tests, which can not create field history). */
    public class Change {
        public String field;
        public Datetime at;
        public String oldValue;
        public String newValue;
        public String actor;
        public Change(String f, Datetime a, String o, String n, String b) {
            field = f; at = a; oldValue = o; newValue = n; actor = b;
        }
    }

    @AuraEnabled(cacheable=false)
    public static Timeline getTimeline(Id leadId) {
        Lead l = [SELECT Id, Status, CreatedDate, CreatedBy.Name FROM Lead WHERE Id = :leadId];
        List<Change> changes = new List<Change>();
        for (LeadHistory h : [SELECT Field, OldValue, NewValue, CreatedDate, CreatedBy.Name FROM LeadHistory
                              WHERE LeadId = :leadId AND Field IN ('Status', 'Owner')
                              ORDER BY CreatedDate ASC, Id ASC]) {
            String o = h.OldValue == null ? null : String.valueOf(h.OldValue);
            String n = h.NewValue == null ? null : String.valueOf(h.NewValue);
            // Owner history has two rows per change (Id and name): keep the readable one.
            if (h.Field == 'Owner' && (isId(o) || isId(n))) continue;
            changes.add(new Change(h.Field, h.CreatedDate, o, n, h.CreatedBy.Name));
        }
        return build(l.Status, l.CreatedDate, l.CreatedBy.Name, changes, System.now(), statusOrder());
    }

    /** value -> label in Setup order. */
    @TestVisible
    private static List<List<String>> statusOrder() {
        List<List<String>> order = new List<List<String>>();
        for (LeadStatus s : [SELECT ApiName, MasterLabel FROM LeadStatus ORDER BY SortOrder]) {
            order.add(new List<String>{ s.ApiName, s.MasterLabel });
        }
        return order;
    }

    /** Also used by SiteVisitTimelineService (same stage logic for the Site Visit path). */
    public static Timeline build(String currentStatus, Datetime createdAt, String createdBy,
                                  List<Change> changes, Datetime now, List<List<String>> order) {
        Timeline t = new Timeline();

        // Status at creation = old value of the first status change, else the current status.
        String initial = currentStatus;
        for (Change c : changes) if (c.field == 'Status') { initial = c.oldValue; break; }

        // Stage visits: (status, start, by)
        List<Change> visits = new List<Change>{ new Change('Status', createdAt, null, initial, createdBy) };
        for (Change c : changes) if (c.field == 'Status') visits.add(c);

        Map<String, Stage> byValue = new Map<String, Stage>();
        Integer currentIndex = -1;
        for (Integer i = 0; i < order.size(); i++) {
            Stage s = new Stage();
            s.value = order[i][0];
            s.label = order[i][1];
            byValue.put(s.value, s);
            t.stages.add(s);
            if (s.value == currentStatus) currentIndex = i;
        }
        for (Integer i = 0; i < visits.size(); i++) {
            Change v = visits[i];
            Datetime endAt = i + 1 < visits.size() ? visits[i + 1].at : now;
            Stage s = byValue.get(v.newValue);
            if (s == null) continue;                          // status no longer in Setup
            if (s.firstEntered == null) { s.firstEntered = v.at; s.enteredBy = v.actor; }
            s.visits++;
            s.minutesSpent += minutesBetween(v.at, endAt);
        }
        for (Integer i = 0; i < t.stages.size(); i++) {
            Stage s = t.stages[i];
            if (i == currentIndex) s.state = 'current';
            else if (s.visits > 0) s.state = 'done';
            else if (currentIndex >= 0 && i < currentIndex) s.state = 'skipped';
            else s.state = 'upcoming';
        }

        // Journey: creation, then every stage / owner change in time order.
        Event created = new Event();
        created.kind = 'Created';
        created.at = createdAt;
        created.toValue = labelOf(byValue, initial);
        created.actor = createdBy;
        t.events.add(created);
        Datetime previous = createdAt;
        for (Change c : changes) {
            Event e = new Event();
            e.kind = c.field == 'Status' ? 'Stage' : 'Owner';
            e.at = c.at;
            e.fromValue = c.field == 'Status' ? labelOf(byValue, c.oldValue) : c.oldValue;
            e.toValue = c.field == 'Status' ? labelOf(byValue, c.newValue) : c.newValue;
            e.actor = c.actor;
            e.minutesSincePrevious = minutesBetween(previous, c.at);
            previous = c.at;
            t.events.add(e);
        }
        t.totalMinutes = minutesBetween(createdAt, now);
        return t;
    }

    private static String labelOf(Map<String, Stage> byValue, String value) {
        Stage s = value == null ? null : byValue.get(value);
        return s == null ? value : s.label;
    }

    private static Long minutesBetween(Datetime a, Datetime b) {
        if (a == null || b == null || b < a) return 0;
        return (b.getTime() - a.getTime()) / 60000L;
    }

    private static Boolean isId(String v) {
        if (v == null || (v.length() != 15 && v.length() != 18)) return false;
        try {
            Schema.SObjectType t = ((Id) v).getSObjectType();
            return t == User.SObjectType || t == Group.SObjectType;
        } catch (Exception e) {
            return false;   // not an Id: a user / queue name
        }
    }
}