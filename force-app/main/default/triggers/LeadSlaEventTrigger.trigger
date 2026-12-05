/** BRD 4.2 SLA: a meeting on a lead counts as activity. */
trigger LeadSlaEventTrigger on Event (after insert) {
    LeadSlaService.fromEvents(Trigger.new);
}