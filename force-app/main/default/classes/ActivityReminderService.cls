/**
 * ActivityReminderService
 * -----------------------
 * Shows what is due / overdue / escalated in the Lead's Activity "Upcoming & Overdue" section
 * as open reminder Tasks (Activity.Reminder_Key__c = the item they mirror):
 *  - open Follow-Up (Lead SLA Setting open statuses)  -> "Follow-up F-001: <subject> (<type>)",
 *    due on its date, owner = follow-up owner; "ESCALATED - ..." + High when Escalated__c.
 *  - first-call SLA (no call yet, First Call SLA status) -> "First call due - SLA <time>",
 *    owner = lead owner; "ESCALATED - ..." + High once SLA_Escalated__c.
 *  - inactive lead (Inactive__c) -> "No activity - follow up", "ESCALATED - ..." once notified.
 * A reminder is updated while its item stays open and DELETED when the item is done (follow-up
 * completed / cancelled, first call logged, activity again), so the history is not cluttered.
 * Reminder tasks are not calls: they never count as lead activity for the SLA.
 * Texts: Custom Labels Reminder_*.
 */
public without sharing class ActivityReminderService {

    public static final String KEY_SLA = 'SLA:';
    public static final String KEY_IDLE = 'IDLE:';

    public static Boolean disabled = false;

    // ------------------------------------------------------------------ follow-ups

    public static void syncFollowUps(List<Follow_Up__c> followUps) {
        if (disabled || followUps == null || followUps.isEmpty()) return;
        Set<String> open = LeadSlaService.csv(LeadSlaService.setting().Follow_Up_Open_Statuses__c);
        Map<String, Task> wanted = new Map<String, Task>();
        Set<String> keys = new Set<String>();
        for (Follow_Up__c f : followUps) {
            keys.add(f.Id);
            if (f.Lead__c == null || !open.contains(f.Status__c) || f.Scheduled_Date__c == null || !LeadSlaService.isUser(f.OwnerId)) continue;
            String subject = String.format(Label.Reminder_Follow_Up, new List<Object>{
                f.Name, String.isBlank(f.Subject__c) ? '' : f.Subject__c, String.isBlank(f.Follow_Up_Type__c) ? '' : f.Follow_Up_Type__c });
            wanted.put(f.Id, task(f.Lead__c, f.OwnerId, f.Scheduled_Date__c, subject, f.Escalated__c == true,
                String.format(Label.Reminder_Due_At, new List<Object>{ fmt(f.Scheduled_Date__c) })));
        }
        apply(keys, wanted);
    }

    public static void removeFollowUps(List<Follow_Up__c> followUps) {
        if (disabled || followUps == null) return;
        Set<String> keys = new Set<String>();
        for (Follow_Up__c f : followUps) keys.add(f.Id);
        apply(keys, new Map<String, Task>());
    }

    // ------------------------------------------------------------------ SLA / inactivity

    /** Lead after insert / update: first-call SLA and inactivity reminders. */
    public static void syncLeads(List<Lead> leads, Map<Id, Lead> oldMap) {
        if (disabled || leads == null || leads.isEmpty() || !LeadSlaService.isActive()) return;
        List<Lead> changed = new List<Lead>();
        for (Lead l : leads) {
            Lead o = oldMap == null ? null : oldMap.get(l.Id);
            if (o == null || l.OwnerId != o.OwnerId || l.Status != o.Status || l.SLA_Due__c != o.SLA_Due__c
                    || l.First_Call_Date_Time__c != o.First_Call_Date_Time__c || l.SLA_Escalated__c != o.SLA_Escalated__c
                    || l.Inactive__c != o.Inactive__c || l.Inactivity_Notified__c != o.Inactivity_Notified__c
                    || l.IsConverted != o.IsConverted) changed.add(l);
        }
        if (!changed.isEmpty()) syncLeadReminders(changed);
    }

    public static void syncLeadReminders(List<Lead> leads) {
        Set<String> closed = LeadSlaService.closedStatuses();
        Map<String, Task> wanted = new Map<String, Task>();
        Set<String> keys = new Set<String>();
        for (Lead l : leads) {
            keys.add(KEY_SLA + l.Id);
            keys.add(KEY_IDLE + l.Id);
            Boolean openLead = !l.IsConverted && !closed.contains(l.Status) && LeadSlaService.isUser(l.OwnerId);
            if (!openLead) continue;
            if (l.First_Call_Date_Time__c == null && l.SLA_Due__c != null && l.Assigned_Date_Time__c != null
                    && LeadSlaService.firstCallSlaApplies(l.Status)) {
                wanted.put(KEY_SLA + l.Id, task(l.Id, l.OwnerId, l.SLA_Due__c,
                    String.format(Label.Reminder_First_Call, new List<Object>{ fmt(l.SLA_Due__c) }), l.SLA_Escalated__c == true,
                    String.format(Label.Reminder_Due_At, new List<Object>{ fmt(l.SLA_Due__c) })));
            }
            if (l.Inactive__c == true && LeadSlaService.inactivityApplies(l.Status)) {
                Datetime since = l.Last_Activity_Date_Time__c != null ? l.Last_Activity_Date_Time__c : System.now();
                wanted.put(KEY_IDLE + l.Id, task(l.Id, l.OwnerId, System.now(),
                    String.format(Label.Reminder_Inactive, new List<Object>{ fmt(since) }), l.Inactivity_Notified__c == true, null));
            }
        }
        apply(keys, wanted);
    }

    // ------------------------------------------------------------------ helpers

    private static Task task(Id leadId, Id ownerId, Datetime due, String subject, Boolean escalated, String description) {
        return new Task(WhoId = leadId, OwnerId = ownerId, TaskSubtype = 'Task', Status = 'Not Started',
            ActivityDate = due == null ? Date.today() : Date.valueOf(due.format('yyyy-MM-dd', LeadSlaService.timeZoneFor(new User()))),
            Priority = escalated ? 'High' : 'Normal',
            Subject = ((escalated ? Label.Reminder_Escalated_Prefix + ' ' : '') + subject).abbreviate(255),
            Description = description);
    }

    /** Upserts the wanted reminders, deletes the ones no longer wanted (for these keys). */
    private static void apply(Set<String> keys, Map<String, Task> wanted) {
        if (keys.isEmpty()) return;
        Map<String, Task> existing = new Map<String, Task>();
        List<Task> extra = new List<Task>();
        for (Task t : [SELECT Id, Reminder_Key__c, Subject, ActivityDate, Priority, OwnerId, Description FROM Task
                       WHERE Reminder_Key__c IN :keys AND IsClosed = false]) {
            if (existing.containsKey(t.Reminder_Key__c)) extra.add(t); else existing.put(t.Reminder_Key__c, t);
        }
        List<Task> inserts = new List<Task>();
        List<Task> updates = new List<Task>();
        List<Task> deletes = new List<Task>(extra);
        for (String k : keys) {
            Task w = wanted.get(k);
            Task e = existing.get(k);
            if (w == null) { if (e != null) deletes.add(e); continue; }
            w.Reminder_Key__c = k;
            if (e == null) { inserts.add(w); continue; }
            if (e.Subject != w.Subject || e.ActivityDate != w.ActivityDate || e.Priority != w.Priority || e.OwnerId != w.OwnerId
                    || e.Description != w.Description) {
                updates.add(new Task(Id = e.Id, Subject = w.Subject, ActivityDate = w.ActivityDate, Priority = w.Priority,
                                     OwnerId = w.OwnerId, Description = w.Description));
            }
        }
        List<String> errors = new List<String>();
        if (!inserts.isEmpty()) collect(Database.insert(inserts, false), errors);
        if (!updates.isEmpty()) collect(Database.update(updates, false), errors);
        if (!deletes.isEmpty()) {
            for (Database.DeleteResult r : Database.delete(deletes, false)) if (!r.isSuccess()) errors.add(r.getErrors()[0].getMessage());
        }
        if (!errors.isEmpty()) System.debug(LoggingLevel.ERROR, 'Reminder tasks: ' + String.join(errors, '; '));
    }

    private static void collect(Database.SaveResult[] results, List<String> errors) {
        for (Database.SaveResult r : results) if (!r.isSuccess()) errors.add(r.getErrors()[0].getMessage());
    }

    private static String fmt(Datetime d) {
        return d == null ? '' : d.format(Label.Email_Activity_Time_Format, LeadSlaService.timeZoneFor(new User()));
    }
}