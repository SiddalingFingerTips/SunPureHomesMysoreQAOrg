/**
 * SalesCreditService
 * ----------------------------------------------------------------------------
 * Lead credit and Site Visit credit (docs/Credit_Management/02_Implementation_Plan.md).
 *
 * Credit is decided ONCE, server-side, when the record is created (LeadTrigger /
 * SiteVisitTrigger), and never recalculated by later edits. Completion only stamps
 * Completed_By__c (and fills a blank visit credit - Q-2). Only users with the custom
 * permission Credit_Correction may change credit, always with a new reason. Every
 * assignment and change is logged in Integration_Log__c in the same transaction.
 *
 *  Lead credit (C-3, Q-4)
 *   - on-site walk-in (Lead Source in Custom Label Walk_In_Visit_Sources, e.g. Walkin /
 *     Channel Partner) created by a Sales Manager           -> that Sales Manager
 *   - GRE walk-in (GreReceptionService)                      -> the chosen Sales Manager
 *   - every other lead                                       -> first Sales Co-ordinator after all
 *                                                               assignment automation (Assign_To__c
 *                                                               agent, else the round robin pick)
 *   - flagged duplicate (merged as Re-Enquiry)               -> none
 *   - no eligible user                                       -> blank, Unassigned (filled once later)
 *
 *  Site Visit credit (Q-1 ... Q-9, R-3)
 *   - rescheduled (Rescheduled_From__c)                      -> copied from the original visit
 *   - system visit of an on-site Sales Manager walk-in      -> that Sales Manager
 *   - GRE visit / SM on-site duplicate on an existing lead  -> Lead Owner Co-ordinator
 *                                                               (the Sales Manager for SM walk-in leads)
 *   - scheduled by a Sales Co-ordinator / Sales Manager     -> the scheduler
 *   - anything else                                          -> visit's Sales Co-ordinator, else the
 *                                                               lead's, else Unassigned
 *
 * Roles come from Site Visit Setting.Source_By_User__c (permission sets / profiles) - no
 * hardcoded users or profiles in code.
 */
