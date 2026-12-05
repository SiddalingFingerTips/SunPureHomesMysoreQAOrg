/**
 * EmailLogService
 * ---------------
 * Writes one Email Log row per email Salesforce was asked to send: subject, recipients,
 * from, lead, related record, process (Source), running user, Salesforce's send result
 * (Sent / Failed + error). Delivery to the inbox (spam, rejected by Gmail...) is not
 * visible to Apex: for that use Setup > Email Log Files.
 * Never blocks the email (all errors are swallowed).
 */
public without sharing class EmailLogService {

    /** Apex-sent emails: mails[i] is about leadIds[i] (may be null); results = Messaging.sendEmail result. */
    public static void record(List<Messaging.SingleEmailMessage> mails, List<Id> leadIds,
                              Messaging.SendEmailResult[] results, String source, String error) {
        try {
            if (mails == null || mails.isEmpty()) return;
            Set<Id> userIds = new Set<Id>();
            for (Messaging.SingleEmailMessage m : mails) {
                if (m.getTargetObjectId() != null && m.getTargetObjectId().getSObjectType() == User.SObjectType) userIds.add(m.getTargetObjectId());
            }
            Map<Id, User> users = new Map<Id, User>([SELECT Id, Name, Email FROM User WHERE Id IN :userIds WITH SYSTEM_MODE]);
            Set<Id> leadTargets = new Set<Id>();
            for (Messaging.SingleEmailMessage m : mails) {
                if (m.getTargetObjectId() != null && m.getTargetObjectId().getSObjectType() == Lead.SObjectType) leadTargets.add(m.getTargetObjectId());
            }
            Map<Id, Lead> leadsTo = new Map<Id, Lead>([SELECT Id, Name, Email FROM Lead WHERE Id IN :leadTargets WITH SYSTEM_MODE]);
            List<Email_Log__c> rows = new List<Email_Log__c>();
            for (Integer i = 0; i < mails.size(); i++) {
                Messaging.SingleEmailMessage m = mails[i];
                List<String> to = new List<String>();
                User u = m.getTargetObjectId() == null ? null : users.get(m.getTargetObjectId());
                Lead lt = m.getTargetObjectId() == null ? null : leadsTo.get(m.getTargetObjectId());
                if (u != null) to.add(u.Name + ' <' + u.Email + '>');
                else if (lt != null) to.add(lt.Name + ' <' + lt.Email + '>');
                else if (m.getTargetObjectId() != null) to.add(String.valueOf(m.getTargetObjectId()));
                if (m.getToAddresses() != null) to.addAll(m.getToAddresses());
                if (m.getCcAddresses() != null) for (String c : m.getCcAddresses()) to.add('cc ' + c);
                Boolean ok = error == null && (results == null || (i < results.size() && results[i].isSuccess()));
                String err = error;
                if (err == null && results != null && i < results.size() && !results[i].isSuccess()) err = results[i].getErrors()[0].getMessage();
                Id leadId = leadIds != null && i < leadIds.size() ? leadIds[i] : null;
                rows.add(new Email_Log__c(
                    Subject__c = m.getSubject() == null ? null : m.getSubject().abbreviate(255),
                    To__c = String.join(to, '; ').abbreviate(4000),
                    From__c = m.getOrgWideEmailAddressId() != null ? 'Org-Wide ' + m.getOrgWideEmailAddressId()
                              : (m.getSenderDisplayName() == null ? UserInfo.getName() : m.getSenderDisplayName()),
                    Lead__c = leadId != null && leadId.getSObjectType() == Lead.SObjectType ? leadId : null,
                    Status__c = ok ? 'Sent' : 'Failed',
                    Error__c = err == null ? null : err.abbreviate(32000),
                    Source__c = source,
                    Sent_At__c = System.now(),
                    Sent_By__c = (UserInfo.getName() + ' (' + UserInfo.getUserType() + ')').abbreviate(120)));
            }
            fillEmails(rows);
            Database.insert(rows, false, AccessLevel.SYSTEM_MODE);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Email log failed: ' + e.getMessage());
        }
    }

    /** Emails Salesforce saved as EmailMessage (flows with "log email", email composer...). */
    public static void fromEmailMessages(List<EmailMessage> emails) {
        try {
            if (EmailActivityLogger.creatingCopies) return;   // our own Activity copies are not new emails
            List<Email_Log__c> rows = new List<Email_Log__c>();
            Map<Id, Id> leadOfRecord = new Map<Id, Id>();
            Map<Schema.SObjectType, Set<Id>> byType = new Map<Schema.SObjectType, Set<Id>>();
            for (EmailMessage e : emails) {
                if (e.Incoming == true || e.RelatedToId == null) continue;
                Schema.SObjectType t = e.RelatedToId.getSObjectType();
                if (t == Lead.SObjectType) { leadOfRecord.put(e.RelatedToId, e.RelatedToId); continue; }
                if (!t.getDescribe().fields.getMap().containsKey('lead__c')) continue;
                if (!byType.containsKey(t)) byType.put(t, new Set<Id>());
                byType.get(t).add(e.RelatedToId);
            }
            for (Schema.SObjectType t : byType.keySet()) {
                Set<Id> ids = byType.get(t);
                for (SObject r : Database.query('SELECT Id, Lead__c FROM ' + t.getDescribe().getName() + ' WHERE Id IN :ids', AccessLevel.SYSTEM_MODE)) {
                    leadOfRecord.put(r.Id, (Id) r.get('Lead__c'));
                }
            }
            for (EmailMessage e : emails) {
                if (e.Incoming == true) continue;
                rows.add(new Email_Log__c(
                    Subject__c = e.Subject == null ? null : e.Subject.abbreviate(255),
                    To__c = ((e.ToAddress == null ? '' : e.ToAddress) + (String.isBlank(e.CcAddress) ? '' : '; cc ' + e.CcAddress)).abbreviate(4000),
                    From__c = ((e.FromName == null ? '' : e.FromName + ' ') + (e.FromAddress == null ? '' : '<' + e.FromAddress + '>')).trim().abbreviate(255),
                    Lead__c = e.RelatedToId == null ? null : leadOfRecord.get(e.RelatedToId),
                    Related_Record_Id__c = e.RelatedToId,
                    Status__c = e.Status == '5' ? 'Failed' : 'Sent',
                    Source__c = 'Flow / standard email',
                    Sent_At__c = e.MessageDate != null ? e.MessageDate : System.now(),
                    Sent_By__c = (UserInfo.getName() + ' (' + UserInfo.getUserType() + ')').abbreviate(120)));
            }
            fillEmails(rows);
            if (!rows.isEmpty()) Database.insert(rows, false, AccessLevel.SYSTEM_MODE);
        } catch (Exception ex) {
            System.debug(LoggingLevel.ERROR, 'Email log failed: ' + ex.getMessage());
        }
    }

    /** To Email = just the addresses found in To (names removed), comma separated. */
    public static void fillEmails(List<Email_Log__c> rows) {
        Pattern p = Pattern.compile('[A-Za-z0-9._%+\\-]+@[A-Za-z0-9.\\-]+\\.[A-Za-z]{2,}');
        for (Email_Log__c r : rows) {
            if (String.isBlank(r.To__c)) continue;
            List<String> found = new List<String>();
            Matcher m = p.matcher(r.To__c);
            while (m.find()) if (!found.contains(m.group().toLowerCase())) found.add(m.group().toLowerCase());
            r.To_Email__c = String.join(found, ', ').abbreviate(255);
        }
    }
}