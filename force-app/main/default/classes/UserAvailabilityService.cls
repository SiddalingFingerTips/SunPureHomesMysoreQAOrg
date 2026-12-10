/**
 * UserAvailabilityService (BRD 4 / 4.1 - User Availability)
 * ------------------------------------------------------------
 * Backs the "userAvailability" Home page toggle.
 *
 *  - Every Round Robin member sees two toggles: Working / On Leave
 *    (Round_Robin_Member__c.Working__c, one toggle per user = all their active member
 *    records) and Available / Offline (User.Available__c).
 *  - A manager also sees the Round Robin members who report to them; an admin
 *    (Modify All Data, a member of the CRM Admin group from Lead SLA Setting, or a user with
 *    custom permission Manage_User_Availability - Sales Managers and Sales Head) sees every
 *    Round Robin member. Both can switch them.
 *  - Leave also switches the user Offline and locks the Availability toggle;
 *    Working again switches the user back to Available.
 *  - RoundRobinService: members on Leave never get records. Among Working members
 *    the Available ones are preferred; when every Working member is Offline the
 *    rotation continues over the Working members. When nobody is Working (all on
 *    Leave / inactive) a Lead goes to the fallback admin user (fallbackAdmin: active
 *    user with the System Administrator profile), else to the unassigned bucket
 *    queue (fallbackQueue), and the CRM Admin group gets an alert. A Site Visit /
 *    Opportunity keeps its owner in that case (unchanged).
 */
