@isTest
private class UserAvailabilityServiceTest {

    private static User newUser(String alias, Id managerId) {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
        return new User(Username = alias + '.' + Crypto.getRandomInteger() + '@avail.test', LastName = alias,
            Email = alias + '@avail.test', Alias = alias.left(8), ProfileId = p.Id, ManagerId = managerId,
            TimeZoneSidKey = 'Asia/Kolkata', LocaleSidKey = 'en_IN', LanguageLocaleKey = 'en_US',
            EmailEncodingKey = 'UTF-8', Available__c = true);
    }

    /** rep1 + rep2 (report to mgr) in an active Sales Coordinator pool. */
    private static Map<String, User> setup() {
        Map<String, User> u = new Map<String, User>();
        System.runAs(new User(Id = UserInfo.getUserId())) {
            User mgr = newUser('avmgr', null);
            insert mgr;
            User rep1 = newUser('avrep1', mgr.Id);
            User rep2 = newUser('avrep2', mgr.Id);
            User other = newUser('avother', null);
            insert new List<User>{ rep1, rep2, other };
            u.put('mgr', mgr); u.put('rep1', rep1); u.put('rep2', rep2); u.put('other', other);
        }
        Round_Robin__c pool = new Round_Robin__c(User_Type__c = RoundRobinService.SALES_COORDINATOR, Active__c = true);
        insert pool;
        insert new List<Round_Robin_Member__c>{
            new Round_Robin_Member__c(Round_Robin__c = pool.Id, User__c = u.get('rep1').Id, Active__c = true),
            new Round_Robin_Member__c(Round_Robin__c = pool.Id, User__c = u.get('rep2').Id, Active__c = true)
        };
        return u;
    }

    private static void setAvailable(Id userId, Boolean value) {
        System.runAs(new User(Id = UserInfo.getUserId())) {
            update new User(Id = userId, Available__c = value);
        }
    }

    @isTest
    static void roundRobinSkipsUnavailableUsers() {
        Map<String, User> u = setup();
        setAvailable(u.get('rep1').Id, false);
        Test.startTest();
        List<Id> picks = RoundRobinService.nextUsers(RoundRobinService.SALES_COORDINATOR,
            new List<Set<Id>>{ new Set<Id>(), new Set<Id>(), new Set<Id>() });
        Test.stopTest();
        for (Id p : picks) System.assertEquals(u.get('rep2').Id, p, 'only the Available user gets leads');
    }

    @isTest
    static void salesManagerPoolAlsoSkipsUnavailable() {
        Map<String, User> u = setup();
        Round_Robin__c smPool = new Round_Robin__c(User_Type__c = RoundRobinService.SALES_MANAGER, Active__c = true);
        insert smPool;
        insert new List<Round_Robin_Member__c>{
            new Round_Robin_Member__c(Round_Robin__c = smPool.Id, User__c = u.get('mgr').Id, Active__c = true),
            new Round_Robin_Member__c(Round_Robin__c = smPool.Id, User__c = u.get('other').Id, Active__c = true)
        };
        setAvailable(u.get('mgr').Id, false);
        Test.startTest();
        List<Id> picks = RoundRobinService.nextUsers(RoundRobinService.SALES_MANAGER,
            new List<Set<Id>>{ new Set<Id>(), new Set<Id>() });
        Test.stopTest();
        for (Id p : picks) System.assertEquals(u.get('other').Id, p, 'unavailable Sales Manager is skipped');

        // Nobody Available in the Sales Manager pool: normal rotation over Active members (no queue).
        setAvailable(u.get('other').Id, false);
        List<Id> none = RoundRobinService.nextUsers(RoundRobinService.SALES_MANAGER, new List<Set<Id>>{ new Set<Id>() });
        System.assertNotEquals(null, none[0], 'Sales Manager pool still rotates');
        System.assert(none[0] == u.get('mgr').Id || none[0] == u.get('other').Id, 'an Active member is picked');
    }

