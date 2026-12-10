/** BRD 4.2 SLA: a call Activity Log on a lead is the first call / lead activity (not for the one-time move from Task). */
trigger ActivityLogTrigger on Activity_Log__c (after insert) {
    if (!ActivityLogService.moving) LeadSlaService.fromLogs(Trigger.new);
}