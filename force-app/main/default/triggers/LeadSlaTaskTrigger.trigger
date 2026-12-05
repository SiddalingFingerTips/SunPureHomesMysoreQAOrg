/** BRD 4.2 SLA: call tasks / completed tasks on a lead count as activity and first call. */
trigger LeadSlaTaskTrigger on Task (after insert, after update) {
    LeadSlaService.fromTasks(Trigger.new, Trigger.oldMap);
}