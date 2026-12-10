/** Sales Co-ordinator role boundary: edits of a Call_Detail__c that is not theirs are stopped with a friendly message. */
trigger CallDetailRoleGuard on Call_Detail__c (before update) {
    RoleBoundaryService.guard(Trigger.new, Trigger.oldMap);
}