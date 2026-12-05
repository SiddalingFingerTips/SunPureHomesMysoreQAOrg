/**
 * EmailActivityLogAction
 * ----------------------
 * Flow action "Log Template Email On Lead": Salesforce email alerts keep no copy of what
 * they send. Called right after an alert, this renders the same Email Template for the
 * same record and saves it on the lead's Activity timeline (EmailActivityLogger).
 */
public without sharing class EmailActivityLogAction {

    public class Request {
        @InvocableVariable(label='Email Template (developer name)' required=true) public String templateName;
        @InvocableVariable(label='Record the template merges with' required=true) public Id recordId;
        @InvocableVariable(label='Lead' required=true) public Id leadId;
        @InvocableVariable(label='Sent to (email address)') public String toAddress;
    }

    @InvocableMethod(label='Log Template Email On Lead' description='Saves a copy of an email (template + record) on the lead Activity timeline.')
    public static void log(List<Request> requests) {
        Set<String> names = new Set<String>();
        for (Request r : requests) if (r != null && String.isNotBlank(r.templateName)) names.add(r.templateName);
        Map<String, Id> templates = new Map<String, Id>();
        for (EmailTemplate t : [SELECT Id, DeveloperName FROM EmailTemplate WHERE DeveloperName IN :names WITH SYSTEM_MODE]) {
            templates.put(t.DeveloperName, t.Id);
        }
        List<Messaging.SingleEmailMessage> mails = new List<Messaging.SingleEmailMessage>();
        List<Id> leads = new List<Id>();
        for (Request r : requests) {
            if (r == null || r.leadId == null || !templates.containsKey(r.templateName)) continue;
            try {
                Messaging.SingleEmailMessage m = Messaging.renderStoredEmailTemplate(templates.get(r.templateName), null, r.recordId);
                if (String.isNotBlank(r.toAddress)) m.setToAddresses(new List<String>{ r.toAddress });
                mails.add(m);
                leads.add(r.leadId);
            } catch (Exception e) {
                System.debug(LoggingLevel.ERROR, 'Log template email failed: ' + e.getMessage());
            }
        }
        EmailLogService.record(mails, leads, null, 'Flow email alert', null);
        EmailActivityLogger.log(mails, leads, null, Label.SV_Sender_Name);
    }
}