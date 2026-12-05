trigger FollowUpTrigger on Follow_Up__c (before insert, before update, after insert, after update, after delete, after undelete) {

    if (Trigger.isBefore && Trigger.isInsert) {
        // Blank Opportunity / Site Visit taken from the follow-up's Lead.
        FollowUpLinkService.fill(Trigger.new);
        FollowUpService.beforeInsert(Trigger.new);
    }
    if (Trigger.isBefore && Trigger.isUpdate) {
        FollowUpLinkService.fill(Trigger.new);
        FollowUpService.beforeUpdate(Trigger.new, Trigger.oldMap);
    }
    if (Trigger.isAfter && Trigger.isInsert) {
        FollowUpService.afterSave(Trigger.new, null);
        // SLA (BRD 4.2): a new follow-up is lead activity.
        LeadSlaService.fromFollowUps(Trigger.new, null);
        // Open follow-up -> reminder in the lead's Upcoming & Overdue.
        ActivityReminderService.syncFollowUps(Trigger.new);
    }
    if (Trigger.isAfter && Trigger.isUpdate) {
        FollowUpService.afterSave(Trigger.new, Trigger.oldMap);
        // SLA (BRD 4.2): a completed follow-up is the first call attempt.
        LeadSlaService.fromFollowUps(Trigger.new, Trigger.oldMap);
        // Reminder kept in step (rescheduled / escalated / owner); closed -> removed.
        ActivityReminderService.syncFollowUps(Trigger.new);
    }
    if (Trigger.isAfter && Trigger.isDelete) {
        FollowUpService.afterRemoveOrRestore(Trigger.old);
        ActivityReminderService.removeFollowUps(Trigger.old);
    }
    if (Trigger.isAfter && Trigger.isUndelete) {
        FollowUpService.afterRemoveOrRestore(Trigger.new);
        ActivityReminderService.syncFollowUps(Trigger.new);
    }
}