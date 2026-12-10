/**
 * Time-bound unit holds from quotes.
 * A quote on a unit holds it (Temporarily Blocked) for Label.Quote_Hold_Days days (Expiration Date).
 * If no booking is made by then, the daily job expires the quote, the unit goes back to Available
 * (UnitStatusService: Expired is a released status) and the admins are alerted.
 * Admins can extend a hold by changing the quote's Expiration Date.
 */
public with sharing class QuoteHoldService {

    public static Integer holdDays() {
        return Integer.valueOf(Label.Quote_Hold_Days.trim());
    }

    // ===================================================================== Quote before insert

    /** New quote on a unit: Expiration Date = today + hold days. */
    public static void setExpiry(List<Quote> quotes) {
        Date until = Date.today().addDays(holdDays());
        for (Quote q : quotes) {
            if (q.Unit__c != null) q.ExpirationDate = until;
        }
    }

    // ===================================================================== daily expiry

    /** Holding quotes past their Expiration Date (used by the daily job). */
    public static String dueQuery() {
        return 'SELECT Id, Name, Status, Unit__c, Unit__r.Name, Unit__r.Project_Lookup__r.Name, OpportunityId, '
             + 'Opportunity.Name, ExpirationDate, CreatedDate FROM Quote '
             + 'WHERE Unit__c != null AND Status IN :holding AND ExpirationDate < TODAY';
    }

    /** Expires the given quotes unless the unit has an active booking; returns the expired ones. */
    public static List<Quote> expire(List<Quote> quotes) {
        Set<Id> unitIds = new Set<Id>();
        for (Quote q : quotes) unitIds.add(q.Unit__c);
        Set<String> ignored = UnitStatusService.csv(Label.Unit_Status_Ignored_Booking_Stages);
        Set<Id> booked = new Set<Id>();
        for (Booking__c b : [SELECT Unit__c FROM Booking__c WHERE Unit__c IN :unitIds AND Stage__c NOT IN :ignored]) booked.add(b.Unit__c);

        List<Quote> due = new List<Quote>();
        for (Quote q : quotes) if (!booked.contains(q.Unit__c)) due.add(q);
        if (due.isEmpty()) return due;

        // a quote still waiting for discount approval: withdraw the request and unlock it
        Set<Id> ids = new Map<Id, Quote>(due).keySet();
        List<Approval.ProcessWorkitemRequest> withdraw = new List<Approval.ProcessWorkitemRequest>();
        for (ProcessInstanceWorkitem w : [SELECT Id FROM ProcessInstanceWorkitem
                                          WHERE ProcessInstance.TargetObjectId IN :ids AND ProcessInstance.Status = 'Pending']) {
            Approval.ProcessWorkitemRequest r = new Approval.ProcessWorkitemRequest();
            r.setWorkitemId(w.Id);
            r.setAction('Removed');
            r.setComments(String.format(Label.Quote_Hold_Expired_Comment, new List<Object>{ holdDays() }));
            withdraw.add(r);
        }
        if (!withdraw.isEmpty()) Approval.process(withdraw, false);   // withdrawing also unlocks the quote

        List<Quote> updates = new List<Quote>();
        for (Quote q : due) updates.add(new Quote(Id = q.Id, Status = Label.Quote_Expired_Status));
        List<Database.SaveResult> res = Database.update(updates, false);   // trigger releases the units
        List<Quote> expired = new List<Quote>();
        for (Integer i = 0; i < res.size(); i++) {
            if (res[i].isSuccess()) expired.add(due[i]);
            else System.debug(LoggingLevel.ERROR, 'Quote ' + due[i].Id + ' not expired: ' + res[i].getErrors());
        }
        alertAdmins(expired);
        return expired;
    }

    // ===================================================================== admin alert

    /** Users who manage unit inventory: holders of the Manage_Unit_Pricing custom permission. */
    public static Set<String> adminIds() {
        Set<String> ids = new Set<String>();
        List<CustomPermission> cp = [SELECT Id FROM CustomPermission WHERE DeveloperName = 'Manage_Unit_Pricing' LIMIT 1];
        if (cp.isEmpty()) return ids;
        Set<Id> parents = new Set<Id>();
        for (SetupEntityAccess a : [SELECT ParentId FROM SetupEntityAccess WHERE SetupEntityId = :cp[0].Id]) parents.add(a.ParentId);
        for (PermissionSetAssignment a : [SELECT AssigneeId FROM PermissionSetAssignment
                                          WHERE PermissionSetId IN :parents AND Assignee.IsActive = true]) ids.add(a.AssigneeId);
        return ids;
    }

    private static void alertAdmins(List<Quote> expired) {
        if (!expired.isEmpty()) sendAlerts(expired, adminIds());
    }

    @TestVisible
    private static void sendAlerts(List<Quote> expired, Set<String> admins) {
        if (expired.isEmpty() || admins.isEmpty()) return;
        List<CustomNotificationType> t = [SELECT Id FROM CustomNotificationType WHERE DeveloperName = 'Quote_Hold_Expired' LIMIT 1];
        List<String> lines = new List<String>();
        for (Quote q : expired) {
            String body = String.format(Label.Quote_Hold_Expired_Body, new List<Object>{
                q.Name, q.Unit__r?.Name, q.Unit__r?.Project_Lookup__r?.Name, q.Opportunity?.Name, holdDays() });
            lines.add(body);
            if (!t.isEmpty()) {
                try {
                    Messaging.CustomNotification n = new Messaging.CustomNotification();
                    n.setNotificationTypeId(t[0].Id);
                    n.setTitle(Label.Quote_Hold_Expired_Title);
                    n.setBody(body);
                    n.setTargetId(q.Id);
                    n.send(admins);
                } catch (Exception e) {
                    System.debug(LoggingLevel.ERROR, 'Quote hold alert not sent: ' + e.getMessage());
                }
            }
        }
        try {
            List<Messaging.SingleEmailMessage> mails = new List<Messaging.SingleEmailMessage>();
            for (String uid : admins) {
                Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
                m.setTargetObjectId(uid);
                m.setSaveAsActivity(false);
                m.setSubject(Label.Quote_Hold_Expired_Title + ' (' + expired.size() + ')');
                m.setPlainTextBody(String.join(lines, '\n\n'));
                mails.add(m);
            }
            OrgEmailSender.apply(mails);
            if (!Test.isRunningTest()) Messaging.sendEmail(mails, false);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Quote hold email not sent: ' + e.getMessage());
        }
    }

    // ===================================================================== reminders to executives

    /** True on every Label.Quote_Hold_Reminder_Every_Days-th day of a hold (not on the day it was created). */
    @TestVisible
    private static Boolean reminderDue(Date createdOn, Date today) {
        Integer every = Integer.valueOf(Label.Quote_Hold_Reminder_Every_Days.trim());
        Integer held = createdOn.daysBetween(today);
        return every > 0 && held > 0 && Math.mod(held, every) == 0;
    }

    /** Daily: emails each executive (quote owner and opportunity owner) about holds due a reminder today. */
    public static Integer sendReminders() {
        Set<String> holding = UnitStatusService.csv(Label.Unit_Status_Holding_Quote_Statuses);
        Map<Id, List<String>> byUser = new Map<Id, List<String>>();
        Date today = Date.today();
        for (Quote q : [SELECT Id, Name, OwnerId, Opportunity.OwnerId, Opportunity.Name, Unit__r.Name, Unit__r.Project_Lookup__r.Name,
                               CreatedDate, ExpirationDate
                        FROM Quote WHERE Unit__c != null AND Status IN :holding AND ExpirationDate >= TODAY LIMIT 2000]) {
            if (!reminderDue(q.CreatedDate.date(), today)) continue;
            String line = String.format(Label.Quote_Hold_Reminder_Line, new List<Object>{
                q.Name, q.Unit__r?.Name, q.Unit__r?.Project_Lookup__r?.Name, q.Opportunity?.Name,
                q.ExpirationDate.format(), today.daysBetween(q.ExpirationDate), URL.getOrgDomainUrl().toExternalForm() + '/' + q.Id });
            for (Id u : new Set<Id>{ q.OwnerId, q.Opportunity?.OwnerId }) {
                if (u == null) continue;
                if (!byUser.containsKey(u)) byUser.put(u, new List<String>());
                byUser.get(u).add(line);
            }
        }
        if (byUser.isEmpty()) return 0;
        List<Messaging.SingleEmailMessage> mails = new List<Messaging.SingleEmailMessage>();
        for (User u : [SELECT Id FROM User WHERE Id IN :byUser.keySet() AND IsActive = true]) {
            List<String> lines = byUser.get(u.Id);
            Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
            m.setTargetObjectId(u.Id);
            m.setSaveAsActivity(false);
            m.setSubject(String.format(Label.Quote_Hold_Reminder_Subject, new List<Object>{ lines.size() }));
            m.setPlainTextBody(Label.Quote_Hold_Reminder_Intro + '\n\n' + String.join(lines, '\n\n'));
            mails.add(m);
        }
        try {
            OrgEmailSender.apply(mails);
            if (!Test.isRunningTest()) Messaging.sendEmail(mails, false);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Quote hold reminders not sent: ' + e.getMessage());
            return 0;
        }
        return mails.size();
    }

    // ===================================================================== Home > Quotes tab

    public class Hold {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public String status;
        @AuraEnabled public Id unitId;
        @AuraEnabled public String unit;
        @AuraEnabled public String project;
        @AuraEnabled public Id opportunityId;
        @AuraEnabled public String opportunity;
        @AuraEnabled public String owner;
        @AuraEnabled public Date createdOn;
        @AuraEnabled public Date expiresOn;
        @AuraEnabled public Integer daysLeft;
    }

    public class Holds {
        @AuraEnabled public Integer holdDays;
        @AuraEnabled public List<Hold> active = new List<Hold>();
        @AuraEnabled public List<Hold> expired = new List<Hold>();
    }

    /** Units held by quotes (soonest expiry first) and holds expired in the last 30 days. */
    @AuraEnabled
    public static Holds getHolds() {
        Holds h = new Holds();
        h.holdDays = holdDays();
        Set<String> holding = UnitStatusService.csv(Label.Unit_Status_Holding_Quote_Statuses);
        String expiredStatus = Label.Quote_Expired_Status;
        for (Quote q : [SELECT Id, Name, Status, Unit__c, Unit__r.Name, Unit__r.Project_Lookup__r.Name, OpportunityId, Opportunity.Name,
                               Owner.Name, CreatedDate, ExpirationDate, LastModifiedDate
                        FROM Quote
                        WHERE Unit__c != null AND (Status IN :holding OR (Status = :expiredStatus AND LastModifiedDate = LAST_N_DAYS:30))
                        ORDER BY ExpirationDate ASC NULLS LAST LIMIT 500]) {
            Hold r = new Hold();
            r.id = q.Id; r.name = q.Name; r.status = q.Status;
            r.unitId = q.Unit__c; r.unit = q.Unit__r.Name; r.project = q.Unit__r.Project_Lookup__r?.Name;
            r.opportunityId = q.OpportunityId; r.opportunity = q.Opportunity?.Name; r.owner = q.Owner?.Name;
            r.createdOn = q.CreatedDate.date(); r.expiresOn = q.ExpirationDate;
            r.daysLeft = q.ExpirationDate == null ? null : Date.today().daysBetween(q.ExpirationDate);
            if (q.Status == expiredStatus) h.expired.add(r); else h.active.add(r);
        }
        return h;
    }
}