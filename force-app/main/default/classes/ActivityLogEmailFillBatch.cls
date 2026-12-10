/**
 * ActivityLogEmailFillBatch
 * -------------------------
 * One-time fill of From / To / Cc / Email Body on Email rows saved before those fields existed:
 *  - rows copied from an old Task: taken from the original email (EmailMessage behind the Task,
 *    formatted body as sent);
 *  - any other Email row: read back from its Details text.
 * Rows that already have a From are skipped, so a re-run changes nothing.
 * Run: Database.executeBatch(new ActivityLogEmailFillBatch(), 200);
 */
public without sharing class ActivityLogEmailFillBatch implements Database.Batchable<SObject>, Database.Stateful {

    public Integer filled = 0;

    public Database.QueryLocator start(Database.BatchableContext bc) {
        return Database.getQueryLocator([
            SELECT Id, Type__c, Details__c, Old_Task_Id__c, Lead__r.Name, Lead__r.Email, CreatedBy.Name, CreatedBy.Email
            FROM Activity_Log__c
            WHERE Type__c = :ActivityLogService.EMAIL AND Email_From__c = null
        ]);
    }

    public void execute(Database.BatchableContext bc, List<Activity_Log__c> rows) {
        Set<Id> taskIds = new Set<Id>();
        for (Activity_Log__c a : rows) if (a.Old_Task_Id__c != null) taskIds.add(a.Old_Task_Id__c);
        Map<Id, EmailMessage> emailOf = new Map<Id, EmailMessage>();
        if (!taskIds.isEmpty()) {
            for (EmailMessage e : [SELECT Id, ActivityId, ToAddress, CcAddress, BccAddress, FromName, FromAddress, TextBody, HtmlBody
                                   FROM EmailMessage WHERE ActivityId IN :taskIds]) {
                emailOf.put(e.ActivityId, e);
            }
        }
        List<Activity_Log__c> changed = new List<Activity_Log__c>();
        for (Activity_Log__c a : rows) {
            Activity_Log__c u = new Activity_Log__c(Id = a.Id, Type__c = a.Type__c, Details__c = a.Details__c);
            EmailMessage e = a.Old_Task_Id__c == null ? null : emailOf.get(a.Old_Task_Id__c);
            if (e != null) ActivityLogMoveBatch.fillFromEmail(u, e);
            else ActivityLogMoveBatch.fillFromDetails(u);
            // nothing in the saved text: the lead got it, sent as the company sender (else the user who sent it)
            if (u.Email_To__c == null && a.Lead__r != null && String.isNotBlank(a.Lead__r.Email)) {
                u.Email_To__c = a.Lead__r.Name + ' <' + a.Lead__r.Email + '>';
            }
            if (u.Email_From__c == null) {
                u.Email_From__c = companySender() != null ? companySender()
                    : (a.CreatedBy == null ? null : a.CreatedBy.Name + ' <' + a.CreatedBy.Email + '>');
            }
            u.Details__c = a.Details__c;
            changed.add(u);
        }
        ActivityLogService.moving = true;
        for (Database.SaveResult r : Database.update(changed, false, AccessLevel.SYSTEM_MODE)) {
            if (r.isSuccess()) filled++;
            else System.debug(LoggingLevel.ERROR, 'Email fill: ' + r.getErrors()[0].getMessage());
        }
        ActivityLogService.moving = false;
    }

    private static String sender;
    private static Boolean senderLoaded = false;

    /** "Name <address>" of the company sender (Org Email Setting), null when not set up. */
    private static String companySender() {
        if (senderLoaded) return sender;
        senderLoaded = true;
        Id id = OrgEmailSender.senderId();
        if (id != null) {
            for (OrgWideEmailAddress o : [SELECT DisplayName, Address FROM OrgWideEmailAddress WHERE Id = :id]) sender = o.DisplayName + ' <' + o.Address + '>';
        }
        return sender;
    }

    public void finish(Database.BatchableContext bc) {
        System.debug(LoggingLevel.INFO, 'Activity Log email fill: ' + filled + ' rows');
        // then the formatted email (template) for rows that only kept text
        if (!Test.isRunningTest()) Database.executeBatch(new ActivityLogTemplateBatch(), 20);
    }
}