@IsTest
private class MgmtCallSectionControllerTest {

    private static final String COORD_PROFILE =
        'Sunpure Profile';

    private static final String MGR_PROFILE =
        'Sales Manager Sunpure Profile';


    // ============================================================
    // TEST SETUP
    // ============================================================

    @TestSetup
    static void setupData() {

        /*
         * Get current user's profile.
         * Used only for fallback user creation.
         */
        User currentUser = [
            SELECT Id, ProfileId
            FROM User
            WHERE Id = :UserInfo.getUserId()
            LIMIT 1
        ];

        Id coordOwnerId;
        Id mgrOwnerId;
        Id otherOwnerId;

        /*
         * Always create a separate OTHER user.
         * This avoids Balaji exclusion affecting test data.
         */
        User otherUser = new User(
            FirstName = 'Test',
            LastName = 'Other',
            Alias = 'toth',
            Email = 'test.other@example.com',
            Username = 'test.other.' +
                       System.currentTimeMillis() +
                       '@example.com',
            ProfileId = currentUser.ProfileId,
            TimeZoneSidKey = 'Asia/Kolkata',
            LocaleSidKey = 'en_IN',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US'
        );

        insert otherUser;
        otherOwnerId = otherUser.Id;


        /*
         * Create Sales Coordinator user if profile exists.
         */
        List<Profile> coordProfiles = [
            SELECT Id, Name
            FROM Profile
            WHERE Name = :COORD_PROFILE
            LIMIT 1
        ];

        if (!coordProfiles.isEmpty()) {

            User coordUser = new User(
                FirstName = 'Test',
                LastName = 'Coordinator',
                Alias = 'tcoor',
                Email = 'test.coordinator@example.com',
                Username = 'test.coordinator.' +
                           System.currentTimeMillis() +
                           '@example.com',
                ProfileId = coordProfiles[0].Id,
                TimeZoneSidKey = 'Asia/Kolkata',
                LocaleSidKey = 'en_IN',
                EmailEncodingKey = 'UTF-8',
                LanguageLocaleKey = 'en_US'
            );

            insert coordUser;
            coordOwnerId = coordUser.Id;
        }


        /*
         * Create Sales Manager user if profile exists.
         */
        List<Profile> mgrProfiles = [
            SELECT Id, Name
            FROM Profile
            WHERE Name = :MGR_PROFILE
            LIMIT 1
        ];

        if (!mgrProfiles.isEmpty()) {

            User mgrUser = new User(
                FirstName = 'Test',
                LastName = 'Manager',
                Alias = 'tmgr',
                Email = 'test.manager@example.com',
                Username = 'test.manager.' +
                           System.currentTimeMillis() +
                           '@example.com',
                ProfileId = mgrProfiles[0].Id,
                TimeZoneSidKey = 'Asia/Kolkata',
                LocaleSidKey = 'en_IN',
                EmailEncodingKey = 'UTF-8',
                LanguageLocaleKey = 'en_US'
            );

            insert mgrUser;
            mgrOwnerId = mgrUser.Id;
        }


        // ========================================================
        // OTHER USER CALLS
        // ========================================================

        List<Call_Detail__c> calls = new List<Call_Detail__c>();

        /*
         * Outbound connected
         */
        calls.add(new Call_Detail__c(
            OwnerId = otherOwnerId,
            Status__c = 'CALL COMPLETE',
            Call_Type__c = 'Outbound',
            Call_From__c = '9000000001',
            Call_To__c = '9000000002',
            Recording_File__c = 'https://example.com/recording1'
        ));

        /*
         * Outbound connected
         */
        calls.add(new Call_Detail__c(
            OwnerId = otherOwnerId,
            Status__c = 'ANSWER',
            Call_Type__c = 'Outbound',
            Call_From__c = '9000000003',
            Call_To__c = '9000000004'
        ));

        /*
         * Outbound missed
         */
        calls.add(new Call_Detail__c(
            OwnerId = otherOwnerId,
            Status__c = 'CUSTOMER BUSY',
            Call_Type__c = 'Outbound',
            Call_From__c = '9000000005',
            Call_To__c = '9000000006'
        ));

        /*
         * Inbound connected
         */
        calls.add(new Call_Detail__c(
            OwnerId = otherOwnerId,
            Status__c = 'CONNECTED',
            Call_Type__c = 'Inbound',
            Call_From__c = '9000000007',
            Call_To__c = '9000000008'
        ));

        /*
         * Incoming missed
         */
        calls.add(new Call_Detail__c(
            OwnerId = otherOwnerId,
            Status__c = 'NOANSWER',
            Call_Type__c = 'Incoming',
            Call_From__c = '9000000009',
            Call_To__c = '9000000010'
        ));


        // ========================================================
        // COORDINATOR CALLS
        // ========================================================

        if (coordOwnerId != null) {

            calls.add(new Call_Detail__c(
                OwnerId = coordOwnerId,
                Status__c = 'ANSWERED',
                Call_Type__c = 'Inbound',
                Call_From__c = '9000000011',
                Call_To__c = '9000000012'
            ));

            calls.add(new Call_Detail__c(
                OwnerId = coordOwnerId,
                Status__c = 'COMPLETED',
                Call_Type__c = 'Outbound',
                Call_From__c = '9000000013',
                Call_To__c = '9000000014'
            ));
        }


        // ========================================================
        // MANAGER CALLS
        // ========================================================

        if (mgrOwnerId != null) {

            calls.add(new Call_Detail__c(
                OwnerId = mgrOwnerId,
                Status__c = 'CONNECTED',
                Call_Type__c = 'Inbound',
                Call_From__c = '9000000015',
                Call_To__c = '9000000016'
            ));

            calls.add(new Call_Detail__c(
                OwnerId = mgrOwnerId,
                Status__c = 'NOANSWER',
                Call_Type__c = 'Outbound',
                Call_From__c = '9000000017',
                Call_To__c = '9000000018'
            ));

            calls.add(new Call_Detail__c(
                OwnerId = mgrOwnerId,
                Status__c = 'ANSWER',
                Call_Type__c = 'Outbound',
                Call_From__c = '9000000019',
                Call_To__c = '9000000020'
            ));
        }


        insert calls;


        /*
         * IMPORTANT:
         *
         * Controller filters using CreatedDate.
         * Test.setCreatedDate makes sure all records are
         * inside the current "today" window.
         */
        DateTime testCreatedDate =
            System.now().addMinutes(-10);

        for (Call_Detail__c c : calls) {
            Test.setCreatedDate(
                c.Id,
                testCreatedDate
            );
        }


        // ========================================================
        // RnR TASKS
        // ========================================================

        /*
         * RnR tasks for OTHER user.
         * This also covers highestRnr logic.
         */
        List<Activity_Log__c> tasks = new List<Activity_Log__c>{
            CallLogData.call(null, null, 'RnR', 'Not reachable', null),
            CallLogData.call(null, null, 'RnR', null, null),
            CallLogData.call(null, null, 'Follow-Up', null, null)
        };
        for (Activity_Log__c t : tasks) t.OwnerId = otherOwnerId;

        if (coordOwnerId != null) {
            Activity_Log__c c = CallLogData.call(null, null, 'RnR', null, null);
            c.OwnerId = coordOwnerId;
            tasks.add(c);
        }
        for (Activity_Log__c t : tasks) t.Logged_At__c = testCreatedDate;

        insert tasks;
    }


