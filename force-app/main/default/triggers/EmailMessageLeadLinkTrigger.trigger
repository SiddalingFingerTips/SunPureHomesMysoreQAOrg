/** Emails saved on a record linked to a lead (Site Visit, Opportunity...) also show on the lead's Activity; every sent email is written to Email Log. */
trigger EmailMessageLeadLinkTrigger on EmailMessage (after insert) {
    EmailLogService.fromEmailMessages(Trigger.new);
    EmailActivityLogger.linkToLead(Trigger.new);
}