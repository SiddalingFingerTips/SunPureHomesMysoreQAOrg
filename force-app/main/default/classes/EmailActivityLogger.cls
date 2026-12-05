/**
 * EmailActivityLogger
 * -------------------
 * Alert emails go to users (Sales Coordinator / Manager / admins), so Salesforce does not
 * keep them on the lead. After sending, this saves each one as a sent Email activity on
 * the lead's Activity timeline: one entry per lead + subject, listing every recipient.
 * Linked as 'OtherAddress' so the To line stays exactly as sent (the customer is not shown as a recipient of team alerts).
 * The logged email is a completed Email activity; it does NOT count as lead activity for
 * the SLA (Lead SLA Setting.Ignored_Task_Subtypes__c).
 * On / off: Org Email Setting.Log_Alert_Emails_On_Lead__c. Never blocks the email.
 */
public without sharing class EmailActivityLogger {

    @TestVisible private static Boolean enabledOverride;
    @TestVisible private static String lastError;
    /** True while this class inserts its own Activity copies (EmailLogService ignores them). */
    public static Boolean creatingCopies = false;   // last failure (logged, never thrown)

    public static Boolean enabled() {
        if (enabledOverride != null) return enabledOverride;
        Org_Email_Setting__mdt s = Org_Email_Setting__mdt.getInstance('Default');
        return s != null && s.Log_Alert_Emails_On_Lead__c == true;
    }

    /**
     * mails[i] was sent about leadIds[i] (null = not about a lead); results = Messaging.sendEmail result
     * (null when not available: then every mail is treated as sent).
     */
    public static void log(List<Messaging.SingleEmailMessage> mails, List<Id> leadIds,
                           Messaging.SendEmailResult[] results, String fromName) {
        try {
            if (mails == null || leadIds == null || !enabled()) return;
            // recipient names for user targets
            Recipients who = new Recipients();

            // one entry per lead + subject
            Map<String, EmailMessage> byKey = new Map<String, EmailMessage>();
            Map<String, Id> leadOf = new Map<String, Id>();
            Map<String, List<String>> toOf = new Map<String, List<String>>();
            for (Integer i = 0; i < mails.size() && i < leadIds.size(); i++) {
                Id leadId = leadIds[i];
                if (leadId == null || leadId.getSObjectType() != Lead.SObjectType) continue;
                if (results != null && i < results.size() && !results[i].isSuccess()) continue;
                Messaging.SingleEmailMessage m = mails[i];
                String key = leadId + '|' + m.getSubject();
                if (!byKey.containsKey(key)) {
                    String html = m.getHtmlBody();
                    byKey.put(key, new EmailMessage(
                        Subject = m.getSubject() == null ? null : m.getSubject().abbreviate(3000),
                        HtmlBody = html == null ? null : html.abbreviate(130000),
                        TextBody = m.getPlainTextBody() == null ? null : m.getPlainTextBody().abbreviate(130000),
                        FromName = String.isNotBlank(m.getSenderDisplayName()) ? m.getSenderDisplayName() : fromName,
                        Status = '3', Incoming = false, MessageDate = System.now()));
                    leadOf.put(key, leadId);
                    toOf.put(key, new List<String>());
                }
                // recipients with their role: user / customer (lead) / plain address
                if (m.getTargetObjectId() != null) who.add(key, m.getTargetObjectId(), null, leadId);
                if (m.getToAddresses() != null) for (String a : m.getToAddresses()) who.add(key, null, a, leadId);
            }
            if (byKey.isEmpty()) return;
            who.resolve();
            for (String k : byKey.keySet()) toOf.put(k, who.lines(k));
            for (String k : byKey.keySet()) byKey.get(k).ToAddress = String.join(toOf.get(k), '; ').abbreviate(4000);

            // Salesforce links an email to a lead only when the lead has an email address:
            // those get the email itself, the others a completed Email activity with the same text.
            Set<Id> withEmail = new Set<Id>();
            for (Lead l : [SELECT Id FROM Lead WHERE Id IN :new Set<Id>(leadOf.values()) AND Email != null WITH SYSTEM_MODE]) withEmail.add(l.Id);
            List<String> keys = new List<String>();
            List<EmailMessage> msgs = new List<EmailMessage>();
            List<Task> tasks = new List<Task>();
            for (String k : byKey.keySet()) {
                EmailMessage em = byKey.get(k);
                if (withEmail.contains(leadOf.get(k))) { keys.add(k); msgs.add(em); continue; }
                String text = String.isNotBlank(em.TextBody) ? em.TextBody
                            : (em.HtmlBody == null ? '' : em.HtmlBody.replaceAll('<br\\s*/?>', '\n').replaceAll('</(p|div|tr|li)>', '\n').stripHtmlTags());
                tasks.add(emailTask(leadOf.get(k), em.Subject, em.ToAddress, em.FromName, text));
            }
            if (!tasks.isEmpty()) {
                for (Database.SaveResult r : Database.insert(tasks, false, AccessLevel.SYSTEM_MODE)) {
                    if (!r.isSuccess()) lastError = 'Task: ' + r.getErrors()[0].getMessage();
                }
            }
            if (msgs.isEmpty()) return;
            creatingCopies = true;
            Database.SaveResult[] saved = Database.insert(msgs, false, AccessLevel.SYSTEM_MODE);
            creatingCopies = false;
            for (Database.SaveResult r : saved) if (!r.isSuccess()) lastError = 'EmailMessage: ' + r.getErrors()[0].getMessage();
            List<EmailMessageRelation> rel = new List<EmailMessageRelation>();
            for (Integer i = 0; i < keys.size(); i++) {
                if (!saved[i].isSuccess()) continue;
                rel.add(new EmailMessageRelation(EmailMessageId = msgs[i].Id, RelationId = leadOf.get(keys[i]), RelationType = 'OtherAddress'));
            }
            if (!rel.isEmpty()) {
                for (Database.SaveResult r : Database.insert(rel, false, AccessLevel.SYSTEM_MODE)) {
                    if (!r.isSuccess()) lastError = 'EmailMessageRelation: ' + r.getErrors()[0].getMessage();
                }
            }
        } catch (Exception e) {
            lastError = e.getMessage();
            System.debug(LoggingLevel.ERROR, 'Email activity log failed: ' + e.getMessage());
        }
    }

    /**
     * EmailMessage after insert: an email saved on a record that points to a lead
     * (any object with a Lead__c lookup, e.g. Site Visit, Opportunity) is also linked to
     * that lead, so it shows on the lead's Activity timeline (e.g. the feedback email).
     */
    /**
     * Recipients shown with their role: "Name (Role) <email>". Users get the first matching
     * rule of Org Email Setting.Recipient_Roles__c (PermissionSet / Profile / Role / Group);
     * the lead's own email / the lead as target = Customer. Addresses matching exactly one
     * active user are shown as that user; anything else stays as the plain address.
     */
    @TestVisible
    private class Recipients {
        private Map<String, List<Object[]>> byKey = new Map<String, List<Object[]>>();   // key -> [targetId, address, leadId]
        private Map<Id, Lead> leads = new Map<Id, Lead>();
        private Map<Id, User> users = new Map<Id, User>();
        private Map<String, User> userByEmail = new Map<String, User>();
        private Map<Id, String> roles = new Map<Id, String>();

        @TestVisible void add(String key, Id targetId, String address, Id leadId) {
            if (targetId == null && String.isBlank(address)) return;
            if (!byKey.containsKey(key)) byKey.put(key, new List<Object[]>());
            byKey.get(key).add(new Object[]{ targetId, address == null ? null : address.trim(), leadId });
        }

        @TestVisible void resolve() {
            Set<Id> leadIds = new Set<Id>();
            Set<Id> userIds = new Set<Id>();
            Set<String> emails = new Set<String>();
            for (List<Object[]> rows : byKey.values()) for (Object[] r : rows) {
                Id t = (Id) r[0];
                if (t != null && t.getSObjectType() == User.SObjectType) userIds.add(t);
                if (t != null && t.getSObjectType() == Lead.SObjectType) leadIds.add(t);
                if (r[2] != null) leadIds.add((Id) r[2]);
                if (r[1] != null) emails.add(((String) r[1]).toLowerCase());
            }
            leads = new Map<Id, Lead>([SELECT Id, Name, Email FROM Lead WHERE Id IN :leadIds WITH SYSTEM_MODE]);
            Map<String, List<User>> sameEmail = new Map<String, List<User>>();
            for (User u : [SELECT Id, Name, Email FROM User WHERE (Id IN :userIds OR (Email IN :emails AND IsActive = true))
                           AND UserType = 'Standard' WITH SYSTEM_MODE]) {
                users.put(u.Id, u);
                String e = u.Email == null ? '' : u.Email.toLowerCase();
                if (!sameEmail.containsKey(e)) sameEmail.put(e, new List<User>());
                sameEmail.get(e).add(u);
            }
            for (String e : sameEmail.keySet()) if (sameEmail.get(e).size() == 1) userByEmail.put(e, sameEmail.get(e)[0]);
            roles = rolesOf(users.keySet());
        }

        @TestVisible List<String> lines(String key) {
            List<String> out = new List<String>();
            if (!byKey.containsKey(key)) return out;
            for (Object[] r : byKey.get(key)) {
                Id t = (Id) r[0];
                String address = (String) r[1];
                Lead l = r[2] == null ? null : leads.get((Id) r[2]);
                String line;
                if (t != null && users.containsKey(t)) {
                    line = format(users.get(t).Name, roles.get(t), users.get(t).Email);
                } else if (t != null && leads.containsKey(t)) {
                    line = format(leads.get(t).Name, Label.Email_Recipient_Customer, leads.get(t).Email);
                } else if (address != null && l != null && l.Email != null && address.equalsIgnoreCase(l.Email)) {
                    line = format(l.Name, Label.Email_Recipient_Customer, address);
                } else if (address != null && userByEmail.containsKey(address.toLowerCase())) {
                    User u = userByEmail.get(address.toLowerCase());
                    line = format(u.Name, roles.get(u.Id), address);
                } else {
                    line = address;
                }
                if (line != null && !out.contains(line)) out.add(line);
            }
            return out;
        }

        private String format(String name, String role, String email) {
            if (String.isBlank(role)) return name + ' <' + email + '>';
            return String.format(Label.Email_Recipient_Format, new List<Object>{ name, role, email });
        }
    }

    /** Role per user from Org Email Setting.Recipient_Roles__c (first matching line wins). */
    @TestVisible
    private static Map<Id, String> rolesOf(Set<Id> userIds) {
        Org_Email_Setting__mdt s = Org_Email_Setting__mdt.getInstance('Default');
        return rolesOf(userIds, s == null ? null : s.Recipient_Roles__c);
    }

    /**
     * Value per user from rule lines "Type:Value=Result" (Type = PermissionSet API name, Profile
     * name, Role name or Group developer name); first matching line wins. Also used for the
     * Site Visit Source (Site Visit Setting.Source_By_User__c).
     */
    public static Map<Id, String> rolesOf(Set<Id> userIds, String rulesText) {
        Map<Id, String> out = new Map<Id, String>();
        if (userIds.isEmpty() || String.isBlank(rulesText)) return out;
        List<String[]> rules = new List<String[]>();   // [type, value, role]
        Set<String> values = new Set<String>();
        for (String line : rulesText.split('\n')) {
            Integer c = line.indexOf(':'), eq = line.lastIndexOf('=');
            if (c < 1 || eq < c) continue;
            String[] r = new String[]{ line.left(c).trim().toLowerCase(), line.substring(c + 1, eq).trim(), line.substring(eq + 1).trim() };
            rules.add(r);
            values.add(r[1]);
        }
        Map<Id, Set<String>> facts = new Map<Id, Set<String>>();   // userId -> "type:value"
        for (Id u : userIds) facts.put(u, new Set<String>());
        for (User u : [SELECT Id, Profile.Name, UserRole.Name FROM User WHERE Id IN :userIds WITH SYSTEM_MODE]) {
            facts.get(u.Id).add('profile:' + u.Profile?.Name);
            facts.get(u.Id).add('role:' + u.UserRole?.Name);
        }
        for (PermissionSetAssignment a : [SELECT AssigneeId, PermissionSet.Name FROM PermissionSetAssignment
                                          WHERE AssigneeId IN :userIds AND PermissionSet.Name IN :values WITH SYSTEM_MODE]) {
            facts.get(a.AssigneeId).add('permissionset:' + a.PermissionSet.Name);
        }
        for (GroupMember g : [SELECT UserOrGroupId, Group.DeveloperName FROM GroupMember
                              WHERE UserOrGroupId IN :userIds AND Group.DeveloperName IN :values WITH SYSTEM_MODE]) {
            facts.get(g.UserOrGroupId).add('group:' + g.Group.DeveloperName);
        }
        for (Id u : userIds) {
            for (String[] r : rules) {
                if (facts.get(u).contains(r[0] + ':' + r[1])) { out.put(u, r[2]); break; }
            }
        }
        return out;
    }

    /**
     * Completed Email activity on the lead. The timeline shows only a task's date, so the
     * sent date and time go in the subject and the first line (format from Custom Labels).
     */
    @TestVisible
    private static Task emailTask(Id leadId, String subject, String toAddress, String fromName, String text) {
        String sentAt = System.now().format(Label.Email_Activity_Time_Format, LeadSlaService.timeZoneFor(new User()));
        String title = String.format(Label.Email_Activity_Subject, new List<Object>{ subject == null ? '' : subject, sentAt });
        return new Task(WhoId = leadId, Subject = title.abbreviate(255), TaskSubtype = 'Email',
            Status = 'Completed', Priority = 'Normal', ActivityDate = Date.today(),
            Description = (String.format(Label.Email_Activity_Sent_On, new List<Object>{ sentAt })
                + '\nTo: ' + toAddress + '\nFrom: ' + fromName + '\n\n' + (text == null ? '' : text)).abbreviate(32000));
    }

    public static void linkToLead(List<EmailMessage> emails) {
        try {
            if (emails == null || !enabled()) return;
            Map<Schema.SObjectType, Set<Id>> byType = new Map<Schema.SObjectType, Set<Id>>();
            for (EmailMessage e : emails) {
                if (e.RelatedToId == null) continue;
                Schema.SObjectType t = e.RelatedToId.getSObjectType();
                if (t == Lead.SObjectType || !t.getDescribe().fields.getMap().containsKey('lead__c')) continue;
                if (!byType.containsKey(t)) byType.put(t, new Set<Id>());
                byType.get(t).add(e.RelatedToId);
            }
            if (byType.isEmpty()) return;
            Map<Id, Id> leadOfRecord = new Map<Id, Id>();
            for (Schema.SObjectType t : byType.keySet()) {
                Set<Id> ids = byType.get(t);
                for (SObject r : Database.query('SELECT Id, Lead__c FROM ' + t.getDescribe().getName() + ' WHERE Id IN :ids AND Lead__c != null', AccessLevel.SYSTEM_MODE)) {
                    leadOfRecord.put(r.Id, (Id) r.get('Lead__c'));
                }
            }
            if (leadOfRecord.isEmpty()) return;
            Set<Id> leadIds = new Set<Id>(leadOfRecord.values());
            Set<Id> withEmail = new Set<Id>();
            for (Lead l : [SELECT Id FROM Lead WHERE Id IN :leadIds AND Email != null WITH SYSTEM_MODE]) withEmail.add(l.Id);
            Set<String> already = new Set<String>();
            for (EmailMessageRelation r : [SELECT EmailMessageId, RelationId FROM EmailMessageRelation
                                           WHERE EmailMessageId IN :new Map<Id, EmailMessage>(emails).keySet() AND RelationId IN :leadIds WITH SYSTEM_MODE]) {
                already.add(r.EmailMessageId + '|' + r.RelationId);
            }
            List<EmailMessageRelation> rel = new List<EmailMessageRelation>();
            List<Task> tasks = new List<Task>();
            Recipients who = new Recipients();
            for (EmailMessage e : emails) {
                Id leadId = e.RelatedToId == null ? null : leadOfRecord.get(e.RelatedToId);
                if (leadId == null || String.isBlank(e.ToAddress)) continue;
                for (String a : e.ToAddress.split('[;,]')) who.add(e.Id, null, a, leadId);
            }
            who.resolve();
            for (EmailMessage e : emails) {
                Id leadId = e.RelatedToId == null ? null : leadOfRecord.get(e.RelatedToId);
                if (leadId == null || already.contains(e.Id + '|' + leadId)) continue;
                List<String> to = who.lines(e.Id);
                String toAddress = to.isEmpty() ? e.ToAddress : String.join(to, '; ');
                // The email's own activity belongs to the record (e.g. Site Visit); without Shared
                // Activities it can not also show on the lead, so the lead gets a copy.
                {
                    String text = String.isNotBlank(e.TextBody) ? e.TextBody : (e.HtmlBody == null ? '' : e.HtmlBody.stripHtmlTags());
                    tasks.add(emailTask(leadId, e.Subject, toAddress, e.FromName, text));
                }
            }
            if (!rel.isEmpty()) for (Database.SaveResult r : Database.insert(rel, false, AccessLevel.SYSTEM_MODE)) if (!r.isSuccess()) lastError = 'Link: ' + r.getErrors()[0].getMessage();
            if (!tasks.isEmpty()) for (Database.SaveResult r : Database.insert(tasks, false, AccessLevel.SYSTEM_MODE)) if (!r.isSuccess()) lastError = 'Link task: ' + r.getErrors()[0].getMessage();
        } catch (Exception ex) {
            lastError = ex.getMessage();
            System.debug(LoggingLevel.ERROR, 'Email lead link failed: ' + ex.getMessage());
        }
    }
}