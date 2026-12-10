/**
 * LeadOpportunityService
 * ----------------------
 * "Qualified" on the Lead path (leadStatusPath -> leadToOpportunityModal):
 * creates ONE Opportunity from the Lead - no Account, no Contact - and moves
 * the Lead to the qualified status in the same transaction. The Lead's site
 * visits are linked to the new Opportunity by OpportunityTrigger (after
 * insert), before the existing visit-count flow on Opportunity runs.
 *
 * Nothing is hard-coded:
 *  - qualified status   = the Lead Status flagged "Converted" in Setup (LeadStatus.IsConverted)
 *  - window sections    = pairs of Field Sets (admin-editable):
 *                           1. Opportunity.Lead_Qualification       + Lead.Qualification_Details
 *                           2. Opportunity.Lead_Qualification_Other + Lead.Qualification_Other
 *                         Opportunity fields are editable, Lead fields read-only (greyed);
 *                         the section title is the Lead field set label
 *  - Lead -> Opp copy   = Custom Metadata Lead_Opportunity_Field_Map__mdt (admin-editable);
 *                         picklist values are copied only when the target picklist has them;
 *                         mapped fields that are not in the form are still copied on Save
 *  - Stage              = default (else first active) Opportunity Stage value
 *  - Close Date         = today + Custom Label Opportunity_Default_Close_Days
 *  - Expected Closure   = latest completed Site Visit's Expected Closure, when valid
 *
 * Guard (LeadTrigger before update): a Lead cannot be moved to the qualified
 * status without an Opportunity unless it comes from this service (or a real
 * Lead conversion).
 *
 * Lead <-> Opportunity lifecycle (one Opportunity per Lead, reused):
 *  - Opportunity lost (IsClosed and not IsWon)  -> Lead Status = Label Lead_Lost_Status,
 *    Lost/Unqualified Reason and Lost Remarks copied to the Lead.
 *  - Lost Opportunity moved back to an open stage -> Lead back to the qualified status.
 *  - Lead re-opened and qualified again -> the window re-opens the SAME lost
 *    Opportunity: Lead details refreshed, Stage = default (New), lost details cleared,
 *    owner unchanged (reopenOwner() is the hook for the Opportunity round robin).
 *  - Guards: no second open Opportunity for a Lead; the Lead Status cannot be
 *    changed by hand while the Lead is qualified and its Opportunity is open; a
 *    booked (won) customer cannot be qualified again yet (to be decided).
 *
 * Site Visit -> Opportunity (opportunityForSiteVisits, SiteVisitTrigger after insert / update):
 *  - the first COMPLETED Site Visit of a Lead creates its Opportunity in the background
 *    (a scheduled visit creates nothing; Site Visit Setting.Completed_Status__c), owned by
 *    the visit owner (Sales Manager from the Round Robin), Lead details copied by
 *    Lead_Opportunity_Field_Map__mdt; the Lead keeps its status (path stays editable);
 *  - a revisit uses the open Opportunity; a lost one is re-opened when the revisit is completed;
 *  - qualifying later from the path updates that same Opportunity.
 *
 * Call outcome "Direct Purchase" -> Opportunity (qualifyFromCall, LeadCallOutcomeService):
 *  - the Lead is qualified and its deal for the chosen project is created (or re-opened /
 *    moved forward) at the option's stage (Create Quote), Hot (Expected Closure), owned by
 *    the Lead's Sales Manager or the next one of the Round Robin, who gets a bell.
 */
