@isTest
private class AdoptionDashboardControllerTest {

    // Generates a syntactically-valid, fake 15-char record Id for the given SObjectType.
    // Never inserted - only used to build in-memory sObjects for testing.
    private static Integer idCounter = 1;
    private static Id fakeId(Schema.SObjectType sObjType) {
        String prefix = sObjType.getDescribe().getKeyPrefix();
        String numberPart = String.valueOf(idCounter++);
        String padded = numberPart.leftPad(12, '0');
        return (Id) (prefix + padded);
    }

    // User.LastLoginDate and User.CreatedDate are system-managed and can't be set
    // through the normal "new User(field = value)" constructor (compile error:
    // "Field is not writeable"). JSON.deserialize does NOT enforce that
    // createable/writeable check, so it's the standard workaround for building
    // in-memory test records with read-only fields populated.
    private static User buildUser(Id userId, String firstName, String lastName, String email,
                                   Datetime lastLoginDate, Datetime createdDate) {
        Map<String, Object> fieldMap = new Map<String, Object>{
            'attributes' => new Map<String, Object>{ 'type' => 'User' },
            'Id' => userId,
            'FirstName' => firstName,
            'LastName' => lastName,
            'Email' => email,
            'CreatedDate' => createdDate,
            'LastLoginDate' => lastLoginDate
        };
        return (User) JSON.deserialize(JSON.serialize(fieldMap), User.class);
    }

    // Same trick for LoginHistory - UserId/LoginTime/Status are all read-only
    // system fields that can't be set via a normal constructor either.
    private static LoginHistory buildLoginHistory(Id userId, Datetime loginTime, String status) {
        Map<String, Object> fieldMap = new Map<String, Object>{
            'attributes' => new Map<String, Object>{ 'type' => 'LoginHistory' },
            'UserId' => userId,
            'LoginTime' => loginTime,
            'Status' => status
        };
        return (LoginHistory) JSON.deserialize(JSON.serialize(fieldMap), LoginHistory.class);
    }

    @isTest
    static void testGetDashboardData_publicEntryPoint() {
        // Smoke test for the @AuraEnabled method itself - exercises the real SOQL
        // queries (User + LoginHistory) against whatever exists in test context.
        Test.startTest();
        AdoptionDashboardController.DashboardData result = AdoptionDashboardController.getDashboardData();
        Test.stopTest();

        System.assertNotEquals(null, result, 'Dashboard data should never be null');
        System.assert(result.totalUsers >= 0, 'Total users should be zero or more');
        System.assert(result.adoptionRate >= 0 && result.adoptionRate <= 100, 'Adoption rate should be a valid percentage');
        System.assertEquals(30, result.loginFrequency.size(), 'Chart should always have exactly 30 data points');
    }