    // ============================================================
    // RESOLVE WINDOW - TODAY
    // ============================================================

    @IsTest
    static void testDefaultPeriodsToday() {

        DateTime[] result =
            MgmtCallSectionController.resolveWindow(
                'today',
                null,
                null,
                null,
                null
            );

        System.assertNotEquals(
            null,
            result,
            'Window should not be null'
        );

        System.assertEquals(
            2,
            result.size(),
            'Window must contain From and To'
        );

        System.assert(
            result[0] < result[1],
            'From must be before To'
        );
    }


    @IsTest
    static void testWindowToday() {

        DateTime nowDT = System.now();

        Date todayGmt = nowDT.dateGmt();

        DateTime todayCut =
            DateTime.newInstanceGmt(
                todayGmt,
                Time.newInstance(12, 0, 0, 0)
            );

        DateTime[] result =
            MgmtCallSectionController.resolveWindow(
                'today',
                null,
                null,
                null,
                null
            );

        System.assertNotEquals(null, result);

        if (nowDT < todayCut) {

            DateTime expectedFrom =
                DateTime.newInstanceGmt(
                    todayGmt.addDays(-1),
                    Time.newInstance(12, 0, 0, 0)
                );

            System.assertEquals(
                expectedFrom,
                result[0]
            );

            System.assertEquals(
                todayCut,
                result[1]
            );

        } else {

            DateTime expectedTo =
                DateTime.newInstanceGmt(
                    todayGmt.addDays(1),
                    Time.newInstance(12, 0, 0, 0)
                );

            System.assertEquals(
                todayCut,
                result[0]
            );

            System.assertEquals(
                expectedTo,
                result[1]
            );
        }
    }


