/**
 * ActivityReminderService
 * -----------------------
 * What is due / overdue / escalated for a lead (forLead) or an opportunity (forOpportunity: its follow-ups), shown in the "Upcoming & Overdue" part of the
 * coloured Activity tab. Built live from the records each time the tab loads; nothing is saved
 * (no Tasks), so a reminder disappears by itself once its item is done:
 *  - open Follow-Up (Lead SLA Setting open statuses)  -> "Follow-up F-001: <subject> (<type>)",
 *    due on its date, by the follow-up owner; "ESCALATED - ..." + High when Escalated__c.
 *  - first-call SLA (no call yet, First Call SLA status) -> "First call due - SLA <time>",
 *    by the lead owner; "ESCALATED - ..." + High once SLA_Escalated__c.
 *  - inactive lead (Inactive__c) -> "No activity - follow up", "ESCALATED - ..." once notified.
 * Texts: Custom Labels Reminder_*. Colour: Activity Colour rule matching kind "Reminder".
 */
public without sharing class ActivityReminderService {

    public static final String KIND = 'Reminder';
    private static final String KEY_SLA = 'SLA:';
    private static final String KEY_IDLE = 'IDLE:';

    public static List<OpportunityActivityService.Item> forLead(Id leadId) {
        List<OpportunityActivityService.Item> out = new List<OpportunityActivityService.Item>();
        if (leadId == null || leadId.getSObjectType() != Lead.SObjectType) return out;
        Set<String> open = LeadSlaService.csv(LeadSlaService.setting().Follow_Up_Open_Statuses__c);
        out.addAll(followUps([SELECT Id, Name, Subject__c, Follow_Up_Type__c, Scheduled_Date__c, Escalated__c, Owner.Name
                               FROM Follow_Up__c WHERE Lead__c = :leadId AND Opportunity__c = null AND Status__c IN :open
                               AND Scheduled_Date__c != null ORDER BY Scheduled_Date__c LIMIT 100]));
        if (!LeadSlaService.isActive()) return out;
        List<Lead> leads = [SELECT Id, OwnerId, Owner.Name, Status, IsConverted, SLA_Due__c, Assigned_Date_Time__c, First_Call_Date_Time__c,
                                   SLA_Escalated__c, Inactive__c, Inactivity_Notified__c, Last_Activity_Date_Time__c
                            FROM Lead WHERE Id = :leadId];
        if (leads.isEmpty()) return out;
        Lead l = leads[0];
        if (l.IsConverted || LeadSlaService.closedStatuses().contains(l.Status) || !LeadSlaService.isUser(l.OwnerId)) return out;
        if (l.First_Call_Date_Time__c == null && l.SLA_Due__c != null && l.Assigned_Date_Time__c != null
                && LeadSlaService.firstCallSlaApplies(l.Status)) {
            out.add(item(KEY_SLA + l.Id, l.SLA_Due__c, String.format(Label.Reminder_First_Call, new List<Object>{ fmt(l.SLA_Due__c) }),
                l.SLA_Escalated__c == true, String.format(Label.Reminder_Due_At, new List<Object>{ fmt(l.SLA_Due__c) }), l.Owner?.Name, true));
        }
        if (l.Inactive__c == true && LeadSlaService.inactivityApplies(l.Status)) {
            Datetime since = l.Last_Activity_Date_Time__c != null ? l.Last_Activity_Date_Time__c : System.now();
            out.add(item(KEY_IDLE + l.Id, System.now(), String.format(Label.Reminder_Inactive, new List<Object>{ fmt(since) }),
                l.Inactivity_Notified__c == true, null, l.Owner?.Name, true));
        }
        return out;
    }

    /** Open follow-ups of one opportunity (Opportunity page). */
    public static List<OpportunityActivityService.Item> forOpportunity(Id oppId) {
        if (oppId == null || oppId.getSObjectType() != Opportunity.SObjectType) return new List<OpportunityActivityService.Item>();
        Set<String> open = LeadSlaService.csv(LeadSlaService.setting().Follow_Up_Open_Statuses__c);
        return followUps([SELECT Id, Name, Subject__c, Follow_Up_Type__c, Scheduled_Date__c, Escalated__c, Owner.Name
                          FROM Follow_Up__c WHERE Opportunity__c = :oppId AND Status__c IN :open AND Scheduled_Date__c != null
                          ORDER BY Scheduled_Date__c LIMIT 100]);
    }

    private static List<OpportunityActivityService.Item> followUps(List<Follow_Up__c> rows) {
        List<OpportunityActivityService.Item> out = new List<OpportunityActivityService.Item>();
        for (Follow_Up__c f : rows) {
            String subject = String.format(Label.Reminder_Follow_Up, new List<Object>{
                f.Name, String.isBlank(f.Subject__c) ? '' : f.Subject__c, String.isBlank(f.Follow_Up_Type__c) ? '' : f.Follow_Up_Type__c });
            out.add(item(f.Id, f.Scheduled_Date__c, subject, f.Escalated__c == true,
                String.format(Label.Reminder_Due_At, new List<Object>{ fmt(f.Scheduled_Date__c) }), f.Owner?.Name, false));
        }
        return out;
    }

    private static OpportunityActivityService.Item item(String id, Datetime due, String subject, Boolean escalated,
                                                        String description, String ownerName, Boolean noLink) {
        OpportunityActivityService.Item i = new OpportunityActivityService.Item();
        i.id = id;
        i.kind = KIND;
        i.subject = ((escalated ? Label.Reminder_Escalated_Prefix + ' ' : '') + subject).abbreviate(255);
        i.description = description;
        i.isOpen = true;
        i.at = due;
        i.dueDate = due == null ? Date.today() : Date.valueOf(due.format('yyyy-MM-dd', LeadSlaService.timeZoneFor(new User())));
        i.overdue = due != null && due < System.now();
        i.ownerName = ownerName;
        i.priority = escalated ? 'High' : 'Normal';
        i.noLink = noLink;
        return i;
    }

    private static String fmt(Datetime d) {
        return d == null ? '' : d.format(Label.Email_Activity_Time_Format, LeadSlaService.timeZoneFor(new User()));
    }
}