/**
 * LeadSlaService (BRD 4.2 - SLA and TAT, Pre-Sales)
 * ---------------------------------------------------
 * Stamps and maintains the Lead SLA fields. Timings come from
 * Lead_SLA_Setting__mdt.Default, the calendar from Business Hours + Holidays
 * and each owner's User.Weekly_Off__c.
 *
 *  - Assignment (new lead / owner change): Assigned Date-Time, SLA Due
 *    (+30 working minutes), first reminder time, escalation time. The clock
 *    starts at the next working moment when assigned outside working hours.
 *  - Activity (call, completed task, meeting, follow-up, status change):
 *    Last Activity; clears Inactive. A call attempt (Call Detail, call Task or
 *    completed follow-up) sets First Call Date-Time, First Response Time and
 *    SLA Breached.
 *
 * Nothing business-specific is hard-coded:
 *  - timings, calendars, CRM Admin group, closed statuses, call task types,
 *    completed follow-up status, notification type -> Lead_SLA_Setting__mdt
 *  - converted status and re-open (default) status -> Lead Status in Setup
 *  - time zone -> the Business Hours record's own time zone
 *  - alert texts -> Custom Labels Lead_SLA_*
 *
 * Escalations only notify. This class never changes the lead owner.
 * Reminders / escalations / inactivity alerts are sent by LeadSlaMonitor.
 */