    // ============================================================
    // WEEK
    // ============================================================

    @IsTest
    static void testWindowWeekFromTo() {

        DateTime[] result =
            MgmtCallSectionController.resolveWindow(
                'week',
                '2026-07-20',
                '2026-07-26',
                null,
                null
            );

        System.assertNotEquals(
            null,
            result
        );

        System.assertEquals(
            Date.newInstance(2026, 7, 19),
            result[0].dateGmt()
        );

        System.assertEquals(
            Date.newInstance(2026, 7, 26),
            result[1].dateGmt()
        );

        System.assertEquals(
            12,
            result[0].hourGmt()
        );

        System.assertEquals(
            12,
            result[1].hourGmt()
        );
    }


    // ============================================================
    // INVALID WEEK
    // ============================================================

@IsTest
static void testWindowWeekBadRange() {

    DateTime[] result =
        MgmtCallSectionController.resolveWindow(
            'week',
            '2026-07-20',
            '2026-07-10',
            null,
            null
        );

    System.assertNotEquals(
        null,
        result,
        'Window should not be null'
    );

    System.assertEquals(
        2,
        result.size(),
        'Window should contain From and To'
    );

    // Invalid To date should be corrected to From + 6 days.
    // Controller creates From cutoff one day before weekFrom.
    System.assertEquals(
        Date.newInstance(2026, 7, 19),
        result[0].dateGmt(),
        'From should be one day before weekFrom'
    );

    System.assertEquals(
        Date.newInstance(2026, 7, 26),
        result[1].dateGmt(),
        'Invalid To should self-heal to From + 6 days'
    );

    System.assertEquals(
        12,
        result[0].hourGmt(),
        'From cutoff should be 12:00 UTC'
    );

    System.assertEquals(
        12,
        result[1].hourGmt(),
        'To cutoff should be 12:00 UTC'
    );

    System.assert(
        result[0] < result[1],
        'From must be before To'
    );
}


    // ============================================================
    // INVALID WEEK STRING
    // ============================================================

    @IsTest
    static void testWindowWeekInvalidDates() {

        DateTime[] result =
            MgmtCallSectionController.resolveWindow(
                'week',
                'INVALID-DATE',
                'INVALID-DATE',
                null,
                null
            );

        System.assertNotEquals(
            null,
            result
        );

        System.assert(
            result[0] < result[1],
            'Invalid dates should fall back safely'
        );
    }


    // ============================================================
    // MONTH
    // ============================================================

    @IsTest
    static void testWindowMonthSelectors() {

        DateTime[] result =
            MgmtCallSectionController.resolveWindow(
                'month',
                null,
                null,
                7,
                2026
            );

        System.assertNotEquals(
            null,
            result
        );

        System.assertEquals(
            Date.newInstance(2026, 6, 30),
            result[0].dateGmt()
        );

        System.assertEquals(
            Date.newInstance(2026, 7, 31),
            result[1].dateGmt()
        );
    }


    // ============================================================
    // INVALID MONTH
    // ============================================================

    @IsTest
    static void testWindowInvalidMonth() {

        DateTime[] result =
            MgmtCallSectionController.resolveWindow(
                'month',
                null,
                null,
                0,
                0
            );

        System.assertNotEquals(
            null,
            result
        );

        System.assert(
            result[0] < result[1],
            'Invalid month/year should use defaults'
        );
    }


    // ============================================================
    // CALL SECTION
    // ============================================================