public without sharing class UserAvailabilityService {

    public class Member {
        @AuraEnabled public Id userId;
        @AuraEnabled public String name;
        @AuraEnabled public String username;
        @AuraEnabled public String manager;
        @AuraEnabled public String profile;
        @AuraEnabled public String pool;
        @AuraEnabled public Boolean available;   // Available (true) / Offline (false)
        @AuraEnabled public Boolean working;     // Working (true) / On Leave (false)
        @AuraEnabled public String updatedInfo;
        @AuraEnabled public Date leaveFrom;      // planned leave (Round_Robin_Member__c.Leave_From__c / Leave_To__c)
        @AuraEnabled public Date leaveTo;
    }

    /** Working__c picklist values of Round_Robin_Member__c. */
    public static final String STATUS_WORKING = 'Working';
    public static final String STATUS_LEAVE   = 'Leave';

    /** Profile of the user who gets Leads when nobody in the pool is Working. */
    @TestVisible
    private static String FALLBACK_ADMIN_PROFILE = 'System Administrator';

    public class State {
        @AuraEnabled public Member me;
        @AuraEnabled public Boolean isMember = false;   // own toggle shown only to Round Robin members
        @AuraEnabled public Boolean canManage = false;
        @AuraEnabled public Integer pageSize;          // rows per page (Lead SLA Setting)
        @AuraEnabled public List<Member> team = new List<Member>();
    }

    // ---------------------------------------------------------------- LWC

    @AuraEnabled
    public static State getState() {
        Id meId = UserInfo.getUserId();
        Boolean admin = isAdmin(meId);

        // Availability applies to every active Round Robin (Sales Coordinator and Sales Manager).
        Map<Id, String> poolByUser = new Map<Id, String>();
        Map<Id, Boolean> workingByUser = new Map<Id, Boolean>();   // false when any member record is on Leave
        Map<Id, Round_Robin_Member__c> leaveByUser = new Map<Id, Round_Robin_Member__c>();
        for (Round_Robin_Member__c m : [SELECT User__c, Working__c, Leave_From__c, Leave_To__c, Round_Robin__r.User_Type__c FROM Round_Robin_Member__c
                                        WHERE Active__c = true AND Round_Robin__r.Active__c = true
                                          AND User__r.IsActive = true]) {
            String p = m.Round_Robin__r.User_Type__c;
            poolByUser.put(m.User__c, poolByUser.containsKey(m.User__c) ? poolByUser.get(m.User__c) + ', ' + p : p);
            workingByUser.put(m.User__c, isWorking(m) && workingByUser.get(m.User__c) != false);
            if (m.Leave_To__c != null && !leaveByUser.containsKey(m.User__c)) leaveByUser.put(m.User__c, m);
        }

        Set<Id> ids = new Set<Id>(poolByUser.keySet());
        ids.add(meId);
        State s = new State();
        for (User u : [SELECT Id, Name, Username, ManagerId, Manager.Name, Profile.Name, Available__c,
                              Availability_Updated_On__c, Availability_Updated_By__c
                       FROM User WHERE Id IN :ids ORDER BY Name]) {
            Member m = toMember(u, poolByUser.get(u.Id), workingByUser.get(u.Id) != false);
            if (leaveByUser.containsKey(u.Id)) {
                m.leaveFrom = leaveByUser.get(u.Id).Leave_From__c;
                m.leaveTo = leaveByUser.get(u.Id).Leave_To__c;
            }
            if (u.Id == meId) {
                s.me = m;
            } else if (admin || u.ManagerId == meId) {
                s.team.add(m);
            }
        }
        s.isMember = poolByUser.containsKey(meId);
        s.canManage = admin || !s.team.isEmpty();
        s.pageSize = Math.max(1, LeadSlaService.minutesOf(LeadSlaService.setting().Availability_Page_Size__c));
        return s;
    }

    /** Available / Offline (self, the user's manager or an admin). Not Available while on Leave. */
    @AuraEnabled
    public static State setAvailability(Id userId, Boolean available) {
        checkAccess(userId);
        if (available == true && !memberRecords(userId, true).isEmpty()) {
            throw new AuraHandledException(Label.User_Availability_On_Leave_Error);
        }
        update stamp(new User(Id = userId, Available__c = available == true));
        return getState();
    }

    /**
     * Working / On Leave (self, the user's manager or an admin): every active member record
     * of the user is set, and Availability follows (Leave -> Offline, Working -> Available).
     */
    @AuraEnabled
    public static State setWorking(Id userId, Boolean working) {
        checkAccess(userId);
        List<Round_Robin_Member__c> members = memberRecords(userId, false);
        for (Round_Robin_Member__c m : members) m.Working__c = (working == true) ? STATUS_WORKING : STATUS_LEAVE;
        if (!members.isEmpty()) update members;
        // User is a setup object: updating it in the same transaction as the member records
        // is a mixed DML error, so Availability follows in a future call. Until it lands the
        // state is derived (available = working AND User.Available__c), see toMember.
        updateAvailability(userId, working == true);
        return getState();
    }

    @future
    private static void updateAvailability(Id userId, Boolean available) {
        update stamp(new User(Id = userId, Available__c = available));
    }

    // ---------------------------------------------------------------- planned leave

    /**
     * Planned leave (self, the user's manager or an admin): dates on every active member record of
     * the user. A leave that covers today puts the user On Leave now; the daily job (UserLeaveScheduler)
     * starts later leaves on their first day and brings the user back to Working the day after the last.
     * Both dates blank = no planned leave (a leave already running is ended: back to Working).
     */
    @AuraEnabled
    public static State setLeave(Id userId, Date leaveFrom, Date leaveTo) {
        checkAccess(userId);
        Date today = Date.today();
        Boolean clearing = leaveFrom == null && leaveTo == null;
        if (!clearing && (leaveFrom == null || leaveTo == null || leaveFrom > leaveTo || leaveTo < today)) {
            AuraHandledException e = new AuraHandledException(Label.User_Availability_Leave_Invalid);
            e.setMessage(Label.User_Availability_Leave_Invalid);
            throw e;
        }
        List<Round_Robin_Member__c> members = memberRecords(userId, false);
        Boolean wasPlannedLeave = false;
        for (Round_Robin_Member__c m : members) {
            if (m.Leave_From__c != null && m.Leave_From__c <= today && m.Leave_To__c >= today && !isWorking(m)) wasPlannedLeave = true;
            m.Leave_From__c = leaveFrom;
            m.Leave_To__c = leaveTo;
        }
        Boolean onLeaveNow = !clearing && leaveFrom <= today;
        Boolean backNow = clearing && wasPlannedLeave;
        for (Round_Robin_Member__c m : members) {
            if (onLeaveNow) m.Working__c = STATUS_LEAVE;
            else if (backNow) m.Working__c = STATUS_WORKING;
        }
        if (!members.isEmpty()) update members;
        if (onLeaveNow || backNow) updateAvailability(userId, backNow);
        return getState();
    }

    /** Daily (UserLeaveScheduler): leaves starting today begin; leaves that ended yesterday or before finish. */
    public static void applyLeaveDates(Date today) {
        Map<Id, Boolean> availableByUser = new Map<Id, Boolean>();
        List<Round_Robin_Member__c> updates = new List<Round_Robin_Member__c>();
        for (Round_Robin_Member__c m : [SELECT Id, User__c, Working__c, Leave_From__c, Leave_To__c FROM Round_Robin_Member__c
                                        WHERE Active__c = true AND Leave_To__c != null]) {
            if (m.Leave_To__c < today) {
                // leave over: back to Working, dates cleared
                updates.add(new Round_Robin_Member__c(Id = m.Id, Working__c = STATUS_WORKING, Leave_From__c = null, Leave_To__c = null));
                availableByUser.put(m.User__c, true);
            } else if (m.Leave_From__c != null && m.Leave_From__c <= today && isWorking(m)) {
                updates.add(new Round_Robin_Member__c(Id = m.Id, Working__c = STATUS_LEAVE));
                availableByUser.put(m.User__c, false);
            }
        }
        if (updates.isEmpty()) return;
        update updates;
        Set<Id> back = new Set<Id>(), away = new Set<Id>();
        for (Id u : availableByUser.keySet()) {
            if (availableByUser.get(u)) back.add(u); else away.add(u);
        }
        if (!back.isEmpty()) updateAvailabilities(back, true);
        if (!away.isEmpty()) updateAvailabilities(away, false);
    }

    @future
    private static void updateAvailabilities(Set<Id> userIds, Boolean available) {
        List<User> us = new List<User>();
        for (Id u : userIds) us.add(stamp(new User(Id = u, Available__c = available)));
        update us;
    }

    /** Blank Working__c (members created before the field) counts as Working. */
    public static Boolean isWorking(Round_Robin_Member__c m) {
        return m.Working__c != STATUS_LEAVE;
    }

    /** Active member records of the user in active Round Robins (only the ones on Leave when onLeaveOnly). */
    private static List<Round_Robin_Member__c> memberRecords(Id userId, Boolean onLeaveOnly) {
        List<Round_Robin_Member__c> result = new List<Round_Robin_Member__c>();
        for (Round_Robin_Member__c m : [SELECT Id, Working__c, Leave_From__c, Leave_To__c FROM Round_Robin_Member__c
                                        WHERE User__c = :userId AND Active__c = true AND Round_Robin__r.Active__c = true]) {
            if (!onLeaveOnly || !isWorking(m)) result.add(m);
        }
        return result;
    }

    /** Self, the user's manager or an admin; returns the target user. */
    private static User checkAccess(Id userId) {
        Id meId = UserInfo.getUserId();
        User target = [SELECT Id, ManagerId FROM User WHERE Id = :userId];
        if (userId != meId && target.ManagerId != meId && !isAdmin(meId)) {
            throw new AuraHandledException(Label.User_Availability_Not_Allowed);
        }
        return target;
    }

    private static User stamp(User u) {
        u.Availability_Updated_On__c = System.now();
        u.Availability_Updated_By__c = UserInfo.getName();
        return u;
    }

    // ---------------------------------------------------------------- Round Robin alert

    /**
     * Owner when nobody in a Round Robin is Available: the unassigned bucket queue
     * (members = Admin role) named in Lead SLA Setting.Unassigned_Queue__c.
     * Null when none is configured.
     */
    public static Id fallbackQueue() {
        String queueName = LeadSlaService.setting().Unassigned_Queue__c;
        if (String.isBlank(queueName)) return null;
        List<Group> q = [SELECT Id FROM Group WHERE Type = 'Queue' AND DeveloperName = :queueName LIMIT 1];
        return q.isEmpty() ? null : q[0].Id;
    }

    /**
     * Owner when nobody in a Round Robin is Working (all on Leave or inactive): an active
     * user with the fallback admin profile - a CRM Admin group member first, else the
     * oldest one. Null when no such user exists.
     */
    public static Id fallbackAdmin() {
        List<User> admins = [SELECT Id FROM User WHERE IsActive = true AND Profile.Name = :FALLBACK_ADMIN_PROFILE
                             ORDER BY CreatedDate, Id];
        if (admins.isEmpty()) return null;
        Set<String> crmAdmins = groupUsers(LeadSlaService.setting().CRM_Admin_Group__c);
        for (User u : admins) {
            if (crmAdmins.contains(u.Id)) return u.Id;
        }
        return admins[0].Id;
    }

    /**
     * Nobody in the pool is Available: bell to the members of the bucket queue
     * (users in its member roles + direct user members). assignedTo = the bucket
     * queue, the fallback admin user (alerted directly), or null when neither is set
     * (then the CRM Admin group is alerted).
     */
    public static void alertNoneAvailable(String userType, Integer count, Id assignedTo) {
        try {
            Lead_SLA_Setting__mdt s = LeadSlaService.setting();
            String typeName = s.Notification_Type__c;
            if (String.isBlank(typeName)) return;
            Boolean toUser = assignedTo != null && assignedTo.getSObjectType() == User.SObjectType;
            Set<String> to = toUser ? new Set<String>{ assignedTo }
                : assignedTo != null ? queueMemberUsers(assignedTo) : groupUsers(s.CRM_Admin_Group__c);
            List<CustomNotificationType> t = [SELECT Id FROM CustomNotificationType WHERE DeveloperName = :typeName LIMIT 1];
            if (to.isEmpty() || t.isEmpty()) return;
            Messaging.CustomNotification n = new Messaging.CustomNotification();
            n.setNotificationTypeId(t[0].Id);
            n.setTitle(String.format(Label.User_Availability_None_Title, new List<Object>{ userType }));
            if (assignedTo == null) {
                n.setBody(String.format(Label.User_Availability_None_Body_Kept, new List<Object>{ userType, String.valueOf(count) }));
            } else if (toUser) {
                n.setBody(String.format(Label.User_Availability_None_Body_Admin, new List<Object>{ userType, String.valueOf(count) }));
            } else {
                String queueName = [SELECT Name FROM Group WHERE Id = :assignedTo].Name;
                n.setBody(String.format(Label.User_Availability_None_Body, new List<Object>{ userType, String.valueOf(count), queueName }));
            }
            n.setTargetPageRef('{"type":"standard__objectPage","attributes":{"objectApiName":"Lead","actionName":"list"}}');
            if (!Test.isRunningTest()) n.send(to);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Availability alert failed: ' + e.getMessage());
        }
    }

    // ---------------------------------------------------------------- helpers

    /** Active users of a queue: direct user members + users in member roles. */
    public static Set<String> queueMemberUsers(Id queueId) {
        Set<String> users = new Set<String>();
        Set<Id> groupIds = new Set<Id>();
        for (GroupMember gm : [SELECT UserOrGroupId FROM GroupMember WHERE GroupId = :queueId]) {
            if (gm.UserOrGroupId.getSObjectType() == User.SObjectType) users.add(gm.UserOrGroupId);
            else groupIds.add(gm.UserOrGroupId);
        }
        Set<Id> roleIds = new Set<Id>();
        for (Group g : [SELECT RelatedId FROM Group WHERE Id IN :groupIds AND Type IN ('Role', 'RoleAndSubordinates')]) {
            if (g.RelatedId != null) roleIds.add(g.RelatedId);
        }
        if (!roleIds.isEmpty()) {
            for (User u : [SELECT Id FROM User WHERE UserRoleId IN :roleIds AND IsActive = true]) users.add(u.Id);
        }
        return users;
    }

    private static Set<String> groupUsers(String groupName) {
        Set<String> users = new Set<String>();
        if (String.isBlank(groupName)) return users;
        for (GroupMember gm : [SELECT UserOrGroupId FROM GroupMember WHERE Group.DeveloperName = :groupName]) {
            if (gm.UserOrGroupId.getSObjectType() == User.SObjectType) users.add(gm.UserOrGroupId);
        }
        return users;
    }

    private static Member toMember(User u, String pool, Boolean working) {
        Member m = new Member();
        m.userId = u.Id;
        m.name = u.Name;
        m.username = u.Username;
        m.manager = u.Manager == null ? null : u.Manager.Name;
        m.profile = u.Profile == null ? null : u.Profile.Name;
        m.pool = pool;
        m.working = working;
        m.available = working && u.Available__c == true;   // on Leave always shows Offline
        m.updatedInfo = u.Availability_Updated_On__c == null ? null
            : u.Availability_Updated_On__c.format(Label.Lead_SLA_Date_Format) + ' - ' + u.Availability_Updated_By__c;
        return m;
    }

    /** Custom permission: Sales Managers / Sales Head see and switch every Round Robin member, like an admin. */
    public static final String MANAGE_ALL_PERMISSION = 'Manage_User_Availability';

    @TestVisible
    private static Boolean isAdmin(Id userId) {
        if (userId == UserInfo.getUserId() && FeatureManagement.checkPermission(MANAGE_ALL_PERMISSION)) return true;
        User u = [SELECT Profile.PermissionsModifyAllData FROM User WHERE Id = :userId];
        if (u.Profile.PermissionsModifyAllData) return true;
        String groupName = LeadSlaService.setting().CRM_Admin_Group__c;
        return String.isNotBlank(groupName)
            && [SELECT COUNT() FROM GroupMember WHERE Group.DeveloperName = :groupName AND UserOrGroupId = :userId] > 0;
    }
}