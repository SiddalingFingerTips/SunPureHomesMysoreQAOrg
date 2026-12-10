/**
 * RoundRobinService
 * -----------------
 * Owner assignment from the Round Robin object (Round_Robin__c + Round_Robin_Member__c).
 * Two common pools, one active Round Robin per User Type:
 *   Sales Coordinator - Lead Owner (= Lead.Sales_Coordinator__c) for every new Lead and
 *                       for a Re-Opened Lead.
 *   Sales Manager     - owner of the FIRST Site Visit of a Lead, stored on
 *                       Lead.Sales_Manager__c; every later visit of the Lead and its
 *                       Opportunity go to the same Sales Manager.
 *
 * Availability (BRD 4.1, both pools): members on Leave (Round_Robin_Member__c.Working__c,
 * Home page toggle; blank = Working) are never eligible. Among the Working members the
 * Available ones (User.Available__c) are preferred; when every Working member is Offline the
 * rotation continues over the Working members. If nobody is Working (all on Leave / inactive):
 * a Lead goes to the fallback admin user (UserAvailabilityService.fallbackAdmin), else to the
 * unassigned bucket queue (fallbackQueue), and the CRM Admin group gets a bell; a Site Visit /
 * Opportunity keeps its owner.
 *
 * Rotation: active members of active users; the one with the oldest Last Assigned On
 * (blank first, then Name) goes next. Members are locked FOR UPDATE, so simultaneous
 * Leads get different users. No pool / no active member: the record keeps its owner
 * and a WARN row is written to Integration_Log__c - nothing is lost.
 *
 * Reassignment by an admin is kept in step (syncFromLead / syncFromOpportunity /
 * syncFromSiteVisit):
 *   Lead Owner <-> Lead Sales Coordinator, Re-Enquiries and open Site Visits follow;
 *   Lead Sales Manager / open Opportunity Owner / open Site Visit Owner -> the Lead's
 *   Sales Manager, its open Site Visits and its open Opportunity follow.
 * "Open" Site Visit = not completed and not cancelled (completed / cancelled visits
 * keep their owner as history).
 */