public without sharing class LeadSlaService {

    // ---------------------------------------------------------------- settings
    @TestVisible private static Lead_SLA_Setting__mdt settingOverride;
    private static Lead_SLA_Setting__mdt cachedSetting;

    public static Lead_SLA_Setting__mdt setting() {
        if (settingOverride != null) return settingOverride;
        if (cachedSetting == null) {
            cachedSetting = Lead_SLA_Setting__mdt.getInstance('Default');
            // No settings record = engine switched off (no hard-coded defaults).
            if (cachedSetting == null) cachedSetting = new Lead_SLA_Setting__mdt(Active__c = false);
        }
        return cachedSetting;
    }

    public static Boolean isActive() { return setting().Active__c == true; }

    /** Comma separated text -> trimmed set. */
    public static Set<String> csv(String s) {
        Set<String> out = new Set<String>();
        if (String.isBlank(s)) return out;
        for (String p : s.split(',')) if (String.isNotBlank(p)) out.add(p.trim());
        return out;
    }

    private static Set<String> closedCache;
    private static String reopenCache;

    /** Settings' Closed Statuses + the converted status from Setup. */
    public static Set<String> closedStatuses() {
        if (closedCache == null || settingOverride != null) {
            closedCache = csv(setting().Closed_Statuses__c);
            for (LeadStatus s : [SELECT ApiName, IsDefault, IsConverted FROM LeadStatus]) {
                if (s.IsConverted) closedCache.add(s.ApiName);
                if (s.IsDefault) reopenCache = s.ApiName;
            }
        }
        return closedCache;
    }

    /**
     * Statuses on which the first-call SLA runs (Settings' First Call SLA Statuses,
     * e.g. New). Empty set = every open status.
     */
    public static Set<String> firstCallStatuses() {
        return csv(setting().First_Call_SLA_Statuses__c);
    }

    /** True when the first-call SLA (breach / reminders / escalation) applies to this status. */
    public static Boolean firstCallSlaApplies(String status) {
        Set<String> s = firstCallStatuses();
        return s.isEmpty() || s.contains(status);
    }

    /** Statuses on which a lead can become Inactive (Settings' Inactivity Statuses). Empty = all open. */
    public static Set<String> inactivityStatuses() {
        return csv(setting().Inactivity_Statuses__c);
    }

    public static Boolean inactivityApplies(String status) {
        Set<String> s = inactivityStatuses();
        return s.isEmpty() || s.contains(status);
    }

    /** The default Lead Status in Setup (a lead moved back to it is re-opened). */
    public static String reopenStatus() {
        closedStatuses();
        return reopenCache;
    }

    /** Number setting as Integer (0 when blank). */
    public static Integer minutesOf(Decimal d) {
        return d == null ? 0 : d.intValue();
    }

    // ---------------------------------------------------------------- trigger hooks (LeadTrigger)

    /** Before insert, after round robin has set the owner. */
    public static void onBeforeInsert(List<Lead> leads) {
        if (!isActive()) return;
        List<Lead> toStamp = new List<Lead>();
        for (Lead l : leads) {
            if (isUser(l.OwnerId) && !closedStatuses().contains(l.Status)) {
                l.SLA_Breached__c = false;    // a new lead starts clean
                l.SLA_Escalated__c = false;
                toStamp.add(l);
            }
        }
        stampAssignment(toStamp, System.now());
    }

    /** Before update: owner change restarts the SLA; a status change is activity. */
    public static void onBeforeUpdate(List<Lead> leads, Map<Id, Lead> oldMap) {
        if (!isActive()) return;
        Datetime now = System.now();
        List<Lead> toStamp = new List<Lead>();
        String reopen = reopenStatus();
        Set<String> closed = closedStatuses();
        for (Lead l : leads) {
            Lead old = oldMap.get(l.Id);
            Boolean ownerChanged = l.OwnerId != old.OwnerId && isUser(l.OwnerId);
            Boolean reopened = reopen != null && l.Status == reopen && old.Status != reopen;
            if ((ownerChanged || reopened) && !l.IsConverted && !closed.contains(l.Status)) {
                toStamp.add(l);
            } else if (l.Status != old.Status) {
                markActivity(l, now);
            }
        }
        stampAssignment(toStamp, now);
    }

    @TestVisible
    private static void stampAssignment(List<Lead> leads, Datetime now) {
        if (leads.isEmpty()) return;
        Map<Id, User> owners = owners(leads);
        Integer firstCall = minutesOf(setting().First_Call_Minutes__c);
        Integer escalate = minutesOf(setting().Escalation_After_Minutes__c);
        for (Lead l : leads) {
            User owner = owners.get(l.OwnerId);
            Datetime due = addWorkingMinutes(owner, now, firstCall);
            l.Assigned_Date_Time__c = now;
            l.SLA_Due__c = due;
            l.SLA_Next_Reminder__c = due;
            l.SLA_Escalation_Due__c = addWorkingMinutes(owner, now, escalate);
            l.SLA_Reminder_Count__c = 0;
            // BRD 4.2: once breached / escalated the lead stays flagged for the reports, also after a
            // reassignment. SLA_Escalation_Notified__c is per owner: the new owner can be escalated again.
            l.SLA_Escalated__c = l.SLA_Escalated__c == true;
            l.SLA_Breached__c = l.SLA_Breached__c == true;
            l.SLA_Escalation_Notified__c = false;
            l.First_Call_Date_Time__c = null;
            l.First_Response_Time_Mins__c = null;
            l.Last_Activity_Date_Time__c = now;
            l.Inactive__c = false;
            l.Inactivity_Notified__c = false;
        }
    }

    private static void markActivity(Lead l, Datetime at) {
        if (l.Last_Activity_Date_Time__c == null || at > l.Last_Activity_Date_Time__c) {
            l.Last_Activity_Date_Time__c = at;
        }
        l.Inactive__c = false;
        l.Inactivity_Notified__c = false;
    }

    // ---------------------------------------------------------------- activity hooks (Task / Event / Call Detail / Follow-up triggers)

    /**
     * Records activity on leads. activityAt: lead id -> when it happened.
     * callLeadIds: the subset that was a call attempt (first call candidates).
     */
    public static void recordActivity(Map<Id, Datetime> activityAt, Set<Id> callLeadIds) {
        if (!isActive() || activityAt.isEmpty()) return;
        Set<Id> leadIds = activityAt.keySet();
        List<Lead> leads = [
            SELECT Id, OwnerId, Status, IsConverted, Assigned_Date_Time__c, SLA_Due__c, SLA_Breached__c,
                   First_Call_Date_Time__c, Last_Activity_Date_Time__c, Inactive__c, Inactivity_Notified__c
            FROM Lead WHERE Id IN :leadIds AND IsConverted = false
        ];
        Map<Id, User> owners = owners(leads);
        List<Lead> updates = new List<Lead>();
        for (Lead l : leads) {
            Datetime at = activityAt.get(l.Id);
            Lead u = new Lead(Id = l.Id, Last_Activity_Date_Time__c = l.Last_Activity_Date_Time__c,
                              Inactive__c = l.Inactive__c, Inactivity_Notified__c = l.Inactivity_Notified__c);
            markActivity(u, at);
            if (callLeadIds.contains(l.Id) && l.First_Call_Date_Time__c == null
                    && l.Assigned_Date_Time__c != null && at >= l.Assigned_Date_Time__c) {
                u.First_Call_Date_Time__c = at;
                u.First_Response_Time_Mins__c = workingMinutesBetween(owners.get(l.OwnerId), l.Assigned_Date_Time__c, at);
                u.SLA_Breached__c = l.SLA_Breached__c == true || (l.SLA_Due__c != null && at > l.SLA_Due__c);   // an earlier breach stays
                u.SLA_Next_Reminder__c = null;
            }
            updates.add(u);
        }
        saveAndLog(updates, 'SLA activity update');
    }

    /** Task after insert / update: completed tasks and call tasks on a lead. */
    public static void fromTasks(List<Task> tasks, Map<Id, Task> oldMap) {
        Map<Id, Datetime> at = new Map<Id, Datetime>();
        Set<Id> calls = new Set<Id>();
        Set<String> callTypes = csv(setting().Call_Task_Types__c);
        // logged / automated emails (alert emails, confirmations) are not lead activity
        Set<String> ignored = csv(setting().Ignored_Task_Subtypes__c);
        for (Task t : tasks) {
            if (t.WhoId == null || t.WhoId.getSObjectType() != Lead.SObjectType) continue;
            if (t.TaskSubtype != null && ignored.contains(t.TaskSubtype)) continue;
            Task old = oldMap == null ? null : oldMap.get(t.Id);
            Boolean isCall = callTypes.contains(t.TaskSubtype) || callTypes.contains(t.Type) || t.CallType != null;
            Boolean completedNow = t.IsClosed && (old == null || !old.IsClosed);
            if (old == null && isCall || completedNow) {
                at.put(t.WhoId, System.now());
                if (isCall) calls.add(t.WhoId);
            }
        }
        recordActivity(at, calls);
    }

    /**
     * Activity Log after insert: a call on a lead is a call attempt (first call); other rows are
     * lead activity, except the ignored types (logged alert emails).
     */
    public static void fromLogs(List<Activity_Log__c> rows) {
        Map<Id, Datetime> at = new Map<Id, Datetime>();
        Set<Id> calls = new Set<Id>();
        Set<String> callTypes = csv(setting().Call_Task_Types__c);
        Set<String> ignored = csv(setting().Ignored_Task_Subtypes__c);
        for (Activity_Log__c a : rows) {
            if (a.Lead__c == null || (a.Type__c != null && ignored.contains(a.Type__c))) continue;
            at.put(a.Lead__c, a.Logged_At__c != null ? a.Logged_At__c : System.now());
            if (callTypes.contains(a.Type__c)) calls.add(a.Lead__c);
        }
        recordActivity(at, calls);
    }

    /** Event after insert: a meeting / site visit scheduled is activity. */
    public static void fromEvents(List<Event> events) {
        Map<Id, Datetime> at = new Map<Id, Datetime>();
        for (Event e : events) {
            if (e.WhoId != null && e.WhoId.getSObjectType() == Lead.SObjectType) at.put(e.WhoId, System.now());
        }
        recordActivity(at, new Set<Id>());
    }

    /** Call_Detail__c after insert: every call record is a call attempt. */
    public static void fromCallDetails(List<Call_Detail__c> calls) {
        Map<Id, Datetime> at = new Map<Id, Datetime>();
        for (Call_Detail__c c : calls) {
            Id leadId = c.Lead__c != null ? c.Lead__c : c.Case__c;
            if (leadId == null) continue;
            Datetime callAt = c.Start_Time__c != null ? c.Start_Time__c : System.now();
            if (!at.containsKey(leadId) || callAt < at.get(leadId)) at.put(leadId, callAt);
        }
        recordActivity(at, at.keySet());
    }

    /** Follow_Up__c after insert / update: logging is activity, completing it is a call attempt. */
    public static void fromFollowUps(List<Follow_Up__c> followUps, Map<Id, Follow_Up__c> oldMap) {
        Map<Id, Datetime> at = new Map<Id, Datetime>();
        Set<Id> calls = new Set<Id>();
        String done = setting().Follow_Up_Completed_Status__c;
        for (Follow_Up__c f : followUps) {
            if (f.Lead__c == null) continue;
            Follow_Up__c old = oldMap == null ? null : oldMap.get(f.Id);
            Boolean completedNow = done != null && f.Status__c == done && (old == null || old.Status__c != done);
            if (old == null || completedNow) {
                at.put(f.Lead__c, System.now());
                if (completedNow) calls.add(f.Lead__c);
            }
        }
        recordActivity(at, calls);
    }

    // ---------------------------------------------------------------- working-time calendar

    public static Map<Id, User> owners(List<Lead> leads) {
        Set<Id> ids = new Set<Id>();
        for (Lead l : leads) if (isUser(l.OwnerId)) ids.add(l.OwnerId);
        return ids.isEmpty() ? new Map<Id, User>() : new Map<Id, User>([
            SELECT Id, Name, Email, ManagerId, Manager.Name, Weekly_Off__c, IsActive FROM User WHERE Id IN :ids
        ]);
    }

    private static Map<String, Id> bhIds;
    private static Map<Id, String> bhZones;

    /** Roster hours (7 days) when the user has a weekly off, else standard Mon-Sat hours. */
    public static Id businessHoursFor(User u) {
        if (bhIds == null) {
            bhIds = new Map<String, Id>();
            bhZones = new Map<Id, String>();
            for (BusinessHours b : [SELECT Id, Name, IsDefault, TimeZoneSidKey FROM BusinessHours WHERE IsActive = true]) {
                bhIds.put(b.Name, b.Id);
                bhZones.put(b.Id, b.TimeZoneSidKey);
                if (b.IsDefault) bhIds.put('#default', b.Id);
            }
        }
        String name = (u != null && String.isNotBlank(u.Weekly_Off__c))
            ? setting().Roster_Business_Hours__c : setting().Standard_Business_Hours__c;
        Id bh = bhIds.get(name);
        return bh != null ? bh : bhIds.get('#default');
    }

    /** Time zone of the user's business hours (falls back to the org time zone). */
    public static String timeZoneFor(User u) {
        Id bh = businessHoursFor(u);     // also loads bhZones
        String tz = bh == null ? null : bhZones.get(bh);
        return tz != null ? tz : UserInfo.getTimeZone().getID();
    }

    private static Set<String> offDays(User u) {
        return (u == null || String.isBlank(u.Weekly_Off__c))
            ? new Set<String>() : new Set<String>(u.Weekly_Off__c.split(';'));
    }

    /** 00:00 local time (business hours time zone) of the day after dt. */
    private static Datetime nextLocalMidnight(Datetime dt, String tz) {
        Date d = Date.valueOf(dt.format('yyyy-MM-dd', tz)).addDays(1);
        Datetime gmtMidnight = Datetime.newInstanceGmt(d, Time.newInstance(0, 0, 0, 0));
        Integer offsetMs = TimeZone.getTimeZone(tz).getOffset(gmtMidnight);
        return gmtMidnight.addSeconds(-(offsetMs / 1000));
    }

    private static Boolean isOffDay(Set<String> offs, Datetime dt, String tz) {
        return !offs.isEmpty() && offs.contains(dt.format('EEEE', tz));
    }

    /** dt plus N working minutes for this user (business hours, holidays, weekly offs). */
    public static Datetime addWorkingMinutes(User u, Datetime start, Integer minutes) {
        Id bh = businessHoursFor(u);
        String tz = timeZoneFor(u);
        Set<String> offs = offDays(u);
        Long remaining = (Long) minutes * 60000L;
        Datetime cur = start;
        for (Integer guard = 0; guard < 60; guard++) {
            cur = BusinessHours.nextStartDate(bh, cur);
            if (isOffDay(offs, cur, tz)) { cur = nextLocalMidnight(cur, tz); continue; }
            Datetime dayEnd = nextLocalMidnight(cur, tz);
            Long availableToday = BusinessHours.diff(bh, cur, dayEnd);
            if (remaining <= availableToday) return BusinessHours.add(bh, cur, remaining);
            remaining -= availableToday;
            cur = dayEnd;
        }
        return cur;
    }

    /** Working minutes between two moments for this user. */
    public static Integer workingMinutesBetween(User u, Datetime a, Datetime b) {
        if (a == null || b == null || b <= a) return 0;
        Id bh = businessHoursFor(u);
        String tz = timeZoneFor(u);
        Set<String> offs = offDays(u);
        Long total = 0;
        Datetime cur = a;
        for (Integer guard = 0; guard < 400 && cur < b; guard++) {
            Datetime dayEnd = nextLocalMidnight(cur, tz);
            Datetime segEnd = dayEnd < b ? dayEnd : b;
            if (!isOffDay(offs, cur, tz)) total += BusinessHours.diff(bh, cur, segEnd);
            cur = dayEnd;
        }
        return (Integer) (total / 60000L);
    }

    /** True when this moment is inside the user's working time. */
    public static Boolean isWorkingNow(User u, Datetime dt) {
        return !isOffDay(offDays(u), dt, timeZoneFor(u)) && BusinessHours.isWithin(businessHoursFor(u), dt);
    }

    // ---------------------------------------------------------------- helpers

    public static Boolean isUser(Id ownerId) {
        return ownerId != null && ownerId.getSObjectType() == User.SObjectType;
    }

    public static void saveAndLog(List<SObject> records, String context) {
        if (records.isEmpty()) return;
        List<String> errors = new List<String>();
        Database.SaveResult[] results = Database.update(records, false);
        for (Integer i = 0; i < results.size(); i++) {
            if (!results[i].isSuccess()) errors.add(records[i].Id + ': ' + results[i].getErrors()[0].getMessage());
        }
        if (!errors.isEmpty()) {
            try {
                insert new Integration_Log__c(Apex_Class__c = 'LeadSlaService', Status_Code__c = 'WARN',
                    Error_Message__c = (context + ' failed:\n' + String.join(errors, '\n')).abbreviate(32000));
            } catch (Exception e) {
                System.debug(LoggingLevel.ERROR, 'LeadSlaService log failed: ' + e.getMessage());
            }
        }
    }
}