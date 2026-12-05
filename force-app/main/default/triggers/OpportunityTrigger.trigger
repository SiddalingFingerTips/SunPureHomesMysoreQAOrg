trigger OpportunityTrigger on Opportunity (before insert, before update, after insert, after update) {

    if (Trigger.isBefore) {
        // A Lead can have only one open Opportunity (New button, Data Loader, Lead change).
        LeadOpportunityService.guardOneOpenOpportunity(Trigger.new, Trigger.oldMap);
        // Property Type follows the Project (read-only on the page).
        PropertyTypeService.forOpportunities(Trigger.new, Trigger.oldMap);
    }

    if (Trigger.isAfter && Trigger.isInsert) {
        // Lead.Projects_Interested__c: projects with their deal stage
        ProjectsInterestedService.fromRecords(Trigger.new, null, 'Lead__c', new List<String>());
        // Opportunity created from a Lead: the Lead's site visits move to it
        // (runs before the visit-count flow on Opportunity create).
        LeadOpportunityService.linkSiteVisits(Trigger.new);
        // The Lead's follow-ups (open and closed) point to the new Opportunity.
        FollowUpLinkService.linkLeadsOf(Trigger.new);
    }

    if (Trigger.isAfter && Trigger.isUpdate) {
        ProjectsInterestedService.fromRecords(Trigger.new, Trigger.oldMap, 'Lead__c', new List<String>{ 'StageName', 'Project__c', 'Lead__c' });
        // Owner change: open (Planned) follow-ups move to the new owner.
        FollowUpService.reassignOpenFollowUps(Trigger.new, Trigger.oldMap, 'Opportunity__c');
        // Lead follows its Opportunity: lost -> Lead Lost (+ reason), re-opened -> Qualified.
        LeadOpportunityService.syncLeadStatus(Trigger.new, Trigger.oldMap);
        // Owner reassigned -> the Lead's Sales Manager and its open Site Visits follow.
        RoundRobinService.syncFromOpportunity(Trigger.new, Trigger.oldMap);
    }
}