public with sharing class LeadOpportunityService {

    public static final String FIELD_SET = 'Lead_Qualification';
    public static final String LEAD_FIELD_SET = 'Qualification_Details';
    public static final String OTHER_FIELD_SET = 'Lead_Qualification_Other';
    public static final String LEAD_OTHER_FIELD_SET = 'Qualification_Other';

    /** Window sections in order: { Opportunity field set, Lead field set }. */
    @TestVisible
    private static final List<List<String>> SECTIONS = new List<List<String>>{
        new List<String>{ FIELD_SET, LEAD_FIELD_SET },
        new List<String>{ OTHER_FIELD_SET, LEAD_OTHER_FIELD_SET }
    };

    /** Set while this service updates the Lead, so the guard lets it through. */
    @TestVisible
    private static Boolean qualifyingFromService = false;

    /** Set while the Opportunity -> Lead status sync updates Leads. */
    private static Boolean syncingFromOpportunity = false;

    /** Set while this service re-opens an Opportunity (it updates the Lead itself). */
    private static Boolean reopeningFromService = false;

    /** Leads whose booked Opportunity was reset in this transaction: their enquiry moves them out of Booked. */
    private static Set<Id> reopenedFromBooking = new Set<Id>();

    /** Opportunity state of a Lead, for the path and the window. */
    public static final String STATE_NONE = 'NONE';
    public static final String STATE_OPEN = 'OPEN';
    public static final String STATE_LOST = 'LOST';
    public static final String STATE_WON  = 'WON';

    /** Visit type counted as a revisit (same value the visit-count flows use). */
    @TestVisible
    private static final String VISIT_TYPE_REVISIT = 'Revisit';

    private static Set<String> convertedStatuses;

    public class LeadOpportunityException extends Exception {}

    // =====================================================================
    //  Window data
    // =====================================================================

    public class FieldValue {
        @AuraEnabled public String name;
        @AuraEnabled public Object value;
    }

    /** One box in the window: editable Opportunity field or read-only Lead field. */
    public class WindowField {
        @AuraEnabled public String objectApiName;
        @AuraEnabled public String name;
        @AuraEnabled public Object value;
        @AuraEnabled public Boolean readOnly;
    }

    public class Section {
        @AuraEnabled public String label;
        @AuraEnabled public List<WindowField> fields = new List<WindowField>();
    }

    public class Defaults {
        // Editable Opportunity fields of all sections (values pre-filled from the Lead)
        @AuraEnabled public List<FieldValue> fields = new List<FieldValue>();
        // Window layout: sections with Opportunity fields first, then Lead fields
        @AuraEnabled public List<Section> sections = new List<Section>();
        @AuraEnabled public String qualifiedStatus;
        @AuraEnabled public Id existingOpportunityId;
        @AuraEnabled public String existingOpportunityName;
        // NONE / OPEN / LOST / WON (see STATE_*)
        @AuraEnabled public String opportunityState = STATE_NONE;
        // True when Save re-opens the existing lost Opportunity
        @AuraEnabled public Boolean reopen = false;
        // Why the Lead cannot be qualified now (open or booked Opportunity), else null
        @AuraEnabled public String blockedMessage;
        // Lead statuses that need the Lost/Unqualified Reason (Label Lead_Inactive_Statuses)
        @AuraEnabled public List<String> reasonStatuses = new List<String>();
        // Window header
        @AuraEnabled public String customerName;
        @AuraEnabled public String leadNumber;
    }

    /** Qualified status and an already-created Opportunity (for the path). */
    @AuraEnabled(cacheable=true)
    public static Defaults getQualificationInfo(Id leadId) {
        Defaults d = new Defaults();
        d.qualifiedStatus = qualifiedStatus();
        d.reasonStatuses = labelList(System.Label.Lead_Inactive_Statuses);
        Opportunity existing = existingOpportunity(leadId);
        if (existing != null) {
            d.existingOpportunityId = existing.Id;
            d.existingOpportunityName = existing.Name;
            d.opportunityState = stateOf(existing);
            d.reopen = d.opportunityState == STATE_LOST;
            d.blockedMessage = blockedMessage(existing, leadStatus(leadId));
        }
        return d;
    }

    /** Field-set fields with the values pre-filled from the Lead. */
    @AuraEnabled
    public static Defaults getDefaults(Id leadId) {
        try {
            Defaults d = getQualificationInfo(leadId);
            Map<String, Object> values = prefill(leadId);
            if (d.reopen || d.opportunityState == STATE_OPEN) fillFromOpportunity(values, d.existingOpportunityId);
            String oppName = Schema.SObjectType.Opportunity.getName();
            String leadName = Schema.SObjectType.Lead.getName();
            for (List<String> def : SECTIONS) {
                Schema.FieldSet oppSet = Schema.SObjectType.Opportunity.fieldSets.getMap().get(def[0]);
                Schema.FieldSet leadSet = Schema.SObjectType.Lead.fieldSets.getMap().get(def[1]);
                Section section = new Section();
                section.label = leadSet != null ? leadSet.getLabel() : (oppSet != null ? oppSet.getLabel() : null);
                if (oppSet != null) {
                    for (Schema.FieldSetMember m : oppSet.getFields()) {
                        FieldValue fv = new FieldValue();
                        fv.name = m.getFieldPath();
                        fv.value = values.get(fv.name);
                        d.fields.add(fv);
                        section.fields.add(windowField(oppName, fv.name, fv.value, false));
                    }
                }
                if (leadSet != null) {
                    for (Schema.FieldSetMember m : leadSet.getFields()) {
                        if (!m.getSObjectField().getDescribe().isAccessible()) continue;
                        section.fields.add(windowField(leadName, m.getFieldPath(), null, true));
                    }
                }
                if (!section.fields.isEmpty()) d.sections.add(section);
            }
            if (d.fields.isEmpty()) {
                throw new LeadOpportunityException(
                    'Field Sets ' + FIELD_SET + ' / ' + OTHER_FIELD_SET + ' are missing or empty on Opportunity.');
            }
            d.customerName = (String) values.get('Name');
            d.leadNumber = leadNumber(leadId);
            return d;
        } catch (Exception e) {
            throw auraError(e.getMessage());
        }
    }

    // =====================================================================
    //  Save
    // =====================================================================

    /**
     * Creates the Opportunity from the window values - or re-opens the Lead's
     * lost Opportunity - moves the Lead to the qualified status and links the
     * Lead's site visits, all or nothing.
     */
    @AuraEnabled
    public static Id createOpportunity(Id leadId, String fieldsJson) {
        Savepoint sp = Database.setSavepoint();
        try {
            String status = qualifiedStatus();
            if (String.isBlank(status)) {
                throw new LeadOpportunityException('No Lead Status is marked as Converted in Setup.');
            }
            Lead l = [SELECT Id, IsConverted, Status FROM Lead WHERE Id = :leadId FOR UPDATE];
            if (l.IsConverted) {
                throw new LeadOpportunityException('This Lead is already converted.');
            }
            Opportunity existing = new SystemAccess().currentOpportunity(leadId, true);
            String blocked = blockedMessage(existing, l.Status);
            if (blocked != null) throw new LeadOpportunityException(blocked);

            Opportunity opp;
            Boolean openFromVisit = existing != null && stateOf(existing) == STATE_OPEN;
            if (openFromVisit) {
                // Opportunity created at the site visit: the window values complete it
                opp = qualifyOpenOpportunity(existing, leadId, fieldsJson);
            } else if (existing != null) {
                opp = reopenOpportunity(existing, leadId, fieldsJson);
            } else {
                opp = buildOpportunity(fieldsJson, false);
                copyMappedFieldsNotInForm(opp, leadId, fieldsJson, false);
                opp.Lead__c = leadId;
                Database.insert(opp, AccessLevel.USER_MODE);   // CRUD / FLS / sharing of the user
                // Owner = the Lead's Sales Manager (site visit owner, Round Robin);
                // set in system mode - the user who qualifies may not transfer records.
                Id manager = RoundRobinService.opportunityOwner(leadId);
                if (manager != null && manager != UserInfo.getUserId()) {
                    new SystemAccess().updateOpportunity(new Opportunity(Id = opp.Id, OwnerId = manager));
                }
            }

            qualifyingFromService = true;
            try {
                Database.update(new Lead(Id = leadId, Status = status), AccessLevel.USER_MODE);
            } finally {
                qualifyingFromService = false;
            }
            // New Opportunity: site visits are linked by OpportunityTrigger (after insert).
            // Re-opened Opportunity: linked and counted in reopenOpportunity().
            if (existing != null && !openFromVisit) notifyReopened(opp.Id);
            return opp.Id;
        } catch (Exception e) {
            Database.rollback(sp);
            String message = e instanceof DmlException ? ((DmlException) e).getDmlMessage(0) : e.getMessage();
            throw auraError(message, dmlField(e));
        }
    }

    /**
     * Lead "Call Customer" popup - Direct Purchase (LeadCallOutcomeService.saveCall): the
     * customer buys straight away, so the Lead is qualified and its deal for the project goes
     * to the option's stage (Create Quote) at once, without a site visit. Runs inside the
     * caller's savepoint; errors are thrown as LeadOpportunityException.
     *  - no deal for Lead + Project -> created from the Lead (same values as the qualify
     *    window), owner = the Lead's Sales Manager, else the next Sales Manager of the
     *    Round Robin (RoundRobinService.nextSalesManager)
     *  - open deal (from a site visit) -> kept with its owner, stage moved forward
     *  - lost deal -> re-opened (reopenOpportunity), then moved to the stage
     *  - won deal, or the Lead already qualified with an open deal -> blocked (blockedMessage)
     * The deal is Hot: Expected Closure = Label Direct_Purchase_Expected_Closure (Rating__c
     * formula) and its Customer Response is the call's. The Lead moves to the qualified status
     * and the owner gets a bell (notifyAssigned).
     */
    public static Id qualifyFromCall(Id leadId, Id projectId, String stage, String response) {
        String status = qualifiedStatus();
        if (String.isBlank(status)) {
            throw new LeadOpportunityException('No Lead Status is marked as Converted in Setup.');
        }
        Lead l = [SELECT Id, IsConverted, Status FROM Lead WHERE Id = :leadId FOR UPDATE];
        if (l.IsConverted) {
            throw new LeadOpportunityException('This Lead is already converted.');
        }
        Opportunity existing = new SystemAccess().currentByDeal(new Set<Id>{ leadId }).get(dealKey(leadId, projectId));
        String blocked = blockedMessage(existing, l.Status);
        if (blocked != null) throw new LeadOpportunityException(blocked);

        String state = stateOf(existing);
        Boolean keepOwner = state == STATE_OPEN && existing.Owner.IsActive;
        // Sales Manager: the open deal's owner; else the Lead's own; else the next Round Robin turn
        Id manager = keepOwner ? existing.OwnerId : RoundRobinService.opportunityOwner(leadId);
        if (manager == null) manager = RoundRobinService.nextSalesManager();
        String targetStage = String.isNotBlank(stage) && !stageIsClosed(stage) ? stage : null;

        Id oppId;
        if (state == STATE_NONE) {
            Opportunity opp = opportunityFromLead(leadId);
            opp.Lead__c = leadId;
            opp.Project__c = projectId;
            if (targetStage != null) opp.StageName = targetStage;
            Database.insert(opp, AccessLevel.USER_MODE);   // CRUD / FLS / sharing of the user
            oppId = opp.Id;
        } else if (state == STATE_LOST) {
            oppId = reopenOpportunity(existing, leadId, null).Id;
        } else {
            oppId = existing.Id;
        }
        // an existing deal only moves forward (OpportunityStageService rules)
        if (state != STATE_NONE && targetStage != null) {
            OpportunityStageService.advance(new Map<Id, String>{ oppId => targetStage });
        }

        // Hot deal + Sales Manager as owner: set in system mode (the Sales Co-ordinator may not
        // edit these fields or transfer records). The owner change also makes the manager the
        // Lead's Sales Manager (RoundRobinService.syncFromOpportunity).
        Opportunity upd = new Opportunity(Id = oppId);
        String closure = System.Label.Direct_Purchase_Expected_Closure;
        if (String.isNotBlank(closure) && isValidValue(Opportunity.Expected_Closure_Time__c, closure)) {
            upd.Expected_Closure_Time__c = closure;
        }
        if (String.isNotBlank(response) && isValidValue(Opportunity.Customer_Response__c, response)) {
            upd.Customer_Response__c = response;
        }
        if (manager != null && !keepOwner) upd.OwnerId = manager;
        if (upd.getPopulatedFieldsAsMap().size() > 1) new SystemAccess().updateOpportunity(upd);

        qualifyingFromService = true;
        try {
            Database.update(new Lead(Id = leadId, Status = status), AccessLevel.USER_MODE);
        } finally {
            qualifyingFromService = false;
        }
        notifyAssigned(oppId, response);
        return oppId;
    }

    // =====================================================================
    //  Guard (LeadTrigger before update)
    // =====================================================================

    /**
     * LeadTrigger before update.
     *  - Qualified (converted-flagged) status only with an Opportunity (Lead path window).
     *  - While the Lead's Opportunity is open, the Lead Status follows the
     *    Opportunity: other changes (inline edit, API, older flows such as
     *    Feedback_Mail on a completed visit) are ignored - the status is kept,
     *    so the record still saves. The Lead path is read-only in that state.
     */
    public static void guardQualifiedStatus(List<Lead> leads, Map<Id, Lead> oldMap) {
        if (qualifyingFromService || syncingFromOpportunity) return;
        Set<String> qualified = convertedStatusSet();
        List<Lead> changed = new List<Lead>();
        for (Lead l : leads) {
            Lead old = oldMap.get(l.Id);
            if (l.IsConverted || l.Status == old.Status || l.Status == null) continue;   // real conversion is fine
            if (reopenedFromBooking.contains(l.Id)) continue;   // booked customer reopened by a new enquiry
            changed.add(l);
        }
        if (changed.isEmpty()) return;

        Map<Id, Opportunity> oppByLead = currentOpportunities(new Map<Id, Lead>(changed).keySet());
        String booked = System.Label.Lead_Booked_Status;
        for (Lead l : changed) {
            Opportunity o = oppByLead.get(l.Id);
            // Booked follows the Opportunity: not set by hand, kept while the deal is booked
            if (String.isNotBlank(booked)) {
                if (l.Status == booked && stateOf(o) != STATE_WON) {
                    l.Status.addError(System.Label.Lead_Booked_Status_Manual);
                    continue;
                }
                if (oldMap.get(l.Id).Status == booked && stateOf(o) == STATE_WON) {
                    l.Status = booked;
                    continue;
                }
            }
            Boolean wasQualified = qualified.contains(oldMap.get(l.Id).Status);
            if (o != null && !o.IsClosed && wasQualified) {
                l.Status = oldMap.get(l.Id).Status;
            } else if (qualified.contains(l.Status) && stateOf(o) != STATE_WON) {
                // No Opportunity, or a lost one to re-open: only through the Lead path window
                l.Status.addError('Use the Lead path to qualify the Lead and create its Opportunity.');
            }
        }
    }

    // =====================================================================
    //  Opportunity trigger: one open Opportunity per Lead, Lead status sync
    // =====================================================================

    /**
     * Before insert / update: a Lead can have only one open Opportunity PER PROJECT (a customer
     * buying in several projects has one deal per project). IsClosed is not recalculated in
     * before triggers, so the stage's own IsClosed (OpportunityStage) is used.
     */
    public static void guardOneOpenOpportunity(List<Opportunity> opps, Map<Id, Opportunity> oldMap) {
        Map<String, List<Opportunity>> checkByKey = new Map<String, List<Opportunity>>();
        Set<Id> leadIds = new Set<Id>();
        for (Opportunity o : opps) {
            if (o.Lead__c == null || stageIsClosed(o.StageName)) continue;
            Opportunity old = oldMap == null ? null : oldMap.get(o.Id);
            Boolean becomesOpen = old == null || old.Lead__c != o.Lead__c || old.Project__c != o.Project__c
                || stageIsClosed(old.StageName);
            if (!becomesOpen) continue;
            String k = dealKey(o.Lead__c, o.Project__c);
            if (!checkByKey.containsKey(k)) checkByKey.put(k, new List<Opportunity>());
            checkByKey.get(k).add(o);
            leadIds.add(o.Lead__c);
        }
        if (checkByKey.isEmpty()) return;

        Map<String, Opportunity> openByKey = new SystemAccess().openByDeal(leadIds);
        for (String k : checkByKey.keySet()) {
            List<Opportunity> incoming = checkByKey.get(k);
            Opportunity open = openByKey.get(k);
            for (Integer i = 0; i < incoming.size(); i++) {
                Opportunity o = incoming[i];
                Boolean otherOpen = open != null && open.Id != o.Id;
                if (otherOpen || i > 0) {
                    o.addError('This Lead already has an open Opportunity'
                        + (open != null ? ': ' + open.Name : '') + '.');
                }
            }
        }
    }

    /**
     * ONE deal (Opportunity) per Lead, whatever projects the customer is interested in: quotes and
     * bookings of any project are made from that one Opportunity. projectId is kept in the
     * signature for the callers but no longer splits the deal.
     */
    public static String dealKey(Id leadId, Id projectId) {
        return String.valueOf(leadId) + '|';
    }

    /**
     * After update: the Lead follows its Opportunity.
     *  lost (closed, not won)  -> Lead Status Lost + reason + remarks
     *  lost -> open again      -> Lead back to the qualified status
     */
    public static void syncLeadStatus(List<Opportunity> opps, Map<Id, Opportunity> oldMap) {
        if (reopeningFromService) return;   // the service updates the Lead itself
        String lostStatus = System.Label.Lead_Lost_Status;
        String bookedStatus = System.Label.Lead_Booked_Status;
        String qualified = qualifiedStatus();
        Map<Id, Lead> leadUpdates = new Map<Id, Lead>();
        Map<Id, Opportunity> oppByLead = new Map<Id, Opportunity>();
        // leads losing a deal here: do they still have another (other project) open or booked?
        Set<Id> losing = new Set<Id>();
        for (Opportunity o : opps) {
            Opportunity old = oldMap.get(o.Id);
            if (o.Lead__c != null && o.IsClosed && !o.IsWon && !(old.IsClosed && !old.IsWon)) losing.add(o.Lead__c);
        }
        Map<Id, Set<Id>> aliveDeals = new Map<Id, Set<Id>>();
        if (!losing.isEmpty()) {
            for (Opportunity x : new SystemAccess().opportunitiesOf(losing)) {
                if (x.IsClosed && !x.IsWon) continue;
                if (!aliveDeals.containsKey(x.Lead__c)) aliveDeals.put(x.Lead__c, new Set<Id>());
                aliveDeals.get(x.Lead__c).add(x.Id);
            }
        }
        for (Opportunity o : opps) {
            Opportunity old = oldMap.get(o.Id);
            if (o.Lead__c == null) continue;
            Boolean isLost = o.IsClosed && !o.IsWon;
            Boolean wasLost = old.IsClosed && !old.IsWon;
            Lead l;
            Set<Id> alive = aliveDeals.containsKey(o.Lead__c) ? aliveDeals.get(o.Lead__c) : new Set<Id>();
            Boolean otherAlive = alive.size() > (alive.contains(o.Id) ? 1 : 0);
            if (isLost && !wasLost && String.isNotBlank(lostStatus) && otherAlive) {
                // another project's deal is still open / booked: the Lead is not lost
            } else if (isLost && !wasLost && String.isNotBlank(lostStatus)) {
                l = new Lead(Id = o.Lead__c, Status = lostStatus);
                if (o.Lost_Unqualified_Reason__c != null) l.Lost_Unqualified_Reason__c = o.Lost_Unqualified_Reason__c;
                if (String.isNotBlank(o.Lost_Reason__c)) {
                    Integer max = Lead.Not_Interested_Reason__c.getDescribe().getLength();
                    l.Not_Interested_Reason__c = o.Lost_Reason__c.abbreviate(max);
                }
            } else if (o.IsWon && !old.IsWon && String.isNotBlank(bookedStatus)) {
                // Opportunity booked -> Lead Status Booked (Custom Label Lead_Booked_Status)
                l = new Lead(Id = o.Lead__c, Status = bookedStatus);
            } else if (!o.IsClosed && old.IsClosed && qualified != null) {
                l = new Lead(Id = o.Lead__c, Status = qualified);
            }
            if (l != null) {
                leadUpdates.put(l.Id, l);
                oppByLead.put(l.Id, o);
            }
        }
        if (leadUpdates.isEmpty()) return;

        List<Lead> leads = leadUpdates.values();
        syncingFromOpportunity = true;
        List<Database.SaveResult> results;
        try {
            results = new SystemAccess().updateLeads(leads);
        } finally {
            syncingFromOpportunity = false;
        }
        for (Integer i = 0; i < results.size(); i++) {
            if (results[i].isSuccess()) continue;
            Opportunity o = oppByLead.get(leads[i].Id);
            o.addError('The Lead could not be updated: ' + results[i].getErrors()[0].getMessage());
        }
    }

    /**
     * Current Opportunity of each Lead (system access): the open one if any,
     * else the latest. Used by the duplicate check (LeadEnquiryService).
     */
    public static Map<Id, Opportunity> currentOpportunities(Set<Id> leadIds) {
        return new SystemAccess().currentOpportunities(leadIds);
    }

    /** NONE / OPEN / LOST / WON from the Opportunity flags (no stage names). */
    public static String stateOf(Opportunity o) {
        if (o == null) return STATE_NONE;
        if (!o.IsClosed) return STATE_OPEN;
        return o.IsWon ? STATE_WON : STATE_LOST;
    }

    // =====================================================================
    //  Helpers
    // =====================================================================

    /** First Lead Status flagged Converted in Setup. */
    @TestVisible
    private static String qualifiedStatus() {
        List<LeadStatus> statuses = [
            SELECT ApiName FROM LeadStatus WHERE IsConverted = true ORDER BY SortOrder LIMIT 1
        ];
        return statuses.isEmpty() ? null : statuses[0].ApiName;
    }

    private static Set<String> convertedStatusSet() {
        if (convertedStatuses == null) {
            convertedStatuses = new Set<String>();
            for (LeadStatus s : [SELECT ApiName FROM LeadStatus WHERE IsConverted = true]) {
                convertedStatuses.add(s.ApiName);
            }
        }
        return convertedStatuses;
    }

    private static Opportunity existingOpportunity(Id leadId) {
        return new SystemAccess().currentOpportunity(leadId, false);
    }

    /**
     * Same as blockedMessage(o), except an open Opportunity of a Lead that is not
     * qualified yet (created at its site visit) does not block: qualifying uses it.
     */
    private static String blockedMessage(Opportunity o, String leadStatus) {
        if (stateOf(o) == STATE_OPEN && !convertedStatusSet().contains(leadStatus)) return null;
        return blockedMessage(o);
    }

    private static String leadStatus(Id leadId) {
        List<Lead> leads = [SELECT Status FROM Lead WHERE Id = :leadId];
        return leads.isEmpty() ? null : leads[0].Status;
    }

    /** Message when the Lead cannot be qualified now; null when it can. */
    @TestVisible
    private static String blockedMessage(Opportunity o) {
        String state = stateOf(o);
        if (state == STATE_OPEN) return 'An open Opportunity already exists for this Lead: ' + o.Name + '.';
        if (state == STATE_WON) return 'This customer has a booked Opportunity: ' + o.Name + '.';
        return null;
    }

    /** Comma-separated label value as a list (trimmed, blanks skipped). */
    @TestVisible
    private static List<String> labelList(String value) {
        List<String> result = new List<String>();
        if (String.isBlank(value)) return result;
        for (String part : value.split(',')) {
            if (String.isNotBlank(part)) result.add(part.trim());
        }
        return result;
    }

    /** Re-open: window fields the Lead has no value for keep the Opportunity's value. */
    private static void fillFromOpportunity(Map<String, Object> values, Id oppId) {
        Set<String> paths = new Set<String>();
        for (List<String> def : SECTIONS) {
            Schema.FieldSet fs = Schema.SObjectType.Opportunity.fieldSets.getMap().get(def[0]);
            if (fs == null) continue;
            for (Schema.FieldSetMember m : fs.getFields()) paths.add(m.getFieldPath());
        }
        if (paths.isEmpty()) return;
        Opportunity o = new SystemAccess().opportunityFields(oppId, paths);
        o = (Opportunity) Security.stripInaccessible(AccessType.READABLE, new List<Opportunity>{ o }).getRecords()[0];
        for (String path : paths) {
            if (values.get(path) != null || !o.isSet(path) || o.get(path) == null) continue;
            values.put(path, o.get(path));
        }
    }

    /**
     * Qualify a Lead whose Opportunity was created at its site visit: the window
     * values complete that Opportunity (stage and owner unchanged). System update -
     * the Opportunity belongs to the Sales Manager.
     */
    private static Opportunity qualifyOpenOpportunity(Opportunity existing, Id leadId, String fieldsJson) {
        Opportunity opp = buildOpportunity(fieldsJson, true);
        copyMappedFieldsNotInForm(opp, leadId, fieldsJson, true);
        opp.Id = existing.Id;
        opp.StageName = null;
        opp.OwnerId = null;
        Opportunity upd = new Opportunity(Id = existing.Id);
        for (String f : opp.getPopulatedFieldsAsMap().keySet()) {
            if (f != 'StageName' && f != 'OwnerId' && opp.get(f) != null) upd.put(f, opp.get(f));
        }
        new SystemAccess().updateOpportunity(upd);
        return upd;
    }

    // =====================================================================
    //  Site Visit -> Opportunity (SiteVisitTrigger after insert)
    // =====================================================================

    /**
     * ONE Opportunity per Lead, whatever the number of site visits.
     * First Site Visit of a Lead: its Opportunity is created in the background and
     * owned by the visit owner (the Sales Manager given by the Round Robin). Every later
     * visit is linked to that same Opportunity: an open one as it is; a lost one is
     * RE-OPENED (default stage, lost details cleared, owner = the visit owner, bell to the
     * owner); a booked (won) one stays booked. The Lead keeps its status.
     */
    public static void opportunityForSiteVisits(List<Site_Visit__c> visits, Map<Id, Site_Visit__c> oldMap) {
        // The deal is created (or a lost one re-opened) only when a visit is COMPLETED
        // (Site Visit Setting.Completed_Status__c); a scheduled visit is only linked to an
        // Opportunity that is already open or booked.
        String completed = SiteVisitNotificationService.setting().Completed_Status__c;
        // one deal per Lead + Project: the visit goes to the Opportunity of its own project
        Map<String, Site_Visit__c> visitByKey = new Map<String, Site_Visit__c>();
        Map<String, List<Id>> visitIdsByKey = new Map<String, List<Id>>();
        Set<String> completedKeys = new Set<String>();
        Set<Id> leadIds = new Set<Id>();
        for (Site_Visit__c v : visits) {
            if (v.Lead__c == null || v.Opportunity__c != null) continue;
            Site_Visit__c old = oldMap == null ? null : oldMap.get(v.Id);
            Boolean nowCompleted = String.isNotBlank(completed) && v.Status__c == completed
                && (old == null || old.Status__c != completed);
            if (old != null && !nowCompleted) continue;   // update: only the moment a visit is completed
            String k = dealKey(v.Lead__c, v.Project__c);
            if (!visitByKey.containsKey(k)) { visitByKey.put(k, v); visitIdsByKey.put(k, new List<Id>()); }
            visitIdsByKey.get(k).add(v.Id);
            if (nowCompleted) completedKeys.add(k);
            leadIds.add(v.Lead__c);
        }
        if (visitByKey.isEmpty()) return;

        SystemAccess sa = new SystemAccess();
        List<Opportunity> leadOpps = sa.opportunitiesOf(leadIds);           // one query: all deals of these Leads
        Map<String, Opportunity> current = new Map<String, Opportunity>();   // per Lead + Project
        Map<Id, Opportunity> currentOfLead = new Map<Id, Opportunity>();     // per Lead (any project)
        Map<Id, Integer> dealsOfLead = new Map<Id, Integer>();
        for (Opportunity o : leadOpps) {
            String dk = dealKey(o.Lead__c, o.Project__c);
            Opportunity cur = current.get(dk);
            if (cur == null || (cur.IsClosed && !o.IsClosed)) current.put(dk, o);
            Opportunity cl = currentOfLead.get(o.Lead__c);
            if (cl == null || (cl.IsClosed && !o.IsClosed)) currentOfLead.put(o.Lead__c, o);
            dealsOfLead.put(o.Lead__c, (dealsOfLead.containsKey(o.Lead__c) ? dealsOfLead.get(o.Lead__c) : 0) + 1);
        }
        // project names only when a customer starts a deal in a further project
        Map<Id, String> projectName = new Map<Id, String>();
        Set<Id> projectIds = new Set<Id>();
        for (Site_Visit__c v : visitByKey.values()) {
            if (v.Project__c != null && dealsOfLead.containsKey(v.Lead__c)
                    && !current.containsKey(dealKey(v.Lead__c, v.Project__c))) projectIds.add(v.Project__c);
        }
        if (!projectIds.isEmpty()) for (Project__c pr : [SELECT Id, Name FROM Project__c WHERE Id IN :projectIds]) projectName.put(pr.Id, pr.Name);
        List<Opportunity> toCreate = new List<Opportunity>();
        Map<Id, Id> linkToExisting = new Map<Id, Id>();   // visit -> Opportunity
        List<Opportunity> toReopen = new List<Opportunity>();
        for (String k : visitByKey.keySet()) {
            Site_Visit__c visit = visitByKey.get(k);
            Id leadId = visit.Lead__c;
            // a visit without a project keeps the old rule: the Lead's current Opportunity
            Opportunity o = visit.Project__c == null ? currentOfLead.get(leadId) : current.get(k);
            Id owner = visit.OwnerId;
            String state = stateOf(o);
            // no deal yet / lost deal: wait until a visit is completed
            if ((state == STATE_NONE || state == STATE_LOST) && !completedKeys.contains(k)) continue;
            if (state == STATE_LOST) {
                // the Lead's one Opportunity comes back for this visit
                Opportunity r = new Opportunity(Id = o.Id, StageName = defaultPicklistValue(Opportunity.StageName),
                    CloseDate = Date.today().addDays(Integer.valueOf(System.Label.Opportunity_Default_Close_Days)),
                    Lost_Unqualified_Reason__c = null, Lost_Reason__c = null, Closed_Won_Lost_Date__c = null);
                if (owner != null && owner.getSObjectType() == User.SObjectType) r.OwnerId = owner;
                toReopen.add(r);
                for (Id vId : visitIdsByKey.get(k)) linkToExisting.put(vId, o.Id);
            } else if (state == STATE_NONE) {
                Opportunity n = opportunityFromLead(leadId);
                n.Lead__c = leadId;
                // the deal is for the visit's project (Opportunity requires one)
                if (visit.Project__c != null) n.put('Project__c', visit.Project__c);
                // a second project of the same customer: the project in the name tells the deals apart
                if (dealsOfLead.containsKey(leadId) && visit.Project__c != null && projectName.containsKey(visit.Project__c)) {
                    n.Name = (n.Name + ' - ' + projectName.get(visit.Project__c)).abbreviate(120);
                }
                if (owner != null && owner.getSObjectType() == User.SObjectType) n.OwnerId = owner;
                toCreate.add(n);
            } else {
                // open, or booked (won): link only
                for (Id vId : visitIdsByKey.get(k)) linkToExisting.put(vId, o.Id);
            }
        }

        // Lead keeps its status: the Opportunity -> Lead status sync is held back.
        reopeningFromService = true;
        try {
            if (!toCreate.isEmpty()) sa.insertOpportunities(toCreate);   // OpportunityTrigger links the visits
            for (Opportunity r : toReopen) sa.updateOpportunity(r);
            if (!linkToExisting.isEmpty()) {
                sa.linkVisitIds(linkToExisting);
                sa.recountVisits(new Set<Id>(linkToExisting.values()));
            }
        } finally {
            reopeningFromService = false;
        }
        for (Opportunity r : toReopen) notifyReopened(r.Id);
    }

    // =====================================================================
    //  Booked customer enquires again (LeadEnquiryService)
    // =====================================================================

    /**
     * A booked customer's new enquiry reopens the Lead: its booked (won) Opportunity goes back
     * to the default stage - the same rule as a lost deal that is re-opened (Stage = default,
     * Close Date = today + Opportunity_Default_Close_Days, Closed Won/Lost Date cleared).
     * The owner is kept. Bookings, Quotes, Receipts and Units are not touched.
     * Called BEFORE the Lead update, so guardQualifiedStatus lets Booked -> New through; the
     * Opportunity -> Lead status sync is held back (the enquiry sets the Lead status itself).
     */
    public static void resetBookedOpportunities(List<Opportunity> opps) {
        if (opps == null || opps.isEmpty()) return;
        String stage = defaultPicklistValue(Opportunity.StageName);
        Date closeDate = Date.today().addDays(Integer.valueOf(System.Label.Opportunity_Default_Close_Days));
        Map<Id, Opportunity> resets = new Map<Id, Opportunity>();
        for (Opportunity o : opps) {
            if (o == null || o.Id == null) continue;
            resets.put(o.Id, new Opportunity(Id = o.Id, StageName = stage, CloseDate = closeDate,
                Closed_Won_Lost_Date__c = null));
            if (o.Lead__c != null) reopenedFromBooking.add(o.Lead__c);
        }
        if (resets.isEmpty()) return;
        reopeningFromService = true;
        try {
            new SystemAccess().updateOpportunities(resets.values());
        } finally {
            reopeningFromService = false;
        }
    }

    /**
     * A reopened booked customer (Lead.Reopened_From_Booking_On__c filled) waits for a NEW site
     * visit. When a visit is completed now (saved as Completed, or its status changes to
     * Site Visit Setting.Completed_Status__c) the field is cleared: repeat enquiries go to the
     * Opportunity owner again. Visits completed earlier never clear it.
     * SiteVisitTrigger after insert / after update - before the after-save visit flows.
     */
    public static void resumeAfterNewVisit(List<Site_Visit__c> visits, Map<Id, Site_Visit__c> oldMap) {
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        String completed = s == null ? null : s.Completed_Status__c;
        if (String.isBlank(completed)) return;
        Set<Id> leadIds = new Set<Id>();
        for (Site_Visit__c v : visits) {
            if (v.Lead__c == null || v.Status__c != completed) continue;
            Site_Visit__c old = oldMap == null ? null : oldMap.get(v.Id);
            if (old != null && old.Status__c == completed) continue;   // already completed before
            leadIds.add(v.Lead__c);
        }
        if (leadIds.isEmpty()) return;
        List<Lead> resumed = new List<Lead>();
        for (Lead l : [SELECT Id FROM Lead WHERE Id IN :leadIds AND Reopened_From_Booking_On__c != null
                       WITH SYSTEM_MODE]) {
            resumed.add(new Lead(Id = l.Id, Reopened_From_Booking_On__c = null));
        }
        if (resumed.isEmpty()) return;
        List<Database.SaveResult> results = new SystemAccess().updateLeads(resumed);
        List<String> errors = new List<String>();
        for (Integer i = 0; i < results.size(); i++) {
            if (!results[i].isSuccess()) errors.add(resumed[i].Id + ': ' + results[i].getErrors()[0].getMessage());
        }
        if (!errors.isEmpty()) {
            insert new Integration_Log__c(Apex_Class__c = 'LeadOpportunityService', Status_Code__c = 'WARN',
                Error_Message__c = ('Reopened from Booking not cleared after a new visit: '
                    + String.join(errors, '; ')).abbreviate(32000));
        }
    }

    /** New Opportunity pre-filled from the Lead (same values as the qualify window). */
    @TestVisible
    private static Opportunity opportunityFromLead(Id leadId) {
        String json = JSON.serialize(prefill(leadId));
        // created by the system for the visit owner: the user's create access does not apply
        // (a Sales Manager completing the visit has no Create on Opportunity)
        Opportunity opp = buildOpportunity(json, false, false);
        copyMappedFieldsNotInForm(opp, leadId, json, false);
        if (opp.StageName == null) opp.StageName = defaultPicklistValue(Opportunity.StageName);
        if (opp.CloseDate == null) {
            opp.CloseDate = Date.today().addDays(Integer.valueOf(System.Label.Opportunity_Default_Close_Days));
        }
        return opp;
    }

    /**
     * Re-opens the Lead's lost Opportunity with the window values: Lead details
     * refreshed, Stage = default, lost details cleared, owner from reopenOwner().
     * System update (a Sales Co-ordinator usually cannot edit the Sales Manager's
     * Opportunity); only fields the user may update are taken from the form.
     */
    private static Opportunity reopenOpportunity(Opportunity existing, Id leadId, String fieldsJson) {
        Opportunity opp = buildOpportunity(fieldsJson, true);
        copyMappedFieldsNotInForm(opp, leadId, fieldsJson, true);
        opp.Id = existing.Id;
        if (opp.StageName == null || stageIsClosed(opp.StageName)) {
            opp.StageName = defaultPicklistValue(Opportunity.StageName);
        }
        if (opp.CloseDate == null) {
            opp.CloseDate = Date.today().addDays(Integer.valueOf(System.Label.Opportunity_Default_Close_Days));
        }
        opp.Lost_Unqualified_Reason__c = null;
        opp.Lost_Reason__c = null;
        opp.Closed_Won_Lost_Date__c = null;
        Id newOwner = reopenOwner(existing);
        if (newOwner != null) opp.OwnerId = newOwner;

        reopeningFromService = true;
        try {
            new SystemAccess().updateOpportunity(opp);
            new SystemAccess().linkVisits(new Map<Id, Id>{ leadId => opp.Id });
            new SystemAccess().recountVisits(new Set<Id>{ opp.Id });
        } finally {
            reopeningFromService = false;
        }
        return opp;
    }

    /**
     * Owner of a re-opened Opportunity: the Lead's current Sales Manager (a re-opened
     * Lead gets a new one at its next site visit, RoundRobinService). Null = unchanged.
     */
    @TestVisible
    private static Id reopenOwner(Opportunity existing) {
        Id manager = RoundRobinService.opportunityOwner(existing.Lead__c);
        return manager != existing.OwnerId ? manager : null;
    }

    private static Map<String, Boolean> closedByStage;

    /** IsClosed of a stage value (OpportunityStage, cached per transaction). */
    private static Boolean stageIsClosed(String stage) {
        if (closedByStage == null) {
            closedByStage = new Map<String, Boolean>();
            for (OpportunityStage s : [SELECT ApiName, IsClosed FROM OpportunityStage]) {
                closedByStage.put(s.ApiName, s.IsClosed);
            }
        }
        return stage != null && closedByStage.get(stage) == true;
    }

    /** Bell "Opportunity Re-Opened - {name}" to the Opportunity owner. */
    private static void notifyReopened(Id oppId) {
        try {
            List<CustomNotificationType> types = [
                SELECT Id FROM CustomNotificationType WHERE DeveloperName = 'Lead_Notification' LIMIT 1
            ];
            Opportunity o = new SystemAccess().opportunityForNotice(oppId);
            if (types.isEmpty() || o == null || !o.Owner.IsActive) return;
            List<String> details = new List<String>{ 'Stage: ' + o.StageName };
            if (o.Project__c != null) details.add('Project: ' + o.Project__r.Name);
            Messaging.CustomNotification n = new Messaging.CustomNotification();
            n.setNotificationTypeId(types[0].Id);
            n.setTargetId(o.Id);
            n.setTitle(('Opportunity Re-Opened – ' + o.Name).abbreviate(250));
            n.setBody(('The customer has been qualified again. ' + String.join(details, '. ') + '.').abbreviate(750));
            n.send(new Set<String>{ o.OwnerId });
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'Opportunity Re-Opened notification failed: ' + e.getMessage());
        }
    }

    /**
     * Bell "New Opportunity Assigned - {name}" to the owner of a deal qualified from a call
     * (qualifyFromCall). Not sent to the caller themself or an inactive owner; never fails the save.
     */
    private static void notifyAssigned(Id oppId, String response) {
        try {
            List<CustomNotificationType> types = [
                SELECT Id FROM CustomNotificationType WHERE DeveloperName = 'Lead_Notification' LIMIT 1
            ];
            Opportunity o = new SystemAccess().opportunityForNotice(oppId);
            if (types.isEmpty() || o == null || !o.Owner.IsActive || o.OwnerId == UserInfo.getUserId()) return;
            Messaging.CustomNotification n = new Messaging.CustomNotification();
            n.setNotificationTypeId(types[0].Id);
            n.setTargetId(o.Id);
            n.setTitle(String.format(System.Label.Opportunity_Assigned_Title, new List<Object>{ o.Name }).abbreviate(250));
            n.setBody(String.format(System.Label.Opportunity_Assigned_Body, new List<Object>{
                o.Owner.Name, o.Name, String.isBlank(response) ? '-' : response, UserInfo.getName(),
                o.Project__c != null ? o.Project__r.Name : '-', o.StageName }).abbreviate(750));
            n.send(new Set<String>{ o.OwnerId });
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'New Opportunity Assigned notification failed: ' + e.getMessage());
        }
    }

    private static WindowField windowField(String objectApiName, String name, Object value, Boolean readOnly) {
        WindowField f = new WindowField();
        f.objectApiName = objectApiName;
        f.name = name;
        f.value = value;
        f.readOnly = readOnly;
        return f;
    }

    /** Lead Id (auto number) for the window header, if the user may read it. */
    private static String leadNumber(Id leadId) {
        List<Lead> leads = [SELECT Lead_Id__c FROM Lead WHERE Id = :leadId];
        if (leads.isEmpty()) return null;
        Lead l = (Lead) Security.stripInaccessible(AccessType.READABLE, leads).getRecords()[0];
        return l.isSet('Lead_Id__c') ? l.Lead_Id__c : null;
    }

    /**
     * Custom-Metadata-mapped fields that are not in the window (for example
     * Phone__c from the Primary Phone) are copied from the Lead on Save.
     */
    private static void copyMappedFieldsNotInForm(Opportunity opp, Id leadId, String fieldsJson, Boolean forUpdate) {
        Set<String> inForm = new Set<String>();
        if (String.isNotBlank(fieldsJson)) {
            for (String name : ((Map<String, Object>) JSON.deserializeUntyped(fieldsJson)).keySet()) {
                inForm.add(name.toLowerCase());
            }
        }
        Map<String, Schema.SObjectField> oppFields = Schema.SObjectType.Opportunity.fields.getMap();
        Map<String, Object> values = prefill(leadId);
        for (Lead_Opportunity_Field_Map__mdt row : Lead_Opportunity_Field_Map__mdt.getAll().values()) {
            if (!row.Active__c) continue;
            Schema.SObjectField field = oppFields.get(row.Opportunity_Field__c.toLowerCase());
            if (field == null || inForm.contains(row.Opportunity_Field__c.toLowerCase())) continue;
            Schema.DescribeFieldResult d = field.getDescribe();
            Object value = values.get(d.getName());
            Boolean allowed = forUpdate ? d.isUpdateable() : d.isCreateable();
            if (value != null && allowed) opp.put(d.getName(), value);
        }
    }

    /** Pre-filled Opportunity values (Opportunity API name -> value). */
    @TestVisible
    private static Map<String, Object> prefill(Id leadId) {
        Map<String, Schema.SObjectField> oppFields = Schema.SObjectType.Opportunity.fields.getMap();
        Map<String, Schema.SObjectField> leadFields = Schema.SObjectType.Lead.fields.getMap();

        // Mapping rows whose fields exist on both objects
        List<Lead_Opportunity_Field_Map__mdt> rows = new List<Lead_Opportunity_Field_Map__mdt>();
        Set<String> leadSelect = new Set<String>{ 'Id', 'Salutation', 'FirstName', 'LastName' };
        for (Lead_Opportunity_Field_Map__mdt row : Lead_Opportunity_Field_Map__mdt.getAll().values()) {
            if (!row.Active__c) continue;
            if (!leadFields.containsKey(row.Lead_Field__c.toLowerCase())
                    || !oppFields.containsKey(row.Opportunity_Field__c.toLowerCase())) continue;
            rows.add(row);
            leadSelect.add(row.Lead_Field__c);
        }

        Lead l = (Lead) Database.query(
            'SELECT ' + String.join(new List<String>(leadSelect), ', ') + ' FROM Lead WHERE Id = :leadId'
        );
        // Only values the user may read
        l = (Lead) Security.stripInaccessible(AccessType.READABLE, new List<Lead>{ l }).getRecords()[0];

        Map<String, Object> values = new Map<String, Object>();
        values.put('Name', customerName(l));
        for (Lead_Opportunity_Field_Map__mdt row : rows) {
            Object v = l.isSet(row.Lead_Field__c) ? l.get(row.Lead_Field__c) : null;
            if (v != null && isValidValue(oppFields.get(row.Opportunity_Field__c.toLowerCase()), v)) {
                values.put(oppFields.get(row.Opportunity_Field__c.toLowerCase()).getDescribe().getName(), v);
            }
        }

        String stage = defaultPicklistValue(Opportunity.StageName);
        if (stage != null) values.put('StageName', stage);

        Integer days = Integer.valueOf(System.Label.Opportunity_Default_Close_Days);
        values.put('CloseDate', String.valueOf(Date.today().addDays(days)));

        // Expected closure agreed at the last completed visit
        for (Site_Visit__c v : [
            SELECT Expected_Closure__c FROM Site_Visit__c
            WHERE Lead__c = :leadId AND Expected_Closure__c != null AND Completed_Date_Time__c != null
            WITH SYSTEM_MODE
            ORDER BY Completed_Date_Time__c DESC LIMIT 1
        ]) {
            if (isValidValue(Opportunity.Expected_Closure_Time__c, v.Expected_Closure__c)) {
                values.put('Expected_Closure_Time__c', v.Expected_Closure__c);
            }
        }
        return values;
    }

    /** Salutation + First Name + Last Name, blanks skipped. */
    @TestVisible
    private static String customerName(Lead l) {
        List<String> parts = new List<String>();
        for (String field : new List<String>{ 'Salutation', 'FirstName', 'LastName' }) {
            Object v = l.isSet(field) ? l.get(field) : null;
            if (v != null && String.isNotBlank(String.valueOf(v))) parts.add(String.valueOf(v).trim());
        }
        return String.join(parts, ' ');
    }

    /** Picklist targets only accept their active values; other types accept anything. */
    private static Boolean isValidValue(Schema.SObjectField field, Object value) {
        Schema.DescribeFieldResult d = field.getDescribe();
        Schema.DisplayType t = d.getType();
        if (t != Schema.DisplayType.PICKLIST && t != Schema.DisplayType.MULTIPICKLIST) return true;
        String text = String.valueOf(value);
        for (Schema.PicklistEntry e : d.getPicklistValues()) {
            if (e.isActive() && e.getValue() == text) return true;
        }
        return false;
    }

    @TestVisible
    private static String defaultStageForTest() {
        return defaultPicklistValue(Opportunity.StageName);
    }

    private static String defaultPicklistValue(Schema.SObjectField field) {
        String first;
        for (Schema.PicklistEntry e : field.getDescribe().getPicklistValues()) {
            if (!e.isActive()) continue;
            if (e.isDefaultValue()) return e.getValue();
            if (first == null) first = e.getValue();
        }
        return first;
    }

    /** Opportunity from the form values (createable / updateable fields only, typed). */
    @TestVisible
    private static Opportunity buildOpportunity(String fieldsJson) {
        return buildOpportunity(fieldsJson, false);
    }

    private static Opportunity buildOpportunity(String fieldsJson, Boolean forUpdate) {
        return buildOpportunity(fieldsJson, forUpdate, true);
    }

    private static Opportunity buildOpportunity(String fieldsJson, Boolean forUpdate, Boolean checkAccess) {
        Opportunity opp = new Opportunity();
        if (String.isBlank(fieldsJson)) return opp;
        Map<String, Object> values = (Map<String, Object>) JSON.deserializeUntyped(fieldsJson);
        Map<String, Schema.SObjectField> fieldMap = Schema.SObjectType.Opportunity.fields.getMap();
        for (String name : values.keySet()) {
            Schema.SObjectField field = fieldMap.get(name.toLowerCase());
            Object value = values.get(name);
            if (field == null || value == null || String.isBlank(String.valueOf(value))) continue;
            Schema.DescribeFieldResult d = field.getDescribe();
            if (checkAccess && (forUpdate ? !d.isUpdateable() : !d.isCreateable())) continue;
            if (d.isCalculated() || d.isAutoNumber()) continue;
            String text = String.valueOf(value);
            switch on d.getType() {
                when BOOLEAN { opp.put(d.getName(), Boolean.valueOf(text)); }
                when DOUBLE, CURRENCY, PERCENT, INTEGER, LONG { opp.put(d.getName(), Decimal.valueOf(text)); }
                when DATE { opp.put(d.getName(), Date.valueOf(text)); }
                when DATETIME { opp.put(d.getName(), (Datetime) JSON.deserialize('"' + text + '"', Datetime.class)); }
                when REFERENCE { opp.put(d.getName(), Id.valueOf(text)); }
                when else { opp.put(d.getName(), text); }
            }
        }
        return opp;
    }

    /**
     * OpportunityTrigger (after insert): the Lead's site visits that have no
     * Opportunity yet now belong to the new Opportunity, so revisits and the
     * visit counts (flow on Opportunity create) continue on the deal.
     */
    public static void linkSiteVisits(List<Opportunity> opps) {
        Map<String, Id> oppByKey = new Map<String, Id>();
        for (Opportunity o : opps) {
            String k = dealKey(o.Lead__c, o.Project__c);
            if (o.Lead__c != null && !oppByKey.containsKey(k)) oppByKey.put(k, o.Id);
        }
        if (!oppByKey.isEmpty()) new SystemAccess().linkVisitsByDeal(oppByKey);
    }

    /**
     * Sees all records regardless of the user's sharing: the duplicate check
     * must find Opportunities owned by others, and site visits are usually
     * owned by Sales Managers.
     */
    private without sharing class SystemAccess {
        /** Open Opportunity of the Lead if any, else the latest one. */
        Opportunity currentOpportunity(Id leadId, Boolean lock) {
            // FOR UPDATE does not allow ORDER BY: lock first, then read in order
            // (the rows stay locked for the rest of the transaction).
            if (lock) {
                List<Opportunity> locked = [SELECT Id FROM Opportunity WHERE Lead__c = :leadId FOR UPDATE];
            }
            List<Opportunity> opps = [
                SELECT Id, Name, IsClosed, IsWon, OwnerId, StageName, Lead__c FROM Opportunity
                WHERE Lead__c = :leadId ORDER BY CreatedDate DESC
            ];
            return pick(opps).get(leadId);
        }

        Map<Id, Opportunity> currentOpportunities(Set<Id> leadIds) {
            return pick([
                SELECT Id, Name, IsClosed, IsWon, OwnerId, Owner.IsActive, StageName, Lead__c
                FROM Opportunity WHERE Lead__c IN :leadIds ORDER BY CreatedDate DESC
            ]);
        }

        List<Opportunity> opportunitiesOf(Set<Id> leadIds) {
            return [SELECT Id, Name, IsClosed, IsWon, OwnerId, Owner.IsActive, StageName, Lead__c, Project__c, CreatedDate
                    FROM Opportunity WHERE Lead__c IN :leadIds ORDER BY CreatedDate DESC];
        }

        /** Per Lead + Project: the open Opportunity, else the latest. */
        Map<String, Opportunity> currentByDeal(Set<Id> leadIds) {
            Map<String, Opportunity> result = new Map<String, Opportunity>();
            for (Opportunity o : opportunitiesOf(leadIds)) {
                String k = dealKey(o.Lead__c, o.Project__c);
                Opportunity cur = result.get(k);
                if (cur == null || (cur.IsClosed && !o.IsClosed)) result.put(k, o);
            }
            return result;
        }

        /** Per Lead + Project: the open Opportunity (oldest first). */
        Map<String, Opportunity> openByDeal(Set<Id> leadIds) {
            Map<String, Opportunity> result = new Map<String, Opportunity>();
            for (Opportunity o : [SELECT Id, Name, Lead__c, Project__c FROM Opportunity
                                  WHERE Lead__c IN :leadIds AND IsClosed = false ORDER BY CreatedDate]) {
                String k = dealKey(o.Lead__c, o.Project__c);
                if (!result.containsKey(k)) result.put(k, o);
            }
            return result;
        }

        /** Number of Opportunities each Lead already has (any project, any state). */
        Map<Id, Integer> dealCount(Set<Id> leadIds) {
            Map<Id, Integer> result = new Map<Id, Integer>();
            for (AggregateResult ar : [SELECT Lead__c l, COUNT(Id) n FROM Opportunity WHERE Lead__c IN :leadIds GROUP BY Lead__c]) {
                result.put((Id) ar.get('l'), (Integer) ar.get('n'));
            }
            return result;
        }

        Map<Id, Opportunity> openOpportunities(Set<Id> leadIds) {
            Map<Id, Opportunity> result = new Map<Id, Opportunity>();
            for (Opportunity o : [SELECT Id, Name, Lead__c FROM Opportunity
                                  WHERE Lead__c IN :leadIds AND IsClosed = false ORDER BY CreatedDate]) {
                if (!result.containsKey(o.Lead__c)) result.put(o.Lead__c, o);
            }
            return result;
        }

        /** Per Lead: the first open Opportunity, else the latest (list sorted newest first). */
        private Map<Id, Opportunity> pick(List<Opportunity> opps) {
            Map<Id, Opportunity> result = new Map<Id, Opportunity>();
            for (Opportunity o : opps) {
                Opportunity current = result.get(o.Lead__c);
                if (current == null || (current.IsClosed && !o.IsClosed)) result.put(o.Lead__c, o);
            }
            return result;
        }

        Opportunity opportunityFields(Id oppId, Set<String> paths) {
            return Database.query('SELECT ' + String.join(new List<String>(paths), ', ')
                + ' FROM Opportunity WHERE Id = :oppId');
        }

        Opportunity opportunityForNotice(Id oppId) {
            List<Opportunity> opps = [SELECT Id, Name, OwnerId, Owner.IsActive, Owner.Name, StageName, Project__c, Project__r.Name
                                      FROM Opportunity WHERE Id = :oppId];
            return opps.isEmpty() ? null : opps[0];
        }

        void updateOpportunity(Opportunity opp) {
            update opp;
        }

        /** All or none (a booked customer's enquiry rolls back if its Opportunity cannot be reset). */
        void updateOpportunities(List<Opportunity> opps) {
            update opps;
        }

        /** Partial insert: a visit is never blocked by its Opportunity; failures are logged. */
        void insertOpportunities(List<Opportunity> opps) {
            List<String> errors = new List<String>();
            List<Database.SaveResult> results = Database.insert(opps, false);
            for (Integer i = 0; i < results.size(); i++) {
                if (!results[i].isSuccess()) {
                    errors.add(opps[i].Lead__c + ': ' + results[i].getErrors()[0].getMessage());
                }
            }
            if (!errors.isEmpty()) {
                insert new Integration_Log__c(Apex_Class__c = 'LeadOpportunityService', Status_Code__c = 'WARN',
                    Error_Message__c = ('Site visit Opportunity not created: ' + String.join(errors, '; ')).abbreviate(32000));
            }
        }

        List<Database.SaveResult> updateLeads(List<Lead> leads) {
            return Database.update(leads, false);
        }

        /** Total Visits / Total Revisits of each Opportunity from its linked visits. */
        void recountVisits(Set<Id> oppIds) {
            Map<Id, Opportunity> updates = new Map<Id, Opportunity>();
            for (Id oppId : oppIds) {
                updates.put(oppId, new Opportunity(Id = oppId, Total_Visits__c = 0, Total_Revisits__c = 0));
            }
            for (AggregateResult ar : [
                SELECT Opportunity__c opp, Visit_Type__c vt, COUNT(Id) n FROM Site_Visit__c
                WHERE Opportunity__c IN :oppIds GROUP BY Opportunity__c, Visit_Type__c
            ]) {
                Opportunity o = updates.get((Id) ar.get('opp'));
                Integer n = (Integer) ar.get('n');
                o.Total_Visits__c += n;
                if ((String) ar.get('vt') == VISIT_TYPE_REVISIT) o.Total_Revisits__c += n;
            }
            update updates.values();
        }

        /** These visits -> their Opportunity. */
        void linkVisitIds(Map<Id, Id> oppByVisit) {
            List<Site_Visit__c> visits = new List<Site_Visit__c>();
            for (Id vId : oppByVisit.keySet()) visits.add(new Site_Visit__c(Id = vId, Opportunity__c = oppByVisit.get(vId)));
            if (!visits.isEmpty()) update visits;
        }

        /** Not-yet-linked visits of the Lead for the Opportunity's project (no project: any). */
        void linkVisitsByDeal(Map<String, Id> oppByKey) {
            Set<Id> leadIds = new Set<Id>();
            for (String k : oppByKey.keySet()) leadIds.add((Id) k.substringBefore('|'));
            List<Site_Visit__c> updates = new List<Site_Visit__c>();
            for (Site_Visit__c v : [SELECT Id, Lead__c, Project__c FROM Site_Visit__c
                                    WHERE Lead__c IN :leadIds AND Opportunity__c = null]) {
                Id opp = oppByKey.get(dealKey(v.Lead__c, v.Project__c));
                if (opp == null) opp = oppByKey.get(dealKey(v.Lead__c, null));
                if (opp != null) updates.add(new Site_Visit__c(Id = v.Id, Opportunity__c = opp));
            }
            if (!updates.isEmpty()) update updates;
        }

        void linkVisits(Map<Id, Id> oppByLead) {
            List<Site_Visit__c> visits = [
                SELECT Id, Lead__c FROM Site_Visit__c
                WHERE Lead__c IN :oppByLead.keySet() AND Opportunity__c = null
            ];
            for (Site_Visit__c v : visits) v.Opportunity__c = oppByLead.get(v.Lead__c);
            if (!visits.isEmpty()) update visits;
        }
    }

    private static AuraHandledException auraError(String message) { return auraError(message, null); }

    /** With a field, the message is {"field":..,"message":..} so the window shows it under that field. */
    @TestVisible
    private static AuraHandledException auraError(String message, String field) {
        String body = String.isBlank(field) ? message
            : JSON.serialize(new Map<String, String>{ 'field' => field, 'message' => message });
        AuraHandledException e = new AuraHandledException(body);
        e.setMessage(body);
        return e;
    }

    /** Field named by a validation rule / field error on save, else null. */
    @TestVisible
    private static String dmlField(Exception e) {
        if (!(e instanceof DmlException)) return null;
        List<String> names = ((DmlException) e).getDmlFieldNames(0);
        return names == null || names.isEmpty() ? null : names[0];
    }
}