public without sharing class GallaboxLeadCreationQueueable implements Queueable, Database.AllowsCallouts {

    // Matched as substrings so variants like 'WhatsApp - Gallabox' are also skipped.
    private static final Set<String> SKIP_SOURCES = new Set<String>{ 'whatsapp' };

    private List<Lead> leads;

    public GallaboxLeadCreationQueueable(List<Lead> leads) {
        this.leads = leads;
    }

    public void execute(QueueableContext ctx) {

        List<Whatsapp_Log__c> errorLogs = new List<Whatsapp_Log__c>();
        // One callout per lead; a job may make only Limits.getLimitCallouts() callouts,
        // so the leads left over are passed on to a follow-on job (bulk imports).
        List<Lead> remaining = new List<Lead>();

        for (Integer i = 0; i < leads.size(); i++) {
            Lead l = leads[i];
            if (Limits.getCallouts() >= Limits.getLimitCallouts()) {
                for (Integer j = i; j < leads.size(); j++) remaining.add(leads[j]);
                break;
            }

            // Is_Duplicate__c is already populated on Trigger.new by the
            // before-insert handler, so no re-query is needed. The previous
            // SOQL on Lead threw "sObject type 'Lead' is not supported"
            // whenever the enqueuing user was the site guest user, which has
            // no read access to the object.
            if (l.Is_Duplicate__c == true) continue;

            if (isSkippedSource(l.LeadSource)) continue;

            String phone = String.isNotBlank(l.MobilePhone) ? l.MobilePhone : l.Phone;
            if (String.isBlank(phone)) continue;

            String custName = String.isNotBlank(l.FirstName)
                              ? l.FirstName + ' ' + l.LastName : l.LastName;

            Whatsapp_Log__c log = GallaboxAPIHelper.sendTemplate(
                'lead_welcome_message',
                custName,
                phone,
                new Map<String, String>{ 'Customer_Name' => custName },
                l.Id
            );

            if (log != null) errorLogs.add(log);
        }

        if (!errorLogs.isEmpty()) {
            // SYSTEM_MODE so guest-user FLS on Whatsapp_Log__c cannot block the
            // log write, matching how the Lead itself is inserted.
            Database.insert(errorLogs, false, AccessLevel.SYSTEM_MODE);
        }

        // Queueable chaining is not allowed in tests.
        if (!remaining.isEmpty() && !Test.isRunningTest()) {
            System.enqueueJob(new GallaboxLeadCreationQueueable(remaining));
        }
    }

    // Substring match, not equality: a lead already originating from WhatsApp
    // must never be sent another WhatsApp welcome message, regardless of how
    // the picklist value is worded.
    private static Boolean isSkippedSource(String leadSource) {
        if (String.isBlank(leadSource)) return false;
        String source = leadSource.toLowerCase();
        for (String skip : SKIP_SOURCES) {
            if (source.contains(skip)) return true;
        }
        return false;
    }
}