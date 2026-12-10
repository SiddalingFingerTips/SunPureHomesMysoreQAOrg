trigger SiteVisitTrigger on Site_Visit__c (before insert, before update, after insert, after update) {

    if (Trigger.isBefore && Trigger.isInsert) {
        // Blank visit details are taken from the Lead (project, phone, email, source, status, type).
        SiteVisitDefaultService.fillFromLead(Trigger.new);
        // One open visit per lead: postpone the open one instead of adding another.
        SiteVisitDefaultService.oneOpenVisit(Trigger.new);
        // BRD 6.1: the first visit of a Lead is scheduled by Sales Co-ordinators / GRE only.
        SiteVisitNotificationService.guardFirstVisit(Trigger.new);
        // Owner = the Lead's Sales Manager (first visit: next Sales Manager by Round Robin),
        // Sales Coordinator = the Lead's Sales Coordinator.
        RoundRobinService.assignSiteVisits(Trigger.new);
        // Site Visit credit (decided once) and Completed By.
        SalesCreditService.visitsBeforeInsert(Trigger.new);
        // QR pass: new unique code + image for open visits (before the confirmation email of the same save).
        SiteVisitTriggerHandler.prepareNew(Trigger.new);
    }

    if (Trigger.isAfter && Trigger.isInsert) {
        // Visit linked to the Lead's open Opportunity; a visit saved as Completed creates the
        // Opportunity for the visit owner (Sales Manager). Lead status unchanged.
        LeadOpportunityService.opportunityForSiteVisits(Trigger.new, null);
        // Visit saved as Completed: a reopened booked customer has had its new visit.
        LeadOpportunityService.resumeAfterNewVisit(Trigger.new, null);
        // The Lead's follow-ups (open and closed) point to the visit and its Opportunity.
        FollowUpLinkService.linkLeadsOf(Trigger.new);
        // BRD 6.2: a visit created as Rescheduled / Completed -> notifications.
        SiteVisitNotificationService.notify(Trigger.new, null);
        // Activity timeline of the visit: "scheduled" (or completed / cancelled when created so).
        SiteVisitActivityService.fromVisits(Trigger.new, null);
        // BRD 4.2 #7: completed visit -> sales follow-up for the Sales Manager.
        SiteVisitFollowUpService.onCompleted(Trigger.new, null);
        // Opportunity stage follows its visits (forward only).
        OpportunityStageService.fromSiteVisits(Trigger.new, null);
        // QR images that could not be made in a large bulk save are finished asynchronously (then emailed).
        QrCodeService.finishLater(Trigger.new);
        // GRE Reception Console (D-24): the project's GRE gets access to the visit and its Lead.
        GreSharingService.syncVisits(Trigger.new, null);
        // Credit log.
        SalesCreditService.visitsAfterSave(Trigger.new, null);
    }

    if (Trigger.isBefore && Trigger.isUpdate) {
        // Completed By (once), credit at completion when blank, credit guard.
        SalesCreditService.visitsBeforeUpdate(Trigger.new, Trigger.oldMap);
        SiteVisitTriggerHandler.updateFeedbackDetails(Trigger.new, Trigger.oldMap);
        // Check In / Check Out / QR fields only from the Site Visit Scanner; no reschedule after Check In.
        SiteVisitTriggerHandler.guardScannerFields(Trigger.new, Trigger.oldMap);
        // Rescheduled open visit without a QR image gets one (same QR kept when it already has one).
        QrCodeService.ensureOnReschedule(Trigger.new, Trigger.oldMap);
    }

    if (Trigger.isAfter && Trigger.isUpdate) {
        // Visit completed: the Lead's Opportunity is created now (first completed visit) or a
        // lost one is re-opened, owned by the visit owner (Sales Manager).
        LeadOpportunityService.opportunityForSiteVisits(Trigger.new, Trigger.oldMap);
        // Visit completed now: a reopened booked customer has had its new visit.
        LeadOpportunityService.resumeAfterNewVisit(Trigger.new, Trigger.oldMap);
        // Owner reassigned on an open visit -> the Lead's Sales Manager, its other open
        // visits and its open Opportunity follow.
        RoundRobinService.syncFromSiteVisit(Trigger.new, Trigger.oldMap);
        // BRD 6.2: rescheduled -> Sales Manager + customer; completed -> Sales Coordinator.
        SiteVisitNotificationService.notify(Trigger.new, Trigger.oldMap);
        // Activity timeline of the visit: re-scheduled / completed / cancelled / status change.
        SiteVisitActivityService.fromVisits(Trigger.new, Trigger.oldMap);
        // BRD 4.2 #7: completed visit -> sales follow-up for the Sales Manager.
        SiteVisitFollowUpService.onCompleted(Trigger.new, Trigger.oldMap);
        // Opportunity stage follows its visits: linked, scheduled, completed (forward only).
        OpportunityStageService.fromSiteVisits(Trigger.new, Trigger.oldMap);
        // Completed / cancelled visit: its QR image link is removed (QR expired / revoked).
        QrCodeService.revokeClosed(Trigger.new, Trigger.oldMap);
        // GRE Reception Console (D-24): owner / project changed -> the project's GRE keeps access.
        GreSharingService.syncVisits(Trigger.new, Trigger.oldMap);
        // Credit log.
        SalesCreditService.visitsAfterSave(Trigger.new, Trigger.oldMap);
    }
}