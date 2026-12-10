/**
 * SiteVisitNotificationService (BRD 6 - Site Visit scheduling and tracking)
 * ---------------------------------------------------------------------------
 * Called from SiteVisitTrigger. Everything comes from Site_Visit_Setting__mdt
 * (record Default), Custom Labels and Email Templates - nothing hard-coded.
 *
 *  - guardFirstVisit (before insert): the FIRST visit of a Lead may not be
 *    scheduled by the profiles in First_Visit_Blocked_Profiles__c (Sales
 *    Managers); they can still create re-visits. (BRD 6.1)
 *  - notify (after insert / update):
 *      Rescheduled (a visit created as Rescheduled by the reschedule flow, or
 *      the status / date changed): bell + email to the Sales Manager (visit
 *      owner) and the reschedule email to the customer. (BRD 6.2)
 *      Completed: bell + email to the Sales Coordinator. (BRD 6.2 status table)
 */
public without sharing class SiteVisitNotificationService {

    @TestVisible private static Site_Visit_Setting__mdt settingOverride;
    private static Site_Visit_Setting__mdt cached;
    @TestVisible private static List<String> sent = new List<String>();   // what was sent (tests)

    public static Site_Visit_Setting__mdt setting() {
        if (settingOverride != null) return settingOverride;
        if (cached == null) {
            cached = Site_Visit_Setting__mdt.getInstance('Default');
            if (cached == null) cached = new Site_Visit_Setting__mdt(Active__c = false);   // no record = off
        }
        return cached;
    }

    public static Set<String> csv(String s) {
        Set<String> out = new Set<String>();
        if (String.isBlank(s)) return out;
        for (String p : s.split(',')) if (String.isNotBlank(p)) out.add(p.trim());
        return out;
    }

    // ---------------------------------------------------------------- BRD 6.1 first visit

    public static void guardFirstVisit(List<Site_Visit__c> visits) {
        Site_Visit_Setting__mdt s = setting();
        Set<String> blocked = csv(s.First_Visit_Blocked_Profiles__c);
        if (s.Active__c != true || blocked.isEmpty()) return;
        String myProfile = [SELECT Profile.Name FROM User WHERE Id = :UserInfo.getUserId()].Profile.Name;
        if (!blocked.contains(myProfile)) return;

        Set<Id> leadIds = new Set<Id>();
        for (Site_Visit__c v : visits) if (v.Lead__c != null) leadIds.add(v.Lead__c);
        if (leadIds.isEmpty()) return;
        Set<Id> hasVisit = new Set<Id>();
        for (Site_Visit__c v : [SELECT Lead__c FROM Site_Visit__c WHERE Lead__c IN :leadIds]) hasVisit.add(v.Lead__c);
        for (Site_Visit__c v : visits) {
            // C-1 / R-4: only the visit the system creates for an on-site Sales Manager walk-in may pass
            if (v.Lead__c != null && !hasVisit.contains(v.Lead__c) && !SalesCreditService.isSystemFirstVisit(v.Lead__c)) {
                v.addError(Label.SV_First_Visit_Not_Allowed);
            }
        }
    }

    // ---------------------------------------------------------------- BRD 6.2 notifications

    public static void notify(List<Site_Visit__c> visits, Map<Id, Site_Visit__c> oldMap) {
        Site_Visit_Setting__mdt s = setting();
        if (s.Active__c != true) return;
        String rescheduled = s.Rescheduled_Status__c;
        String completed = s.Completed_Status__c;

        Set<Id> reschedIds = new Set<Id>();
        Set<Id> completedIds = new Set<Id>();
        for (Site_Visit__c v : visits) {
            Site_Visit__c old = oldMap == null ? null : oldMap.get(v.Id);
            Boolean isResched = rescheduled != null && v.Status__c == rescheduled;
            if (old == null) {
                if (isResched) reschedIds.add(v.Id);
                if (completed != null && v.Status__c == completed) completedIds.add(v.Id);
                continue;
            }
            Boolean becameResched = isResched && old.Status__c != rescheduled;
            Boolean dateMoved = v.Scheduled_Date_Time__c != old.Scheduled_Date_Time__c
                && v.Status__c != completed && old.Scheduled_Date_Time__c != null;
            if (becameResched || dateMoved) reschedIds.add(v.Id);
            if (completed != null && v.Status__c == completed && old.Status__c != completed) completedIds.add(v.Id);
        }
        if (reschedIds.isEmpty() && completedIds.isEmpty()) return;

        Set<Id> all = new Set<Id>(reschedIds);
        all.addAll(completedIds);
        Map<Id, Site_Visit__c> rows = new Map<Id, Site_Visit__c>([
            SELECT Id, Name, Customer_Name__c, Project__r.Name, Scheduled_Date_Time__c, Reason_for_Rescheduling__c,
                   OwnerId, Owner.Name, Sales_Coordinator__c, Email__c, Lead__c, Lead__r.Email, Lead__r.OwnerId,
                   Lead__r.Primary_Email_Id__c,
                   Completed_By_Scan__c
            FROM Site_Visit__c WHERE Id IN :all
        ]);
        Boolean email = s.Send_Email__c == true;
        List<Messaging.SingleEmailMessage> mails = new List<Messaging.SingleEmailMessage>();
        mailLeads = new List<Id>();

        for (Id id : reschedIds) {
            Site_Visit__c v = rows.get(id);
            currentLead = v.Lead__c;
            if (isUser(v.OwnerId)) {
                bell(new Set<String>{ v.OwnerId }, v.Id,
                    String.format(Label.SV_Rescheduled_Title, new List<Object>{ nvl(v.Customer_Name__c) }),
                    String.format(Label.SV_Rescheduled_Body, new List<Object>{
                        nvl(v.Customer_Name__c), v.Project__r == null ? '' : v.Project__r.Name,
                        fmt(v.Scheduled_Date_Time__c), nvl(v.Reason_for_Rescheduling__c) }));
                if (email) addUserMail(mails, s.Reschedule_Manager_Template__c, v.Id, v.OwnerId);
            }
            String customer = customerEmail(v);
            if (email && String.isNotBlank(customer)) addCustomerMail(mails, s.Reschedule_Customer_Template__c, v.Id, customer);
        }
        for (Id id : completedIds) {
            Site_Visit__c v = rows.get(id);
            currentLead = v.Lead__c;
            // Visit owner (Sales Manager): "customer arrived" when checked in by QR (the bell
            // comes from SiteVisitCheckInService), otherwise the "visit completed" email.
            if (email && isUser(v.OwnerId)) {
                addUserMail(mails, v.Completed_By_Scan__c == true ? s.Arrived_Manager_Template__c
                                                                  : s.Completed_Manager_Template__c, v.Id, v.OwnerId);
            }
            // Customer: "thank you for visiting".
            String customer = customerEmail(v);
            if (email && String.isNotBlank(customer)) addCustomerMail(mails, s.Completed_Customer_Template__c, v.Id, customer);

            Id coordinator = v.Sales_Coordinator__c != null ? v.Sales_Coordinator__c
                           : (v.Lead__r != null && isUser(v.Lead__r.OwnerId) ? v.Lead__r.OwnerId : null);
            if (coordinator == null) continue;
            bell(new Set<String>{ coordinator }, v.Id,
                String.format(Label.SV_Completed_Title, new List<Object>{ nvl(v.Customer_Name__c) }),
                String.format(Label.SV_Completed_Body, new List<Object>{
                    nvl(v.Customer_Name__c), v.Project__r == null ? '' : v.Project__r.Name, v.Owner.Name }));
            if (email && coordinator != v.OwnerId) addUserMail(mails, s.Completed_Coordinator_Template__c, v.Id, coordinator);
        }
        send(mails);
    }

    /** Sends and records every email that was not accepted (Integration Log), never silently. */
    private static Boolean send(List<Messaging.SingleEmailMessage> mails) {
        if (mails.isEmpty()) return false;
        List<String> failures = new List<String>();
        Messaging.SendEmailResult[] results;
        try {
            results = Messaging.sendEmail(mails, false);
            for (Integer i = 0; i < results.size(); i++) {
                if (results[i].isSuccess()) continue;
                Messaging.SingleEmailMessage m = mails[i];
                failures.add(m.getSubject() + ' -> ' + (m.getTargetObjectId() != null ? String.valueOf(m.getTargetObjectId())
                             : String.join(m.getToAddresses(), ',')) + ': ' + results[i].getErrors()[0].getMessage());
            }
        } catch (Exception e) {
            failures.add(e.getMessage());
        }
        // each sent email about a visit also shows on the visit's Activity timeline
        SiteVisitActivityService.fromEmails(mails, results);
        // keep a copy of each sent email on the lead's Activity timeline
        EmailLogService.record(mails, mailLeads, results, 'Site Visit', failures.isEmpty() || results != null ? null : failures[0]);
        if (results != null) EmailActivityLogger.log(mails, mailLeads, results, Label.SV_Sender_Name);
        if (failures.isEmpty()) return true;
        System.debug(LoggingLevel.ERROR, 'Site visit email failed: ' + failures);
        Database.insert(new Integration_Log__c(
            Apex_Class__c = 'SiteVisitNotificationService', Status_Code__c = 'EMAIL',
            Error_Message__c = String.join(failures, '\n').abbreviate(32000),
            JSON__c = ('Running user: ' + UserInfo.getUserName() + ' (' + UserInfo.getUserType() + ')').abbreviate(32000)),
            false, AccessLevel.SYSTEM_MODE);
        return false;
    }

    /**
     * Site Visit QR card "Send QR Code": the QR pass email (Site Visit Setting.QR_Pass_Template__c)
     * to the customer address, from the company sender, logged like every site visit email.
     * Returns false when the template is missing or the email was not accepted (logged).
     */
    public static Boolean sendQrPass(Id visitId, Id leadId, String customerEmail) {
        List<Messaging.SingleEmailMessage> mails = new List<Messaging.SingleEmailMessage>();
        mailLeads = new List<Id>();
        currentLead = leadId;
        addCustomerMail(mails, setting().QR_Pass_Template__c, visitId, customerEmail);
        return send(mails);
    }

    /**
     * QR pass email for many visits in one send (QR images finished in the background after a bulk
     * insert). Open visits with a QR image and a customer email only. Returns false when nothing was sent.
     */
    public static Boolean sendQrPasses(Set<Id> visitIds) {
        if (visitIds == null || visitIds.isEmpty()) return false;
        Site_Visit_Setting__mdt s = setting();
        if (s.Active__c != true || s.Send_Email__c != true) return false;
        Set<String> open = csv(s.Open_Visit_Statuses__c);
        List<Messaging.SingleEmailMessage> mails = new List<Messaging.SingleEmailMessage>();
        mailLeads = new List<Id>();
        for (Site_Visit__c v : [SELECT Id, Status__c, Email__c, Lead__c, Lead__r.Email, Lead__r.Primary_Email_Id__c,
                                       QR_Code_Image_URL__c
                                FROM Site_Visit__c WHERE Id IN :visitIds WITH SYSTEM_MODE]) {
            String customer = customerEmail(v);
            if (String.isBlank(customer) || String.isBlank(v.QR_Code_Image_URL__c) || !open.contains(v.Status__c)) continue;
            currentLead = v.Lead__c;
            addCustomerMail(mails, s.QR_Pass_Template__c, v.Id, customer);
        }
        return send(mails);
    }

    /**
     * Visit reminder email to the customer (Site Visit Setting.Reminder_Email_Template__c), sent with the
     * WhatsApp reminder by GallaboxSiteVisitReminderBatch. Returns the visits whose email was sent.
     */
    public static Set<Id> sendReminderEmails(Set<Id> visitIds) {
        Set<Id> done = new Set<Id>();
        if (visitIds == null || visitIds.isEmpty()) return done;
        Site_Visit_Setting__mdt s = setting();
        if (s.Active__c != true || s.Send_Email__c != true || String.isBlank(s.Reminder_Email_Template__c)) return done;
        List<Messaging.SingleEmailMessage> mails = new List<Messaging.SingleEmailMessage>();
        List<Id> order = new List<Id>();
        mailLeads = new List<Id>();
        for (Site_Visit__c v : [SELECT Id, Email__c, Lead__c, Lead__r.Email, Lead__r.Primary_Email_Id__c
                                FROM Site_Visit__c WHERE Id IN :visitIds WITH SYSTEM_MODE]) {
            String customer = customerEmail(v);
            if (String.isBlank(customer)) continue;
            currentLead = v.Lead__c;
            Integer before = mails.size();
            addCustomerMail(mails, s.Reminder_Email_Template__c, v.Id, customer);
            if (mails.size() > before) order.add(v.Id);
        }
        if (send(mails)) done.addAll(order);
        return done;
    }

    /** Customer address of a visit: the Lead's Primary Email, else the visit Email, else the Lead Email. */
    public static String customerEmail(Site_Visit__c v) {
        if (v.Lead__r != null && String.isNotBlank(v.Lead__r.Primary_Email_Id__c)) return v.Lead__r.Primary_Email_Id__c;
        if (String.isNotBlank(v.Email__c)) return v.Email__c;
        return v.Lead__r == null ? null : v.Lead__r.Email;
    }

    // ---------------------------------------------------------------- helpers

    private static Id notifTypeId;
    // mails[i] is about mailLeads[i] (lead Activity log); set per visit while building mails
    private static List<Id> mailLeads = new List<Id>();
    private static Id currentLead;

    private static void bell(Set<String> to, Id targetId, String title, String body) {
        sent.add('bell:' + title);
        String typeName = setting().Notification_Type__c;
        if (String.isBlank(typeName) || Test.isRunningTest()) return;
        try {
            if (notifTypeId == null) {
                List<CustomNotificationType> t = [SELECT Id FROM CustomNotificationType WHERE DeveloperName = :typeName LIMIT 1];
                if (t.isEmpty()) return;
                notifTypeId = t[0].Id;
            }
            Messaging.CustomNotification n = new Messaging.CustomNotification();
            n.setNotificationTypeId(notifTypeId);
            n.setTitle(title.abbreviate(250));
            n.setBody(body.abbreviate(750));
            n.setTargetId(targetId);
            n.send(to);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Site visit notification failed: ' + e.getMessage());
        }
    }

    private static Map<String, Id> templateIds = new Map<String, Id>();

    private static Messaging.SingleEmailMessage render(String developerName, Id visitId) {
        if (String.isBlank(developerName)) return null;
        try {
            if (!templateIds.containsKey(developerName)) {
                List<EmailTemplate> t = [SELECT Id FROM EmailTemplate WHERE DeveloperName = :developerName AND IsActive = true LIMIT 1];
                templateIds.put(developerName, t.isEmpty() ? null : t[0].Id);
            }
            Id tid = templateIds.get(developerName);
            return tid == null ? null : Messaging.renderStoredEmailTemplate(tid, null, visitId);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Site visit template failed: ' + e.getMessage());
            return null;
        }
    }

    private static void addUserMail(List<Messaging.SingleEmailMessage> mails, String template, Id visitId, Id userId) {
        Messaging.SingleEmailMessage r = render(template, visitId);
        if (r == null) return;
        Messaging.SingleEmailMessage m = copy(r);
        m.setTargetObjectId(userId);   // internal user: no daily limit
        mails.add(m);
        mailLeads.add(currentLead);
        sent.add('email:' + template);
    }

    private static void addCustomerMail(List<Messaging.SingleEmailMessage> mails, String template, Id visitId, String address) {
        Messaging.SingleEmailMessage r = render(template, visitId);
        if (r == null) return;
        Messaging.SingleEmailMessage m = copy(r);
        m.setToAddresses(new List<String>{ address });
        mails.add(m);
        mailLeads.add(currentLead);
        sent.add('customer:' + template);
    }

    private static Messaging.SingleEmailMessage copy(Messaging.SingleEmailMessage r) {
        Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
        m.setSubject(r.getSubject());
        m.setHtmlBody(r.getHtmlBody());
        if (r.getPlainTextBody() != null) m.setPlainTextBody(r.getPlainTextBody());
        m.setSaveAsActivity(false);
        // Company sender (Org Email Setting): a visit completed by QR runs as the site guest
        // user, whose own address mail servers reject.
        if (!OrgEmailSender.apply(m)) m.setSenderDisplayName(Label.SV_Sender_Name);
        return m;
    }

    private static String fmt(Datetime d) {
        return d == null ? '' : d.format(Label.SV_Date_Format, UserInfo.getTimeZone().getID());
    }

    private static String nvl(String s) { return s == null ? '' : s; }

    private static Boolean isUser(Id id) { return id != null && id.getSObjectType() == User.SObjectType; }
}