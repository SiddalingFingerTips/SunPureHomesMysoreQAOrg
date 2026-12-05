trigger LeadTrigger on Lead (before insert, before update, after insert, after update) {

    if (Trigger.isBefore && Trigger.isInsert) {
        // Contact field sync, phone keys, duplicate flag / Lead Type.
        // Must run before the round robin: a flagged duplicate keeps the primary
        // Lead's owner and is skipped by the rotation.
        LeadEnquiryService.handleBeforeInsert(Trigger.new);
        // Credit: input credit cleared; an on-site Sales Manager walk-in keeps that Sales Manager.
        SalesCreditService.prepareLeads(Trigger.new);
        // Every new Lead: Owner = Sales Coordinator = next member of the
        // Sales Coordinator Round Robin.
        RoundRobinService.assignLeads(Trigger.new);
        // Lead credit: first Sales Co-ordinator after all assignment automation (or the Sales Manager).
        SalesCreditService.creditLeads(Trigger.new);
        // SLA clock (BRD 4.2): after round robin so the final owner is known.
        LeadSlaService.onBeforeInsert(Trigger.new);
        // BRD 3.2: Lead Generated On = receipt time when the channel did not send one.
        LeadCaptureService.onBeforeInsert(Trigger.new);
        // Interested In (property type) follows the Project.
        PropertyTypeService.forLeads(Trigger.new, Trigger.oldMap);
    }

    if (Trigger.isBefore && Trigger.isUpdate) {
        // several projects: the status shows the best visit progress and never goes back
        LeadVisitProgressService.keepBestProgress(Trigger.new, Trigger.oldMap);
        // Keep Phone / Email and the new contact fields in sync, refresh keys.
        LeadEnquiryService.handleBeforeUpdate(Trigger.new);
        // Lead Owner and Sales Coordinator always the same user (reassign from either).
        RoundRobinService.alignCoordinator(Trigger.new, Trigger.oldMap);
        // Credit guard / one-time fill, and Lead Source changes only with Lead_Source_Correction.
        SalesCreditService.leadsBeforeUpdate(Trigger.new, Trigger.oldMap);
        // A phone / email edited to one of another Lead is blocked (no duplicate by edit).
        LeadEnquiryService.guardDuplicateContacts(Trigger.new, Trigger.oldMap);
        // The converted ("Qualified") status only with an Opportunity
        // (created from the Lead path) or through a real conversion; while the
        // Opportunity is open the Lead Status follows the Opportunity.
        LeadOpportunityService.guardQualifiedStatus(Trigger.new, Trigger.oldMap);
        // SLA (BRD 4.2): owner change / re-open restarts the clock, status change is activity.
        LeadSlaService.onBeforeUpdate(Trigger.new, Trigger.oldMap);
        // Interested In (property type) follows the Project.
        PropertyTypeService.forLeads(Trigger.new, Trigger.oldMap);
    }

    if (Trigger.isAfter && Trigger.isInsert) {
        // Welcome template send.
        System.enqueueJob(new GallaboxLeadCreationQueueable(Trigger.new));
        // BRD 4.2 #1: welcome email to the customer (template in Lead SLA Setting).
        LeadCaptureService.onAfterInsert(Trigger.new);
        // First-call SLA reminder in the lead's Upcoming & Overdue.
        ActivityReminderService.syncLeads(Trigger.new, null);

        // Contact upsert ONLY. A brand-new lead has no open WhatsApp
        // conversation, so the Gallabox assign endpoint would error - it is
        // deliberately not called here.
        GallaboxContactOwnerQueueable.syncOwners(Trigger.new);

        // Fresh Re-Enquiry history + merge of flagged duplicates into their
        // primary Lead. Runs last: it only enqueues if a job slot is left.
        LeadEnquiryService.handleAfterInsert(Trigger.new);

        // GRE Reception Console (D-24): the project's GRE gets access to the new lead.
        // Keep this line when this trigger is changed: without it a GRE cannot complete walk-ins.
        GreSharingService.syncLeads(Trigger.new, null);

        // Credit log; the completed visit of an on-site Sales Manager walk-in (after the duplicate flag).
        SalesCreditService.leadsAfterInsert(Trigger.new);
    }

    if (Trigger.isAfter && Trigger.isUpdate) {
        // main project changed -> Projects Interested
        ProjectsInterestedService.fromRecords(Trigger.new, Trigger.oldMap, 'Id', new List<String>{ 'Project__c' });
        // Owner change on an existing lead: contact upsert, then GET users,
        // then conversation assign - in sequence, each gated on the previous
        // step succeeding.
        GallaboxOwnerChangeQueueable.handleOwnerChange(Trigger.new, Trigger.oldMap);

        // Owner change: open (Planned) follow-ups move to the new owner.
        FollowUpService.reassignOpenFollowUps(Trigger.new, Trigger.oldMap, 'Lead__c');

        // Reassignment kept in step: new Owner -> Re-Enquiries and open Site Visits'
        // Sales Coordinator; new Sales Manager -> open Site Visits and open Opportunity.
        RoundRobinService.syncFromLead(Trigger.new, Trigger.oldMap);

        // SLA / inactivity reminders in Upcoming & Overdue (escalated -> ESCALATED, done -> removed).
        ActivityReminderService.syncLeads(Trigger.new, Trigger.oldMap);

        // GRE Reception Console (D-24): owner / project changed -> the project's GRE keeps access.
        // Keep this line when this trigger is changed.
        GreSharingService.syncLeads(Trigger.new, Trigger.oldMap);

        // Credit log (assignments and corrections).
        SalesCreditService.leadsAfterUpdate(Trigger.new, Trigger.oldMap);
    }
}