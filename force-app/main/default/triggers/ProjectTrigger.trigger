trigger ProjectTrigger on Project__c (after insert, after update) {
    // GRE Reception Console (D-24): the project's GRE gets access to its leads and site visits;
    // a changed GRE is recalculated asynchronously.
    GreSharingService.syncProjects(Trigger.new, Trigger.oldMap);
}