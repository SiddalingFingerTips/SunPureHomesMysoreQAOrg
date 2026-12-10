/**
 * ActivityLogService
 * ------------------
 * Every history row of the coloured Activity tab is an Activity Log (calls, emails, WhatsApp,
 * site visit events). Tasks are not used. A row points to its record: Lead / Opportunity /
 * Site Visit lookups, any other record in Related Record Id (Booking, Quote, Follow Up...).
 * Owner = the user who did it (a site guest / QR scan: the given fallback owner).
 * Saving never blocks the business action (errors are logged).
 */
public without sharing class ActivityLogService {

    public static final String CALL = 'Call';
    public static final String EMAIL = 'Email';
    public static final String WHATSAPP = 'WhatsApp';
    public static final String VISIT = 'Visit';
    public static final String NOTE = 'Note';
    /** Email delivery (Delivery_Status__c values). */
    public static final String SENT = 'Sent';
    public static final String FAILED = 'Failed';

    @TestVisible public static String lastError;
    /** True during the one-time move from Task (old rows are not new lead activity). */
    public static Boolean moving = false;

    /** A row about recordId (Lead, Opportunity, Site Visit or any other record). */
    public static Activity_Log__c row(Id recordId, String type, String subject, String details, Id fallbackOwner) {
        Activity_Log__c a = new Activity_Log__c(Type__c = type, Logged_At__c = System.now(),
            Subject__c = subject == null ? null : subject.abbreviate(255),
            Details__c = details == null ? null : details.abbreviate(32000));
        link(a, recordId);
        Id owner = UserInfo.getUserType() == 'Standard' ? UserInfo.getUserId()
                 : (fallbackOwner != null && fallbackOwner.getSObjectType() == User.SObjectType ? fallbackOwner : null);
        if (owner != null) a.OwnerId = owner;
        return a;
    }

    /**
     * Email parts shown when the row is opened: From / To / Cc and the body as sent
     * (HTML when there is one, else the text with its line breaks).
     */
    public static Activity_Log__c mail(Activity_Log__c a, String fromText, String toText, String ccText, String html, String text) {
        if (a == null) return a;
        if (a.Delivery_Status__c == null) a.Delivery_Status__c = SENT;
        if (String.isNotBlank(fromText)) a.Email_From__c = fromText.abbreviate(255);
        if (String.isNotBlank(toText)) a.Email_To__c = toText.abbreviate(32768);
        if (String.isNotBlank(ccText)) a.Email_Cc__c = ccText.abbreviate(32768);
        String body = String.isNotBlank(html) ? html : htmlOf(text);
        if (String.isNotBlank(body)) {
            a.Email_Body__c = body.abbreviate(131072);   // rich text (Salesforce trims styling)
            a.Email_Html__c = body.abbreviate(131072);   // as sent, shown in the email view
        }
        return a;
    }

    /** Plain text as simple HTML (escaped, line breaks kept, web links clickable). */
    public static String htmlOf(String text) {
        if (String.isBlank(text)) return null;
        return text.escapeHtml4().replace('\r\n', '\n').replace('\n', '<br/>')
            .replaceAll('(https?://[^\\s<"]+)', '<a href="$1">$1</a>');
    }

    /**
     * Email parts read back from a Details text ("To: ...", "Cc: ...", "From: ..." header lines,
     * optional "Body:" marker, then the text). Used to fill rows saved before the email fields.
     * Returns [from, to, cc, text].
     */
    public static List<String> parseDetails(String details) {
        List<String> out = new List<String>{ null, null, null, null };
        if (String.isBlank(details)) return out;
        List<String> lines = details.replace('\r\n', '\n').split('\n');
        Integer i = 0;
        List<String> cc = new List<String>();
        for (; i < lines.size(); i++) {
            String l = lines[i].trim();
            String low = l.toLowerCase();
            if (low.startsWith('to:')) out[1] = l.substring(3).trim();
            else if (low.startsWith('sent to:')) out[1] = l.substring(8).trim();
            else if (low.startsWith('from:')) out[0] = l.substring(5).trim();
            else if (low.startsWith('cc:') || low.startsWith('bcc:')) { String v = l.substringAfter(':').trim(); if (v != '') cc.add(v); }
            else if (low.startsWith('body:')) { i++; break; }
            else if (low.startsWith('attachment:') || low.startsWith('subject:') || low.startsWith('sent on:') || low.startsWith('sent:')) continue;
            else if (l == '') {
                // blank line ends the header unless another header line follows (old Task format)
                Integer j = i + 1;
                while (j < lines.size() && lines[j].trim() == '') j++;
                String next = j < lines.size() ? lines[j].trim().toLowerCase() : '';
                if (!(next.startsWith('subject:') || next.startsWith('body:') || next.startsWith('to:') || next.startsWith('from:'))) { i = j; break; }
            }
            else break;
        }
        if (!cc.isEmpty()) out[2] = String.join(cc, '; ');
        List<String> rest = new List<String>();
        for (; i < lines.size(); i++) rest.add(lines[i]);
        out[3] = String.join(rest, '\n').trim();
        return out;
    }

    /** Puts the record in its lookup (Lead / Opportunity / Site Visit) or in Related Record Id. */
    public static void link(Activity_Log__c a, Id recordId) {
        if (recordId == null) return;
        Schema.SObjectType t = recordId.getSObjectType();
        if (t == Lead.SObjectType) a.Lead__c = recordId;
        else if (t == Opportunity.SObjectType) a.Opportunity__c = recordId;
        else if (t == Site_Visit__c.SObjectType) a.Site_Visit__c = recordId;
        else a.Related_Record_Id__c = recordId;
    }

    /**
     * Sent emails (sent with setSaveAsActivity(false)) as Email rows on their record: the WhatId,
     * else a Lead target. results = Messaging.sendEmail result (null: all treated as sent).
     * Template emails without a subject get the template's subject.
     */
    public static void fromEmails(List<Messaging.SingleEmailMessage> mails, Messaging.SendEmailResult[] results) {
        try {
            if (mails == null || mails.isEmpty()) return;
            Set<Id> templateIds = new Set<Id>();
            for (Messaging.SingleEmailMessage m : mails) if (m.getTemplateId() != null) templateIds.add(m.getTemplateId());
            Map<Id, EmailTemplate> templates = templateIds.isEmpty() ? new Map<Id, EmailTemplate>()
                : new Map<Id, EmailTemplate>([SELECT Id, Subject FROM EmailTemplate WHERE Id IN :templateIds WITH SYSTEM_MODE]);
            Set<Id> targets = new Set<Id>();
            Set<Id> senders = new Set<Id>();
            for (Messaging.SingleEmailMessage m : mails) {
                if (m.getTargetObjectId() != null) targets.add(m.getTargetObjectId());
                if (m.getOrgWideEmailAddressId() != null) senders.add(m.getOrgWideEmailAddressId());
            }
            targetEmail = new Map<Id, String>();
            if (!targets.isEmpty()) {
                for (Lead l : [SELECT Id, Name, Email FROM Lead WHERE Id IN :targets WITH SYSTEM_MODE]) targetEmail.put(l.Id, l.Name + ' <' + l.Email + '>');
                for (User u : [SELECT Id, Name, Email FROM User WHERE Id IN :targets WITH SYSTEM_MODE]) targetEmail.put(u.Id, u.Name + ' <' + u.Email + '>');
                for (Contact c : [SELECT Id, Name, Email FROM Contact WHERE Id IN :targets WITH SYSTEM_MODE]) targetEmail.put(c.Id, c.Name + ' <' + c.Email + '>');
            }
            senderOf = new Map<Id, String>();
            if (!senders.isEmpty()) {
                for (OrgWideEmailAddress o : [SELECT Id, DisplayName, Address FROM OrgWideEmailAddress WHERE Id IN :senders]) senderOf.put(o.Id, o.DisplayName + ' <' + o.Address + '>');
            }
            Integer rendered = 0;
            List<Activity_Log__c> rows = new List<Activity_Log__c>();
            for (Integer i = 0; i < mails.size(); i++) {
                if (results != null && i >= results.size()) continue;
                String error = results != null && !results[i].isSuccess() ? errorOf(results[i]) : null;
                Messaging.SingleEmailMessage m = mails[i];
                Id recordId = m.getWhatId() != null ? m.getWhatId()
                    : (m.getTargetObjectId() != null && m.getTargetObjectId().getSObjectType() == Lead.SObjectType ? m.getTargetObjectId() : null);
                if (recordId == null) continue;
                String subject = m.getSubject();
                if (String.isBlank(subject) && m.getTemplateId() != null && templates.containsKey(m.getTemplateId())) subject = templates.get(m.getTemplateId()).Subject;
                List<String> lines = new List<String>();
                if (error != null) lines.add(System.Label.AL_Not_Sent + ' ' + error);
                if (m.getToAddresses() != null && !m.getToAddresses().isEmpty()) lines.add('To: ' + String.join(m.getToAddresses(), ', '));
                if (m.getCcAddresses() != null && !m.getCcAddresses().isEmpty()) lines.add('Cc: ' + String.join(m.getCcAddresses(), ', '));
                String text = String.isNotBlank(m.getPlainTextBody()) ? m.getPlainTextBody()
                    : (m.getHtmlBody() == null ? '' : m.getHtmlBody().replaceAll('<br\\s*/?>', '\n').replaceAll('</(p|div|tr|li)>', '\n').stripHtmlTags());
                String html = m.getHtmlBody();
                if (String.isBlank(text) && String.isBlank(html) && m.getTemplateId() != null && rendered < 10) {
                    // template email: the body as the customer got it
                    try {
                        rendered++;
                        Messaging.SingleEmailMessage r = Messaging.renderStoredEmailTemplate(m.getTemplateId(), m.getTargetObjectId(), m.getWhatId());
                        html = r.getHtmlBody();
                        text = r.getPlainTextBody();
                        if (String.isNotBlank(r.getSubject())) subject = r.getSubject();
                    } catch (Exception e) { System.debug(LoggingLevel.WARN, 'Template not rendered: ' + e.getMessage()); }
                }
                if (String.isNotBlank(text)) lines.add('\n' + text);
                else if (String.isNotBlank(html)) lines.add('\n' + html.replaceAll('<br\\s*/?>', '\n').replaceAll('</(p|div|tr|li)>', '\n').stripHtmlTags());
                List<String> to = new List<String>();
                if (m.getToAddresses() != null) to.addAll(m.getToAddresses());
                if (to.isEmpty() && m.getTargetObjectId() != null) to.add(targetEmail.get(m.getTargetObjectId()));
                List<String> cc = new List<String>();
                if (m.getCcAddresses() != null) cc.addAll(m.getCcAddresses());
                if (m.getBccAddresses() != null) cc.addAll(m.getBccAddresses());
                Activity_Log__c a = row(recordId, EMAIL, subject, String.join(lines, '\n'), null);
                a.Delivery_Status__c = error == null ? SENT : FAILED;
                rows.add(mail(a, sender(m), String.join(to, ', '), String.join(cc, ', '), html, text));
            }
            save(rows);
        } catch (Exception e) {
            lastError = e.getMessage();
            System.debug(LoggingLevel.ERROR, 'Email activity log failed: ' + e.getMessage());
        }
    }

    /** First error of a failed send ("INVALID_EMAIL_ADDRESS: ..."). */
    public static String errorOf(Messaging.SendEmailResult r) {
        if (r == null || r.getErrors() == null || r.getErrors().isEmpty()) return '';
        Messaging.SendEmailError e = r.getErrors()[0];
        return (e.getStatusCode() == null ? '' : String.valueOf(e.getStatusCode()) + ': ') + e.getMessage();
    }

    private static Map<Id, String> targetEmail = new Map<Id, String>();
    private static Map<Id, String> senderOf = new Map<Id, String>();

    /** Who the email went out as: the company address when set, else the sender name / running user. */
    private static String sender(Messaging.SingleEmailMessage m) {
        if (m.getOrgWideEmailAddressId() != null && senderOf.containsKey(m.getOrgWideEmailAddressId())) return senderOf.get(m.getOrgWideEmailAddressId());
        String name = String.isNotBlank(m.getSenderDisplayName()) ? m.getSenderDisplayName() : UserInfo.getName();
        return name + ' <' + UserInfo.getUserEmail() + '>';
    }

    public static void save(List<Activity_Log__c> rows) {
        if (rows == null || rows.isEmpty()) return;
        for (Database.SaveResult r : Database.insert(rows, false, AccessLevel.SYSTEM_MODE)) {
            if (!r.isSuccess()) {
                lastError = r.getErrors()[0].getMessage();
                System.debug(LoggingLevel.ERROR, 'Activity log not saved: ' + lastError);
            }
        }
    }
}