public without sharing class RoundRobinService {

    /** User Type picklist values of Round_Robin__c. */
    public static final String SALES_COORDINATOR = 'Sales Coordinator';
    public static final String SALES_MANAGER     = 'Sales Manager';

    /** Set while this service updates related records, so the sync does not loop. */
    private static Boolean syncing = false;

    /**
     * GRE walk-in (GreReceptionService): set while the GRE registers a lead whose Owner is the
     * Sales Manager chosen by the GRE (manual or nextSalesManager()). assignLeads then keeps
     * that user-owner and does not use a Sales Co-ordinator turn (D-5, D-20).
     */
    public static Boolean keepPresetOwner = false;

    // =====================================================================
    //  Lead (LeadTrigger)
    // =====================================================================

    /**
     * Before insert: every new Lead gets the next Sales Coordinator as Owner and
     * Sales Coordinator. Flagged duplicates (Is_Duplicate__c, merged later into the
     * primary Lead by LeadEnquiryService) keep the primary's owner and use no turn.
     * The Sales Manager is NOT set here (first Site Visit).
     */
    public static void assignLeads(List<Lead> leads) {
        List<Lead> toAssign = new List<Lead>();
        for (Lead l : leads) {
            if (l.Is_Duplicate__c == true) continue;
            if (keepPresetOwner && isUser(l.OwnerId)) continue;   // GRE walk-in: Sales Manager already chosen
            if (SalesCreditService.keepsManagerOwner(l)) continue;  // on-site Sales Manager walk-in (credit C-1)
            toAssign.add(l);
        }
        if (toAssign.isEmpty()) return;

        List<Set<Id>> excludes = new List<Set<Id>>();
        for (Lead l : toAssign) excludes.add(new Set<Id>());
        List<Id> users = nextUsers(SALES_COORDINATOR, excludes);
        for (Integer i = 0; i < toAssign.size(); i++) {
            Lead l = toAssign[i];
            if (users[i] != null) l.OwnerId = users[i];
            if (isUser(l.OwnerId)) l.Sales_Coordinator__c = l.OwnerId;
        }
    }

    /**
     * Re-Opened Lead (LeadEnquiryService): a NEW Sales Coordinator (a different user
     * than the current owner when another active member exists) and the Sales Manager
     * cleared, so its next Site Visit gets a new Sales Manager.
     * previousOwners: Lead Id -> current owner.
     */
    public static void reassignReopened(List<Lead> leads, Map<Id, Id> previousOwners) {
        if (leads.isEmpty()) return;
        List<Set<Id>> excludes = new List<Set<Id>>();
        for (Lead l : leads) {
            Set<Id> ex = new Set<Id>();
            Id previous = previousOwners.get(l.Id);
            if (previous != null) ex.add(previous);
            excludes.add(ex);
        }
        List<Id> users = nextUsers(SALES_COORDINATOR, excludes);
        for (Integer i = 0; i < leads.size(); i++) {
            Lead l = leads[i];
            if (users[i] != null) {
                l.OwnerId = users[i];
                // A queue owner (nobody Available) is not copied into the User lookup.
                l.Sales_Coordinator__c = isUser(users[i]) ? users[i] : null;
            }
            l.Sales_Manager__c = null;
        }
    }

    /**
     * Re-Opened Lead entered by a Sales Coordinator in the New Lead form (LeadEnquiryService):
     * the same result as reassignReopened (Owner + Sales Coordinator set, Sales Manager cleared)
     * but owned by the given user, without a Round Robin turn.
     */
    public static void assignReopenedTo(List<Lead> leads, Id ownerId) {
        if (leads.isEmpty() || !isUser(ownerId)) return;
        for (Lead l : leads) {
            l.OwnerId = ownerId;
            l.Sales_Coordinator__c = ownerId;
            l.Sales_Manager__c = null;
        }
    }

    /** Before update: Lead Owner and Sales Coordinator are always the same user. */
    public static void alignCoordinator(List<Lead> leads, Map<Id, Lead> oldMap) {
        for (Lead l : leads) {
            Lead old = oldMap.get(l.Id);
            Boolean ownerChanged = l.OwnerId != old.OwnerId;
            Boolean coordinatorChanged = l.Sales_Coordinator__c != old.Sales_Coordinator__c;
            if (coordinatorChanged && !ownerChanged && l.Sales_Coordinator__c != null) {
                l.OwnerId = l.Sales_Coordinator__c;            // reassigned through the Sales Coordinator field
            } else if (ownerChanged && isUser(l.OwnerId)) {
                l.Sales_Coordinator__c = l.OwnerId;            // reassigned through the Owner
            }
        }
    }

    /**
     * After update: a new Lead Owner -> its Re-Enquiries and the Sales Coordinator of
     * its open Site Visits; a new Sales Manager -> its open Site Visits and its open
     * Opportunity.
     */
    public static void syncFromLead(List<Lead> leads, Map<Id, Lead> oldMap) {
        if (syncing) return;
        Map<Id, Id> newOwnerByLead = new Map<Id, Id>();
        Map<Id, Id> newManagerByLead = new Map<Id, Id>();
        for (Lead l : leads) {
            Lead old = oldMap.get(l.Id);
            if (l.OwnerId != old.OwnerId && isUser(l.OwnerId)) newOwnerByLead.put(l.Id, l.OwnerId);
            // Reassignment = one manager replaced by another (a first fill / backfill
            // does not move existing records)
            if (l.Sales_Manager__c != old.Sales_Manager__c && l.Sales_Manager__c != null
                    && old.Sales_Manager__c != null) {
                newManagerByLead.put(l.Id, l.Sales_Manager__c);
            }
        }
        if (newOwnerByLead.isEmpty() && newManagerByLead.isEmpty()) return;

        syncing = true;
        try {
            List<SObject> updates = new List<SObject>();
            if (!newOwnerByLead.isEmpty()) {
                for (Re_Enquiry__c re : [SELECT Id, Lead__c, OwnerId FROM Re_Enquiry__c
                                         WHERE Lead__c IN :newOwnerByLead.keySet()]) {
                    Id owner = newOwnerByLead.get(re.Lead__c);
                    if (re.OwnerId != owner) updates.add(new Re_Enquiry__c(Id = re.Id, OwnerId = owner));
                }
            }
            Set<Id> leadIds = new Set<Id>(newOwnerByLead.keySet());
            leadIds.addAll(newManagerByLead.keySet());
            Map<Id, Site_Visit__c> visitUpdates = new Map<Id, Site_Visit__c>();
            for (Site_Visit__c v : openVisits(leadIds, null)) {
                Site_Visit__c u = new Site_Visit__c(Id = v.Id);
                Boolean changed = false;
                Id coordinator = newOwnerByLead.get(v.Lead__c);
                if (coordinator != null && v.Sales_Coordinator__c != coordinator) {
                    u.Sales_Coordinator__c = coordinator;
                    changed = true;
                }
                Id manager = newManagerByLead.get(v.Lead__c);
                if (manager != null && v.OwnerId != manager) {
                    u.OwnerId = manager;
                    changed = true;
                }
                if (changed) visitUpdates.put(u.Id, u);
            }
            updates.addAll(visitUpdates.values());
            if (!newManagerByLead.isEmpty()) {
                for (Opportunity o : [SELECT Id, Lead__c, OwnerId FROM Opportunity
                                      WHERE Lead__c IN :newManagerByLead.keySet() AND IsClosed = false]) {
                    Id manager = newManagerByLead.get(o.Lead__c);
                    if (o.OwnerId != manager) updates.add(new Opportunity(Id = o.Id, OwnerId = manager));
                }
            }
            updateAll(updates);
        } finally {
            syncing = false;
        }
    }

    // =====================================================================
    //  Site Visit (SiteVisitTrigger)
    // =====================================================================

    /**
     * Before insert: Visit Sales Coordinator = the Lead's; Visit Owner =
     *  - the Opportunity Owner for a visit created from the Opportunity;
     *  - else the Lead's Sales Manager (same manager for every visit);
     *  - else (first visit) the creating user when they are an active Sales Manager
     *    member, otherwise the next Sales Manager (skipping the Lead's previous manager
     *    after a re-open). The chosen manager is stored on the Lead.
     */
    public static void assignSiteVisits(List<Site_Visit__c> visits) {
        Set<Id> leadIds = new Set<Id>();
        Set<Id> oppIds = new Set<Id>();
        for (Site_Visit__c v : visits) {
            if (v.Lead__c != null) leadIds.add(v.Lead__c);
            if (v.Opportunity__c != null) oppIds.add(v.Opportunity__c);
        }
        if (leadIds.isEmpty() && oppIds.isEmpty()) return;

        Map<Id, Opportunity> opps = oppIds.isEmpty() ? new Map<Id, Opportunity>() : new Map<Id, Opportunity>(
            [SELECT Id, OwnerId, Owner.IsActive, Lead__c FROM Opportunity WHERE Id IN :oppIds]);
        for (Opportunity o : opps.values()) if (o.Lead__c != null) leadIds.add(o.Lead__c);
        Map<Id, Lead> leads = leadIds.isEmpty() ? new Map<Id, Lead>() : new Map<Id, Lead>(
            [SELECT Id, OwnerId, Lead_Type__c, Sales_Coordinator__c, Sales_Manager__c, Sales_Manager__r.IsActive
             FROM Lead WHERE Id IN :leadIds]);

        // Lead -> manager decided in this save (one manager per Lead)
        Map<Id, Id> managerByLead = new Map<Id, Id>();
        Map<Id, Id> storeOnLead = new Map<Id, Id>();
        List<Id> needManager = new List<Id>();
        Id creator = UserInfo.getUserId();
        Boolean creatorIsManager = isActiveMember(SALES_MANAGER, creator);

        for (Site_Visit__c v : visits) {
            Opportunity o = v.Opportunity__c != null ? opps.get(v.Opportunity__c) : null;
            Id leadId = v.Lead__c != null ? v.Lead__c : (o != null ? o.Lead__c : null);
            Lead l = leadId != null ? leads.get(leadId) : null;
            if (l != null) {
                Id coordinator = l.Sales_Coordinator__c != null ? l.Sales_Coordinator__c
                               : (isUser(l.OwnerId) ? l.OwnerId : null);
                if (coordinator != null) v.Sales_Coordinator__c = coordinator;
            }

            if (o != null && o.Owner.IsActive) {
                v.OwnerId = o.OwnerId;
                if (l != null && l.Sales_Manager__c == null && !managerByLead.containsKey(l.Id)) {
                    managerByLead.put(l.Id, o.OwnerId);
                    storeOnLead.put(l.Id, o.OwnerId);
                }
                continue;
            }
            if (l == null) continue;
            if (managerByLead.containsKey(l.Id)) continue;          // decided by an earlier visit of this save
            if (l.Sales_Manager__c != null && l.Sales_Manager__r.IsActive) {
                managerByLead.put(l.Id, l.Sales_Manager__c);
            } else if (creatorIsManager) {
                managerByLead.put(l.Id, creator);
                storeOnLead.put(l.Id, creator);
            } else {
                managerByLead.put(l.Id, null);
                needManager.add(l.Id);
            }
        }

        if (!needManager.isEmpty()) {
            // Older Leads (visits from before the Round Robin object, no Sales Manager
            // stored): keep the manager of their latest open visit. A Re-Opened Lead
            // (manager cleared on purpose) gets a new one.
            Map<Id, Id> legacy = latestVisitManager(new Set<Id>(needManager), leads);
            List<Id> stillNeed = new List<Id>();
            for (Id leadId : needManager) {
                if (legacy.containsKey(leadId)) {
                    managerByLead.put(leadId, legacy.get(leadId));
                    storeOnLead.put(leadId, legacy.get(leadId));
                } else {
                    stillNeed.add(leadId);
                }
            }
            needManager = stillNeed;
        }
        if (!needManager.isEmpty()) {
            Map<Id, Set<Id>> previous = previousManagers(new Set<Id>(needManager));
            List<Set<Id>> excludes = new List<Set<Id>>();
            for (Id leadId : needManager) {
                excludes.add(previous.containsKey(leadId) ? previous.get(leadId) : new Set<Id>());
            }
            List<Id> users = nextUsers(SALES_MANAGER, excludes);
            for (Integer i = 0; i < needManager.size(); i++) {
                if (users[i] == null) continue;                     // no pool: the visit keeps its owner
                managerByLead.put(needManager[i], users[i]);
                // A queue owner (nobody Available) is not stored as the Lead's Sales Manager.
                if (isUser(users[i])) storeOnLead.put(needManager[i], users[i]);
            }
        }

        for (Site_Visit__c v : visits) {
            if (v.Opportunity__c != null && opps.containsKey(v.Opportunity__c)
                    && opps.get(v.Opportunity__c).Owner.IsActive) continue;
            Opportunity o = v.Opportunity__c != null ? opps.get(v.Opportunity__c) : null;
            Id leadId = v.Lead__c != null ? v.Lead__c : (o != null ? o.Lead__c : null);
            Id manager = leadId != null ? managerByLead.get(leadId) : null;
            if (manager != null) v.OwnerId = manager;
        }

        if (!storeOnLead.isEmpty()) {
            List<Lead> leadUpdates = new List<Lead>();
            for (Id leadId : storeOnLead.keySet()) {
                leadUpdates.add(new Lead(Id = leadId, Sales_Manager__c = storeOnLead.get(leadId)));
            }
            syncing = true;
            try {
                updateAll(leadUpdates);
            } finally {
                syncing = false;
            }
        }
    }

    /**
     * After update: an admin changed the Owner of an open Site Visit of a Lead -> that
     * user becomes the Lead's Sales Manager; its other open visits and its open
     * Opportunity follow.
     */
    public static void syncFromSiteVisit(List<Site_Visit__c> visits, Map<Id, Site_Visit__c> oldMap) {
        if (syncing) return;
        Map<Id, Id> managerByLead = new Map<Id, Id>();
        Set<Id> changedVisitIds = new Set<Id>();
        for (Site_Visit__c v : visits) {
            Site_Visit__c old = oldMap.get(v.Id);
            if (v.OwnerId == old.OwnerId || v.Lead__c == null || !isUser(v.OwnerId)) continue;
            if (v.Completed_Date_Time__c != null || v.Cancelled_Date__c != null) continue;
            managerByLead.put(v.Lead__c, v.OwnerId);
            changedVisitIds.add(v.Id);
        }
        if (managerByLead.isEmpty()) return;
        pushManager(managerByLead, changedVisitIds, null);
    }

    // =====================================================================
    //  Opportunity (OpportunityTrigger / LeadOpportunityService)
    // =====================================================================

    /**
     * After update: an admin changed the Owner of an open Opportunity of a Lead ->
     * that user becomes the Lead's Sales Manager; its open Site Visits follow.
     */
    public static void syncFromOpportunity(List<Opportunity> opps, Map<Id, Opportunity> oldMap) {
        if (syncing) return;
        Map<Id, Id> managerByLead = new Map<Id, Id>();
        Set<Id> oppIds = new Set<Id>();
        for (Opportunity o : opps) {
            Opportunity old = oldMap.get(o.Id);
            if (o.OwnerId == old.OwnerId || o.Lead__c == null || o.IsClosed || !isUser(o.OwnerId)) continue;
            managerByLead.put(o.Lead__c, o.OwnerId);
            oppIds.add(o.Id);
        }
        if (managerByLead.isEmpty()) return;
        pushManager(managerByLead, new Set<Id>(), oppIds);
    }

    /**
     * GRE walk-in (Round Robin option): the next Sales Manager of the active Sales Manager pool,
     * same rotation as the first Site Visit (members locked FOR UPDATE, Working / Available first).
     * Null when there is no pool or no Working member.
     */
    public static Id nextSalesManager() {
        List<Id> users = nextUsers(SALES_MANAGER, new List<Set<Id>>{ new Set<Id>() });
        return users.isEmpty() || !isUser(users[0]) ? null : users[0];
    }

    /**
     * Owner for the Opportunity of a Lead (create or re-open): the Lead's Sales
     * Manager when it is an active user, else null (owner unchanged).
     */
    public static Id opportunityOwner(Id leadId) {
        if (leadId == null) return null;
        List<Lead> leads = [SELECT Sales_Manager__c, Sales_Manager__r.IsActive FROM Lead WHERE Id = :leadId];
        if (leads.isEmpty() || leads[0].Sales_Manager__c == null || !leads[0].Sales_Manager__r.IsActive) return null;
        return leads[0].Sales_Manager__c;
    }

    // =====================================================================
    //  Rotation
    // =====================================================================

    /**
     * One user per slot from the active Round Robin of the given User Type
     * (null per slot when there is no pool / no active member). excludes[i]: users
     * to skip for slot i when another active member is left.
     */
    @TestVisible
    private static List<Id> nextUsers(String userType, List<Set<Id>> excludes) {
        List<Id> result = new List<Id>();
        for (Integer i = 0; i < excludes.size(); i++) result.add(null);
        if (excludes.isEmpty()) return result;

        List<Round_Robin__c> pools = [SELECT Id FROM Round_Robin__c
                                      WHERE User_Type__c = :userType AND Active__c = true
                                      ORDER BY CreatedDate LIMIT 1];
        if (pools.isEmpty()) {
            log('No active ' + userType + ' Round Robin: ' + excludes.size() + ' record(s) kept their owner.');
            return result;
        }
        // FOR UPDATE: simultaneous transactions wait, so each gets the next member.
        // (No ORDER BY allowed with FOR UPDATE - sorted in Apex.)
        List<Round_Robin_Member__c> locked = [
            SELECT Id, Name, User__c, User__r.IsActive, User__r.Available__c, Working__c, Last_Assigned_On__c
            FROM Round_Robin_Member__c
            WHERE Round_Robin__c = :pools[0].Id AND Active__c = true
            FOR UPDATE
        ];
        // Working members only (blank Working Status = Working): a member on Leave never
        // gets a record, whatever their Availability says.
        List<MemberOrder> queue = new List<MemberOrder>();
        for (Round_Robin_Member__c m : locked) {
            if (m.User__c != null && m.User__r.IsActive && UserAvailabilityService.isWorking(m)) {
                queue.add(new MemberOrder(m));
            }
        }
        if (queue.isEmpty()) {
            // Nobody Working (all on Leave / inactive / no active member).
            if (userType == SALES_COORDINATOR) {
                // Leads: fallback admin user, else the unassigned bucket queue; CRM Admin alert.
                Id fallback = UserAvailabilityService.fallbackAdmin();
                if (fallback == null) fallback = UserAvailabilityService.fallbackQueue();
                if (fallback != null) {
                    for (Integer i = 0; i < result.size(); i++) result[i] = fallback;
                    log('No Working user in the ' + userType + ' Round Robin: ' + excludes.size()
                        + ' lead(s) assigned to the fallback '
                        + (fallback.getSObjectType() == User.SObjectType ? 'admin user.' : 'unassigned queue.'));
                } else {
                    log('No Working user in the ' + userType + ' Round Robin, no admin user and no unassigned queue: '
                        + excludes.size() + ' lead(s) kept their owner.');
                }
                UserAvailabilityService.alertNoneAvailable(userType, excludes.size(), fallback);
            } else {
                log('No Working member in the ' + userType + ' Round Robin: ' + excludes.size()
                    + ' record(s) kept their owner.');
            }
            return result;
        }
        // Availability (both pools): Working members whose user is Available are preferred.
        // Every Working member Offline -> the rotation continues over the Working members.
        List<MemberOrder> available = new List<MemberOrder>();
        for (MemberOrder m : queue) {
            if (m.member.User__r.Available__c == true) available.add(m);
        }
        if (!available.isEmpty()) {
            queue = available;
        } else {
            log('No Available user in the ' + userType + ' Round Robin: ' + excludes.size()
                + ' record(s) rotated over the Working (Offline) members.');
        }
        queue.sort();

        List<Round_Robin_Member__c> picked = new List<Round_Robin_Member__c>();
        for (Integer i = 0; i < excludes.size(); i++) {
            Integer index = 0;
            Set<Id> skip = excludes[i] == null ? new Set<Id>() : excludes[i];
            for (Integer j = 0; j < queue.size(); j++) {
                if (!skip.contains(queue[j].member.User__c)) { index = j; break; }
            }
            MemberOrder chosen = queue.remove(index);
            result[i] = chosen.member.User__c;
            picked.add(chosen.member);
            queue.add(chosen);                                       // back of the line
        }

        // Stamp in pick order (1 ms apart) so the next transaction continues the line.
        Long base = System.now().getTime();
        Map<Id, Round_Robin_Member__c> stamps = new Map<Id, Round_Robin_Member__c>();
        for (Integer i = 0; i < picked.size(); i++) {
            stamps.put(picked[i].Id, new Round_Robin_Member__c(
                Id = picked[i].Id, Last_Assigned_On__c = Datetime.newInstance(base + i)));
        }
        update stamps.values();
        return result;
    }

    private class MemberOrder implements Comparable {
        Round_Robin_Member__c member;
        MemberOrder(Round_Robin_Member__c member) { this.member = member; }
        public Integer compareTo(Object other) {
            Round_Robin_Member__c o = ((MemberOrder) other).member;
            Datetime a = member.Last_Assigned_On__c;
            Datetime b = o.Last_Assigned_On__c;
            if (a == null && b != null) return -1;
            if (a != null && b == null) return 1;
            if (a != null && b != null && a != b) return a < b ? -1 : 1;
            return member.Name.compareTo(o.Name);
        }
    }

    // =====================================================================
    //  Helpers
    // =====================================================================

    /** Lead -> new manager: Lead.Sales_Manager__c, other open visits, open Opportunity. */
    private static void pushManager(Map<Id, Id> managerByLead, Set<Id> skipVisitIds, Set<Id> skipOppIds) {
        syncing = true;
        try {
            List<SObject> updates = new List<SObject>();
            for (Lead l : [SELECT Id, Sales_Manager__c FROM Lead WHERE Id IN :managerByLead.keySet()]) {
                Id manager = managerByLead.get(l.Id);
                if (l.Sales_Manager__c != manager) updates.add(new Lead(Id = l.Id, Sales_Manager__c = manager));
            }
            for (Site_Visit__c v : openVisits(managerByLead.keySet(), skipVisitIds)) {
                Id manager = managerByLead.get(v.Lead__c);
                if (v.OwnerId != manager) updates.add(new Site_Visit__c(Id = v.Id, OwnerId = manager));
            }
            for (Opportunity o : [SELECT Id, Lead__c, OwnerId FROM Opportunity
                                  WHERE Lead__c IN :managerByLead.keySet() AND IsClosed = false]) {
                if (skipOppIds != null && skipOppIds.contains(o.Id)) continue;
                Id manager = managerByLead.get(o.Lead__c);
                if (o.OwnerId != manager) updates.add(new Opportunity(Id = o.Id, OwnerId = manager));
            }
            updateAll(updates);
        } finally {
            syncing = false;
        }
    }

    /** Not completed and not cancelled visits of the Leads. */
    private static List<Site_Visit__c> openVisits(Set<Id> leadIds, Set<Id> skipIds) {
        Set<Id> skip = skipIds == null ? new Set<Id>() : skipIds;
        return [SELECT Id, Lead__c, OwnerId, Sales_Coordinator__c FROM Site_Visit__c
                WHERE Lead__c IN :leadIds AND Completed_Date_Time__c = null AND Cancelled_Date__c = null
                  AND Id NOT IN :skip];
    }

    /**
     * Older Leads (not Re-Opened) without a stored Sales Manager: the active owner of
     * their latest open Site Visit.
     */
    private static Map<Id, Id> latestVisitManager(Set<Id> leadIds, Map<Id, Lead> leads) {
        Set<Id> candidates = new Set<Id>();
        for (Id leadId : leadIds) {
            Lead l = leads.get(leadId);
            if (l != null && l.Lead_Type__c != LeadEnquiryService.TYPE_RE_OPENED) candidates.add(leadId);
        }
        Map<Id, Id> result = new Map<Id, Id>();
        if (candidates.isEmpty()) return result;
        for (Site_Visit__c v : [SELECT Lead__c, OwnerId, Owner.IsActive FROM Site_Visit__c
                                WHERE Lead__c IN :candidates AND Completed_Date_Time__c = null
                                  AND Cancelled_Date__c = null
                                ORDER BY CreatedDate DESC]) {
            if (!result.containsKey(v.Lead__c) && isUser(v.OwnerId) && v.Owner.IsActive) {
                result.put(v.Lead__c, v.OwnerId);
            }
        }
        return result;
    }

    /** Managers a re-opened Lead had before: latest visit owners and Opportunity owner. */
    private static Map<Id, Set<Id>> previousManagers(Set<Id> leadIds) {
        Map<Id, Set<Id>> result = new Map<Id, Set<Id>>();
        for (Site_Visit__c v : [SELECT Lead__c, OwnerId FROM Site_Visit__c WHERE Lead__c IN :leadIds]) {
            if (!result.containsKey(v.Lead__c)) result.put(v.Lead__c, new Set<Id>());
            if (isUser(v.OwnerId)) result.get(v.Lead__c).add(v.OwnerId);
        }
        for (Opportunity o : [SELECT Lead__c, OwnerId FROM Opportunity WHERE Lead__c IN :leadIds]) {
            if (!result.containsKey(o.Lead__c)) result.put(o.Lead__c, new Set<Id>());
            result.get(o.Lead__c).add(o.OwnerId);
        }
        return result;
    }

    private static Map<String, Set<Id>> activeMembersByType;

    private static Boolean isActiveMember(String userType, Id userId) {
        if (activeMembersByType == null) {
            activeMembersByType = new Map<String, Set<Id>>();
            for (Round_Robin_Member__c m : [
                SELECT User__c, Round_Robin__r.User_Type__c FROM Round_Robin_Member__c
                WHERE Active__c = true AND Round_Robin__r.Active__c = true AND User__r.IsActive = true
            ]) {
                String t = m.Round_Robin__r.User_Type__c;
                if (!activeMembersByType.containsKey(t)) activeMembersByType.put(t, new Set<Id>());
                activeMembersByType.get(t).add(m.User__c);
            }
        }
        return activeMembersByType.containsKey(userType) && activeMembersByType.get(userType).contains(userId);
    }

    private static Boolean isUser(Id ownerId) {
        return ownerId != null && ownerId.getSObjectType() == User.SObjectType;
    }

    /** Updates in system mode; one record failing does not block the others (logged). */
    private static void updateAll(List<SObject> records) {
        if (records.isEmpty()) return;
        // Sort by type so one DML call handles each object
        List<SObject> sorted = new List<SObject>();
        Map<Schema.SObjectType, List<SObject>> byType = new Map<Schema.SObjectType, List<SObject>>();
        for (SObject r : records) {
            Schema.SObjectType t = r.getSObjectType();
            if (!byType.containsKey(t)) byType.put(t, new List<SObject>());
            byType.get(t).add(r);
        }
        for (List<SObject> chunk : byType.values()) sorted.addAll(chunk);
        List<String> errors = new List<String>();
        List<Database.SaveResult> results = Database.update(sorted, false);
        for (Integer i = 0; i < results.size(); i++) {
            if (!results[i].isSuccess()) {
                errors.add(sorted[i].Id + ': ' + results[i].getErrors()[0].getMessage());
            }
        }
        if (!errors.isEmpty()) log('Round Robin sync could not update:\n' + String.join(errors, '\n'));
    }

    private static void log(String message) {
        try {
            insert new Integration_Log__c(
                Apex_Class__c    = 'RoundRobinService',
                Error_Message__c = message.abbreviate(32000),
                Status_Code__c   = 'WARN'
            );
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'RoundRobinService log failed: ' + e.getMessage());
        }
    }
}