    @IsTest
    static void testCallSection() {

        Test.startTest();

        String response =
            MgmtCallSectionController.getCallSection(
                'today',
                null,
                null,
                null,
                null
            );

        Test.stopTest();

        System.assertNotEquals(
            null,
            response
        );

        Map<String,Object> result =
            (Map<String,Object>)
            JSON.deserializeUntyped(response);

        System.assertNotEquals(
            null,
            result
        );

        System.assertEquals(
            'today',
            (String)result.get('period')
        );

        System.assert(
            result.containsKey('callAgents'),
            'callAgents should exist'
        );

        System.assert(
            result.containsKey('callSplit'),
            'callSplit should exist'
        );

        List<Object> agents =
            (List<Object>)result.get('callAgents');

        System.assert(
            agents.size() > 0,
            'Test calls should produce agent rows'
        );


        // --------------------------------------------------------
        // Validate agent calculations
        // --------------------------------------------------------

        for (Object obj : agents) {

            Map<String,Object> agent =
                (Map<String,Object>)obj;

            System.assertNotEquals(
                null,
                agent.get('name')
            );

            System.assertNotEquals(
                null,
                agent.get('role')
            );

            System.assertNotEquals(
                null,
                agent.get('roleLabel')
            );

            System.assertNotEquals(
                null,
                agent.get('total')
            );

            System.assertNotEquals(
                null,
                agent.get('answered')
            );

            System.assertNotEquals(
                null,
                agent.get('notConnected')
            );

            System.assertNotEquals(
                null,
                agent.get('inbound')
            );

            System.assertNotEquals(
                null,
                agent.get('outbound')
            );

            System.assertNotEquals(
                null,
                agent.get('connectPct')
            );

            System.assertNotEquals(
                null,
                agent.get('statusBreakdown')
            );
        }
    }


    // ============================================================
    // CALL SECTION - DEFAULT PERIOD
    // ============================================================

    @IsTest
    static void testCallSectionDefaultPeriod() {

        Test.startTest();

        String response =
            MgmtCallSectionController.getCallSection(
                null,
                null,
                null,
                null,
                null
            );

        Test.stopTest();

        System.assertNotEquals(
            null,
            response
        );

        System.assert(
            response.contains('"period":"today"') ||
            response.contains('"period": "today"'),
            'Blank period should default to today'
        );
    }


    // ============================================================
    // CALL SECTION - WEEK
    // ============================================================

    @IsTest
    static void testCallSectionWeek() {

        Test.startTest();

        String response =
            MgmtCallSectionController.getCallSection(
                'week',
                '2026-07-20',
                '2026-07-26',
                null,
                null
            );

        Test.stopTest();

        System.assertNotEquals(
            null,
            response
        );

        Map<String,Object> result =
            (Map<String,Object>)
            JSON.deserializeUntyped(response);

        System.assertEquals(
            'week',
            (String)result.get('period')
        );
    }


    // ============================================================
    // CALL SECTION - MONTH
    // ============================================================

    @IsTest
    static void testCallSectionMonth() {

        Test.startTest();

        String response =
            MgmtCallSectionController.getCallSection(
                'month',
                null,
                null,
                7,
                2026
            );

        Test.stopTest();

        System.assertNotEquals(
            null,
            response
        );

        Map<String,Object> result =
            (Map<String,Object>)
            JSON.deserializeUntyped(response);

        System.assertEquals(
            'month',
            (String)result.get('period')
        );
    }


    // ============================================================
    // CALL DRILL - ALL
    // ============================================================

    @IsTest
    static void testCallDrillAll() {

        Test.startTest();

        String response =
            MgmtCallSectionController.getCallDrill(
                'today',
                null,
                null,
                null,
                null,
                'all',
                null
            );

        Test.stopTest();

        System.assertNotEquals(
            null,
            response
        );

        Map<String,Object> result =
            (Map<String,Object>)
            JSON.deserializeUntyped(response);

        System.assertNotEquals(
            null,
            result
        );

        System.assert(
            result.containsKey('rows'),
            'Rows should exist'
        );

        List<Object> rows =
            (List<Object>)result.get('rows');

        System.assert(
            rows.size() > 0,
            'All drill should return test calls'
        );


        for (Object obj : rows) {

            Map<String,Object> row =
                (Map<String,Object>)obj;

            System.assertNotEquals(
                null,
                row.get('id')
            );

            System.assertNotEquals(
                null,
                row.get('owner')
            );

            System.assertNotEquals(
                null,
                row.get('status')
            );

            System.assertNotEquals(
                null,
                row.get('callType')
            );

            System.assertNotEquals(
                null,
                row.get('connected')
            );
        }
    }


