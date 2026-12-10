/** Sales Co-ordinator role boundary: edits of a Follow_Up__c that is not theirs are stopped with a friendly message. */
trigger FollowUpRoleGuard on Follow_Up__c (before update) {
    RoleBoundaryService.guard(Trigger.new, Trigger.oldMap);
}