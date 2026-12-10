/**
 * ActivityLogMoveBatch
 * --------------------
 * One-time move of the old Task rows into Activity Log, so the coloured Activity tab keeps the
 * full history once Tasks are no longer used:
 *  - open reminder Tasks (Reminder_Key__c) are deleted: reminders are now shown live;
 *  - every other Task is copied once (Old Task Id = the Task, so a re-run copies nothing twice):
 *    Call / Email subtype -> Call / Email, WhatsApp in the subject -> WhatsApp, on a Site Visit -> Visit,
 *    anything else -> Note. Linked to the Lead (WhoId) and its record (WhatId).
 *  - an email saved as an EmailMessage (e.g. the Quote cost sheet) gets the email's To / text, and
 *    its files (cost sheet PDF, proofs) are linked to the new row;
 *  - other open Tasks are marked Completed after the copy (nothing is a to-do in Tasks any more).
 * The Tasks themselves stay as old history (not deleted), except the open reminders.
 * Run: Database.executeBatch(new ActivityLogMoveBatch(), 200);
 */
public without sharing class ActivityLogMoveBatch implements Database.Batchable<SObject>, Database.Stateful {

    public Integer copied = 0;
    public Integer removed = 0;
    public Integer failed = 0;

    public Database.QueryLocator start(Database.BatchableContext bc) {
        return Database.getQueryLocator([
            SELECT Id, WhoId, WhatId, Subject, Description, TaskSubtype, Status, IsClosed, CompletedDateTime, CreatedDate,
                   OwnerId, CallDisposition, CallType, Reminder_Key__c,
                   Sub_Status__c, Customer_Response_SM__c, Reason_for_Not_Intrested__c, Remarks__c
            FROM Task ORDER BY CreatedDate
        ]);
    }

    public void execute(Database.BatchableContext bc, List<Task> tasks) {
        Set<String> taskIds = new Set<String>();
        Set<Id> owners = new Set<Id>();
        for (Task t : tasks) { taskIds.add(t.Id); owners.add(t.OwnerId); }
        Set<String> done = new Set<String>();
        for (Activity_Log__c a : [SELECT Old_Task_Id__c FROM Activity_Log__c WHERE Old_Task_Id__c IN :taskIds]) done.add(a.Old_Task_Id__c);
        Set<Id> activeUsers = new Map<Id, User>([SELECT Id FROM User WHERE Id IN :owners AND IsActive = true]).keySet();

        List<Task> reminders = new List<Task>();
        List<Activity_Log__c> rows = new List<Activity_Log__c>();
        for (Task t : tasks) {
            if (String.isNotBlank(t.Reminder_Key__c)) {
                if (!t.IsClosed) reminders.add(t);
                continue;
            }
            if (done.contains(t.Id)) continue;
            rows.add(toLog(t, activeUsers.contains(t.OwnerId)));
        }
        // emails behind the Tasks: To / text and their files
        Map<Id, EmailMessage> emailOf = new Map<Id, EmailMessage>();
        for (EmailMessage e : [SELECT Id, ActivityId, ToAddress, CcAddress, BccAddress, FromName, FromAddress, TextBody, HtmlBody FROM EmailMessage WHERE ActivityId IN :taskIds]) {
            emailOf.put(e.ActivityId, e);
        }
        for (Activity_Log__c a : rows) {
            EmailMessage e = emailOf.get(a.Old_Task_Id__c);
            if (e == null) { fillFromDetails(a); continue; }
            String text = String.isNotBlank(e.TextBody) ? e.TextBody
                : (e.HtmlBody == null ? '' : e.HtmlBody.replaceAll('<br\\s*/?>', '\n').replaceAll('</(p|div|tr|li)>', '\n').stripHtmlTags());
            List<String> lines = new List<String>();
            if (String.isNotBlank(e.ToAddress)) lines.add('To: ' + e.ToAddress);
            if (String.isNotBlank(e.CcAddress)) lines.add('Cc: ' + e.CcAddress);
            lines.add('\n' + text);
            a.Details__c = String.join(lines, '\n').abbreviate(32000);
            fillFromEmail(a, e);
        }
        ActivityLogService.moving = true;
        Database.SaveResult[] saved = Database.insert(rows, false, AccessLevel.SYSTEM_MODE);
        ActivityLogService.moving = false;
        Map<Id, Id> logOfEmail = new Map<Id, Id>();   // EmailMessage -> new row
        for (Integer i = 0; i < saved.size(); i++) {
            Database.SaveResult r = saved[i];
            if (r.isSuccess()) {
                copied++;
                EmailMessage e = emailOf.get(rows[i].Old_Task_Id__c);
                if (e != null) logOfEmail.put(e.Id, r.getId());
            } else { failed++; System.debug(LoggingLevel.ERROR, 'Move: ' + r.getErrors()[0].getMessage()); }
        }
        if (!logOfEmail.isEmpty()) {
            List<ContentDocumentLink> links = new List<ContentDocumentLink>();
            for (ContentDocumentLink l : [SELECT ContentDocumentId, LinkedEntityId FROM ContentDocumentLink WHERE LinkedEntityId IN :logOfEmail.keySet()]) {
                links.add(new ContentDocumentLink(ContentDocumentId = l.ContentDocumentId, LinkedEntityId = logOfEmail.get(l.LinkedEntityId), ShareType = 'V'));
            }
            Database.insert(links, false);
        }
        List<Task> close = new List<Task>();
        for (Task t : tasks) if (!t.IsClosed && String.isBlank(t.Reminder_Key__c)) close.add(new Task(Id = t.Id, Status = 'Completed'));
        if (!close.isEmpty()) Database.update(close, false);
        if (!reminders.isEmpty()) {
            for (Database.DeleteResult r : Database.delete(reminders, false)) if (r.isSuccess()) removed++; else failed++;
        }
    }

    public void finish(Database.BatchableContext bc) {
        System.debug(LoggingLevel.INFO, 'Activity Log move: copied ' + copied + ', reminders removed ' + removed + ', failed ' + failed);
    }

    /** From / To / Cc / body of the original email (shown when the row is opened). */
    public static void fillFromEmail(Activity_Log__c a, EmailMessage e) {
        String sender = String.isBlank(e.FromAddress) ? e.FromName
            : (String.isBlank(e.FromName) ? e.FromAddress : e.FromName + ' <' + e.FromAddress + '>');
        List<String> cc = new List<String>();
        if (String.isNotBlank(e.CcAddress)) cc.add(e.CcAddress);
        if (String.isNotBlank(e.BccAddress)) cc.add(e.BccAddress);
        ActivityLogService.mail(a, sender, e.ToAddress, String.join(cc, '; '), e.HtmlBody, e.TextBody);
    }

    /** Email rows without an EmailMessage: the parts are read back from the Details text. */
    public static void fillFromDetails(Activity_Log__c a) {
        if (a.Type__c != ActivityLogService.EMAIL || String.isBlank(a.Details__c)) return;
        List<String> p = ActivityLogService.parseDetails(a.Details__c);
        ActivityLogService.mail(a, p[0], p[1], p[2], null, p[3]);
    }

    @TestVisible
    private static Activity_Log__c toLog(Task t, Boolean ownerActive) {
        String subject = t.Subject == null ? '' : t.Subject;
        // earlier call outcome (Lead Sub Status / Sales Manager response) -> a call with its response and reason
        String response = String.isNotBlank(t.Customer_Response_SM__c) ? t.Customer_Response_SM__c : t.Sub_Status__c;
        String type = t.TaskSubtype == 'Call' || t.CallType != null || String.isNotBlank(response) ? ActivityLogService.CALL
            : t.TaskSubtype == 'Email' || t.TaskSubtype == 'ListEmail' ? ActivityLogService.EMAIL
            : subject.containsIgnoreCase('whatsapp') ? ActivityLogService.WHATSAPP
            : t.WhatId != null && t.WhatId.getSObjectType() == Site_Visit__c.SObjectType ? ActivityLogService.VISIT
            : ActivityLogService.NOTE;
        Activity_Log__c a = new Activity_Log__c(Type__c = type, Old_Task_Id__c = t.Id,
            Subject__c = subject.abbreviate(255),
            Details__c = t.Description == null ? null : t.Description.abbreviate(32000),
            Logged_At__c = t.IsClosed && t.CompletedDateTime != null ? t.CompletedDateTime : t.CreatedDate,
            Call_Result__c = String.isNotBlank(response) ? CallLogData.result(response, t.Reason_for_Not_Intrested__c)
                           : t.CallDisposition == null ? null : t.CallDisposition.abbreviate(255),
            Call_Direction__c = t.CallType);
        // remarks typed on the call, read back by the dashboards (CallLogData.remarks)
        if (String.isNotBlank(t.Remarks__c) && (a.Details__c == null || !a.Details__c.contains(t.Remarks__c))) {
            String line = String.format(Label.Call_Activity_Remarks, new List<Object>{ t.Remarks__c });
            a.Details__c = (a.Details__c == null ? line : a.Details__c + '\n' + line).abbreviate(32000);
        }
        if (t.WhatId != null) ActivityLogService.link(a, t.WhatId);
        if (t.WhoId != null && t.WhoId.getSObjectType() == Lead.SObjectType) a.Lead__c = t.WhoId;
        if (ownerActive && t.OwnerId != null && t.OwnerId.getSObjectType() == User.SObjectType) a.OwnerId = t.OwnerId;
        return a;
    }
}