    // ============================================================
    // CALL DRILL - AGENT
    // ============================================================

    @IsTest
    static void testCallDrillAgent() {

        Call_Detail__c callRecord = [
            SELECT Id, Owner.Name
            FROM Call_Detail__c
            WHERE Owner.Name != 'Balaji Shanmugam'
            LIMIT 1
        ];

        Test.startTest();

        String response =
            MgmtCallSectionController.getCallDrill(
                'today',
                null,
                null,
                null,
                null,
                'agent',
                callRecord.Owner.Name
            );

        Test.stopTest();

        System.assertNotEquals(
            null,
            response
        );

        Map<String,Object> result =
            (Map<String,Object>)
            JSON.deserializeUntyped(response);

        System.assert(
            result.containsKey('rows')
        );

        List<Object> rows =
            (List<Object>)result.get('rows');

        System.assert(
            rows.size() > 0,
            'Agent drill should return calls'
        );

        for (Object obj : rows) {

            Map<String,Object> row =
                (Map<String,Object>)obj;

            System.assertEquals(
                callRecord.Owner.Name,
                (String)row.get('owner')
            );
        }
    }


    // ============================================================
    // CALL DRILL - ROLE COORD
    // ============================================================

    @IsTest
    static void testCallDrillCoordinatorRole() {

        List<User> coordUsers = [
            SELECT Id, Name
            FROM User
            WHERE Profile.Name = :COORD_PROFILE
            AND Name != 'Balaji Shanmugam'
            LIMIT 1
        ];

        if (coordUsers.isEmpty()) {
            return;
        }

        Test.startTest();

        String response =
            MgmtCallSectionController.getCallDrill(
                'today',
                null,
                null,
                null,
                null,
                'role',
                'coord'
            );

        Test.stopTest();

        System.assertNotEquals(
            null,
            response
        );

        Map<String,Object> result =
            (Map<String,Object>)
            JSON.deserializeUntyped(response);

        System.assert(
            result.containsKey('rows')
        );

        List<Object> rows =
            (List<Object>)result.get('rows');

        System.assert(
            rows.size() > 0,
            'Coordinator role should return calls'
        );
    }


    // ============================================================
    // CALL DRILL - ROLE MANAGER
    // ============================================================

    @IsTest
    static void testCallDrillManagerRole() {

        List<User> mgrUsers = [
            SELECT Id, Name
            FROM User
            WHERE Profile.Name = :MGR_PROFILE
            AND Name != 'Balaji Shanmugam'
            LIMIT 1
        ];

        if (mgrUsers.isEmpty()) {
            return;
        }

        Test.startTest();

        String response =
            MgmtCallSectionController.getCallDrill(
                'today',
                null,
                null,
                null,
                null,
                'role',
                'mgr'
            );

        Test.stopTest();

        System.assertNotEquals(
            null,
            response
        );

        Map<String,Object> result =
            (Map<String,Object>)
            JSON.deserializeUntyped(response);

        System.assert(
            result.containsKey('rows')
        );

        List<Object> rows =
            (List<Object>)result.get('rows');

        System.assert(
            rows.size() > 0,
            'Manager role should return calls'
        );
    }


    // ============================================================
    // CALL DRILL - UNKNOWN ROLE
    // ============================================================

    @IsTest
    static void testCallDrillUnknownRole() {

        Test.startTest();

        String response =
            MgmtCallSectionController.getCallDrill(
                'today',
                null,
                null,
                null,
                null,
                'role',
                'unknown'
            );

        Test.stopTest();

        System.assertNotEquals(
            null,
            response
        );

        Map<String,Object> result =
            (Map<String,Object>)
            JSON.deserializeUntyped(response);

        System.assert(
            result.containsKey('rows')
        );
    }


    // ============================================================
    // CALL DRILL - DEFAULT PERIOD
    // ============================================================

