/** Sales Co-ordinator role boundary: edits of a Site_Visit__c that is not theirs are stopped with a friendly message. */
trigger SiteVisitRoleGuard on Site_Visit__c (before update) {
    RoleBoundaryService.guard(Trigger.new, Trigger.oldMap);
}