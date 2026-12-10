/**
 * LeadSlaMonitor (BRD 4.2 - SLA monitoring and escalation)
 * ----------------------------------------------------------
 * Runs every minute (LeadSlaMonitor.scheduleJobs() starts a self-chaining
 * batch plus an hourly watchdog). Each run only picks leads with something
 * due. For each open lead owned by a user:
 *
 *  1. First Call SLA   - SLA Due passed and no call yet: SLA Breached = true.
 *  2. Unattended alert - no call yet: bell + email reminder to the owner at
 *                        SLA Due (First Call Minutes), then every Reminder Interval
 *                        Minutes (Lead SLA Setting).
 *  3. Escalation       - still no call at Escalation Due: one notification to
 *                        the Reporting Manager (User.Manager) and CRM Admin
 *                        group. The owner is NOT changed.
 *  4. Inactivity       - attended lead with no activity / follow-up for
 *                        1 working day: Inactive = true. After 2 working days:
 *                        one notification to owner, Reporting Manager, CRM Admin.
 *
 * Timings come from Lead_SLA_Setting__mdt.Default; working time follows the
 * owner's business hours, holidays and weekly off (LeadSlaService).
 */
public without sharing class LeadSlaMonitor implements Schedulable, Database.Batchable<SObject>, Database.Stateful {

    public static final String JOB_PREFIX = 'Lead SLA Monitor';

    @TestVisible private static Datetime nowOverride;
    @TestVisible private static List<Alert> sentAlerts = new List<Alert>();

    private static Datetime now() { return nowOverride != null ? nowOverride : System.now(); }

    // ---------------------------------------------------------------- scheduling

    public static final String TICK_PREFIX = JOB_PREFIX + ' tick';
    public static final String WATCHDOG = JOB_PREFIX + ' watchdog';

    /**
     * Starts the every-minute chain: each run schedules the next one 1 minute
     * after it finishes (one scheduled-job slot). An hourly watchdog restarts
     * the chain if it ever stops (e.g. org maintenance).
     */
    public static void scheduleJobs() {
        if ([SELECT COUNT() FROM CronTrigger WHERE CronJobDetail.Name = :WATCHDOG] == 0) {
            System.schedule(WATCHDOG, '0 0 * * * ?', new LeadSlaMonitor());
        }
        startChainIfStopped();
    }

    /** Watchdog (hourly). */
    public void execute(SchedulableContext sc) {
        startChainIfStopped();
    }

    public static void startChainIfStopped() {
        if (!LeadSlaService.isActive()) return;
        String tick = TICK_PREFIX + '%';
        Integer waiting = [SELECT COUNT() FROM CronTrigger
                           WHERE CronJobDetail.Name LIKE :tick AND State IN ('WAITING', 'ACQUIRED', 'EXECUTING')];
        Integer running = [SELECT COUNT() FROM AsyncApexJob
                           WHERE ApexClass.Name = 'LeadSlaMonitor' AND JobType = 'BatchApex'
                             AND Status IN ('Holding', 'Queued', 'Preparing', 'Processing')];
        if (waiting == 0 && running == 0) Database.executeBatch(new LeadSlaMonitor(), batchSize());
    }

    // ---------------------------------------------------------------- batch

    public Database.QueryLocator start(Database.BatchableContext bc) {
        Set<String> closed = LeadSlaService.closedStatuses();
        Datetime now = now();
        // A lead idle for less than (Inactive After Days x one working day of the
        // standard calendar) can not be inactive yet: keeps each run small.
        Integer inactiveDays = Math.max(1, LeadSlaService.minutesOf(LeadSlaService.setting().Inactive_After_Days__c));
        Datetime idleCut = now.addMinutes(-(inactiveDays * workingDayMinutes(null)));
        // First-call SLA only while the lead is on a First Call SLA status (e.g. New);
        // moved on (Contacted, Site Visit ...) -> no more reminders / escalation.
        Set<String> slaStatuses = LeadSlaService.firstCallStatuses();
        String statusCond = slaStatuses.isEmpty() ? '' : ' AND Status IN :slaStatuses';
        // Inactivity only on its statuses (Settings' Inactivity Statuses, e.g. New, Contacted, Follow-Up)
        Set<String> idleStatuses = LeadSlaService.inactivityStatuses();
        String idleCond = idleStatuses.isEmpty() ? '' : ' AND Status IN :idleStatuses';
        return Database.getQueryLocator(
            'SELECT Id, Name, OwnerId, Status, LeadSource, Assigned_Date_Time__c, SLA_Due__c,'
            + ' SLA_Breached__c, SLA_Next_Reminder__c, SLA_Reminder_Count__c, SLA_Escalation_Due__c,'
            + ' SLA_Escalated__c, SLA_Escalation_Notified__c, First_Call_Date_Time__c, Last_Activity_Date_Time__c,'
            + ' Last_Follow_Up_Date__c, Next_Follow_Up_Date__c, Inactive__c, Inactivity_Notified__c'
            + ' FROM Lead'
            + ' WHERE IsConverted = false AND Status NOT IN :closed'
            + ' AND Assigned_Date_Time__c != null'
            + ' AND ('
            + '   (First_Call_Date_Time__c = null' + statusCond + ' AND ('
            + '       (SLA_Breached__c = false AND SLA_Due__c <= :now)'
            + '    OR SLA_Next_Reminder__c <= :now'
            + '    OR (SLA_Escalation_Notified__c = false AND SLA_Escalation_Due__c <= :now)))'
            + ' OR (First_Call_Date_Time__c != null AND Inactivity_Notified__c = false' + idleCond
            + '     AND Last_Activity_Date_Time__c <= :idleCut)'
            + ' )');
    }

    public void execute(Database.BatchableContext bc, List<Lead> scope) {
        process(scope);
    }

    /** Chain: next run 1 minute from now. */
    public void finish(Database.BatchableContext bc) {
        if (Test.isRunningTest() || !LeadSlaService.isActive()) return;
        // One chain only: skip when another tick is already waiting (e.g. the watchdog started one).
        String tick = TICK_PREFIX + '%';
        if ([SELECT COUNT() FROM CronTrigger WHERE CronJobDetail.Name LIKE :tick
             AND State IN ('WAITING', 'ACQUIRED', 'EXECUTING')] > 0) return;
        try {
            System.scheduleBatch(new LeadSlaMonitor(), TICK_PREFIX + ' ' + System.now().getTime(),
                Math.max(1, LeadSlaService.minutesOf(LeadSlaService.setting().Monitor_Interval_Minutes__c)), batchSize());
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'SLA monitor re-schedule failed (watchdog will restart): ' + e.getMessage());
        }
    }

    // ---------------------------------------------------------------- rules

    public static void process(List<Lead> leads) {
        Lead_SLA_Setting__mdt s = LeadSlaService.setting();
        Integer interval = LeadSlaService.minutesOf(s.Reminder_Interval_Minutes__c);
        Integer inactiveDays = LeadSlaService.minutesOf(s.Inactive_After_Days__c);
        Integer notifyDays = LeadSlaService.minutesOf(s.Inactivity_Notify_After_Days__c);
        Datetime now = now();

        Map<Id, User> owners = LeadSlaService.owners(leads);
        List<Id> crmAdmins = crmAdmins(s.CRM_Admin_Group__c);
        List<Lead> updates = new List<Lead>();
        List<Alert> alerts = new List<Alert>();

        for (Lead l : leads) {
            User owner = owners.get(l.OwnerId);
            if (owner == null) continue;
            Lead u = new Lead(Id = l.Id);
            Boolean changed = false;

            if (l.First_Call_Date_Time__c == null) {
                // first-call SLA only on its statuses (e.g. New)
                if (!LeadSlaService.firstCallSlaApplies(l.Status)) continue;
                // 1. First call SLA breach
                if (l.SLA_Due__c != null && now >= l.SLA_Due__c && !l.SLA_Breached__c) {
                    u.SLA_Breached__c = true; changed = true;
                }
                // 2. Unattended reminder to the owner (only during the owner's working time)
                if (l.SLA_Next_Reminder__c != null && now >= l.SLA_Next_Reminder__c
                        && LeadSlaService.isWorkingNow(owner, now)) {
                    Integer count = (l.SLA_Reminder_Count__c == null ? 0 : l.SLA_Reminder_Count__c.intValue()) + 1;
                    alerts.add(new Alert(l, s.Reminder_Email_Template__c, new List<Id>{ owner.Id },
                        String.format(Label.Lead_SLA_Reminder_Title, new List<Object>{ l.Name }),
                        String.format(Label.Lead_SLA_Reminder_Body, new List<Object>{
                            l.Name, fmt(l.Assigned_Date_Time__c, owner), fmt(l.SLA_Due__c, owner), String.valueOf(count) })));
                    u.SLA_Reminder_Count__c = count;
                    u.SLA_Next_Reminder__c = LeadSlaService.addWorkingMinutes(owner, now, interval);
                    changed = true;
                }
                // 3. Escalation: notify only, owner unchanged
                // Notified = sent for this owner; SLA Escalated stays ticked across owners (reports)
                if (l.SLA_Escalation_Notified__c != true && l.SLA_Escalation_Due__c != null && now >= l.SLA_Escalation_Due__c) {
                    List<Id> to = new List<Id>(crmAdmins);
                    if (owner.ManagerId != null) to.add(owner.ManagerId);
                    if (!to.isEmpty()) {
                        alerts.add(new Alert(l, s.Escalation_Email_Template__c, to,
                            String.format(Label.Lead_SLA_Escalation_Title, new List<Object>{ l.Name, owner.Name }),
                            String.format(Label.Lead_SLA_Escalation_Body, new List<Object>{
                                l.Name, nvl(l.LeadSource), owner.Name, fmt(l.Assigned_Date_Time__c, owner), fmt(l.SLA_Due__c, owner) })));
                    }
                    u.SLA_Escalated__c = true; u.SLA_Escalation_Notified__c = true; changed = true;
                }
            } else if (!LeadSlaService.inactivityApplies(l.Status)) {
                // status not watched for inactivity (e.g. Site Visit Completed): never inactive
                if (l.Inactive__c || l.Inactivity_Notified__c) {
                    u.Inactive__c = false; u.Inactivity_Notified__c = false; changed = true;
                }
            } else {
                // 4. Inactivity (attended leads). A planned follow-up in the future counts as active.
                Boolean followUpPlanned = l.Next_Follow_Up_Date__c != null && l.Next_Follow_Up_Date__c > now;
                Datetime last = latest(new List<Datetime>{ l.Last_Activity_Date_Time__c,
                    l.First_Call_Date_Time__c, l.Last_Follow_Up_Date__c, l.Assigned_Date_Time__c });
                Integer idleMins = followUpPlanned ? 0 : LeadSlaService.workingMinutesBetween(owner, last, now);
                Integer dayMins = workingDayMinutes(owner);

                if (idleMins >= inactiveDays * dayMins && !l.Inactive__c) {
                    u.Inactive__c = true; changed = true;
                }
                if (idleMins >= notifyDays * dayMins && !l.Inactivity_Notified__c) {
                    List<Id> to = new List<Id>(crmAdmins);
                    to.add(owner.Id);
                    if (owner.ManagerId != null) to.add(owner.ManagerId);
                    alerts.add(new Alert(l, s.Inactivity_Email_Template__c, to,
                        String.format(Label.Lead_SLA_Inactivity_Title, new List<Object>{ String.valueOf(notifyDays), l.Name }),
                        String.format(Label.Lead_SLA_Inactivity_Body, new List<Object>{ l.Name, owner.Name, fmt(last, owner) })));
                    u.Inactive__c = true;
                    u.Inactivity_Notified__c = true; changed = true;
                }
            }
            if (changed) updates.add(u);
        }

        LeadSlaService.saveAndLog(updates, 'SLA monitor update');
        send(alerts, s.Send_Email__c == true);   // after the save: templates show the updated values
    }

    // ---------------------------------------------------------------- notifications

    public class Alert {
        public Lead lead;
        public List<Id> recipients;
        public String title;
        public String body;
        public String template;   // Email Template developer name (blank = plain text)
        Alert(Lead l, String tpl, List<Id> r, String t, String b) { lead = l; template = tpl; recipients = r; title = t; body = b; }
    }

    private static Id notifTypeId;

    private static void send(List<Alert> alerts, Boolean email) {
        if (alerts.isEmpty()) return;
        sentAlerts.addAll(alerts);
        String typeName = LeadSlaService.setting().Notification_Type__c;
        if (notifTypeId == null && String.isNotBlank(typeName)) {
            List<CustomNotificationType> t = [SELECT Id FROM CustomNotificationType WHERE DeveloperName = :typeName LIMIT 1];
            if (!t.isEmpty()) notifTypeId = t[0].Id;
        }
        List<Messaging.SingleEmailMessage> mails = new List<Messaging.SingleEmailMessage>();
        List<Id> mailLeads = new List<Id>();   // mails[i] is about mailLeads[i] (lead Activity log)
        String base = URL.getOrgDomainUrl().toExternalForm() + '/';
        for (Alert a : alerts) {
            Set<String> to = new Set<String>();
            for (Id r : a.recipients) to.add(r);
            if (notifTypeId != null && !Test.isRunningTest()) {
                try {
                    Messaging.CustomNotification n = new Messaging.CustomNotification();
                    n.setNotificationTypeId(notifTypeId);
                    n.setTitle(a.title.abbreviate(250));
                    n.setBody(a.body.abbreviate(750));
                    n.setTargetId(a.lead.Id);
                    n.send(to);
                } catch (Exception e) {
                    System.debug(LoggingLevel.ERROR, 'SLA notification failed: ' + e.getMessage());
                }
            }
            if (email) {
                // HTML Email Template rendered against the Lead; plain text from labels as fallback.
                Messaging.SingleEmailMessage rendered = renderTemplate(a.template, a.lead.Id);
                for (Id r : new Set<Id>(a.recipients)) {
                    Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
                    m.setTargetObjectId(r);          // internal user: no daily email limit
                    m.setSaveAsActivity(false);
                    m.setSenderDisplayName(Label.Lead_SLA_Sender_Name);
                    if (rendered != null) {
                        m.setSubject(fillTokens(rendered.getSubject()));
                        m.setHtmlBody(fillTokens(rendered.getHtmlBody()));
                        if (rendered.getPlainTextBody() != null) m.setPlainTextBody(fillTokens(rendered.getPlainTextBody()));
                    } else {
                        m.setSubject(a.title);
                        m.setPlainTextBody(a.body + '\n\n' + String.format(Label.Lead_SLA_Open_Lead_Link, new List<Object>{ base + a.lead.Id }));
                    }
                    mails.add(m);
                    mailLeads.add(a.lead.Id);
                }
            }
        }
        if (!mails.isEmpty()) {
            try {
                OrgEmailSender.apply(mails);   // company sender (Org Email Setting)
                Messaging.SendEmailResult[] results = Messaging.sendEmail(mails, false);
                // keep a copy on the lead's Activity timeline
                EmailLogService.record(mails, mailLeads, results, 'SLA', null);
                EmailActivityLogger.log(mails, mailLeads, results, Label.Lead_SLA_Sender_Name);
            } catch (Exception e) {
                System.debug(LoggingLevel.ERROR, 'SLA email failed: ' + e.getMessage());
            }
        }
    }

    // ---------------------------------------------------------------- helpers

    private static Map<String, Id> templateIds = new Map<String, Id>();

    private static Integer batchSize() {
        return Math.max(1, LeadSlaService.minutesOf(LeadSlaService.setting().Monitor_Batch_Size__c));
    }

    /** Template tokens -> current Lead SLA Setting values (templates never carry fixed timings). */
    @TestVisible
    public static String fillTokens(String text) {
        if (text == null) return null;
        Lead_SLA_Setting__mdt s = LeadSlaService.setting();
        return text
            .replace('[[FIRST_CALL_MINUTES]]', String.valueOf(LeadSlaService.minutesOf(s.First_Call_Minutes__c)))
            .replace('[[REMINDER_MINUTES]]', String.valueOf(LeadSlaService.minutesOf(s.Reminder_Interval_Minutes__c)))
            .replace('[[ESCALATION_MINUTES]]', String.valueOf(LeadSlaService.minutesOf(s.Escalation_After_Minutes__c)))
            .replace('[[INACTIVE_DAYS]]', String.valueOf(LeadSlaService.minutesOf(s.Inactive_After_Days__c)))
            .replace('[[INACTIVITY_DAYS]]', String.valueOf(LeadSlaService.minutesOf(s.Inactivity_Notify_After_Days__c)));
    }

    /** Renders the Email Template (developer name) for the Lead; null when blank / missing / failing. */
    private static Messaging.SingleEmailMessage renderTemplate(String developerName, Id leadId) {
        if (String.isBlank(developerName)) return null;
        try {
            if (!templateIds.containsKey(developerName)) {
                List<EmailTemplate> t = [SELECT Id FROM EmailTemplate WHERE DeveloperName = :developerName AND IsActive = true LIMIT 1];
                templateIds.put(developerName, t.isEmpty() ? null : t[0].Id);
            }
            Id templateId = templateIds.get(developerName);
            return templateId == null ? null : Messaging.renderStoredEmailTemplate(templateId, leadId, null);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'SLA template render failed: ' + e.getMessage());
            return null;
        }
    }

    private static List<Id> crmAdmins(String groupName) {
        List<Id> ids = new List<Id>();
        if (String.isBlank(groupName)) return ids;
        for (GroupMember gm : [SELECT UserOrGroupId FROM GroupMember WHERE Group.DeveloperName = :groupName]) {
            if (LeadSlaService.isUser(gm.UserOrGroupId)) ids.add(gm.UserOrGroupId);
        }
        return ids;
    }

    private static Map<Id, Integer> dayMinsCache = new Map<Id, Integer>();

    /** Length of one working day of this user's Business Hours, in minutes. */
    private static Integer workingDayMinutes(User u) {
        Id bh = LeadSlaService.businessHoursFor(u);
        if (!dayMinsCache.containsKey(bh)) {
            // Length of the first open day of the calendar (00:00-00:00 = 24 hours).
            BusinessHours b = [SELECT MondayStartTime, MondayEndTime, TuesdayStartTime, TuesdayEndTime,
                                      WednesdayStartTime, WednesdayEndTime, ThursdayStartTime, ThursdayEndTime,
                                      FridayStartTime, FridayEndTime, SaturdayStartTime, SaturdayEndTime,
                                      SundayStartTime, SundayEndTime FROM BusinessHours WHERE Id = :bh];
            Integer mins = 0;
            for (String d : new List<String>{ 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday' }) {
                Time st = (Time) b.get(d + 'StartTime');
                Time en = (Time) b.get(d + 'EndTime');
                if (st == null || en == null) continue;
                Integer span = (en.hour() * 60 + en.minute()) - (st.hour() * 60 + st.minute());
                mins = span <= 0 ? 24 * 60 : span;
                break;
            }
            dayMinsCache.put(bh, mins);
        }
        return dayMinsCache.get(bh);
    }

    private static Datetime latest(List<Datetime> values) {
        Datetime best;
        for (Datetime d : values) if (d != null && (best == null || d > best)) best = d;
        return best;
    }

    /** Date-time in the owner's business-hours time zone, format from Custom Label. */
    private static String fmt(Datetime d, User owner) {
        return d == null ? '-' : d.format(Label.Lead_SLA_Date_Format, LeadSlaService.timeZoneFor(owner));
    }

    private static String nvl(String s) { return String.isBlank(s) ? Label.Lead_SLA_No_Source : s; }
}