    @IsTest
    static void testCallDrillDefaultPeriod() {

        Test.startTest();

        String response =
            MgmtCallSectionController.getCallDrill(
                null,
                null,
                null,
                null,
                null,
                'all',
                null
            );

        Test.stopTest();

        System.assertNotEquals(
            null,
            response
        );

        Map<String,Object> result =
            (Map<String,Object>)
            JSON.deserializeUntyped(response);

        System.assert(
            result.containsKey('rows')
        );
    }


    // ============================================================
    // CALL DRILL - WEEK
    // ============================================================

    @IsTest
    static void testCallDrillWeek() {

        Test.startTest();

        String response =
            MgmtCallSectionController.getCallDrill(
                'week',
                '2026-07-20',
                '2026-07-26',
                null,
                null,
                'all',
                null
            );

        Test.stopTest();

        System.assertNotEquals(
            null,
            response
        );
    }


    // ============================================================
    // CALL DRILL - MONTH
    // ============================================================

    @IsTest
    static void testCallDrillMonth() {

        Test.startTest();

        String response =
            MgmtCallSectionController.getCallDrill(
                'month',
                null,
                null,
                7,
                2026,
                'all',
                null
            );

        Test.stopTest();

        System.assertNotEquals(
            null,
            response
        );
    }


    // ============================================================
    // RNR AGGREGATION
    // ============================================================

    @IsTest
    static void testRnrTaskAggregation() {

        Test.startTest();

        String response =
            MgmtCallSectionController.getCallSection(
                'today',
                null,
                null,
                null,
                null
            );

        Test.stopTest();

        Map<String,Object> result =
            (Map<String,Object>)
            JSON.deserializeUntyped(response);

        List<Object> agents =
            (List<Object>)result.get('callAgents');

        System.assert(
            agents.size() > 0,
            'Agents should exist'
        );

        Boolean foundRnr = false;

        for (Object obj : agents) {

            Map<String,Object> agent =
                (Map<String,Object>)obj;

            Integer rnrCount =
                (Integer)agent.get('rnrCount');

            Boolean highest =
                (Boolean)agent.get('highestRnr');

            System.assertNotEquals(
                null,
                rnrCount
            );

            System.assertNotEquals(
                null,
                highest
            );

            if (rnrCount > 0) {
                foundRnr = true;
            }
        }

        System.assert(
            foundRnr,
            'At least one agent should have RnR count'
        );
    }


    // ============================================================
    // ROLE SPLIT
    // ============================================================

    @IsTest
    static void testRoleSplit() {

        Test.startTest();

        String response =
            MgmtCallSectionController.getCallSection(
                'today',
                null,
                null,
                null,
                null
            );

        Test.stopTest();

        Map<String,Object> result =
            (Map<String,Object>)
            JSON.deserializeUntyped(response);

        Map<String,Object> split =
            (Map<String,Object>)result.get('callSplit');

        System.assertNotEquals(
            null,
            split
        );

        System.assert(
            split.containsKey('coordTotal')
        );

        System.assert(
            split.containsKey('mgrTotal')
        );

        System.assert(
            split.containsKey('otherTotal')
        );
    }


    // ============================================================
    // EMPTY FUTURE WINDOW
    // ============================================================

    @IsTest
    static void testEmptyFutureWindow() {

        Test.startTest();

        String response =
            MgmtCallSectionController.getCallSection(
                'month',
                null,
                null,
                1,
                2099
            );

        Test.stopTest();

        System.assertNotEquals(
            null,
            response
        );

        Map<String,Object> result =
            (Map<String,Object>)
            JSON.deserializeUntyped(response);

        List<Object> agents =
            (List<Object>)result.get('callAgents');

        System.assertEquals(
            0,
            agents.size(),
            'Future window should have no calls'
        );
    }


    // ============================================================
    // EMPTY DRILL WINDOW
    // ============================================================

    @IsTest
    static void testEmptyDrillWindow() {

        Test.startTest();

        String response =
            MgmtCallSectionController.getCallDrill(
                'month',
                null,
                null,
                1,
                2099,
                'all',
                null
            );

        Test.stopTest();

        System.assertNotEquals(
            null,
            response
        );

        Map<String,Object> result =
            (Map<String,Object>)
            JSON.deserializeUntyped(response);

        List<Object> rows =
            (List<Object>)result.get('rows');

        System.assertEquals(
            0,
            rows.size()
        );
    }
}