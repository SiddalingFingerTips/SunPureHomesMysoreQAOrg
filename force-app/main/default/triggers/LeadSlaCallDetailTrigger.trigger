/** BRD 4.2 SLA: every call record on a lead is a call attempt (first call). */
trigger LeadSlaCallDetailTrigger on Call_Detail__c (after insert) {
    LeadSlaService.fromCallDetails(Trigger.new);
}