/**
 * GreSharingService (GRE Reception Console, decision D-24)
 * --------------------------------------------------------
 * Lead and Site Visit are Private. The GRE of a project (Project__c.GRE__c) gets Edit access
 * (Apex managed sharing, RowCause Manual) to:
 *   - every Lead whose Project__c is the project, and
 *   - every Site Visit of the project, and the Lead of that visit.
 * Shares are (re)created when such a record is inserted, its Owner changes (Salesforce removes
 * Manual shares on an owner change) or its Project changes, and when a project's GRE changes
 * (old GRE's shares on that project's records removed, new GRE shared - asynchronously).
 * No share is written for the record owner or an inactive user. Failures are logged to
 * Integration_Log__c and never block the save that triggered them.
 */
public without sharing class GreSharingService implements Queueable {

    public static final String ACCESS = 'Edit';
    public static final String CAUSE  = 'Manual';

    /** Tests: simulates a LeadTrigger without the GRE sharing line. */
    @TestVisible private static Boolean leadSyncOff = false;

    // ================================================================ Triggers
    /** LeadTrigger after insert / after update (oldMap null on insert). */
    public static void syncLeads(List<Lead> leads, Map<Id, Lead> oldMap) {
        if (leadSyncOff) return;
        Map<Id, Id> projectByLead = new Map<Id, Id>();
        for (Lead l : leads) {
            if (l.Project__c == null) continue;
            Lead old = oldMap == null ? null : oldMap.get(l.Id);
            if (old == null || old.OwnerId != l.OwnerId || old.Project__c != l.Project__c) {
                projectByLead.put(l.Id, l.Project__c);
            }
        }
        if (projectByLead.isEmpty()) return;
        Map<Id, Id> greByProject = gresOf(new Set<Id>(projectByLead.values()));
        if (greByProject.isEmpty()) return;
        Map<Id, Id> userByLead = new Map<Id, Id>();
        for (Id leadId : projectByLead.keySet()) {
            Id gre = greByProject.get(projectByLead.get(leadId));
            if (gre != null) userByLead.put(leadId, gre);
        }
        shareLeads(userByLead);
    }

    /** SiteVisitTrigger after insert / after update (oldMap null on insert). */
    public static void syncVisits(List<Site_Visit__c> visits, Map<Id, Site_Visit__c> oldMap) {
        Map<Id, Id> projectByVisit = new Map<Id, Id>();
        Map<Id, Id> leadByVisit = new Map<Id, Id>();
        for (Site_Visit__c v : visits) {
            if (v.Project__c == null) continue;
            Site_Visit__c old = oldMap == null ? null : oldMap.get(v.Id);
            if (old == null || old.OwnerId != v.OwnerId || old.Project__c != v.Project__c) {
                projectByVisit.put(v.Id, v.Project__c);
                if (v.Lead__c != null) leadByVisit.put(v.Id, v.Lead__c);
            }
        }
        if (projectByVisit.isEmpty()) return;
        Map<Id, Id> greByProject = gresOf(new Set<Id>(projectByVisit.values()));
        if (greByProject.isEmpty()) return;
        Map<Id, Id> userByVisit = new Map<Id, Id>();
        Map<Id, Id> userByLead = new Map<Id, Id>();
        for (Id visitId : projectByVisit.keySet()) {
            Id gre = greByProject.get(projectByVisit.get(visitId));
            if (gre == null) continue;
            userByVisit.put(visitId, gre);
            if (leadByVisit.containsKey(visitId)) userByLead.put(leadByVisit.get(visitId), gre);
        }
        shareVisits(userByVisit);
        shareLeads(userByLead);
    }

    /** ProjectTrigger after insert / after update: GRE set or changed -> recalculated asynchronously. */
    public static void syncProjects(List<Project__c> projects, Map<Id, Project__c> oldMap) {
        Set<Id> changed = new Set<Id>();
        Set<Id> previousGres = new Set<Id>();
        for (Project__c p : projects) {
            Project__c old = oldMap == null ? null : oldMap.get(p.Id);
            Id before = old == null ? null : old.GRE__c;
            greCache.put(p.Id, p.GRE__c);   // keep the transaction cache current
            if (before == p.GRE__c) continue;
            changed.add(p.Id);
            if (before != null) previousGres.add(before);
        }
        if (changed.isEmpty()) return;
        if (Limits.getQueueableJobs() < Limits.getLimitQueueableJobs() && !System.isQueueable()) {
            System.enqueueJob(new GreSharingService(changed, previousGres));
        } else {
            new GreSharingService(changed, previousGres).recalculate();
        }
    }

    // ================================================================ Direct use (GreReceptionService)
    /** Edit shares on Leads: lead id -> user. Owner / inactive users skipped. */
    public static void shareLeads(Map<Id, Id> userByLead) {
        if (userByLead == null || userByLead.isEmpty()) return;
        Set<Id> active = activeUsers(new Set<Id>(userByLead.values()));
        List<LeadShare> shares = new List<LeadShare>();
        for (Lead l : [SELECT Id, OwnerId FROM Lead WHERE Id IN :userByLead.keySet() AND IsConverted = false]) {
            Id u = userByLead.get(l.Id);
            if (u == null || u == l.OwnerId || !active.contains(u)) continue;
            shares.add(new LeadShare(LeadId = l.Id, UserOrGroupId = u, LeadAccessLevel = ACCESS));
        }
        insertShares(shares, 'shareLeads');
    }

    /** Edit shares on Site Visits: visit id -> user. Owner / inactive users skipped. */
    public static void shareVisits(Map<Id, Id> userByVisit) {
        if (userByVisit == null || userByVisit.isEmpty()) return;
        Set<Id> active = activeUsers(new Set<Id>(userByVisit.values()));
        List<Site_Visit__Share> shares = new List<Site_Visit__Share>();
        for (Site_Visit__c v : [SELECT Id, OwnerId FROM Site_Visit__c WHERE Id IN :userByVisit.keySet()]) {
            Id u = userByVisit.get(v.Id);
            if (u == null || u == v.OwnerId || !active.contains(u)) continue;
            shares.add(new Site_Visit__Share(ParentId = v.Id, UserOrGroupId = u, AccessLevel = ACCESS, RowCause = CAUSE));
        }
        insertShares(shares, 'shareVisits');
    }

    // ================================================================ Project recalculation (queueable)
    private final Set<Id> projectIds;
    private final Set<Id> previousGres;

    public GreSharingService(Set<Id> projectIds, Set<Id> previousGres) {
        this.projectIds = projectIds;
        this.previousGres = previousGres == null ? new Set<Id>() : previousGres;
    }

    public void execute(QueueableContext ctx) {
        recalculate();
    }

    /** Removes the previous GREs' Manual shares on these projects' records, then shares them with the current GRE. */
    public void recalculate() {
        Set<Id> leadIds = new Set<Id>();
        Map<Id, Id> projectOfLead = new Map<Id, Id>();
        for (Lead l : [SELECT Id, Project__c FROM Lead WHERE Project__c IN :projectIds AND IsConverted = false]) {
            leadIds.add(l.Id);
            projectOfLead.put(l.Id, l.Project__c);
        }
        Map<Id, Id> projectOfVisit = new Map<Id, Id>();
        Map<Id, Id> leadOfVisit = new Map<Id, Id>();
        for (Site_Visit__c v : [SELECT Id, Project__c, Lead__c FROM Site_Visit__c WHERE Project__c IN :projectIds]) {
            projectOfVisit.put(v.Id, v.Project__c);
            if (v.Lead__c != null) leadOfVisit.put(v.Id, v.Lead__c);
        }
        Set<Id> allLeadIds = new Set<Id>(leadIds);
        allLeadIds.addAll(leadOfVisit.values());

        try {
            if (!previousGres.isEmpty()) {
                List<SObject> stale = new List<SObject>();
                if (!allLeadIds.isEmpty()) {
                    stale.addAll([SELECT Id FROM LeadShare WHERE LeadId IN :allLeadIds
                                  AND UserOrGroupId IN :previousGres AND RowCause = :CAUSE]);
                }
                if (!projectOfVisit.isEmpty()) {
                    stale.addAll([SELECT Id FROM Site_Visit__Share WHERE ParentId IN :projectOfVisit.keySet()
                                  AND UserOrGroupId IN :previousGres AND RowCause = :CAUSE]);
                }
                if (!stale.isEmpty()) Database.delete(stale, false);
            }
        } catch (Exception e) {
            log('recalculate', 'Old GRE shares not removed: ' + e.getMessage());
        }

        Map<Id, Id> greByProject = gresOf(projectIds);
        Map<Id, Id> userByLead = new Map<Id, Id>();
        for (Id leadId : leadIds) {
            Id gre = greByProject.get(projectOfLead.get(leadId));
            if (gre != null) userByLead.put(leadId, gre);
        }
        Map<Id, Id> userByVisit = new Map<Id, Id>();
        for (Id visitId : projectOfVisit.keySet()) {
            Id gre = greByProject.get(projectOfVisit.get(visitId));
            if (gre == null) continue;
            userByVisit.put(visitId, gre);
            if (leadOfVisit.containsKey(visitId)) userByLead.put(leadOfVisit.get(visitId), gre);
        }
        shareLeads(userByLead);
        shareVisits(userByVisit);

        // An old GRE who still covers other projects keeps access to those projects' records.
        if (!previousGres.isEmpty()) {
            Set<Id> stillCovered = new Map<Id, Project__c>([SELECT Id FROM Project__c
                WHERE GRE__c IN :previousGres AND Id NOT IN :projectIds]).keySet();
            if (!stillCovered.isEmpty()) new GreSharingService(stillCovered, null).recalculate();
        }
    }

    // ================================================================ Helpers
    /** Project -> GRE (null = no GRE), cached for the transaction: the Lead / Site Visit chains save records repeatedly. */
    private static Map<Id, Id> greCache = new Map<Id, Id>();

    private static Map<Id, Id> gresOf(Set<Id> projectIds) {
        Map<Id, Id> out = new Map<Id, Id>();
        if (projectIds == null || projectIds.isEmpty()) return out;
        Set<Id> missing = new Set<Id>();
        for (Id pid : projectIds) if (!greCache.containsKey(pid)) missing.add(pid);
        if (!missing.isEmpty()) {
            for (Id pid : missing) greCache.put(pid, null);
            for (Project__c p : [SELECT Id, GRE__c FROM Project__c WHERE Id IN :missing]) greCache.put(p.Id, p.GRE__c);
        }
        for (Id pid : projectIds) {
            Id gre = greCache.get(pid);
            if (gre != null) out.put(pid, gre);
        }
        return out;
    }

    private static Set<Id> activeUsers(Set<Id> userIds) {
        return new Map<Id, User>([SELECT Id FROM User WHERE Id IN :userIds AND IsActive = true]).keySet();
    }

    private static void insertShares(List<SObject> shares, String action) {
        if (shares.isEmpty()) return;
        List<Database.SaveResult> results = Database.insert(shares, false);
        List<String> errors = new List<String>();
        for (Integer i = 0; i < results.size(); i++) {
            if (!results[i].isSuccess()) errors.add(String.valueOf(shares[i]) + ': ' + results[i].getErrors()[0].getMessage());
        }
        if (!errors.isEmpty()) log(action, String.join(errors, '\n'));
    }

    private static void log(String action, String message) {
        try {
            Database.insert(new Integration_Log__c(Apex_Class__c = ('GreSharingService.' + action).left(255),
                Status_Code__c = 'ERROR', Error_Message__c = message.abbreviate(32000)), false);
        } catch (Exception ignore) {
            System.debug(LoggingLevel.ERROR, 'GRE sharing log failed: ' + message);
        }
    }
}