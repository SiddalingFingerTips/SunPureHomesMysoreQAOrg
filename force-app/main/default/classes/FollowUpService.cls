/**
 * FollowUpService
 * ---------------
 * Business logic for Follow_Up__c (called from FollowUpTrigger, LeadTrigger and
 * OpportunityTrigger). Tele-callers / Sales users log follow-ups against a Lead
 * or an Opportunity. Lead Rating / Status follow the Lead's Customer Response
 * (record-triggered flow Lead_Rating_from_Customer_Response).
 *
 *  - New follow-up: Status defaults to Planned; owner = owner of the Lead /
 *    Opportunity (when that owner is a user).
 *  - Completed: Completed Date stamped (validation rule requires Customer
 *    Response + Remarks). Re-opened: Completed Date cleared.
 *  - Rescheduled / re-opened: reminder and escalation flags reset so
 *    Follow_Up_Reminder_Flow notifies again.
 *  - Customer Response set or changed: copied to the parent (remarks as
 *    Customer Response Description); on the Lead the flow then sets Rating
 *    and Status.
 *  - Next_Follow_Up_Date__c / Last_Follow_Up_Date__c / Total_Follow_Ups__c
 *    kept current on the Lead and on the Opportunity.
 *  - Lead / Opportunity owner change: its open (Planned) follow-ups move to
 *    the new owner.
 *
 * Parent updates use partial DML and log failures to Integration_Log__c. A Lead
 * update that carries the follow-up's Customer Response is the exception: its
 * error (e.g. the Lost/Unqualified Reason rule) is shown on the follow-up, so the
 * response is never saved on the follow-up only.
 */
