/**
 * Role boundary for Sales Co-ordinators (custom permission Custom_Permission_for_Sales_Coordinator).
 * A Sales Co-ordinator works their own leads (owner or Lead.Sales_Coordinator__c) and the site visits,
 * follow-ups and call details of those leads. Once the customer is in the deal stage (an open Opportunity),
 * or the record belongs to someone else, it is the owner's / Sales Manager's work:
 *  - check()  : action buttons show a friendly notice instead of the action (c/roleActionNotice);
 *  - guard()  : record edits are stopped with the same friendly message (Site Visit, Follow-up, Call Detail).
 * Deal-stage objects (Label.Role_Boundary_Deal_Objects, e.g. Opportunity, Quote, Booking) are never theirs.
 * Everyone without the permission is unaffected.
 */
public without sharing class RoleBoundaryService {

    public static final String PERMISSION = 'Custom_Permission_for_Sales_Coordinator';
    @TestVisible private static Boolean forceCoordinator;

    public class Verdict {
        @AuraEnabled public Boolean allowed = true;
        @AuraEnabled public String title;
        @AuraEnabled public String message;
        @AuraEnabled public String contact;
        @AuraEnabled public String ownerName;
    }

    /** Why a record is outside the Sales Co-ordinator's work: the person to contact, and whether it is the deal stage. */
    private class Block {
        Id ownerId;
        Boolean deal;
        Block(Id ownerId, Boolean deal) { this.ownerId = ownerId; this.deal = deal; }
    }

    public static Boolean applies() {
        if (forceCoordinator != null) return forceCoordinator;
        return FeatureManagement.checkPermission(PERMISSION);
    }

    // ------------------------------------------------------------------ action buttons

    @AuraEnabled
    public static Verdict check(Id recordId) {
        Verdict v = new Verdict();
        if (recordId == null || !applies()) return v;
        SObjectType t = recordId.getSobjectType();
        SObject rec;
        if (isDealObject(t)) {
            rec = queryOne(t, recordId, new List<String>());
        } else if (t == Lead.SObjectType) {
            rec = queryOne(t, recordId, new List<String>{ 'Sales_Coordinator__c' });
        } else if (isLeadChild(t)) {
            rec = queryOne(t, recordId, new List<String>{ 'Lead__c', 'Opportunity__c' });
        } else {
            return v;
        }
        if (rec == null) return v;
        Block b = evaluate(new List<SObject>{ rec }, false).get(rec.Id);
        if (b == null) return v;
        v.allowed = false;
        v.ownerName = ownerName(b.ownerId);
        Boolean dealObject = isDealObject(t);
        v.title = dealObject || b.deal ? Label.Role_Action_Title : Label.Role_Record_Title;
        v.message = dealObject ? Label.Role_Action_Message : b.deal ? Label.Role_Deal_Message : Label.Role_Record_Message;
        v.contact = String.isNotBlank(v.ownerName) ? Label.Role_Action_Contact.replace('{0}', v.ownerName)
                                                   : Label.Role_Action_Contact_No_Owner;
        return v;
    }

    // ------------------------------------------------------------------ record edits (before update triggers)

    /**
     * Stops a Sales Co-ordinator's edit of a Site Visit / Follow-up / Call Detail that is not theirs. Judged on the
     * record as it was before the edit, so system steps of their own work (e.g. linking the new Opportunity) pass.
     * Background jobs are not checked.
     */
    public static void guard(List<SObject> newRecords, Map<Id, SObject> oldMap) {
        if (newRecords == null || newRecords.isEmpty() || oldMap == null || !applies()) return;
        if (System.isBatch() || System.isFuture() || System.isQueueable() || System.isScheduled()) return;
        Map<Id, Block> blocks = evaluate(oldMap.values(), true);
        if (blocks.isEmpty()) return;
        Set<Id> owners = new Set<Id>();
        for (Block b : blocks.values()) owners.add(b.ownerId);
        Map<Id, User> users = users(owners);
        for (SObject rec : newRecords) {
            Block b = blocks.get(rec.Id);
            if (b == null) continue;
            User u = users.get(b.ownerId);
            String name = u != null ? u.Name : '';
            rec.addError((b.deal ? Label.Role_Deal_Edit_Error : Label.Role_Record_Edit_Error).replace('{0}', name));
        }
    }

    // ------------------------------------------------------------------ rules

    /**
     * Record Id -> Block for the records outside the Sales Co-ordinator's work.
     * forEdit: the open-Opportunity test on the Lead is skipped (only the record's own Opportunity__c counts).
     */
    private static Map<Id, Block> evaluate(List<SObject> records, Boolean forEdit) {
        Map<Id, Block> result = new Map<Id, Block>();
        Id me = UserInfo.getUserId();
        Set<Id> leadIds = new Set<Id>();
        Set<Id> oppIds = new Set<Id>();
        for (SObject r : records) {
            SObjectType t = r.getSObjectType();
            if (t == Lead.SObjectType) leadIds.add(r.Id);
            else if (isLeadChild(t)) {
                if (r.get('Lead__c') != null) leadIds.add((Id) r.get('Lead__c'));
                if (r.get('Opportunity__c') != null) oppIds.add((Id) r.get('Opportunity__c'));
            }
        }
        Map<Id, Lead> leads = leadIds.isEmpty() ? new Map<Id, Lead>()
            : new Map<Id, Lead>([SELECT Id, OwnerId, Sales_Coordinator__c FROM Lead WHERE Id IN :leadIds]);
        Map<Id, Opportunity> openOppByLead = new Map<Id, Opportunity>();
        if (!forEdit && !leadIds.isEmpty()) {
            for (Opportunity o : [SELECT Id, OwnerId, Lead__c FROM Opportunity
                                  WHERE Lead__c IN :leadIds AND IsClosed = false ORDER BY CreatedDate]) {
                if (!openOppByLead.containsKey(o.Lead__c)) openOppByLead.put(o.Lead__c, o);
            }
        }
        Map<Id, Opportunity> opps = oppIds.isEmpty() ? new Map<Id, Opportunity>()
            : new Map<Id, Opportunity>([SELECT Id, OwnerId FROM Opportunity WHERE Id IN :oppIds]);

        for (SObject r : records) {
            SObjectType t = r.getSObjectType();
            if (isDealObject(t)) {
                result.put(r.Id, new Block(ownerOf(r), true));
                continue;
            }
            if (t == Lead.SObjectType) {
                Opportunity deal = openOppByLead.get(r.Id);
                if (deal != null) result.put(r.Id, new Block(deal.OwnerId, true));
                else if (!isMine(leads.get(r.Id), me)) result.put(r.Id, new Block(ownerOf(r), false));
                continue;
            }
            if (!isLeadChild(t)) continue;
            Id leadId = (Id) r.get('Lead__c');
            Id oppId = (Id) r.get('Opportunity__c');
            Opportunity deal = oppId != null ? opps.get(oppId) : openOppByLead.get(leadId);
            if (deal != null || oppId != null) {
                result.put(r.Id, new Block(deal != null ? deal.OwnerId : ownerOf(r), true));
                continue;
            }
            Boolean mine = leadId != null && isMine(leads.get(leadId), me);
            if (t == Site_Visit__c.SObjectType) mine = mine || r.get('CreatedById') == me || ownerOf(r) == me;
            else if (t == Follow_Up__c.SObjectType) mine = mine || ownerOf(r) == me;
            else if (leadId == null) mine = ownerOf(r) == me || r.get('CreatedById') == me;   // call without a lead
            // a call is logged by whoever dialled: the person to contact is the lead's owner
            Id contact = t == Call_Detail__c.SObjectType && leads.containsKey(leadId) ? leads.get(leadId).OwnerId : ownerOf(r);
            if (!mine) result.put(r.Id, new Block(contact, false));
        }
        return result;
    }

    private static Boolean isMine(Lead l, Id me) {
        return l != null && (l.OwnerId == me || l.Sales_Coordinator__c == me);
    }

    private static Boolean isLeadChild(SObjectType t) {
        return t == Site_Visit__c.SObjectType || t == Follow_Up__c.SObjectType || t == Call_Detail__c.SObjectType;
    }

    private static Set<String> dealObjects;
    @TestVisible private static Boolean isDealObject(SObjectType t) {
        if (dealObjects == null) {
            dealObjects = new Set<String>();
            for (String s : Label.Role_Boundary_Deal_Objects.split(',')) {
                if (String.isNotBlank(s)) dealObjects.add(s.trim().toLowerCase());
            }
        }
        return dealObjects.contains(String.valueOf(t).toLowerCase());
    }

    private static Id ownerOf(SObject r) {
        Map<String, Object> f = r.getPopulatedFieldsAsMap();
        if (f.containsKey('OwnerId')) {
            Object o = f.get('OwnerId');
            return o instanceof Id ? (Id) o : null;
        }
        return null;
    }

    private static SObject queryOne(SObjectType t, Id recordId, List<String> extra) {
        Map<String, SObjectField> fields = t.getDescribe().fields.getMap();
        List<String> cols = new List<String>{ 'Id' };
        for (String f : new List<String>{ 'OwnerId', 'CreatedById' }) if (fields.containsKey(f)) cols.add(f);
        cols.addAll(extra);
        List<SObject> rows = Database.query('SELECT ' + String.join(cols, ', ') + ' FROM ' + t
                                            + ' WHERE Id = :recordId LIMIT 1');
        return rows.isEmpty() ? null : rows[0];
    }

    private static String ownerName(Id ownerId) {
        if (ownerId == null) return null;
        User u = users(new Set<Id>{ ownerId }).get(ownerId);
        return u != null ? u.Name : null;
    }

    private static Map<Id, User> users(Set<Id> ids) {
        return new Map<Id, User>([SELECT Id, Name FROM User WHERE Id IN :ids]);
    }
}