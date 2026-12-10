/**
 * FollowUpOverdueMonitor (BRD 4.2 #6: Follow-up due -> completed the same day; overdue
 * reminders and escalation)
 * ----------------------------------------------------------------------------------------
 * Runs every minute (Lead SLA Setting.Monitor_Interval_Minutes__c): each run schedules the next one,
 * and an hourly watchdog restarts the chain if it stops (scheduleJobs). For each open follow-up past its Scheduled Date
 * (Status in Lead SLA Setting.Follow_Up_Open_Statuses__c):
 *  - Reminder to the owner (bell + email) every Follow_Up_Reminder_Minutes__c working
 *    minutes, during the owner's working time, up to Follow_Up_Max_Reminders__c.
 *  - Escalation once (bell + email) to the owner's manager and the CRM Admin group after
 *    Follow_Up_Escalation_Minutes__c working minutes past due; Escalated__c is set (the
 *    Follow_Up_Reminder_Flow's own 2-hour manager bell then stays silent). Owner unchanged.
 * The "due now" bell stays with Follow_Up_Reminder_Flow. Working time = owner's business
 * hours / weekly off / holidays (LeadSlaService). Emails kept on the lead's Activity and in
 * Email Log.
 */
public without sharing class FollowUpOverdueMonitor implements Database.Batchable<SObject>, Schedulable {

    public static final String JOB_PREFIX = 'Follow-Up Overdue Monitor';
    @TestVisible private static Datetime nowOverride;
    @TestVisible private static List<String> sent = new List<String>();

    private static Datetime now() { return nowOverride != null ? nowOverride : System.now(); }

    public static final String TICK_PREFIX = JOB_PREFIX + ' tick';
    public static final String WATCHDOG = JOB_PREFIX + ' watchdog';
    private static final Integer BATCH_SIZE = 50;

    /**
     * Every-minute chain + hourly watchdog. Removes the older fixed 15-minute jobs.
     * Safe to call again: an existing watchdog / waiting run is kept.
     */
    public static void scheduleJobs() {
        for (CronTrigger c : [SELECT Id, CronJobDetail.Name FROM CronTrigger WHERE CronJobDetail.Name LIKE :(JOB_PREFIX + '%')]) {
            String n = c.CronJobDetail.Name;
            if (n != WATCHDOG && !n.startsWith(TICK_PREFIX)) System.abortJob(c.Id);
        }
        if ([SELECT COUNT() FROM CronTrigger WHERE CronJobDetail.Name = :WATCHDOG] == 0) {
            System.schedule(WATCHDOG, '0 0 * * * ?', new FollowUpOverdueMonitor());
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
                           WHERE ApexClass.Name = 'FollowUpOverdueMonitor' AND JobType = 'BatchApex'
                             AND Status IN ('Holding', 'Queued', 'Preparing', 'Processing')];
        if (waiting == 0 && running == 0) Database.executeBatch(new FollowUpOverdueMonitor(), BATCH_SIZE);
    }

    public Database.QueryLocator start(Database.BatchableContext bc) {
        Set<String> open = LeadSlaService.csv(LeadSlaService.setting().Follow_Up_Open_Statuses__c);
        Datetime n = now();
        return Database.getQueryLocator([
            SELECT Id, Name, OwnerId, Lead__c, Opportunity__c, Opportunity__r.Lead__c, Scheduled_Date__c,
                   Follow_Up_Type__c, Escalated__c, Overdue_Reminder_Count__c, Next_Overdue_Reminder__c
            FROM Follow_Up__c
            WHERE Status__c IN :open AND Scheduled_Date__c < :n
        ]);
    }

    public void execute(Database.BatchableContext bc, List<Follow_Up__c> scope) {
        process(scope);
    }

    /** Chain: next run Monitor Interval Minutes (1) from now. */
    public void finish(Database.BatchableContext bc) {
        if (Test.isRunningTest() || !LeadSlaService.isActive()) return;
        String tick = TICK_PREFIX + '%';
        if ([SELECT COUNT() FROM CronTrigger WHERE CronJobDetail.Name LIKE :tick
             AND State IN ('WAITING', 'ACQUIRED', 'EXECUTING')] > 0) return;
        try {
            System.scheduleBatch(new FollowUpOverdueMonitor(), TICK_PREFIX + ' ' + System.now().getTime(),
                Math.max(1, LeadSlaService.minutesOf(LeadSlaService.setting().Monitor_Interval_Minutes__c)), BATCH_SIZE);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Follow-up monitor re-schedule failed (watchdog will restart): ' + e.getMessage());
        }
    }

    public static void process(List<Follow_Up__c> followUps) {
        Lead_SLA_Setting__mdt s = LeadSlaService.setting();
        Integer interval = LeadSlaService.minutesOf(s.Follow_Up_Reminder_Minutes__c);
        Integer maxReminders = LeadSlaService.minutesOf(s.Follow_Up_Max_Reminders__c);
        Integer escalateAfter = LeadSlaService.minutesOf(s.Follow_Up_Escalation_Minutes__c);
        Datetime n = now();

        Set<Id> ownerIds = new Set<Id>();
        for (Follow_Up__c f : followUps) if (LeadSlaService.isUser(f.OwnerId)) ownerIds.add(f.OwnerId);
        Map<Id, User> owners = new Map<Id, User>([SELECT Id, Name, Email, ManagerId, Weekly_Off__c, IsActive FROM User WHERE Id IN :ownerIds]);
        List<Id> admins = crmAdmins(s.CRM_Admin_Group__c);

        List<Follow_Up__c> updates = new List<Follow_Up__c>();
        List<Alert> alerts = new List<Alert>();
        for (Follow_Up__c f : followUps) {
            User owner = owners.get(f.OwnerId);
            if (owner == null) continue;
            Follow_Up__c u = new Follow_Up__c(Id = f.Id);
            Boolean changed = false;
            String due = f.Scheduled_Date__c.format('dd MMM yyyy, h:mm a', LeadSlaService.timeZoneFor(owner));

            // escalation (once)
            if (f.Escalated__c != true && escalateAfter > 0
                    && LeadSlaService.workingMinutesBetween(owner, f.Scheduled_Date__c, n) >= escalateAfter) {
                List<Id> to = new List<Id>(admins);
                if (owner.ManagerId != null) to.add(owner.ManagerId);
                if (!to.isEmpty()) {
                    alerts.add(new Alert(f, to, s.Follow_Up_Escalation_Template__c,
                        String.format(Label.FU_Overdue_Escalation_Title, new List<Object>{ f.Name }),
                        String.format(Label.FU_Overdue_Escalation_Body, new List<Object>{ owner.Name, nvl(f.Follow_Up_Type__c), due })));
                }
                u.Escalated__c = true;
                changed = true;
            }

            // repeated reminders to the owner
            Integer count = f.Overdue_Reminder_Count__c == null ? 0 : f.Overdue_Reminder_Count__c.intValue();
            if (interval > 0 && count < maxReminders) {
                Datetime next = f.Next_Overdue_Reminder__c != null ? f.Next_Overdue_Reminder__c
                              : LeadSlaService.addWorkingMinutes(owner, f.Scheduled_Date__c, interval);
                if (n >= next && LeadSlaService.isWorkingNow(owner, n)) {
                    alerts.add(new Alert(f, new List<Id>{ owner.Id }, s.Follow_Up_Reminder_Template__c,
                        String.format(Label.FU_Overdue_Reminder_Title, new List<Object>{ f.Name }),
                        String.format(Label.FU_Overdue_Reminder_Body, new List<Object>{ nvl(f.Follow_Up_Type__c), due })));
                    u.Overdue_Reminder_Count__c = count + 1;
                    u.Next_Overdue_Reminder__c = LeadSlaService.addWorkingMinutes(owner, n, interval);
                    changed = true;
                } else if (f.Next_Overdue_Reminder__c == null) {
                    u.Next_Overdue_Reminder__c = next;
                    changed = true;
                }
            }
            if (changed) updates.add(u);
        }
        if (!updates.isEmpty()) Database.update(updates, false);
        send(alerts, s);
    }

    // ---------------------------------------------------------------- notifications

    private class Alert {
        Follow_Up__c followUp; List<Id> to; String template; String title; String body;
        Alert(Follow_Up__c f, List<Id> t, String tpl, String ti, String b) { followUp = f; to = t; template = tpl; title = ti; body = b; }
    }

    private static void send(List<Alert> alerts, Lead_SLA_Setting__mdt s) {
        if (alerts.isEmpty()) return;
        Id typeId = null;
        if (String.isNotBlank(s.Notification_Type__c)) {
            for (CustomNotificationType t : [SELECT Id FROM CustomNotificationType WHERE DeveloperName = :s.Notification_Type__c LIMIT 1]) typeId = t.Id;
        }
        Map<String, Id> templates = new Map<String, Id>();
        Set<String> names = new Set<String>();
        for (Alert a : alerts) if (String.isNotBlank(a.template)) names.add(a.template);
        for (EmailTemplate t : [SELECT Id, DeveloperName FROM EmailTemplate WHERE DeveloperName IN :names AND IsActive = true]) templates.put(t.DeveloperName, t.Id);

        List<Messaging.SingleEmailMessage> mails = new List<Messaging.SingleEmailMessage>();
        List<Id> mailLeads = new List<Id>();
        List<Id> mailOpps = new List<Id>();   // the follow-up's Opportunity: its emails show on that Opportunity too
        for (Alert a : alerts) {
            sent.add(a.title);
            Set<String> recipients = new Set<String>();
            for (Id r : a.to) recipients.add(r);
            if (typeId != null && !Test.isRunningTest()) {
                try {
                    Messaging.CustomNotification n = new Messaging.CustomNotification();
                    n.setNotificationTypeId(typeId);
                    n.setTitle(a.title.abbreviate(250));
                    n.setBody(a.body.abbreviate(750));
                    n.setTargetId(a.followUp.Id);
                    n.send(recipients);
                } catch (Exception e) {
                    System.debug(LoggingLevel.ERROR, 'Follow-up bell failed: ' + e.getMessage());
                }
            }
            if (s.Send_Email__c != true) continue;
            Messaging.SingleEmailMessage rendered = null;
            if (templates.containsKey(a.template)) {
                try { rendered = Messaging.renderStoredEmailTemplate(templates.get(a.template), null, a.followUp.Id); } catch (Exception e) { rendered = null; }
            }
            Id leadId = a.followUp.Lead__c != null ? a.followUp.Lead__c : a.followUp.Opportunity__r?.Lead__c;
            for (Id r : new Set<Id>(a.to)) {
                Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
                m.setTargetObjectId(r);
                m.setSaveAsActivity(false);
                m.setSubject(rendered != null ? rendered.getSubject() : a.title);
                if (rendered != null) m.setHtmlBody(rendered.getHtmlBody()); else m.setPlainTextBody(a.body);
                if (!OrgEmailSender.apply(m)) m.setSenderDisplayName(Label.Lead_SLA_Sender_Name);
                mails.add(m);
                mailLeads.add(leadId);
                mailOpps.add(a.followUp.Opportunity__c);
            }
        }
        if (mails.isEmpty()) return;
        try {
            Messaging.SendEmailResult[] results = Messaging.sendEmail(mails, false);
            EmailLogService.record(mails, mailLeads, results, 'Follow-up overdue', null);
            EmailActivityLogger.log(mails, mailLeads, mailOpps, results, Label.Lead_SLA_Sender_Name);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Follow-up email failed: ' + e.getMessage());
        }
    }

    private static List<Id> crmAdmins(String groupName) {
        List<Id> ids = new List<Id>();
        if (String.isBlank(groupName)) return ids;
        for (GroupMember gm : [SELECT UserOrGroupId FROM GroupMember WHERE Group.DeveloperName = :groupName]) {
            if (gm.UserOrGroupId.getSObjectType() == User.SObjectType) ids.add(gm.UserOrGroupId);
        }
        return ids;
    }

    private static String nvl(String v) { return v == null ? '' : v; }
}