    @isTest
    static void testBuildDashboardData_allStatusBuckets() {
        Date today = Date.today();

        Id userToday = fakeId(User.SObjectType);      // logs in today
        Id userIdle = fakeId(User.SObjectType);        // logged in 10 days ago -> idle
        Id userInactive = fakeId(User.SObjectType);    // logged in 45 days ago -> inactive
        Id userNever = fakeId(User.SObjectType);       // never logged in
        Id userActive7 = fakeId(User.SObjectType);     // logged in 3 days ago -> active (not today)

        List<User> users = new List<User>{
            buildUser(userToday, 'Ann', 'Today', 'today@example.com', Datetime.now(), Datetime.now().addDays(-100)),
            buildUser(userIdle, 'Ben', 'Idle', 'idle@example.com', Datetime.now().addDays(-10), Datetime.now().addDays(-100)),
            buildUser(userInactive, 'Cid', 'Inactive', 'inactive@example.com', Datetime.now().addDays(-45), Datetime.now().addDays(-200)),
            buildUser(userNever, 'Dee', 'Never', 'never@example.com', null, Datetime.now().addDays(-5)),
            buildUser(userActive7, 'Eve', 'ActiveSeven', 'active7@example.com', Datetime.now().addDays(-3), Datetime.now().addDays(-50))
        };

        List<LoginHistory> logins = new List<LoginHistory>{
            buildLoginHistory(userToday, Datetime.now(), 'Success'),
            buildLoginHistory(userToday, Datetime.now().addDays(-1), 'Success'),
            buildLoginHistory(userIdle, Datetime.now().addDays(-10), 'Success'),
            buildLoginHistory(userActive7, Datetime.now().addDays(-3), 'Success'),
            // Failed login - should be ignored since only Status = 'Success' counts
            buildLoginHistory(userInactive, Datetime.now().addDays(-45), 'Failed: Invalid Password')
        };

        Test.startTest();
        AdoptionDashboardController.DashboardData data =
            AdoptionDashboardController.buildDashboardData(users, logins, today);
        Test.stopTest();

        System.assertEquals(5, data.totalUsers);
        System.assertEquals(1, data.loggedInToday, 'Only the "Today" user logged in today');
        System.assertEquals(2, data.activeLast7Days, '"Today" + "Active7" users are active in the last 7 days');
        System.assertEquals(1, data.neverLoggedIn);
        System.assertEquals(1, data.inactiveOver30);
        System.assertEquals(1, data.idleTodayList.size(), 'The 10-days-ago user should land in the idle bucket');
        System.assertEquals(1, data.loggedInTodayList.size());
        System.assertEquals(1, data.neverLoggedInList.size());
        System.assertEquals(30, data.loginFrequency.size(), 'Chart should always have exactly 30 data points');

        Boolean sawFailedLoginExcluded = false;
        for (AdoptionDashboardController.UserActivity ua : data.allUsers) {
            if (ua.userId == userInactive) {
                System.assertEquals(0, ua.loginsLastMonth, 'A failed login should not be counted');
                System.assertEquals('Inactive', ua.status);
                sawFailedLoginExcluded = true;
            }
            if (ua.userId == userActive7) {
                System.assertEquals('Active', ua.status, 'Active within 7 days but not today is still "Active"');
            }
        }
        System.assert(sawFailedLoginExcluded, 'Inactive test user should be present in allUsers');
    }

    @isTest
    static void testBuildDashboardData_profileGroupingAndAdoptionRate() {
        Date today = Date.today();

        Id userA = fakeId(User.SObjectType); // active today
        Id userB = fakeId(User.SObjectType); // active, 2 days ago
        Id userC = fakeId(User.SObjectType); // never logged in

        List<User> users = new List<User>{
            buildUser(userA, 'Admin', 'One', 'admin@example.com', Datetime.now(), Datetime.now().addDays(-300)),
            buildUser(userB, 'Std', 'Active', 'stdactive@example.com', Datetime.now().addDays(-2), Datetime.now().addDays(-300)),
            buildUser(userC, 'Std', 'Never', 'stdnever@example.com', null, Datetime.now().addDays(-300))
        };

        Test.startTest();
        AdoptionDashboardController.DashboardData data =
            AdoptionDashboardController.buildDashboardData(users, new List<LoginHistory>(), today);
        Test.stopTest();

        System.assertEquals(3, data.totalUsers);
        System.assertEquals(2, data.activeLast7Days);
        System.assertEquals(67, data.adoptionRate, 'Rounded adoption rate for 2 active out of 3 users');

        // Profile relationship isn't populated on these in-memory sObjects, so
        // everyone falls into the "Unknown" profile bucket - this exercises that
        // fallback path.
        System.assertEquals(1, data.profileAdoption.size());
        System.assertEquals('Unknown', data.profileAdoption[0].profileName);
        System.assertEquals(3, data.profileAdoption[0].total);
        System.assertEquals(2, data.profileAdoption[0].active);
        System.assertEquals(1, data.profileAdoption[0].never);
        System.assertEquals('Medium', data.profileAdoption[0].statusLabel, '67% adoption should land in the Medium bucket');
    }

    @isTest
    static void testBuildDashboardData_emptyOrgHasSafeDefaults() {
        Test.startTest();
        AdoptionDashboardController.DashboardData data =
            AdoptionDashboardController.buildDashboardData(new List<User>(), new List<LoginHistory>(), Date.today());
        Test.stopTest();

        System.assertEquals(0, data.totalUsers);
        System.assertEquals(0, data.activeLast7Days);
        System.assertEquals(0, data.loggedInToday);
        System.assertEquals(0, data.neverLoggedIn);
        System.assertEquals(0, data.inactiveOver30);
        System.assertEquals(0, data.adoptionRate, 'No divide-by-zero when there are no users');
        System.assertEquals(0, data.profileAdoption.size());
        System.assertEquals(30, data.loginFrequency.size(), 'Chart still has 30 zero-count points');
    }
}