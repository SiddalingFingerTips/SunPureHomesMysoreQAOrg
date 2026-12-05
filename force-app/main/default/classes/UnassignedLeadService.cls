/**
 * UnassignedLeadService (BRD 4 - leads in the Unassigned bucket)
 * ----------------------------------------------------------------
 * Backs the "unassignedLeads" Home page card. Members of the unassigned queue
 * (Lead SLA Setting.Unassigned_Queue__c; members = CRM Admin role) see the
 * leads waiting in the queue and bulk-reassign them to a Sales Coordinator
 * (an active member of the Sales Coordinator Round Robin).
 *
 * Mode INACTIVE (second Home page card): open leads flagged Inactive (no activity /
 * follow-up for Lead SLA Setting.Inactive_After_Days__c working days) with their current
 * owner - the same people reassign them to another Sales Coordinator.
 *
 * Reassigning changes the Lead Owner, so LeadTrigger keeps the Sales
 * Coordinator field in step (RoundRobinService.alignCoordinator) and starts the
 * SLA clock for the new owner (LeadSlaService.onBeforeUpdate).
 */
public without sharing class UnassignedLeadService {

    public class LeadRow {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public String phone;
        @AuraEnabled public String source;
        @AuraEnabled public String project;
        @AuraEnabled public Datetime createdDate;
        @AuraEnabled public String owner;              // INACTIVE mode: current owner
        @AuraEnabled public String ownerProfile;       // INACTIVE mode: owner's profile
        @AuraEnabled public Datetime lastActivity;     // INACTIVE mode
        @AuraEnabled public String status;             // INACTIVE mode
    }

    public static final String MODE_INACTIVE = 'INACTIVE';

    public class Coordinator {
        @AuraEnabled public Id userId;
        @AuraEnabled public String name;
        @AuraEnabled public Boolean available;
    }

    public class State {
        @AuraEnabled public Boolean canReassign = false;
        @AuraEnabled public String queueName;
        @AuraEnabled public List<LeadRow> leads = new List<LeadRow>();
        @AuraEnabled public List<Coordinator> coordinators = new List<Coordinator>();
    }

    public class Result {
        @AuraEnabled public Integer assigned = 0;
        @AuraEnabled public List<String> errors = new List<String>();
    }

    @AuraEnabled
    public static State getState() {
        return getStateFor(null);
    }

    /** mode: null / UNASSIGNED = leads in the queue; INACTIVE = inactive open leads. */
    @AuraEnabled
    public static State getStateFor(String mode) {
        State s = new State();
        Id queueId = UserAvailabilityService.fallbackQueue();
        if (queueId == null || !canReassign(queueId)) return s;
        s.canReassign = true;
        s.queueName = [SELECT Name FROM Group WHERE Id = :queueId].Name;

        Integer max = Math.max(1, LeadSlaService.minutesOf(LeadSlaService.setting().Unassigned_Lead_List_Limit__c));
        List<Lead> found = leadsFor(mode, queueId, null, max);
        Set<Id> ownerIds = new Set<Id>();
        for (Lead l : found) ownerIds.add(l.OwnerId);
        Map<Id, String> ownerName = new Map<Id, String>();
        Map<Id, String> ownerProfile = new Map<Id, String>();
        for (User u : [SELECT Id, Name, Profile.Name FROM User WHERE Id IN :ownerIds]) {
            ownerName.put(u.Id, u.Name);
            ownerProfile.put(u.Id, u.Profile?.Name);
        }
        for (Group g : [SELECT Id, Name FROM Group WHERE Id IN :ownerIds]) ownerName.put(g.Id, g.Name);
        for (Lead l : found) {
            LeadRow r = new LeadRow();
            r.id = l.Id;
            r.name = l.Name;
            r.phone = l.Phone;
            r.source = l.LeadSource;
            r.project = l.Project__r == null ? null : l.Project__r.Name;
            r.createdDate = l.CreatedDate;
            r.owner = ownerName.get(l.OwnerId);
            r.ownerProfile = ownerProfile.get(l.OwnerId);
            r.lastActivity = l.Last_Activity_Date_Time__c;
            r.status = l.Status;
            s.leads.add(r);
        }
        for (User u : coordinatorUsers()) {
            Coordinator c = new Coordinator();
            c.userId = u.Id;
            c.name = u.Name;
            c.available = u.Available__c == true;
            s.coordinators.add(c);
        }
        return s;
    }

    /** Bulk reassign the selected queue leads to one Sales Coordinator. */
    @AuraEnabled
    public static Result reassign(List<Id> leadIds, Id coordinatorId) {
        return reassignFor(leadIds, coordinatorId, null);
    }

    @AuraEnabled
    public static Result reassignFor(List<Id> leadIds, Id coordinatorId, String mode) {
        Id queueId = UserAvailabilityService.fallbackQueue();
        if (queueId == null || !canReassign(queueId)) {
            throw new AuraHandledException(Label.Unassigned_Leads_Not_Allowed);
        }
        Boolean validTarget = false;
        for (User u : coordinatorUsers()) if (u.Id == coordinatorId) validTarget = true;
        if (!validTarget) throw new AuraHandledException(Label.Unassigned_Leads_Invalid_Coordinator);

        List<Lead> updates = new List<Lead>();
        for (Lead l : leadsFor(mode, queueId, leadIds, leadIds.size())) {
            if (l.OwnerId == coordinatorId) continue;
            Lead u = new Lead(Id = l.Id, OwnerId = coordinatorId);
            // new owner starts fresh (the SLA engine also restarts the clock on owner change)
            if (mode == MODE_INACTIVE) { u.Inactive__c = false; u.Inactivity_Notified__c = false; }
            updates.add(u);
        }
        Result r = new Result();
        Database.SaveResult[] res = Database.update(updates, false);
        for (Integer i = 0; i < res.size(); i++) {
            if (res[i].isSuccess()) r.assigned++;
            else r.errors.add(updates[i].Id + ': ' + res[i].getErrors()[0].getMessage());
        }
        return r;
    }

    // ---------------------------------------------------------------- helpers

    /** Leads of the card: queue leads, or open inactive leads owned by users. */
    private static List<Lead> leadsFor(String mode, Id queueId, List<Id> onlyIds, Integer max) {
        String soql = 'SELECT Id, Name, Phone, LeadSource, Project__r.Name, CreatedDate, OwnerId, Status, Last_Activity_Date_Time__c'
                    + ' FROM Lead WHERE IsConverted = false';
        if (mode == MODE_INACTIVE) {
            soql += ' AND Inactive__c = true AND Status NOT IN :closed AND OwnerId != :queueId'
                  + (LeadSlaService.inactivityStatuses().isEmpty() ? '' : ' AND Status IN :idleStatuses')
                  + ' ORDER BY Last_Activity_Date_Time__c ASC NULLS FIRST';
        } else {
            soql += ' AND OwnerId = :queueId ORDER BY CreatedDate';
        }
        if (onlyIds != null) soql = soql.replace(' FROM Lead WHERE ', ' FROM Lead WHERE Id IN :onlyIds AND ');
        soql += ' LIMIT :max';
        Map<String, Object> binds = new Map<String, Object>{
            'queueId' => queueId, 'onlyIds' => onlyIds, 'max' => max, 'closed' => LeadSlaService.closedStatuses(),
            'idleStatuses' => LeadSlaService.inactivityStatuses() };
        return (List<Lead>) Database.queryWithBinds(soql, binds, AccessLevel.SYSTEM_MODE);
    }

    /** Queue members (direct or via role) and admins (Modify All Data) can reassign. */
    @TestVisible
    private static Boolean canReassign(Id queueId) {
        Id me = UserInfo.getUserId();
        if ([SELECT Profile.PermissionsModifyAllData FROM User WHERE Id = :me].Profile.PermissionsModifyAllData) return true;
        return UserAvailabilityService.queueMemberUsers(queueId).contains(me);
    }

    /** Active users of the active Sales Coordinator Round Robin. */
    private static List<User> coordinatorUsers() {
        Set<Id> ids = new Set<Id>();
        String pool = RoundRobinService.SALES_COORDINATOR;
        for (Round_Robin_Member__c m : [SELECT User__c FROM Round_Robin_Member__c
                                        WHERE Active__c = true AND Round_Robin__r.Active__c = true
                                          AND Round_Robin__r.User_Type__c = :pool AND User__r.IsActive = true]) {
            ids.add(m.User__c);
        }
        return [SELECT Id, Name, Available__c FROM User WHERE Id IN :ids ORDER BY Name];
    }
}