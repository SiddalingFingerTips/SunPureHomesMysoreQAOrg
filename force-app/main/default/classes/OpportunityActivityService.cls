/**
 * Activity tab (c/opportunityActivityTimeline) on the Lead, Opportunity and other record pages.
 * History rows are Activity Logs (calls, emails, WhatsApp, site visit events - no Tasks);
 * the Lead page shows only lead activity (no opportunity rows) and the Opportunity page only
 * that opportunity's activity, each with its own live reminders (ActivityReminderService) and Events. Each entry gets a colour and a category from Activity Colour (custom metadata):
 * the first rule (Sort Order) whose Kind and words match.
 */
public with sharing class OpportunityActivityService {

    public class Item {
        @AuraEnabled public String id;
        @AuraEnabled public String kind;         // Call | Email | WhatsApp | Visit | Note | Reminder | Event
        @AuraEnabled public String subject;
        @AuraEnabled public String description;
        @AuraEnabled public String status;
        @AuraEnabled public Boolean isOpen;
        @AuraEnabled public Boolean overdue;
        @AuraEnabled public Datetime at;         // when it happened / is due
        @AuraEnabled public Date dueDate;
        @AuraEnabled public String ownerName;
        @AuraEnabled public String priority;
        @AuraEnabled public Boolean noLink;      // entry is not a record that can be opened (field change, approval step, reminder)
        @AuraEnabled public String colour;       // Activity Colour rule (hex)
        @AuraEnabled public String category;     // Activity Colour rule label
        @AuraEnabled public String delivery;     // emails: Sent | Failed | Bounced
        @AuraEnabled public String deliveryNote; // bounce reason
        @AuraEnabled public Boolean isLog;       // Activity Log row: opens inline (rows follow the record's access)
    }

    @AuraEnabled(cacheable=false)
    public static List<Item> getActivities(Id opportunityId, Integer maxRows) {
        Integer lim = (maxRows == null || maxRows <= 0) ? 200 : Math.min(maxRows, 500);
        Id recordId = opportunityId;
        // rows of a record are shown to anyone who can open the record (like Tasks were)
        if (recordId == null || !canRead(recordId)) return new List<Item>();
        Schema.SObjectType t = recordId.getSobjectType();
        if (t == Follow_Up__c.SObjectType) {
            // a follow-up has no activity of its own: show its opportunity's (else its lead's) activity
            Follow_Up__c f = [SELECT Lead__c, Opportunity__c FROM Follow_Up__c WHERE Id = :recordId WITH SYSTEM_MODE];
            Id parent = f.Opportunity__c != null ? f.Opportunity__c : f.Lead__c;
            if (parent != null) return getActivities(parent, maxRows);
        }
        List<Item> items = new List<Item>();
        if (t == Lead.SObjectType) {
            items.addAll(logs(new Rows().ofLead(recordId, lim)));
            items.addAll(events(recordId, null, lim));
            items.addAll(ActivityReminderService.forLead(recordId));
        } else if (t == Opportunity.SObjectType) {
            // only the opportunity's own activity; lead-stage activity stays on the Lead page
            items.addAll(logs(new Rows().ofOpportunity(recordId, lim)));
            items.addAll(events(null, recordId, lim));
            items.addAll(ActivityReminderService.forOpportunity(recordId));
        } else {
            items.addAll(logs(recordRows(recordId, lim)));
            items.addAll(events(null, recordId, lim));
        }
        return colour(items);
    }

    /** Activity Logs of a Site Visit (lookup) or any other record (Related Record Id). */
    public static List<Activity_Log__c> recordRows(Id recordId, Integer lim) {
        return new Rows().ofRecord(recordId, lim);
    }

    /**
     * Activity Log reads. Logs are Private and often owned by someone else (the site guest's default
     * owner, the SLA monitor, another user), so they are read without sharing; callers first check
     * that the user can open the Lead / Opportunity / record (canRead), like Tasks were.
     */
    private without sharing class Rows {
        public List<Activity_Log__c> ofLead(Id leadId, Integer lim) {
            return [SELECT Id, Type__c, Subject__c, Details__c, Logged_At__c, Owner.Name, Delivery_Status__c, Email_To__c,
                           Lead__r.Email, Lead__r.EmailBouncedDate, Lead__r.EmailBouncedReason FROM Activity_Log__c
                    WHERE Lead__c = :leadId AND Opportunity__c = null WITH SYSTEM_MODE ORDER BY Logged_At__c DESC LIMIT :lim];
        }
        public List<Activity_Log__c> ofOpportunity(Id oppId, Integer lim) {
            return [SELECT Id, Type__c, Subject__c, Details__c, Logged_At__c, Owner.Name, Delivery_Status__c, Email_To__c,
                           Lead__r.Email, Lead__r.EmailBouncedDate, Lead__r.EmailBouncedReason FROM Activity_Log__c
                    WHERE Opportunity__c = :oppId WITH SYSTEM_MODE ORDER BY Logged_At__c DESC LIMIT :lim];
        }
        public List<Activity_Log__c> ofRecord(Id recordId, Integer lim) {
            String rid = recordId;
            return recordId.getSobjectType() == Site_Visit__c.SObjectType
                ? [SELECT Id, Type__c, Subject__c, Details__c, Logged_At__c, Owner.Name, Delivery_Status__c, Email_To__c,
                          Lead__r.Email, Lead__r.EmailBouncedDate, Lead__r.EmailBouncedReason FROM Activity_Log__c
                   WHERE Site_Visit__c = :recordId WITH SYSTEM_MODE ORDER BY Logged_At__c DESC LIMIT :lim]
                : [SELECT Id, Type__c, Subject__c, Details__c, Logged_At__c, Owner.Name, Delivery_Status__c, Email_To__c,
                          Lead__r.Email, Lead__r.EmailBouncedDate, Lead__r.EmailBouncedReason FROM Activity_Log__c
                   WHERE Related_Record_Id__c = :rid WITH SYSTEM_MODE ORDER BY Logged_At__c DESC LIMIT :lim];
        }
        public List<Activity_Log__c> byId(Id logId) {
            return [SELECT Id, Lead__c, Opportunity__c, Site_Visit__c, Related_Record_Id__c, Email_From__c, Email_To__c,
                           Email_Cc__c, Email_Body__c, Email_Html__c, Details__c
                    FROM Activity_Log__c WHERE Id = :logId WITH SYSTEM_MODE];
        }
    }

    public static List<Item> logs(List<Activity_Log__c> rows) {
        List<Item> items = new List<Item>();
        for (Activity_Log__c a : rows) {
            Item i = new Item();
            i.id = a.Id;
            i.kind = a.Type__c;
            i.subject = a.Subject__c;
            i.description = a.Details__c;
            i.isOpen = false;
            i.overdue = false;
            i.at = a.Logged_At__c;
            i.dueDate = a.Logged_At__c == null ? null : a.Logged_At__c.date();
            i.ownerName = a.Owner == null ? null : a.Owner.Name;
            i.isLog = true;
            if (a.Type__c == ActivityLogService.EMAIL) {
                i.delivery = deliveryOf(a);
                if (i.delivery == DELIVERY_BOUNCED) i.deliveryNote = a.Lead__r.EmailBouncedReason;
            }
            items.add(i);
        }
        return items;
    }

    public static final String DELIVERY_SENT = ActivityLogService.SENT;
    public static final String DELIVERY_FAILED = ActivityLogService.FAILED;
    public static final String DELIVERY_BOUNCED = 'Bounced';

    /**
     * Sent / Failed as saved; Bounced when the lead's address bounced after this email went to it
     * (Salesforce bounce handling marks the lead).
     */
    public static String deliveryOf(Activity_Log__c a) {
        if (a.Delivery_Status__c == DELIVERY_FAILED) return DELIVERY_FAILED;
        Lead l = a.Lead__r;
        if (l != null && l.EmailBouncedDate != null && String.isNotBlank(l.Email) && a.Logged_At__c != null
            && a.Logged_At__c <= l.EmailBouncedDate && a.Email_To__c != null && a.Email_To__c.containsIgnoreCase(l.Email)) {
            return DELIVERY_BOUNCED;
        }
        return DELIVERY_SENT;
    }

    /** True when the running user can open the record. */
    public static Boolean canRead(Id recordId) {
        if (recordId == null) return false;
        for (UserRecordAccess a : [SELECT RecordId, HasReadAccess FROM UserRecordAccess
                                   WHERE UserId = :UserInfo.getUserId() AND RecordId = :recordId]) {
            return a.HasReadAccess;
        }
        return false;
    }

    /**
     * An Activity Log row is visible to its owner / their managers / admins (sharing) and to anyone
     * who can open one of its records (Lead, Opportunity, Site Visit, Quote...).
     */
    public static Activity_Log__c readableLog(Id logId) {
        if (logId == null || logId.getSObjectType() != Activity_Log__c.SObjectType) return null;
        List<Activity_Log__c> rows = new Rows().byId(logId);
        if (rows.isEmpty()) return null;
        Activity_Log__c a = rows[0];
        Set<Id> ids = new Set<Id>{ a.Id };
        for (Object v : new List<Object>{ a.Lead__c, a.Opportunity__c, a.Site_Visit__c }) if (v != null) ids.add((Id) v);
        if (a.Related_Record_Id__c != null) { try { ids.add(Id.valueOf(a.Related_Record_Id__c)); } catch (Exception e) { System.debug(LoggingLevel.FINE, 'Not an Id: ' + a.Related_Record_Id__c); } }
        for (UserRecordAccess r : [SELECT RecordId, HasReadAccess FROM UserRecordAccess
                                   WHERE UserId = :UserInfo.getUserId() AND RecordId IN :ids]) {
            if (r.HasReadAccess) return a;
        }
        return null;
    }

    /** Events of the lead (WhoId) and / or the record (WhatId). */
    private static List<Item> events(Id leadId, Id whatId, Integer lim) {
        List<Item> items = new List<Item>();
        if (leadId == null && whatId == null) return items;
        Datetime now = System.now();
        for (Event e : [SELECT Id, Subject, Description, StartDateTime, EndDateTime, Owner.Name FROM Event
                        WHERE (WhoId != null AND WhoId = :leadId) OR (WhatId != null AND WhatId = :whatId)
                        ORDER BY StartDateTime DESC LIMIT :lim]) {
            Item i = new Item();
            i.id = e.Id;
            i.kind = 'Event';
            i.subject = e.Subject;
            i.description = e.Description;
            i.isOpen = e.EndDateTime != null && e.EndDateTime > now;
            i.overdue = false;
            i.at = e.StartDateTime;
            i.dueDate = e.StartDateTime == null ? null : e.StartDateTime.date();
            i.ownerName = e.Owner == null ? null : e.Owner.Name;
            items.add(i);
        }
        return items;
    }

    /** One email of the timeline (loaded when its details are opened). */
    public class EmailView {
        @AuraEnabled public String fromText;
        @AuraEnabled public String toText;
        @AuraEnabled public String ccText;
        @AuraEnabled public String body;      // formatted (trimmed) body
        @AuraEnabled public String details;   // fallback text
        @AuraEnabled public List<FileRef> files = new List<FileRef>();
    }

    public class FileRef {
        @AuraEnabled public Id id;            // ContentDocument
        @AuraEnabled public String title;
        @AuraEnabled public String extension;
    }

    @AuraEnabled(cacheable=true)
    public static EmailView getEmail(Id logId) {
        EmailView v = new EmailView();
        Activity_Log__c a = readableLog(logId);
        if (a == null) return v;
        v.fromText = a.Email_From__c;
        v.toText = a.Email_To__c;
        v.ccText = a.Email_Cc__c;
        v.body = a.Email_Body__c;
        v.details = a.Details__c;
        for (ContentDocumentLink l : [SELECT ContentDocumentId, ContentDocument.Title, ContentDocument.FileExtension
                                      FROM ContentDocumentLink WHERE LinkedEntityId = :a.Id WITH SYSTEM_MODE]) {
            FileRef f = new FileRef();
            f.id = l.ContentDocumentId;
            f.title = l.ContentDocument.Title;
            f.extension = l.ContentDocument.FileExtension;
            v.files.add(f);
        }
        return v;
    }

    @TestVisible private static List<Activity_Colour__mdt> rulesOverride;

    /** Legend at the top of the timeline: every active colour with what it means. */
    @AuraEnabled(cacheable=true)
    public static List<Map<String, String>> getLegend() {
        List<Map<String, String>> out = new List<Map<String, String>>();
        for (Activity_Colour__mdt r : rules()) {
            out.add(new Map<String, String>{ 'label' => r.MasterLabel, 'colour' => r.Colour__c,
                'meaning' => r.Meaning__c == null ? '' : r.Meaning__c });
        }
        return out;
    }

    /** Active rules by Sort Order (sorted here: ORDER BY is not applied to this metadata type in Apex). */
    private static List<Activity_Colour__mdt> rules() {
        if (rulesOverride != null) return rulesOverride;
        List<Activity_Colour__mdt> all = [SELECT MasterLabel, Kind__c, Subject_Contains__c, Colour__c, Meaning__c, Sort_Order__c
                                          FROM Activity_Colour__mdt WHERE Active__c = true];
        List<RuleOrder> order = new List<RuleOrder>();
        for (Activity_Colour__mdt r : all) order.add(new RuleOrder(r));
        order.sort();
        List<Activity_Colour__mdt> out = new List<Activity_Colour__mdt>();
        for (RuleOrder o : order) out.add(o.rule);
        return out;
    }

    private class RuleOrder implements Comparable {
        Activity_Colour__mdt rule;
        RuleOrder(Activity_Colour__mdt r) { rule = r; }
        public Integer compareTo(Object other) {
            Decimal a = rule.Sort_Order__c == null ? 9999 : rule.Sort_Order__c;
            Activity_Colour__mdt o = ((RuleOrder) other).rule;
            Decimal b = o.Sort_Order__c == null ? 9999 : o.Sort_Order__c;
            return a == b ? 0 : (a < b ? -1 : 1);
        }
    }

    /** Colour + category of each entry: first active rule (Sort Order) matching its kind and subject words. */
    public static List<Item> colour(List<Item> items) {
        List<Activity_Colour__mdt> rules = rules();
        for (Item i : items) {
            // words are matched in the subject, the kind (e.g. Reminder) and "overdue" for overdue items
            String subject = ((i.subject == null ? '' : i.subject) + ' ' + (i.kind == null ? '' : i.kind)
                + (i.overdue == true ? ' overdue' : '')).toLowerCase();
            for (Activity_Colour__mdt r : rules) {
                if (String.isNotBlank(r.Kind__c) && !r.Kind__c.equalsIgnoreCase(i.kind)) continue;
                if (String.isNotBlank(r.Subject_Contains__c) && !containsAny(subject, r.Subject_Contains__c)) continue;
                i.colour = r.Colour__c;
                i.category = r.MasterLabel;
                break;
            }
        }
        return items;
    }

    private static Boolean containsAny(String subject, String words) {
        for (String w : words.split(',')) {
            if (String.isNotBlank(w) && subject.contains(w.trim().toLowerCase())) return true;
        }
        return false;
    }
}