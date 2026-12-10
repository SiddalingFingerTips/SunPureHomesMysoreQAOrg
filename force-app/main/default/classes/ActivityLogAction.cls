/**
 * ActivityLogAction
 * -----------------
 * Flow action "Log Email On Activity": flows send their emails with "log email on send" off
 * (that would create a Task) and call this right after the send. The email is saved as an
 * Activity Log (type Email) on the record (e.g. the Site Visit) and, when the record has a
 * Lead__c, also on that lead's Activity tab (EmailActivityLogger format; Org Email Setting on/off).
 */
public without sharing class ActivityLogAction {

    public class Request {
        @InvocableVariable(label='Record the email is about' required=true) public Id recordId;
        @InvocableVariable(label='Subject') public String subject;
        @InvocableVariable(label='Body (text or HTML)') public String body;
        @InvocableVariable(label='To (addresses)') public String toAddress;
        @InvocableVariable(label='Cc (addresses)') public String ccAddress;
    }

    @InvocableMethod(label='Log Email On Activity' description='Saves a sent email on the record and its lead Activity tab (no Task).')
    public static void log(List<Request> requests) {
        try {
            Map<Schema.SObjectType, Set<Id>> byType = new Map<Schema.SObjectType, Set<Id>>();
            for (Request r : requests) {
                if (r == null || r.recordId == null) continue;
                Schema.SObjectType t = r.recordId.getSObjectType();
                if (t == Lead.SObjectType || !t.getDescribe().fields.getMap().containsKey('lead__c')) continue;
                if (!byType.containsKey(t)) byType.put(t, new Set<Id>());
                byType.get(t).add(r.recordId);
            }
            Map<Id, Id> leadOf = new Map<Id, Id>();
            for (Schema.SObjectType t : byType.keySet()) {
                Set<Id> ids = byType.get(t);
                for (SObject s : Database.query('SELECT Id, Lead__c FROM ' + t.getDescribe().getName() + ' WHERE Id IN :ids AND Lead__c != null', AccessLevel.SYSTEM_MODE)) {
                    leadOf.put(s.Id, (Id) s.get('Lead__c'));
                }
            }
            Boolean leadCopies = EmailActivityLogger.enabled();
            List<Activity_Log__c> rows = new List<Activity_Log__c>();
            for (Request r : requests) {
                if (r == null || r.recordId == null) continue;
                String text = r.body == null ? '' : (r.body.contains('<')
                    ? r.body.replaceAll('<br\\s*/?>', '\n').replaceAll('</(p|div|tr|li)>', '\n').stripHtmlTags() : r.body);
                List<String> lines = new List<String>();
                if (String.isNotBlank(r.toAddress)) lines.add('To: ' + r.toAddress);
                if (String.isNotBlank(r.ccAddress)) lines.add('Cc: ' + r.ccAddress);
                lines.add('\n' + text);
                String html = r.body != null && r.body.contains('<') ? r.body : null;
                String sender = UserInfo.getName() + ' <' + UserInfo.getUserEmail() + '>';
                rows.add(ActivityLogService.mail(ActivityLogService.row(r.recordId, ActivityLogService.EMAIL, r.subject, String.join(lines, '\n'), null),
                    sender, r.toAddress, r.ccAddress, html, text));
                Id leadId = r.recordId.getSObjectType() == Lead.SObjectType ? null : leadOf.get(r.recordId);
                if (leadId != null && leadCopies) {
                    rows.add(EmailActivityLogger.emailLog(leadId, r.subject, r.toAddress, r.ccAddress, UserInfo.getName(), text, html));
                }
            }
            ActivityLogService.save(rows);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Email activity log failed: ' + e.getMessage());
        }
    }
}