public without sharing class SalesCreditService {

    public static final String ROLE_SC   = 'Sales Co-ordinator';
    public static final String ROLE_SM   = 'Sales Manager';
    public static final String ROLE_NONE = 'Unassigned';
    public static final String ROLE_GRE  = 'GRE';

    public static final String CORRECTION_PERMISSION  = 'Credit_Correction';
    public static final String LEAD_SOURCE_PERMISSION = 'Lead_Source_Correction';

    public static final String WALKIN     = 'Walkin';
    /** Visit Source value (and Source_By_User__c result) of Sales Managers. */
    public static final String SOURCE_SM  = 'Sales Manager';

    public static final String METHOD_AUTO   = 'Automatic';
    public static final String METHOD_MANUAL = 'Manual';
    public static final String LOG_ASSIGNED  = 'CREDIT_ASSIGNED';
    public static final String LOG_CHANGED   = 'CREDIT_CHANGED';

    // reasons (automatic)
    @TestVisible static final String R_SM_ONSITE   = 'On-site walk-in registered by the Sales Manager';
    @TestVisible static final String R_GRE_WALKIN  = 'GRE walk-in';
    @TestVisible static final String R_FIRST_SC    = 'First assigned Sales Co-ordinator';
    @TestVisible static final String R_LATE_SC     = 'First Sales Co-ordinator assigned after the lead was unassigned';
    @TestVisible static final String R_NO_SC       = 'No Sales Co-ordinator at assignment';
    @TestVisible static final String R_SCHEDULED   = 'Scheduled by ';
    @TestVisible static final String R_LEAD_OWNER  = 'Existing lead visited without a booking (Lead Owner Co-ordinator)';
    @TestVisible static final String R_SM_LEAD     = 'Visit of a Sales Manager walk-in lead';
    @TestVisible static final String R_RESCHEDULED = 'Rescheduled from ';
    @TestVisible static final String R_FALLBACK    = 'Visit Sales Co-ordinator (no scheduler role)';
    @TestVisible static final String R_COMPLETION  = 'Credited at completion (visit had no credit)';
    @TestVisible static final String R_UNRESOLVED  = 'No eligible user';

    /** Credit written by this service (automatic). */
    @TestVisible private static Boolean internal = false;
    /** Leads whose system first visit may bypass guardFirstVisit (C-1, R-4) - this transaction only. */
    private static Set<Id> firstVisitBypass = new Set<Id>();
    /** Leads whose system visit is credited by the existing-lead rule (SM on-site duplicate, R-3). */
    private static Set<Id> existingLeadVisit = new Set<Id>();
    /** Leads whose system visit is credited to the creating Sales Manager (C-1). */
    private static Set<Id> onSiteNewLead = new Set<Id>();
    /** Records whose credit was changed through an allowed correction in this transaction. */
    private static Set<Id> manualIds = new Set<Id>();

    private static Map<Id, String> roleCache = new Map<Id, String>();
    @TestVisible private static Boolean correctionOverride;
    @TestVisible private static Boolean leadSourceOverride;
    @TestVisible private static Boolean failLogs = false;
    @TestVisible private static Date goLiveOverride;

    public class CreditException extends Exception {}

    // =====================================================================
    //  Roles
    // =====================================================================

    /** Role per user: Sales Co-ordinator / Sales Manager / GRE (absent = none). Cached per transaction. */
    public static Map<Id, String> rolesOf(Set<Id> userIds) {
        Set<Id> missing = new Set<Id>();
        for (Id u : userIds) if (isUser(u) && !roleCache.containsKey(u)) missing.add(u);
        if (!missing.isEmpty()) {
            Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
            Map<Id, String> sources = sourcesOf(missing, s == null ? null : s.Source_By_User__c);
            for (Id u : missing) {
                String src = sources.get(u);
                String role = null;
                if (src != null && s != null && src == s.Source_Coordinator__c) role = ROLE_SC;
                else if (src == SOURCE_SM) role = ROLE_SM;
                else if (src == GreReceptionService.VISIT_SOURCE) role = ROLE_GRE;
                roleCache.put(u, role);
            }
        }
        Map<Id, String> out = new Map<Id, String>();
        for (Id u : userIds) if (u != null && roleCache.get(u) != null) out.put(u, roleCache.get(u));
        return out;
    }

    /**
     * Same rule lines as EmailActivityLogger.rolesOf ("Type:Value=Result", first match wins), read
     * with one query (user, profile, role and permission sets); groups only when a rule uses them.
     */
    private static Map<Id, String> sourcesOf(Set<Id> userIds, String rulesText) {
        Map<Id, String> out = new Map<Id, String>();
        if (userIds.isEmpty() || String.isBlank(rulesText)) return out;
        List<String[]> rules = new List<String[]>();
        Boolean usesGroups = false;
        for (String line : rulesText.split('\n')) {
            Integer c = line.indexOf(':'), eq = line.lastIndexOf('=');
            if (c < 1 || eq < c) continue;
            String type = line.left(c).trim().toLowerCase();
            rules.add(new String[]{ type, line.substring(c + 1, eq).trim(), line.substring(eq + 1).trim() });
            if (type == 'group') usesGroups = true;
        }
        if (usesGroups) return EmailActivityLogger.rolesOf(userIds, rulesText);
        Map<Id, Set<String>> facts = new Map<Id, Set<String>>();
        for (User u : [SELECT Id, Profile.Name, UserRole.Name, (SELECT PermissionSet.Name FROM PermissionSetAssignments)
                       FROM User WHERE Id IN :userIds WITH SYSTEM_MODE]) {
            Set<String> f = new Set<String>{ 'profile:' + u.Profile?.Name, 'role:' + u.UserRole?.Name };
            for (PermissionSetAssignment a : u.PermissionSetAssignments) f.add('permissionset:' + a.PermissionSet.Name);
            facts.put(u.Id, f);
        }
        for (Id u : facts.keySet()) {
            for (String[] r : rules) {
                if (facts.get(u).contains(r[0] + ':' + r[1])) { out.put(u, r[2]); break; }
            }
        }
        return out;
    }

    public static String roleOf(Id userId) {
        if (!isUser(userId)) return null;
        return rolesOf(new Set<Id>{ userId }).get(userId);
    }

    private static Boolean currentUserIs(String role) {
        return roleOf(UserInfo.getUserId()) == role;
    }

    public static Boolean canCorrect() {
        return correctionOverride != null ? correctionOverride : FeatureManagement.checkPermission(CORRECTION_PERMISSION);
    }

    public static Boolean canChangeLeadSource() {
        return leadSourceOverride != null ? leadSourceOverride : FeatureManagement.checkPermission(LEAD_SOURCE_PERMISSION);
    }

    /** First day credit is recorded (Site Visit Setting.Credit_Go_Live_Date__c); null = not live. */
    public static Date goLiveDate() {
        if (goLiveOverride != null) return goLiveOverride;
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        return s == null ? null : s.Credit_Go_Live_Date__c;
    }

    // =====================================================================
    //  Lead (LeadTrigger)
    // =====================================================================

    /**
     * C-1 / Q-4 / Q-12: a new on-site walk-in lead (Lead Source in Walk_In_Visit_Sources) created
     * by a Sales Manager, not flagged duplicate and without an Assign To agent. The customer is at
     * the site: the lead keeps the Sales Manager as Owner (RoundRobinService.assignLeads skips it)
     * and gets a Completed first visit.
     */
    public static Boolean keepsManagerOwner(Lead l) {
        return isOnSiteWalkIn(l) && l.Is_Duplicate__c != true;
    }

    private static Boolean isOnSiteWalkIn(Lead l) {
        return isOnSiteEnquiry(l) && l.Assign_To__c == null;
    }

    /**
     * A Sales Manager entering a walk-in source (Custom Label Walk_In_Visit_Sources, e.g. Walkin,
     * Channel Partner): the customer is at the site (also used for an existing customer's repeat
     * walk-in, LeadEnquiryService). No tick box needed.
     */
    public static Boolean isOnSiteEnquiry(Lead l) {
        return l != null && walkInSources().contains(l.LeadSource) && currentUserIs(ROLE_SM);
    }

    private static Set<String> walkInSources;
    @TestVisible
    private static Set<String> walkInSources() {
        if (walkInSources == null) walkInSources = SiteVisitNotificationService.csv(Label.Walk_In_Visit_Sources);
        return walkInSources;
    }

    /** Before insert, after LeadEnquiryService.handleBeforeInsert and before RoundRobinService.assignLeads. */
    public static void prepareLeads(List<Lead> leads) {
        for (Lead l : leads) {
            // credit is never taken from the input
            l.Lead_Credit_To__c = null;
            l.Lead_Credit_Role__c = null;
            l.Lead_Credit_Reason__c = null;
            if (!keepsManagerOwner(l)) continue;
            if (l.Project__c == null) {
                l.Project__c.addError(Label.Credit_OnSite_Project_Required);
                continue;
            }
            l.OwnerId = UserInfo.getUserId();
            l.Sales_Manager__c = UserInfo.getUserId();
            l.Sales_Coordinator__c = null;
        }
    }

    /** Before insert, right after RoundRobinService.assignLeads (C-3, verified order in plan 2.5). */
    public static void creditLeads(List<Lead> leads) {
        Set<Id> candidates = new Set<Id>();
        for (Lead l : leads) {
            if (l.Assign_To__c != null) candidates.add(l.Assign_To__c);
            if (l.Sales_Coordinator__c != null) candidates.add(l.Sales_Coordinator__c);
            if (isUser(l.OwnerId)) candidates.add(l.OwnerId);
        }
        Map<Id, String> roles = rolesOf(candidates);
        for (Lead l : leads) {
            if (l.Is_Duplicate__c == true) continue;                 // merged as Re-Enquiry: no credit
            if (keepsManagerOwner(l)) {
                setLead(l, UserInfo.getUserId(), ROLE_SM, R_SM_ONSITE);
            } else if (RoundRobinService.keepPresetOwner && isUser(l.OwnerId) && roles.get(l.OwnerId) == ROLE_SM) {
                setLead(l, l.OwnerId, ROLE_SM, R_GRE_WALKIN
                    + (String.isBlank(l.Sales_Manager_Assignment__c) ? '' : ' (' + l.Sales_Manager_Assignment__c + ')'));
            } else {
                Id candidate = l.Assign_To__c != null ? l.Assign_To__c : l.Sales_Coordinator__c;
                if (candidate != null && roles.get(candidate) == ROLE_SC) {
                    setLead(l, candidate, ROLE_SC, R_FIRST_SC + (l.Assign_To__c != null ? ' (agent)' : ' (round robin)'));
                } else {
                    setLead(l, null, ROLE_NONE, R_NO_SC);
                }
            }
        }
    }

    /** Before update, after RoundRobinService.alignCoordinator: guard, one-time fill, Lead Source guard. */
    public static void leadsBeforeUpdate(List<Lead> leads, Map<Id, Lead> oldMap) {
        // roles only for leads that may get their first credit (Unassigned)
        Set<Id> coordinators = new Set<Id>();
        for (Lead l : leads) {
            Lead old = oldMap.get(l.Id);
            if (old.Lead_Credit_Role__c == ROLE_NONE && l.Lead_Credit_To__c == null && l.Sales_Coordinator__c != null) {
                coordinators.add(l.Sales_Coordinator__c);
            }
        }
        Map<Id, String> roles = coordinators.isEmpty() ? new Map<Id, String>() : rolesOf(coordinators);
        Boolean correct = canCorrect();
        for (Lead l : leads) {
            Lead old = oldMap.get(l.Id);
            Boolean changed = l.Lead_Credit_To__c != old.Lead_Credit_To__c || l.Lead_Credit_Role__c != old.Lead_Credit_Role__c;
            if (changed && !internal) {
                if (correct && String.isNotBlank(l.Lead_Credit_Reason__c) && l.Lead_Credit_Reason__c != old.Lead_Credit_Reason__c) {
                    manualIds.add(l.Id);
                } else {
                    l.addError(correct ? Label.Credit_Reason_Required : Label.Credit_Change_Not_Allowed);
                }
            } else if (!changed && l.Lead_Credit_Reason__c != old.Lead_Credit_Reason__c && !internal && !correct) {
                l.Lead_Credit_Reason__c.addError(Label.Credit_Change_Not_Allowed);
            }
            // C-3: an unassigned lead gets its credit once, at its first Sales Co-ordinator
            if (!changed && old.Lead_Credit_Role__c == ROLE_NONE && l.Lead_Credit_To__c == null
                    && l.Is_Duplicate__c != true && l.Sales_Coordinator__c != null
                    && roles.get(l.Sales_Coordinator__c) == ROLE_SC) {
                setLead(l, l.Sales_Coordinator__c, ROLE_SC, R_LATE_SC);
            }
            // Q-18: the Lead Source of an existing lead only with Lead_Source_Correction
            // (filling a blank source and the re-enquiry update are not corrections - R-2)
            if (l.LeadSource != old.LeadSource && String.isNotBlank(old.LeadSource)
                    && !LeadEnquiryService.isServiceUpdate() && !canChangeLeadSource()) {
                l.LeadSource.addError(Label.Lead_Source_Change_Not_Allowed);
            }
        }
    }

    /** After insert: logs, then the system visit of on-site Sales Manager walk-ins (C-1, Q-10). */
    public static void leadsAfterInsert(List<Lead> leads) {
        logChanges('Lead', leads, null);
        List<Site_Visit__c> newVisits = new List<Site_Visit__c>();
        Map<Id, Lead> duplicatesByPrimary = new Map<Id, Lead>();
        for (Integer i = 0; i < leads.size(); i++) {
            Lead l = leads[i];
            if (!isOnSiteWalkIn(l)) continue;
            if (l.Is_Duplicate__c != true) {
                firstVisitBypass.add(l.Id);
                onSiteNewLead.add(l.Id);
                newVisits.add(completedVisit(l.Id, l.Project__c));
            } else {
                Id primary = LeadEnquiryService.primaryOfNew(i);
                if (primary != null) duplicatesByPrimary.put(primary, l);
            }
        }
        if (!duplicatesByPrimary.isEmpty()) newVisits.addAll(visitsForExistingLeads(duplicatesByPrimary));
        if (newVisits.isEmpty()) return;
        try {
            insert newVisits;
        } finally {
            firstVisitBypass.clear();
        }
    }

    public static void leadsAfterUpdate(List<Lead> leads, Map<Id, Lead> oldMap) {
        logChanges('Lead', leads, oldMap);
    }

    /**
     * Q-10: an on-site duplicate walk-in - the existing (primary) lead's open visit for the project
     * is completed; otherwise a new completed visit is returned for insert (R-3 credit, R-4 first visit).
     */
    private static List<Site_Visit__c> visitsForExistingLeads(Map<Id, Lead> duplicatesByPrimary) {
        Map<Id, Lead> primaries = new Map<Id, Lead>([SELECT Id, Project__c FROM Lead
            WHERE Id IN :duplicatesByPrimary.keySet() AND IsConverted = false]);
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        Set<String> open = SiteVisitNotificationService.csv(s.Open_Visit_Statuses__c);
        Map<String, Site_Visit__c> openByKey = new Map<String, Site_Visit__c>();
        Set<String> anyVisit = new Set<String>();
        for (Site_Visit__c v : [SELECT Id, Lead__c, Project__c, Status__c FROM Site_Visit__c
                                WHERE Lead__c IN :primaries.keySet() ORDER BY Scheduled_Date_Time__c]) {
            String k = v.Lead__c + '|' + v.Project__c;
            if (v.Status__c != Label.PSR_Visit_Cancelled_Status) anyVisit.add(k);
            if (open.contains(v.Status__c) && !openByKey.containsKey(k)) openByKey.put(k, v);
        }
        Datetime now = System.now();
        List<Site_Visit__c> toComplete = new List<Site_Visit__c>();
        List<Site_Visit__c> toCreate = new List<Site_Visit__c>();
        for (Id primaryId : primaries.keySet()) {
            Lead dup = duplicatesByPrimary.get(primaryId);
            Id projectId = dup.Project__c != null ? dup.Project__c : primaries.get(primaryId).Project__c;
            if (projectId == null) continue;
            Site_Visit__c scheduled = openByKey.get(primaryId + '|' + projectId);
            if (scheduled != null) {
                // same result as a manual check-in (SiteVisitCheckInService.manualCheckIn)
                toComplete.add(new Site_Visit__c(Id = scheduled.Id, Status__c = s.Completed_Status__c,
                    Completed_By_Scan__c = true, Scanned_At__c = now, Completed_Date_Time__c = now,
                    Customer_Check_In__c = now, Checked_In_By__c = UserInfo.getUserId()));
            } else {
                existingLeadVisit.add(primaryId);
                if (!anyVisit.contains(primaryId + '|' + projectId)) firstVisitBypass.add(primaryId);   // R-4
                toCreate.add(completedVisit(primaryId, projectId));
            }
        }
        if (!toComplete.isEmpty()) SiteVisitCheckInService.systemUpdate(toComplete);
        return toCreate;
    }

    private static Site_Visit__c completedVisit(Id leadId, Id projectId) {
        Datetime now = System.now();
        return new Site_Visit__c(Lead__c = leadId, Project__c = projectId,
            Status__c = SiteVisitNotificationService.setting().Completed_Status__c,
            Visit_Source__c = SOURCE_SM, Scheduled_Date_Time__c = now, Completed_Date_Time__c = now,
            Completed_By_Scan__c = true, Scanned_At__c = now, Customer_Check_In__c = now,
            Checked_In_By__c = UserInfo.getUserId());
    }

    /**
     * Q-10 for enquiries matched to an existing customer (New Lead form): primary Lead -> the
     * on-site enquiry. The project's open visit is completed, else a Completed visit is created.
     */
    public static void completeOnSiteVisits(Map<Id, Lead> enquiryByPrimary) {
        if (enquiryByPrimary == null || enquiryByPrimary.isEmpty()) return;
        List<Site_Visit__c> toCreate = visitsForExistingLeads(enquiryByPrimary);
        if (toCreate.isEmpty()) return;
        try {
            insert toCreate;
        } finally {
            firstVisitBypass.clear();
        }
    }

    /** SiteVisitNotificationService.guardFirstVisit: system-created first visit (C-1 / R-4). */
    public static Boolean isSystemFirstVisit(Id leadId) {
        return leadId != null && firstVisitBypass.contains(leadId);
    }

    private static void setLead(Lead l, Id userId, String role, String reason) {
        l.Lead_Credit_To__c = userId;
        l.Lead_Credit_Role__c = role;
        l.Lead_Credit_Reason__c = reason == null ? null : reason.abbreviate(255);
    }

    // =====================================================================
    //  Site Visit (SiteVisitTrigger)
    // =====================================================================

    /** Before insert, after RoundRobinService.assignSiteVisits (owner and Sales Co-ordinator known). */
    public static void visitsBeforeInsert(List<Site_Visit__c> visits) {
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        Id me = UserInfo.getUserId();
        // roles of the creator and the visits' Sales Co-ordinators (cached per transaction)
        Set<Id> users = new Set<Id>{ me };
        Set<Id> originalIds = new Set<Id>();
        for (Site_Visit__c v : visits) {
            if (v.Sales_Coordinator__c != null) users.add(v.Sales_Coordinator__c);
            if (v.Rescheduled_From__c != null) originalIds.add(v.Rescheduled_From__c);
        }
        Map<Id, String> roles = rolesOf(users);
        Boolean creatorScheduler = roles.get(me) == ROLE_SC || roles.get(me) == ROLE_SM;

        // the lead is read only for visits whose rule needs it (existing-lead rule, fallback) - fewer queries
        Set<Id> leadIds = new Set<Id>();
        Set<Id> oppIds = new Set<Id>();
        for (Site_Visit__c v : visits) {
            if (v.Rescheduled_From__c != null || (v.Lead__c != null && onSiteNewLead.contains(v.Lead__c))) continue;
            Boolean existingRule = v.Lead__c != null
                && (existingLeadVisit.contains(v.Lead__c) || v.Visit_Source__c == GreReceptionService.VISIT_SOURCE);
            Boolean fallback = !creatorScheduler
                && (v.Sales_Coordinator__c == null || roles.get(v.Sales_Coordinator__c) != ROLE_SC);
            if (!existingRule && !fallback) continue;
            if (v.Lead__c != null) leadIds.add(v.Lead__c);
            else if (v.Opportunity__c != null) oppIds.add(v.Opportunity__c);
        }
        Map<Id, Id> leadOfOpp = new Map<Id, Id>();
        if (!oppIds.isEmpty()) {
            for (Opportunity o : [SELECT Id, Lead__c FROM Opportunity WHERE Id IN :oppIds]) {
                if (o.Lead__c != null) { leadOfOpp.put(o.Id, o.Lead__c); leadIds.add(o.Lead__c); }
            }
        }
        Map<Id, Lead> leads = leadIds.isEmpty() ? new Map<Id, Lead>() : new Map<Id, Lead>(
            [SELECT Id, OwnerId, Sales_Coordinator__c, Sales_Manager__c, Lead_Credit_Role__c FROM Lead WHERE Id IN :leadIds]);
        Map<Id, Site_Visit__c> originals = originalIds.isEmpty() ? new Map<Id, Site_Visit__c>() : new Map<Id, Site_Visit__c>(
            [SELECT Id, Name, Credit_To__c, Credit_Role__c, Credit_Reason__c FROM Site_Visit__c WHERE Id IN :originalIds]);
        if (!leads.isEmpty()) {
            Set<Id> leadUsers = new Set<Id>();
            for (Lead l : leads.values()) {
                if (isUser(l.OwnerId)) leadUsers.add(l.OwnerId);
                if (l.Sales_Coordinator__c != null) leadUsers.add(l.Sales_Coordinator__c);
            }
            roles.putAll(rolesOf(leadUsers));
        }

        for (Site_Visit__c v : visits) {
            // credit and completed-by are never taken from the input
            v.Credit_To__c = null;
            v.Credit_Role__c = null;
            v.Credit_Reason__c = null;
            v.Completed_By__c = (s != null && v.Status__c == s.Completed_Status__c) ? me : null;

            Id leadId = v.Lead__c != null ? v.Lead__c : leadOfOpp.get(v.Opportunity__c);
            Lead l = leadId == null ? null : leads.get(leadId);

            if (v.Rescheduled_From__c != null && originals.containsKey(v.Rescheduled_From__c)) {
                Site_Visit__c o = originals.get(v.Rescheduled_From__c);
                setVisit(v, o.Credit_To__c, o.Credit_Role__c == null ? ROLE_NONE : o.Credit_Role__c,
                    R_RESCHEDULED + o.Name + (o.Credit_Role__c == null ? ' (no credit)' : ''));
            } else if (leadId != null && onSiteNewLead.contains(leadId)) {
                setVisit(v, me, ROLE_SM, R_SM_ONSITE);
            } else if (leadId != null && (existingLeadVisit.contains(leadId) || v.Visit_Source__c == GreReceptionService.VISIT_SOURCE)) {
                existingLeadCredit(v, l, roles);
            } else if (roles.get(me) == ROLE_SC) {
                setVisit(v, me, ROLE_SC, R_SCHEDULED + ROLE_SC);
            } else if (roles.get(me) == ROLE_SM) {
                setVisit(v, me, ROLE_SM, R_SCHEDULED + ROLE_SM);
            } else {
                fallbackCredit(v, l, roles, R_FALLBACK);
            }
        }
    }

    /** Q-3 / R-3: existing lead visited without a booking. */
    private static void existingLeadCredit(Site_Visit__c v, Lead l, Map<Id, String> roles) {
        if (l != null && l.Lead_Credit_Role__c == ROLE_SM && l.Sales_Manager__c != null) {
            setVisit(v, l.Sales_Manager__c, ROLE_SM, R_SM_LEAD);
            return;
        }
        Id owner = l == null ? null : leadOwnerCoordinator(l, roles);
        if (owner != null) setVisit(v, owner, ROLE_SC, R_LEAD_OWNER);
        else setVisit(v, null, ROLE_NONE, R_UNRESOLVED);
    }

    private static Id leadOwnerCoordinator(Lead l, Map<Id, String> roles) {
        if (isUser(l.OwnerId) && roles.get(l.OwnerId) == ROLE_SC) return l.OwnerId;
        if (l.Sales_Coordinator__c != null && roles.get(l.Sales_Coordinator__c) == ROLE_SC) return l.Sales_Coordinator__c;
        return null;
    }

    /** Q-2: the visit's own Sales Co-ordinator, then the lead's, else Unassigned. */
    private static void fallbackCredit(Site_Visit__c v, Lead l, Map<Id, String> roles, String reason) {
        if (v.Sales_Coordinator__c != null && roles.get(v.Sales_Coordinator__c) == ROLE_SC) {
            setVisit(v, v.Sales_Coordinator__c, ROLE_SC, reason);
        } else if (l != null && l.Sales_Coordinator__c != null && roles.get(l.Sales_Coordinator__c) == ROLE_SC) {
            setVisit(v, l.Sales_Coordinator__c, ROLE_SC, reason + ' - lead Sales Co-ordinator');
        } else {
            setVisit(v, null, ROLE_NONE, R_UNRESOLVED);
        }
    }

    /** Before update: Completed By (once), credit at completion when blank (Q-2), guard. */
    public static void visitsBeforeUpdate(List<Site_Visit__c> visits, Map<Id, Site_Visit__c> oldMap) {
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        String completed = s == null ? null : s.Completed_Status__c;
        Id me = UserInfo.getUserId();
        Boolean correct = canCorrect();

        List<Site_Visit__c> needCredit = new List<Site_Visit__c>();
        for (Site_Visit__c v : visits) {
            Site_Visit__c old = oldMap.get(v.Id);
            Boolean nowCompleted = v.Status__c == completed && old.Status__c != completed;
            // Completed By: set once, never overwritten
            if (old.Completed_By__c != null && v.Completed_By__c != old.Completed_By__c && !internal) {
                v.Completed_By__c = old.Completed_By__c;
            } else if (nowCompleted && v.Completed_By__c == null) {
                v.Completed_By__c = me;
            }

            Boolean changed = v.Credit_To__c != old.Credit_To__c || v.Credit_Role__c != old.Credit_Role__c;
            if (changed && !internal) {
                if (correct && String.isNotBlank(v.Credit_Reason__c) && v.Credit_Reason__c != old.Credit_Reason__c) {
                    manualIds.add(v.Id);
                } else {
                    v.addError(correct ? Label.Credit_Reason_Required : Label.Credit_Change_Not_Allowed);
                }
                continue;
            }
            if (v.Credit_Reason__c != old.Credit_Reason__c && !internal && !correct) {
                v.Credit_Reason__c.addError(Label.Credit_Change_Not_Allowed);
                continue;
            }
            if (nowCompleted && v.Credit_To__c == null && v.Credit_Role__c != ROLE_SC && v.Credit_Role__c != ROLE_SM) {
                needCredit.add(v);
            }
        }
        if (needCredit.isEmpty()) return;

        Set<Id> leadIds = new Set<Id>();
        Set<Id> users = new Set<Id>();
        for (Site_Visit__c v : needCredit) {
            if (v.Lead__c != null) leadIds.add(v.Lead__c);
            if (v.Sales_Coordinator__c != null) users.add(v.Sales_Coordinator__c);
        }
        Map<Id, Lead> leads = leadIds.isEmpty() ? new Map<Id, Lead>() : new Map<Id, Lead>(
            [SELECT Id, OwnerId, Sales_Coordinator__c, Sales_Manager__c, Lead_Credit_Role__c FROM Lead WHERE Id IN :leadIds]);
        for (Lead l : leads.values()) if (l.Sales_Coordinator__c != null) users.add(l.Sales_Coordinator__c);
        Map<Id, String> roles = rolesOf(users);
        for (Site_Visit__c v : needCredit) {
            fallbackCredit(v, v.Lead__c == null ? null : leads.get(v.Lead__c), roles, R_COMPLETION);
        }
    }

    /** After insert / update: credit logs. */
    public static void visitsAfterSave(List<Site_Visit__c> visits, Map<Id, Site_Visit__c> oldMap) {
        logChanges('Site_Visit__c', visits, oldMap);
    }

    private static void setVisit(Site_Visit__c v, Id userId, String role, String reason) {
        v.Credit_To__c = userId;
        v.Credit_Role__c = role;
        v.Credit_Reason__c = reason == null ? null : reason.abbreviate(255);
    }

    // =====================================================================
    //  Correct Credit (quick action, admins with Credit_Correction)
    // =====================================================================

    public class CreditInfo {
        @AuraEnabled public Boolean allowed;
        @AuraEnabled public String objectLabel;
        @AuraEnabled public String recordName;
        @AuraEnabled public Id creditToId;
        @AuraEnabled public String creditToName;
        @AuraEnabled public String role;
        @AuraEnabled public String reason;
    }

    @AuraEnabled
    public static CreditInfo getCredit(Id recordId) {
        CreditInfo c = new CreditInfo();
        c.allowed = canCorrect();
        if (recordId == null) return c;
        if (recordId.getSobjectType() == Lead.SObjectType) {
            Lead l = [SELECT Name, Lead_Id__c, Lead_Credit_To__c, Lead_Credit_To__r.Name, Lead_Credit_Role__c, Lead_Credit_Reason__c
                      FROM Lead WHERE Id = :recordId];
            c.objectLabel = 'Lead'; c.recordName = l.Lead_Id__c + ' - ' + l.Name;
            c.creditToId = l.Lead_Credit_To__c; c.creditToName = l.Lead_Credit_To__r?.Name;
            c.role = l.Lead_Credit_Role__c; c.reason = l.Lead_Credit_Reason__c;
        } else if (recordId.getSobjectType() == Site_Visit__c.SObjectType) {
            Site_Visit__c v = [SELECT Name, Credit_To__c, Credit_To__r.Name, Credit_Role__c, Credit_Reason__c
                               FROM Site_Visit__c WHERE Id = :recordId];
            c.objectLabel = 'Site Visit'; c.recordName = v.Name;
            c.creditToId = v.Credit_To__c; c.creditToName = v.Credit_To__r?.Name;
            c.role = v.Credit_Role__c; c.reason = v.Credit_Reason__c;
        }
        return c;
    }

    /** Admin correction: permission, new reason, record access; record + log in one transaction. */
    @AuraEnabled
    public static void correctCredit(Id recordId, Id userId, String role, String reason) {
        if (!canCorrect()) throw auraError(Label.Credit_Change_Not_Allowed);
        if (String.isBlank(reason)) throw auraError(Label.Credit_Reason_Required);
        if (role != ROLE_SC && role != ROLE_SM) throw auraError(Label.Credit_Correction_Invalid);
        if (recordId == null || userId == null || !isUser(userId)
                || [SELECT COUNT() FROM User WHERE Id = :userId AND IsActive = true] == 0) {
            throw auraError(Label.Credit_Correction_Invalid);
        }
        List<UserRecordAccess> access = [SELECT RecordId, HasEditAccess FROM UserRecordAccess
                                         WHERE UserId = :UserInfo.getUserId() AND RecordId = :recordId];
        if (access.isEmpty() || !access[0].HasEditAccess) throw auraError(Label.Credit_Change_Not_Allowed);

        Savepoint sp = Database.setSavepoint();
        try {
            String r = reason.trim().abbreviate(255);
            if (recordId.getSobjectType() == Lead.SObjectType) {
                update new Lead(Id = recordId, Lead_Credit_To__c = userId, Lead_Credit_Role__c = role, Lead_Credit_Reason__c = r);
            } else if (recordId.getSobjectType() == Site_Visit__c.SObjectType) {
                update new Site_Visit__c(Id = recordId, Credit_To__c = userId, Credit_Role__c = role, Credit_Reason__c = r);
            } else {
                throw new CreditException(Label.Credit_Correction_Invalid);
            }
        } catch (Exception e) {
            Database.rollback(sp);
            throw auraError(e instanceof DmlException ? ((DmlException) e).getDmlMessage(0) : e.getMessage());
        }
    }

    private static AuraHandledException auraError(String message) {
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }

    // =====================================================================
    //  Audit (Integration_Log__c, C-2 / A-1)
    // =====================================================================

    /** One log per real change; all-or-none insert so a failed log fails the save (R-9). */
    private static void logChanges(String objectName, List<SObject> records, Map<Id, SObject> oldMap) {
        String userField = objectName == 'Lead' ? 'Lead_Credit_To__c' : 'Credit_To__c';
        String roleField = objectName == 'Lead' ? 'Lead_Credit_Role__c' : 'Credit_Role__c';
        String reasonField = objectName == 'Lead' ? 'Lead_Credit_Reason__c' : 'Credit_Reason__c';
        List<SObject[]> changes = new List<SObject[]>();
        for (SObject r : records) {
            SObject old = oldMap == null ? null : oldMap.get(r.Id);
            Object newUser = r.get(userField), newRole = r.get(roleField);
            Object oldUser = old == null ? null : old.get(userField), oldRole = old == null ? null : old.get(roleField);
            if (newUser == oldUser && newRole == oldRole) continue;
            changes.add(new SObject[]{ r, old });
        }
        if (changes.isEmpty()) return;
        List<Integration_Log__c> logs = new List<Integration_Log__c>();
        for (SObject[] pair : changes) {
            SObject r = pair[0], old = pair[1];
            Id oldUser = old == null ? null : (Id) old.get(userField);
            Id newUser = (Id) r.get(userField);
            String method = manualIds.contains(r.Id) ? METHOD_MANUAL : METHOD_AUTO;
            Map<String, Object> details = new Map<String, Object>{
                'object' => objectName, 'recordId' => r.Id,
                'previousUser' => oldUser, 'newUser' => newUser,
                'previousRole' => old == null ? null : old.get(roleField), 'newRole' => r.get(roleField),
                'reason' => r.get(reasonField), 'method' => method,
                'changedBy' => UserInfo.getUserId(), 'changedAt' => System.now()
            };
            String summary = objectName + ' ' + r.Id + ': ' + (oldUser == null ? '-' : String.valueOf(oldUser))
                + ' (' + (old == null ? '-' : old.get(roleField)) + ') -> ' + (newUser == null ? '-' : String.valueOf(newUser))
                + ' (' + r.get(roleField) + '), ' + method + ' - ' + r.get(reasonField);
            logs.add(new Integration_Log__c(Apex_Class__c = 'SalesCreditService', Record_Id__c = r.Id,
                Status_Code__c = (old == null || (oldUser == null && old.get(roleField) == null)) ? LOG_ASSIGNED : LOG_CHANGED,
                JSON__c = JSON.serialize(details), Error_Message__c = summary.abbreviate(32000)));
        }
        if (failLogs) throw new CreditException('Credit audit log could not be written (test).');
        Database.insert(logs, true, AccessLevel.SYSTEM_MODE);
    }

    // =====================================================================
    //  Dashboards (plan 2.6): who a visit / lead counts for
    // =====================================================================

    /**
     * Custom dashboards: a record created on or after the go-live date counts for its credited
     * user; an older record keeps the owner-based attribution (R-7).
     */
    public static Boolean useCredit(Datetime createdDate) {
        Date live = goLiveDate();
        return live != null && createdDate != null && createdDate.date() >= live;
    }

    /**
     * Name a completed visit counts for in a dashboard table of the given role: after go-live the
     * credited user (only when the credit role matches, else null = not counted for this role),
     * before go-live the old owner-based name. Needs CreatedDate, Credit_Role__c, Credit_To__r.Name.
     */
    public static String achievementName(Site_Visit__c v, String legacyName, String role) {
        if (!useCredit(v.CreatedDate)) return legacyName;
        if (v.Credit_Role__c != role) return null;
        return v.Credit_To__r != null ? v.Credit_To__r.Name : null;
    }

    private static Boolean isUser(Id id) {
        return id != null && id.getSobjectType() == User.SObjectType;
    }
}