    /** Bucket queue (Lead) + CRM Admin group; settings point to both. */
    private static Id bucketQueue(Id adminId) {
        Group q = new Group(Name = 'Avail Test Bucket', DeveloperName = 'Avail_Test_Bucket_X1', Type = 'Queue');
        Group g = new Group(Name = 'Avail Test Admins', DeveloperName = 'Avail_Test_Admins_X1');
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert new List<Group>{ q, g };
            insert new QueueSobject(QueueId = q.Id, SobjectType = 'Lead');
            insert new GroupMember(GroupId = g.Id, UserOrGroupId = adminId);
        }
        LeadSlaService.settingOverride = new Lead_SLA_Setting__mdt(
            Active__c = true, CRM_Admin_Group__c = g.DeveloperName, Notification_Type__c = 'Lead_SLA_Alert',
            Unassigned_Queue__c = q.DeveloperName);
        return q.Id;
    }

    private static void setLeave(Id userId) {
        List<Round_Robin_Member__c> ms = [SELECT Id FROM Round_Robin_Member__c WHERE User__c = :userId];
        for (Round_Robin_Member__c m : ms) m.Working__c = UserAvailabilityService.STATUS_LEAVE;
        update ms;
    }

    @isTest
    static void leaveMemberIsSkipped() {
        Map<String, User> u = setup();
        Test.startTest();
        System.runAs(u.get('mgr')) {
            UserAvailabilityService.State s = UserAvailabilityService.setWorking(u.get('rep1').Id, false);
            for (UserAvailabilityService.Member m : s.team) {
                if (m.userId == u.get('rep1').Id) {
                    System.assertEquals(false, m.working, 'rep1 on Leave');
                    System.assertEquals(false, m.available, 'Leave also shows Offline at once');
                }
            }
        }
        List<Id> picks = RoundRobinService.nextUsers(RoundRobinService.SALES_COORDINATOR,
            new List<Set<Id>>{ new Set<Id>(), new Set<Id>(), new Set<Id>() });
        Test.stopTest();   // runs the future User update
        for (Id p : picks) System.assertEquals(u.get('rep2').Id, p, 'member on Leave never gets a lead');
        System.assertEquals(UserAvailabilityService.STATUS_LEAVE,
            [SELECT Working__c FROM Round_Robin_Member__c WHERE User__c = :u.get('rep1').Id].Working__c);
        User r = [SELECT Available__c, Availability_Updated_On__c FROM User WHERE Id = :u.get('rep1').Id];
        System.assertEquals(false, r.Available__c, 'Leave also switches the user Offline');
        System.assertNotEquals(null, r.Availability_Updated_On__c);
    }

    @isTest
    static void leaveIgnoresAvailableTickedDirectly() {
        Map<String, User> u = setup();
        setLeave(u.get('rep1').Id);          // Working Status edited on the record, Available still true
        List<Id> picks = RoundRobinService.nextUsers(RoundRobinService.SALES_COORDINATOR,
            new List<Set<Id>>{ new Set<Id>(), new Set<Id>() });
        for (Id p : picks) System.assertEquals(u.get('rep2').Id, p, 'Leave wins over Available');
    }

    @isTest
    static void leaveLocksAvailability() {
        Map<String, User> u = setup();
        setLeave(u.get('rep1').Id);
        System.runAs(u.get('rep1')) {
            UserAvailabilityService.State s = UserAvailabilityService.getState();
            System.assertEquals(false, s.me.working);
            System.assertEquals(false, s.me.available, 'on Leave shows Offline whatever the User field says');
            Boolean blocked = false;
            try {
                UserAvailabilityService.setAvailability(u.get('rep1').Id, true);
            } catch (AuraHandledException e) {
                blocked = true;
            }
            System.assert(blocked, 'cannot be Available while on Leave');
        }
    }

    @isTest
    static void workingOnAutoAvailable() {
        Map<String, User> u = setup();
        setLeave(u.get('rep1').Id);
        setAvailable(u.get('rep1').Id, false);
        Test.startTest();
        System.runAs(u.get('rep1')) {
            UserAvailabilityService.State s = UserAvailabilityService.setWorking(u.get('rep1').Id, true);
            System.assertEquals(true, s.me.working);
        }
        Test.stopTest();   // runs the future User update
        System.assertEquals(UserAvailabilityService.STATUS_WORKING,
            [SELECT Working__c FROM Round_Robin_Member__c WHERE User__c = :u.get('rep1').Id].Working__c);
        System.assertEquals(true, [SELECT Available__c FROM User WHERE Id = :u.get('rep1').Id].Available__c,
            'Working again -> Available');
    }

    @isTest
    static void allOfflineStillRotates() {
        Map<String, User> u = setup();
        bucketQueue(u.get('other').Id);
        setAvailable(u.get('rep1').Id, false);
        setAvailable(u.get('rep2').Id, false);
        Test.startTest();
        List<Id> picks = RoundRobinService.nextUsers(RoundRobinService.SALES_COORDINATOR,
            new List<Set<Id>>{ new Set<Id>(), new Set<Id>() });
        Test.stopTest();
        Set<Id> reps = new Set<Id>{ u.get('rep1').Id, u.get('rep2').Id };
        System.assert(reps.contains(picks[0]) && reps.contains(picks[1]) && picks[0] != picks[1],
            'all Working but Offline -> rotation over the Working members, no queue');
    }

    @isTest
    static void allOnLeaveGoesToAdmin() {
        Map<String, User> u = setup();
        bucketQueue(u.get('other').Id);
        UserAvailabilityService.FALLBACK_ADMIN_PROFILE = 'Standard User';   // test users carry this profile
        setLeave(u.get('rep1').Id);
        setLeave(u.get('rep2').Id);
        Test.startTest();
        List<Id> picks = RoundRobinService.nextUsers(RoundRobinService.SALES_COORDINATOR,
            new List<Set<Id>>{ new Set<Id>(), new Set<Id>() });
        Test.stopTest();
        Id admin = UserAvailabilityService.fallbackAdmin();
        System.assertEquals(u.get('other').Id, admin, 'CRM Admin group member with the profile is preferred');
        for (Id p : picks) System.assertEquals(admin, p, 'everyone on Leave -> fallback admin user');
        System.assertEquals(0, [SELECT COUNT() FROM Round_Robin_Member__c WHERE Last_Assigned_On__c != null],
            'no member turn used');

        // Members inactive instead of on Leave: same chain.
        List<Round_Robin_Member__c> ms = [SELECT Id FROM Round_Robin_Member__c WHERE User__c IN :new Set<Id>{ u.get('rep1').Id, u.get('rep2').Id }];
        for (Round_Robin_Member__c m : ms) { m.Active__c = false; m.Working__c = UserAvailabilityService.STATUS_WORKING; }
        update ms;
        List<Id> again = RoundRobinService.nextUsers(RoundRobinService.SALES_COORDINATOR, new List<Set<Id>>{ new Set<Id>() });
        System.assertEquals(admin, again[0], 'no active member -> fallback admin user');
    }

    @isTest
    static void noAdminFallsBackToQueue() {
        Map<String, User> u = setup();
        Id bucket = bucketQueue(u.get('other').Id);
        UserAvailabilityService.FALLBACK_ADMIN_PROFILE = 'No Such Profile X1';
        setLeave(u.get('rep1').Id);
        setLeave(u.get('rep2').Id);
        Test.startTest();
        List<Id> picks = RoundRobinService.nextUsers(RoundRobinService.SALES_COORDINATOR,
            new List<Set<Id>>{ new Set<Id>(), new Set<Id>() });
        Test.stopTest();
        for (Id p : picks) System.assertEquals(bucket, p, 'nobody Working and no admin -> unassigned queue');
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert new GroupMember(GroupId = bucket, UserOrGroupId = u.get('other').Id);
        }
        System.assert(UserAvailabilityService.queueMemberUsers(bucket).contains(u.get('other').Id), 'queue members alerted');
        System.assertEquals(0, [SELECT COUNT() FROM Round_Robin_Member__c WHERE Last_Assigned_On__c != null],
            'no member turn used');
        System.assert([SELECT COUNT() FROM Integration_Log__c WHERE Apex_Class__c = 'RoundRobinService'] > 0);
    }

    @isTest
    static void nobodyWorkingNoAdminAndNoQueueKeepsOwner() {
        Map<String, User> u = setup();
        LeadSlaService.settingOverride = new Lead_SLA_Setting__mdt(Active__c = true, Unassigned_Queue__c = 'No_Such_Queue_X1');
        UserAvailabilityService.FALLBACK_ADMIN_PROFILE = 'No Such Profile X1';
        setLeave(u.get('rep1').Id);
        setLeave(u.get('rep2').Id);
        List<Id> picks = RoundRobinService.nextUsers(RoundRobinService.SALES_COORDINATOR,
            new List<Set<Id>>{ new Set<Id>() });
        System.assertEquals(null, picks[0], 'no admin and no queue configured -> record keeps its owner');
    }

    @isTest
    static void salesManagerPoolAllOnLeaveKeepsOwner() {
        Map<String, User> u = setup();
        Round_Robin__c smPool = new Round_Robin__c(User_Type__c = RoundRobinService.SALES_MANAGER, Active__c = true);
        insert smPool;
        insert new Round_Robin_Member__c(Round_Robin__c = smPool.Id, User__c = u.get('other').Id, Active__c = true,
            Working__c = UserAvailabilityService.STATUS_LEAVE);
        List<Id> picks = RoundRobinService.nextUsers(RoundRobinService.SALES_MANAGER, new List<Set<Id>>{ new Set<Id>() });
        System.assertEquals(null, picks[0], 'Sales Manager pool all on Leave -> record keeps its owner');
    }

    @isTest
    static void managerSeesAndSwitchesTeam() {
        Map<String, User> u = setup();
        UserAvailabilityService.State s;
        System.runAs(u.get('mgr')) {
            s = UserAvailabilityService.getState();
            System.assertEquals(true, s.canManage);
            System.assertEquals(2, s.team.size());
            s = UserAvailabilityService.setAvailability(u.get('rep1').Id, false);
        }
        User r = [SELECT Available__c, Availability_Updated_By__c, Availability_Updated_On__c FROM User WHERE Id = :u.get('rep1').Id];
        System.assertEquals(false, r.Available__c);
        System.assertNotEquals(null, r.Availability_Updated_On__c);
    }

    @isTest
    static void userSwitchesSelfButNotOthers() {
        Map<String, User> u = setup();
        System.runAs(u.get('rep1')) {
            UserAvailabilityService.State s = UserAvailabilityService.getState();
            System.assertEquals(false, s.canManage);
            System.assertEquals(true, s.me.available);
            s = UserAvailabilityService.setAvailability(u.get('rep1').Id, false);
            System.assertEquals(false, s.me.available);
            Boolean blocked = false;
            try {
                UserAvailabilityService.setAvailability(u.get('rep2').Id, false);
            } catch (AuraHandledException e) {
                blocked = true;
            }
            System.assert(blocked, 'a user cannot switch a colleague');
        }
    }

    @isTest
    static void adminSeesEveryone() {
        setup();
        UserAvailabilityService.State s = UserAvailabilityService.getState();   // running user = admin
        System.assertEquals(true, s.canManage);
        System.assert(s.team.size() >= 2);
        UserAvailabilityService.alertNoneAvailable(RoundRobinService.SALES_COORDINATOR, 1, null);
        UserAvailabilityService.alertNoneAvailable(RoundRobinService.SALES_COORDINATOR, 1, UserInfo.getUserId());
    }

    // ------------------------------------------------------------------ planned leave

    private static Round_Robin_Member__c member(Id userId) {
        return [SELECT Working__c, Leave_From__c, Leave_To__c FROM Round_Robin_Member__c WHERE User__c = :userId LIMIT 1];
    }

    @isTest
    static void leaveCoveringTodayStartsNowAndDailyJobEndsIt() {
        Map<String, User> u = setup();
        Id rep = u.get('rep1').Id;
        Test.startTest();
        System.runAs(u.get('mgr')) {
            UserAvailabilityService.State s = UserAvailabilityService.setLeave(rep, Date.today(), Date.today().addDays(2));
            Boolean shown = false;
            for (UserAvailabilityService.Member m : s.team) if (m.userId == rep && m.leaveTo == Date.today().addDays(2)) shown = true;
            System.assert(shown, 'leave dates shown on the dashboard');
        }
        System.assertEquals(UserAvailabilityService.STATUS_LEAVE, member(rep).Working__c, 'on leave from today');
        // the day after the last day: back to Working, dates cleared
        UserAvailabilityService.applyLeaveDates(Date.today().addDays(3));
        Test.stopTest();
        Round_Robin_Member__c m = member(rep);
        System.assertEquals(UserAvailabilityService.STATUS_WORKING, m.Working__c);
        System.assertEquals(null, m.Leave_To__c);
    }

    @isTest
    static void futureLeaveStartsOnItsFirstDay() {
        Map<String, User> u = setup();
        Id rep = u.get('rep2').Id;
        Test.startTest();
        System.runAs(u.get('mgr')) {
            UserAvailabilityService.setLeave(rep, Date.today().addDays(5), Date.today().addDays(6));
        }
        System.assert(UserAvailabilityService.isWorking(member(rep)), 'still Working before the leave');
        UserAvailabilityService.applyLeaveDates(Date.today().addDays(5));
        System.assertEquals(UserAvailabilityService.STATUS_LEAVE, member(rep).Working__c, 'leave starts on its first day');
        new UserLeaveScheduler().execute(null);
        Test.stopTest();
    }

    @isTest
    static void wrongLeaveDatesAreRefusedAndClearEndsLeave() {
        Map<String, User> u = setup();
        Id rep = u.get('rep1').Id;
        System.runAs(u.get('mgr')) {
            Boolean refused = false;
            try { UserAvailabilityService.setLeave(rep, Date.today().addDays(3), Date.today().addDays(1)); }
            catch (AuraHandledException e) { refused = true; }
            System.assert(refused, 'From after To is refused');
            UserAvailabilityService.setLeave(rep, Date.today(), Date.today().addDays(1));
            UserAvailabilityService.setLeave(rep, null, null);
        }
        System.assertEquals(UserAvailabilityService.STATUS_WORKING, member(rep).Working__c, 'clearing a running leave ends it');
    }
}