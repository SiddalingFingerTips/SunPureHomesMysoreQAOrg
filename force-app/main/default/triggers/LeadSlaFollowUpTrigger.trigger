/** BRD 4.2 SLA: logging a follow-up is activity; completing it is a call attempt. */
trigger LeadSlaFollowUpTrigger on Follow_Up__c (after insert, after update) {
    LeadSlaService.fromFollowUps(Trigger.new, Trigger.oldMap);
}