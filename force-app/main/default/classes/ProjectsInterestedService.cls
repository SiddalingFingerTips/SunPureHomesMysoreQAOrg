/**
 * ProjectsInterestedService
 * -------------------------
 * Lead.Projects_Interested__c = every project the customer is dealing with:
 *   "<main project> (main)[ - <stage>] · <other project>[ - <stage>] · ..."
 * Main = the Lead's Project. Others come from the Lead's Opportunities (one deal per project,
 * shown with its stage), Related Sources (enquiries) and Site Visits, oldest first, then the
 * projects named by the latest enquiry of a lead channel (Projects Requested: API key
 * projectsInterested) - matched to a Project like the intake does, else shown as sent.
 * Refreshed after Related Source / Opportunity / Site Visit saves and when the Lead's Project
 * changes - asynchronously when possible (the Lead update runs the Lead automation).
 */
public without sharing class ProjectsInterestedService implements Queueable {

    private Set<Id> leadIds;
    public ProjectsInterestedService(Set<Id> leadIds) { this.leadIds = leadIds; }
    public void execute(QueueableContext ctx) { refreshNow(leadIds); }

    @TestVisible private static Boolean running = false;

    /** Records saved: refresh their Leads when one of the watched fields is new or changed. */
    public static void fromRecords(List<SObject> recs, Map<Id, SObject> oldMap, String leadField, List<String> watch) {
        if (running) return;
        Set<Id> ids = new Set<Id>();
        for (SObject r : recs) {
            Id leadId = (Id) r.get(leadField);
            if (leadId == null) continue;
            SObject old = oldMap == null ? null : oldMap.get(r.Id);
            Boolean changed = old == null;
            for (String f : watch) if (!changed && r.get(f) != old.get(f)) changed = true;
            if (changed) ids.add(leadId);
        }
        refresh(ids);
    }

    public static void refresh(Set<Id> ids) {
        ids.remove(null);
        if (ids.isEmpty() || running) return;
        Boolean canQueue = !System.isFuture() && !System.isBatch() && !System.isQueueable()
            && Limits.getQueueableJobs() < Limits.getLimitQueueableJobs();
        if (canQueue) System.enqueueJob(new ProjectsInterestedService(ids));
        else refreshNow(ids);
    }

    public static void refreshNow(Set<Id> ids) {
        Map<Id, Lead> leads = new Map<Id, Lead>([SELECT Id, Project__c, Project__r.Name, Projects_Interested__c, Projects_Requested__c FROM Lead WHERE Id IN :ids]);
        if (leads.isEmpty()) return;
        // per Lead: project order (oldest first) and the deal stage of each project
        Map<Id, List<Id>> order = new Map<Id, List<Id>>();
        Map<Id, Map<Id, String>> stageOf = new Map<Id, Map<Id, String>>();
        Map<Id, String> names = new Map<Id, String>();
        for (Id l : leads.keySet()) { order.put(l, new List<Id>()); stageOf.put(l, new Map<Id, String>()); }
        Map<String, Opportunity> deal = new Map<String, Opportunity>();
        for (Opportunity o : [SELECT Lead__c, Project__c, Project__r.Name, StageName, IsClosed, CreatedDate FROM Opportunity
                              WHERE Lead__c IN :ids AND Project__c != null ORDER BY CreatedDate]) {
            add(order, names, o.Lead__c, o.Project__c, o.Project__r.Name);
            String k = o.Lead__c + '|' + o.Project__c;
            Opportunity cur = deal.get(k);
            if (cur == null || cur.IsClosed || !o.IsClosed) deal.put(k, o);   // open one wins, else the latest
        }
        for (Opportunity o : deal.values()) stageOf.get(o.Lead__c).put(o.Project__c, o.StageName);
        for (Re_Enquiry__c r : [SELECT Lead__c, Project__c, Project__r.Name FROM Re_Enquiry__c
                                WHERE Lead__c IN :ids AND Project__c != null ORDER BY CreatedDate]) {
            add(order, names, r.Lead__c, r.Project__c, r.Project__r.Name);
        }
        for (Site_Visit__c v : [SELECT Lead__c, Project__c, Project__r.Name FROM Site_Visit__c
                                WHERE Lead__c IN :ids AND Project__c != null ORDER BY CreatedDate]) {
            add(order, names, v.Lead__c, v.Project__c, v.Project__r.Name);
        }
        // projects named by the latest enquiry: after the recorded ones, unknown names as sent
        Map<Id, List<String>> unmatched = new Map<Id, List<String>>();
        List<Project__c> allProjects;
        for (Lead l : leads.values()) {
            if (String.isBlank(l.Projects_Requested__c)) continue;
            if (allProjects == null) allProjects = [SELECT Id, Name FROM Project__c];
            unmatched.put(l.Id, new List<String>());
            for (String raw : l.Projects_Requested__c.split('[,;|\\n·]')) {
                String name = raw.trim();
                if (String.isBlank(name)) continue;
                Project__c p = match(name, allProjects);
                if (p != null) add(order, names, l.Id, p.Id, p.Name);
                else if (!unmatched.get(l.Id).contains(name)) unmatched.get(l.Id).add(name);
            }
        }
        List<Lead> updates = new List<Lead>();
        for (Lead l : leads.values()) {
            List<String> parts = new List<String>();
            Id main = l.Project__c;
            if (main != null) {
                names.put(main, l.Project__r.Name);
                parts.add(part(String.format(Label.Projects_Interested_Main, new List<Object>{ l.Project__r.Name }), stageOf.get(l.Id).get(main)));
            }
            for (Id p : order.get(l.Id)) {
                if (p == main) continue;
                parts.add(part(names.get(p), stageOf.get(l.Id).get(p)));
            }
            if (unmatched.containsKey(l.Id)) parts.addAll(unmatched.get(l.Id));
            String value = parts.isEmpty() ? null : String.join(parts, ' · ').abbreviate(255);
            if (value != l.Projects_Interested__c) updates.add(new Lead(Id = l.Id, Projects_Interested__c = value));
        }
        if (updates.isEmpty()) return;
        running = true;
        try {
            for (Database.SaveResult r : Database.update(updates, false)) {
                if (!r.isSuccess()) System.debug(LoggingLevel.WARN, 'Projects Interested not updated: ' + r.getErrors()[0].getMessage());
            }
        } finally {
            running = false;
        }
    }

    private static void add(Map<Id, List<Id>> order, Map<Id, String> names, Id leadId, Id projectId, String name) {
        if (!order.containsKey(leadId)) return;
        names.put(projectId, name);
        if (!order.get(leadId).contains(projectId)) order.get(leadId).add(projectId);
    }

    /** Project by name like the lead intake: exact (any case), else the only project containing it. */
    @TestVisible
    private static Project__c match(String name, List<Project__c> projects) {
        String key = name.trim().toLowerCase();
        for (Project__c p : projects) if (p.Name != null && p.Name.trim().toLowerCase() == key) return p;
        if (key.length() < 3) return null;
        Project__c hit;
        for (Project__c p : projects) {
            if (p.Name == null || !p.Name.toLowerCase().contains(key)) continue;
            if (hit != null) return null;   // more than one project contains it
            hit = p;
        }
        return hit;
    }

    private static String part(String name, String stage) {
        return String.isBlank(stage) ? name : name + ' – ' + stage;
    }
}