public without sharing class FollowUpService {

    public static final String STATUS_PLANNED   = 'Planned';
    public static final String STATUS_COMPLETED = 'Completed';

    // Customer Response -> Lead Rating: record-triggered flow Lead_Rating_from_Customer_Response
    // (before save) sets the Rating when the Lead's response changes; Opportunity Rating__c is a formula.

    // =====================================================================
    //  Trigger entry points
    // =====================================================================

    public static void beforeInsert(List<Follow_Up__c> records) {
        defaultOwners(records);
        for (Follow_Up__c f : records) {
            if (String.isBlank(f.Status__c)) f.Status__c = STATUS_PLANNED;
            stampCompletion(f, null);
        }
    }

    public static void beforeUpdate(List<Follow_Up__c> records, Map<Id, Follow_Up__c> oldMap) {
        for (Follow_Up__c f : records) {
            Follow_Up__c old = oldMap.get(f.Id);
            stampCompletion(f, old);

            Boolean rescheduled = f.Scheduled_Date__c != old.Scheduled_Date__c;
            Boolean reopened    = f.Status__c == STATUS_PLANNED && old.Status__c != STATUS_PLANNED;
            if (rescheduled || reopened) {
                f.Reminder_Sent__c = false;
                f.Escalated__c     = false;
            }
        }
    }

    /** After insert / update. oldMap is null on insert. */
    public static void afterSave(List<Follow_Up__c> records, Map<Id, Follow_Up__c> oldMap) {
        Map<Id, Follow_Up__c> responseByLead = new Map<Id, Follow_Up__c>();
        Map<Id, Follow_Up__c> responseByOpp  = new Map<Id, Follow_Up__c>();
        Set<Id> leadIdsForDates = new Set<Id>();
        Set<Id> oppIdsForDates = new Set<Id>();

        for (Follow_Up__c f : records) {
            Follow_Up__c old = oldMap == null ? null : oldMap.get(f.Id);

            Boolean responseChanged = String.isNotBlank(f.Customer_Response__c)
                && (old == null || f.Customer_Response__c != old.Customer_Response__c
                    || f.Remarks__c != old.Remarks__c);
            if (responseChanged) {
                if (f.Lead__c != null) responseByLead.put(f.Lead__c, f);
                if (f.Opportunity__c != null) responseByOpp.put(f.Opportunity__c, f);
            }

            Boolean datesChanged = old == null
                || f.Status__c != old.Status__c
                || f.Scheduled_Date__c != old.Scheduled_Date__c
                || f.Completed_Date__c != old.Completed_Date__c
                || f.Lead__c != old.Lead__c
                || f.Opportunity__c != old.Opportunity__c;
            if (datesChanged) {
                if (f.Lead__c != null) leadIdsForDates.add(f.Lead__c);
                if (old != null && old.Lead__c != null) leadIdsForDates.add(old.Lead__c);
                if (f.Opportunity__c != null) oppIdsForDates.add(f.Opportunity__c);
                if (old != null && old.Opportunity__c != null) oppIdsForDates.add(old.Opportunity__c);
            }
        }
        syncParents(responseByLead, responseByOpp, leadIdsForDates, oppIdsForDates);
    }

    /** After delete / undelete: only the follow-up dates / counts change. */
    public static void afterRemoveOrRestore(List<Follow_Up__c> records) {
        Set<Id> leadIds = new Set<Id>();
        Set<Id> oppIds = new Set<Id>();
        for (Follow_Up__c f : records) {
            if (f.Lead__c != null) leadIds.add(f.Lead__c);
            if (f.Opportunity__c != null) oppIds.add(f.Opportunity__c);
        }
        syncParents(new Map<Id, Follow_Up__c>(), new Map<Id, Follow_Up__c>(), leadIds, oppIds);
    }

    /**
     * Lead / Opportunity owner changed: move its open (Planned) follow-ups to
     * the new owner. parentField is 'Lead__c' or 'Opportunity__c'.
     */
    public static void reassignOpenFollowUps(List<SObject> newRecords, Map<Id, SObject> oldMap, String parentField) {
        Map<Id, Id> newOwnerByParent = new Map<Id, Id>();
        for (SObject rec : newRecords) {
            Id newOwner = (Id) rec.get('OwnerId');
            Id oldOwner = (Id) oldMap.get(rec.Id).get('OwnerId');
            if (newOwner != oldOwner && isUser(newOwner)) {
                newOwnerByParent.put(rec.Id, newOwner);
            }
        }
        if (newOwnerByParent.isEmpty()) return;

        Set<Id> parentIds = newOwnerByParent.keySet();
        String planned = STATUS_PLANNED;
        List<Follow_Up__c> open = Database.query(
            'SELECT Id, OwnerId, Lead__c, Opportunity__c FROM Follow_Up__c'
            + ' WHERE ' + String.escapeSingleQuotes(parentField) + ' IN :parentIds AND Status__c = :planned'
        );

        List<Follow_Up__c> toUpdate = new List<Follow_Up__c>();
        for (Follow_Up__c f : open) {
            Id newOwner = newOwnerByParent.get((Id) f.get(parentField));
            if (newOwner != null && f.OwnerId != newOwner) {
                toUpdate.add(new Follow_Up__c(Id = f.Id, OwnerId = newOwner));
            }
        }
        saveAndLog(toUpdate, 'Follow-up owner update');
    }

    // =====================================================================
    //  Helpers
    // =====================================================================

    /** Owner of a new follow-up = owner of its Lead, else of its Opportunity. */
    private static void defaultOwners(List<Follow_Up__c> records) {
        Set<Id> leadIds = new Set<Id>();
        Set<Id> oppIds = new Set<Id>();
        for (Follow_Up__c f : records) {
            if (f.Lead__c != null) leadIds.add(f.Lead__c);
            else if (f.Opportunity__c != null) oppIds.add(f.Opportunity__c);
        }
        Map<Id, Id> ownerByParent = new Map<Id, Id>();
        if (!leadIds.isEmpty()) {
            for (Lead l : [SELECT Id, OwnerId FROM Lead WHERE Id IN :leadIds]) ownerByParent.put(l.Id, l.OwnerId);
        }
        if (!oppIds.isEmpty()) {
            for (Opportunity o : [SELECT Id, OwnerId FROM Opportunity WHERE Id IN :oppIds]) ownerByParent.put(o.Id, o.OwnerId);
        }
        for (Follow_Up__c f : records) {
            Id parentId = f.Lead__c != null ? f.Lead__c : f.Opportunity__c;
            Id owner = parentId == null ? null : ownerByParent.get(parentId);
            if (isUser(owner)) f.OwnerId = owner;
        }
    }

    private static void stampCompletion(Follow_Up__c f, Follow_Up__c old) {
        if (f.Status__c == STATUS_COMPLETED) {
            if (f.Completed_Date__c == null) f.Completed_Date__c = System.now();
        } else if (old != null && old.Status__c == STATUS_COMPLETED) {
            f.Completed_Date__c = null;   // re-opened
        }
    }

    private static Set<String> leadResponses;

    /** True when the value is an active Lead.Customer_Response__c value (describe). */
    @TestVisible
    private static Boolean isLeadResponse(String response) {
        if (String.isBlank(response)) return false;
        if (leadResponses == null) {
            leadResponses = new Set<String>();
            for (Schema.PicklistEntry e : Lead.Customer_Response__c.getDescribe().getPicklistValues()) {
                if (e.isActive()) leadResponses.add(e.getValue());
            }
        }
        return leadResponses.contains(response);
    }

    /** Pushes response / rating and follow-up dates / counts to the parent records. */
    private static void syncParents(Map<Id, Follow_Up__c> responseByLead,
                                    Map<Id, Follow_Up__c> responseByOpp,
                                    Set<Id> leadIdsForDates,
                                    Set<Id> oppIdsForDates) {
        Map<Id, Lead> leadUpdates = new Map<Id, Lead>();

        for (Id leadId : responseByLead.keySet()) {
            Follow_Up__c f = responseByLead.get(leadId);
            Lead l = leadUpdate(leadUpdates, leadId);
            // Response copied when the Lead picklist has it (describe); the flow
            // Lead_Rating_from_Customer_Response then sets the Lead Rating.
            if (isLeadResponse(f.Customer_Response__c)) l.Customer_Response__c = f.Customer_Response__c;
            if (String.isNotBlank(f.Remarks__c)) l.Customer_Response_Description__c = f.Remarks__c;
        }

        // Next / Last follow-up date and Total Follow-Ups, same rules on Lead and Opportunity
        if (!leadIdsForDates.isEmpty()) {
            Map<Id, Summary> byLead = summaries('Lead__c', leadIdsForDates);
            for (Id leadId : leadIdsForDates) {
                Summary sm = byLead.containsKey(leadId) ? byLead.get(leadId) : new Summary();
                Lead l = leadUpdate(leadUpdates, leadId);
                l.Next_Follow_Up_Date__c = sm.nextDate;
                l.Last_Follow_Up_Date__c = sm.lastDate;
                l.Total_Follow_Ups__c = sm.total;
            }
        }

        Map<Id, Opportunity> oppUpdates = new Map<Id, Opportunity>();
        for (Id oppId : responseByOpp.keySet()) {
            Follow_Up__c f = responseByOpp.get(oppId);
            // Opportunity.Rating__c is a formula (Stage / Expected Closure Time),
            // so only the response and its description are copied.
            Opportunity o = new Opportunity(Id = oppId, Customer_Response__c = f.Customer_Response__c);
            if (String.isNotBlank(f.Remarks__c)) o.Customer_Response_Description__c = f.Remarks__c;
            oppUpdates.put(oppId, o);
        }
        if (!oppIdsForDates.isEmpty()) {
            Map<Id, Summary> byOpp = summaries('Opportunity__c', oppIdsForDates);
            for (Id oppId : oppIdsForDates) {
                Summary sm = byOpp.containsKey(oppId) ? byOpp.get(oppId) : new Summary();
                Opportunity o = oppUpdates.containsKey(oppId) ? oppUpdates.get(oppId) : new Opportunity(Id = oppId);
                o.Next_Follow_Up_Date__c = sm.nextDate;
                o.Last_Follow_Up_Date__c = sm.lastDate;
                o.Total_Follow_Ups__c = sm.total;
                oppUpdates.put(oppId, o);
            }
        }

        Map<Id, String> leadErrors = saveAndLog(leadUpdates.values(), 'Lead update from follow-up');
        for (Id leadId : leadErrors.keySet()) {
            Follow_Up__c f = responseByLead.get(leadId);
            if (f != null) f.addError(leadErrors.get(leadId));
        }
        saveAndLog(oppUpdates.values(), 'Opportunity update from follow-up');
    }

    private class Summary {
        Datetime nextDate;
        Datetime lastDate;
        Integer total = 0;
    }

    /** Earliest planned, latest completed and count of follow-ups per parent. */
    private static Map<Id, Summary> summaries(String parentField, Set<Id> parentIds) {
        Map<Id, Summary> result = new Map<Id, Summary>();
        String planned = STATUS_PLANNED;
        String completed = STATUS_COMPLETED;
        for (AggregateResult ar : Database.query(
                'SELECT ' + parentField + ' parentId, COUNT(Id) total FROM Follow_Up__c'
                + ' WHERE ' + parentField + ' IN :parentIds GROUP BY ' + parentField)) {
            summaryFor(result, (Id) ar.get('parentId')).total = (Integer) ar.get('total');
        }
        for (AggregateResult ar : Database.query(
                'SELECT ' + parentField + ' parentId, MIN(Scheduled_Date__c) nextDate FROM Follow_Up__c'
                + ' WHERE ' + parentField + ' IN :parentIds AND Status__c = :planned GROUP BY ' + parentField)) {
            summaryFor(result, (Id) ar.get('parentId')).nextDate = (Datetime) ar.get('nextDate');
        }
        for (AggregateResult ar : Database.query(
                'SELECT ' + parentField + ' parentId, MAX(Completed_Date__c) lastDate FROM Follow_Up__c'
                + ' WHERE ' + parentField + ' IN :parentIds AND Status__c = :completed GROUP BY ' + parentField)) {
            summaryFor(result, (Id) ar.get('parentId')).lastDate = (Datetime) ar.get('lastDate');
        }
        return result;
    }

    private static Summary summaryFor(Map<Id, Summary> m, Id parentId) {
        if (!m.containsKey(parentId)) m.put(parentId, new Summary());
        return m.get(parentId);
    }

    private static Lead leadUpdate(Map<Id, Lead> updates, Id leadId) {
        Lead l = updates.get(leadId);
        if (l == null) {
            l = new Lead(Id = leadId);
            updates.put(leadId, l);
        }
        return l;
    }

    /**
     * Partial update; failures go to Integration_Log__c instead of blocking the
     * follow-up. Returns the error message of each record that failed.
     */
    private static Map<Id, String> saveAndLog(List<SObject> records, String context) {
        Map<Id, String> failed = new Map<Id, String>();
        if (records.isEmpty()) return failed;
        List<String> errors = new List<String>();
        Database.SaveResult[] results = Database.update(records, false);
        for (Integer i = 0; i < results.size(); i++) {
            if (!results[i].isSuccess()) {
                String message = results[i].getErrors()[0].getMessage();
                failed.put(records[i].Id, message);
                errors.add(records[i].Id + ': ' + message);
            }
        }
        if (!errors.isEmpty()) {
            try {
                insert new Integration_Log__c(
                    Apex_Class__c    = 'FollowUpService',
                    Status_Code__c   = 'WARN',
                    Error_Message__c = (context + ' failed:\n' + String.join(errors, '\n')).abbreviate(32000)
                );
            } catch (Exception e) {
                System.debug(LoggingLevel.ERROR, 'FollowUpService log failed: ' + e.getMessage());
            }
        }
        return failed;
    }

    public static Boolean isUser(Id ownerId) {
        return ownerId != null && ownerId.getSObjectType() == User.SObjectType;
    }
}