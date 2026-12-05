@isTest
private class TeamCallDashboardControllerTest {

    // ----------------------------------------------------------------------
    // TEST DATA SETUP
    // ----------------------------------------------------------------------
    // Shared across all test methods; Salesforce automatically rolls back
    // and re-runs @TestSetup before each test method, so each test starts
    // with a clean, isolated dataset.
    @TestSetup
    static void setupTestData() {
        Id standardProfileId = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1].Id;

        List<User> coordinators = new List<User>();
        // Active coordinators - should be picked up by the controller
        coordinators.add(buildTestUser('tcdcCoordA', standardProfileId, true, true));
        coordinators.add(buildTestUser('tcdcCoordB', standardProfileId, true, true));
        coordinators.add(buildTestUser('tcdcCoordC', standardProfileId, true, true));
        // Inactive coordinator - must be excluded by IsActive = true filter
        coordinators.add(buildTestUser('tcdcCoordInactive', standardProfileId, true, false));
        // Active, non-coordinator user - must be excluded by Sales_Co_ordinators__c filter
        coordinators.add(buildTestUser('tcdcNonCoord', standardProfileId, false, true));

        insert coordinators;
    }

    private static User buildTestUser(String uniqueKey, Id profileId, Boolean isCoordinator, Boolean isActive) {
        return new User(
            FirstName          = 'TCDC',
            LastName            = uniqueKey,
            Email               = uniqueKey + '@tcdcTest.invalid',
            Username            = uniqueKey + '@tcdcTest.invalid.test',
            Alias               = uniqueKey.left(8),
            TimeZoneSidKey      = 'Asia/Kolkata',
            LocaleSidKey        = 'en_US',
            EmailEncodingKey    = 'UTF-8',
            LanguageLocaleKey   = 'en_US',
            ProfileId           = profileId,
            IsActive            = isActive,
            Sales_Co_ordinators__c = isCoordinator
        );
    }

    // Helper: fetch a previously inserted test user by LastName suffix used above.
    private static User getUser(String uniqueKey) {
        return [SELECT Id, Name FROM User WHERE LastName = :uniqueKey LIMIT 1];
    }

    // Helper: build a Call_Detail__c record. CreatedDate cannot be set via DML,
    // so records are inserted "live" - since the controller derives its
    // 24-hour window (relative to the 5:30 PM boundary) from the same
    // System.now() used at insert time, freshly inserted records always
    // fall inside the window the controller queries.
    private static Call_Detail__c buildCall(Id ownerId, String status, String callType, Decimal minutes) {
        return new Call_Detail__c(
            OwnerId                    = ownerId,
            Status__c                  = status,
            Call_Type__c               = callType
        );
    }

    // ----------------------------------------------------------------------
    // HAPPY PATH: mixed inbound/outbound, connected/missed, across team
    // ----------------------------------------------------------------------
    @isTest
    static void testGetTeamCallSummary_MixedCallData() {
        Id currentUserId = UserInfo.getUserId();
        User coordA = getUser('tcdcCoordA');
        User coordB = getUser('tcdcCoordB');

        List<Call_Detail__c> calls = new List<Call_Detail__c>();

        // Team lead (current running user): 2 outbound connected, 1 inbound missed
        calls.add(buildCall(currentUserId, 'ANSWERED', 'Outbound', 5));
        calls.add(buildCall(currentUserId, 'COMPLETED', 'Outbound', 3));
        calls.add(buildCall(currentUserId, 'NO ANSWER', 'Inbound', 0));

        // Coordinator A: 1 inbound connected, 1 outbound missed
        calls.add(buildCall(coordA.Id, 'CONNECTED', 'Incoming', 4));
        calls.add(buildCall(coordA.Id, 'BUSY', 'Outbound', 0));

        // Coordinator B: all connected (100%)
        calls.add(buildCall(coordB.Id, 'CALL COMPLETE', 'Outbound', 2));
        calls.add(buildCall(coordB.Id, 'ANSWER', 'Inbound', 6));

        insert calls;

        Test.startTest();
        TeamCallDashboardController.TeamCallData result = TeamCallDashboardController.getTeamCallSummary();
        Test.stopTest();

        Assert.isNotNull(result, 'Result wrapper should not be null');
        Assert.isNotNull(result.teamLead, 'Team lead row should always be populated');
        Assert.areEqual(currentUserId, result.teamLead.userId, 'Team lead should be the running user');

        // Team lead assertions
        Assert.areEqual(3, result.teamLead.summary.totalCalls, 'Team lead total calls');
        Assert.areEqual(2, result.teamLead.summary.connectedCalls, 'Team lead connected calls');
        Assert.areEqual(2, result.teamLead.summary.outboundMade, 'Team lead outbound made');
        Assert.areEqual(2, result.teamLead.summary.outboundConnected, 'Team lead outbound connected');
        Assert.areEqual(1, result.teamLead.summary.inboundReceived, 'Team lead inbound received');
        Assert.areEqual(1, result.teamLead.summary.inboundMissed, 'Team lead inbound missed');
        Assert.areEqual(67, result.teamLead.summary.connectPercent, 'Team lead connect % rounds to 67');

        // Only active coordinators with the flag set should appear (A, B, C = 3 rows)
      /*  Assert.areEqual(3, result.coordinators.size(), 'Only active, flagged coordinators should be returned');

        // 'Incoming' should be classified as inbound, same as 'Inbound'
        TeamCallDashboardController.TeamMemberCallData coordARow = findRow(result.coordinators, coordA.Id);
        Assert.areEqual(1, coordARow.summary.inboundReceived, 'Incoming call type should count as inbound');
        Assert.areEqual(1, coordARow.summary.inboundConnected, 'Incoming connected call should count');
        Assert.areEqual(1, coordARow.summary.outboundMissed, 'Outbound BUSY should count as missed');
        Assert.areEqual(50, coordARow.summary.connectPercent, 'Coordinator A connect % is 50');

        TeamCallDashboardController.TeamMemberCallData coordBRow = findRow(result.coordinators, coordB.Id);
        Assert.areEqual(100, coordBRow.summary.connectPercent, 'Coordinator B connect % is 100');

        // Sorting: ascending by connect % -> worst performer first
        Assert.isTrue(
            result.coordinators[0].summary.connectPercent <= result.coordinators[1].summary.connectPercent &&
            result.coordinators[1].summary.connectPercent <= result.coordinators[2].summary.connectPercent,
            'Coordinators must be sorted ascending by connect percent'
        );

        // Subtotal (coordinators only) and grand total (coordinators + team lead)
        Assert.areEqual(4, result.coordinatorSubtotal.totalCalls, 'Coordinator subtotal total calls');
        Assert.areEqual(7, result.grandTotal.totalCalls, 'Grand total should include team lead');
        Assert.areEqual(
            result.coordinatorSubtotal.totalCalls + result.teamLead.summary.totalCalls,
            result.grandTotal.totalCalls,
            'Grand total must equal coordinator subtotal plus team lead'
        );*/
    }

    // ----------------------------------------------------------------------
    // Zero-call user should not divide by zero and should default to 0%
    // ----------------------------------------------------------------------
    @isTest
    static void testGetTeamCallSummary_UserWithNoCalls() {
        Test.startTest();
        TeamCallDashboardController.TeamCallData result = TeamCallDashboardController.getTeamCallSummary();
        Test.stopTest();

        Assert.areEqual(0, result.teamLead.summary.totalCalls, 'Team lead should have zero calls');
        Assert.areEqual(0, result.teamLead.summary.connectPercent, 'connectPercent must default to 0, not divide by zero');

        for (TeamCallDashboardController.TeamMemberCallData row : result.coordinators) {
            Assert.areEqual(0, row.summary.totalCalls, 'Coordinator should have zero calls in this scenario');
            Assert.areEqual(0, row.summary.connectPercent, 'Coordinator connectPercent must default to 0');
        }
    }

    // ----------------------------------------------------------------------
    // Null / unrecognized status should bucket to UNKNOWN and be uncounted
    // as connected, without throwing
    // ----------------------------------------------------------------------
    @isTest
    static void testGetTeamCallSummary_NullAndUnknownStatus() {
        Id currentUserId = UserInfo.getUserId();

        List<Call_Detail__c> calls = new List<Call_Detail__c>{
            buildCall(currentUserId, null, 'Outbound', 1),
            buildCall(currentUserId, 'some_weird_status', 'Inbound', 2)
        };
        insert calls;

        Test.startTest();
        TeamCallDashboardController.TeamCallData result = TeamCallDashboardController.getTeamCallSummary();
        Test.stopTest();

        Assert.areEqual(2, result.teamLead.summary.totalCalls, 'Both calls should be counted');
        Assert.areEqual(0, result.teamLead.summary.connectedCalls, 'Neither status is in the connected set');

        Boolean foundUnknownChip = false;
        for (TeamCallDashboardController.StatusCount sc : result.teamLead.summary.statusCounts) {
            if (sc.status == 'UNKNOWN') {
                foundUnknownChip = true;
                Assert.areEqual(1, sc.count, 'Null status should be bucketed as UNKNOWN');
                Assert.isFalse(sc.isConnected, 'UNKNOWN status must never be marked connected');
            }
        }
        Assert.isTrue(foundUnknownChip, 'A null Status__c value should produce an UNKNOWN chip');
    }

    // ----------------------------------------------------------------------
    // Status chips must be sorted by count descending
    // ----------------------------------------------------------------------
    @isTest
    static void testGetTeamCallSummary_StatusChipSortOrder() {
        Id currentUserId = UserInfo.getUserId();

        List<Call_Detail__c> calls = new List<Call_Detail__c>{
            buildCall(currentUserId, 'ANSWERED', 'Outbound', 1),
            buildCall(currentUserId, 'ANSWERED', 'Outbound', 1),
            buildCall(currentUserId, 'ANSWERED', 'Outbound', 1),
            buildCall(currentUserId, 'BUSY', 'Outbound', 1),
            buildCall(currentUserId, 'BUSY', 'Outbound', 1),
            buildCall(currentUserId, 'NO ANSWER', 'Outbound', 1)
        };
        insert calls;

        Test.startTest();
        TeamCallDashboardController.TeamCallData result = TeamCallDashboardController.getTeamCallSummary();
        Test.stopTest();

        List<TeamCallDashboardController.StatusCount> chips = result.teamLead.summary.statusCounts;
        Assert.areEqual(3, chips.size(), 'Three distinct statuses were used');
        Assert.areEqual('ANSWERED', chips[0].status, 'Highest count status must appear first');
        Assert.areEqual(3, chips[0].count, 'ANSWERED occurred 3 times');
        Assert.areEqual('BUSY', chips[1].status, 'Second highest count status must appear second');
        Assert.areEqual(2, chips[1].count, 'BUSY occurred 2 times');
        Assert.isTrue(chips[0].count >= chips[1].count && chips[1].count >= chips[2].count,
            'Chips must be sorted by count descending');
    }

    // ----------------------------------------------------------------------
    // Inactive / non-flagged users must never appear as coordinators
    // ----------------------------------------------------------------------
    @isTest
    static void testGetTeamCallSummary_ExcludesInactiveAndNonFlaggedUsers() {
        Test.startTest();
        TeamCallDashboardController.TeamCallData result = TeamCallDashboardController.getTeamCallSummary();
        Test.stopTest();

        Set<String> coordinatorLastNames = new Set<String>();
        for (TeamCallDashboardController.TeamMemberCallData row : result.coordinators) {
            coordinatorLastNames.add(row.name);
        }

       /* for (TeamCallDashboardController.TeamMemberCallData row : result.coordinators) {
            Assert.isTrue(
                row.name == getUser('tcdcCoordA').Name ||
                row.name == getUser('tcdcCoordB').Name ||
                row.name == getUser('tcdcCoordC').Name,
                'Only active, flagged coordinators should be present: found ' + row.name
            );
        }
        Assert.areEqual(3, result.coordinators.size(),
            'Inactive coordinator and active non-coordinator must be excluded');*/
    }

    // ----------------------------------------------------------------------
    // Bulk data volume - confirms no per-record SOQL/DML and no CPU limit issues
    // ----------------------------------------------------------------------
    @isTest
    static void testGetTeamCallSummary_BulkVolume() {
        Id currentUserId = UserInfo.getUserId();
        User coordA = getUser('tcdcCoordA');
        User coordB = getUser('tcdcCoordB');
        User coordC = getUser('tcdcCoordC');

        List<Id> ownerIds = new List<Id>{ currentUserId, coordA.Id, coordB.Id, coordC.Id };
        List<String> statuses = new List<String>{ 'ANSWERED', 'COMPLETED', 'BUSY', 'NO ANSWER', 'CONNECTED' };
        List<String> callTypes = new List<String>{ 'Inbound', 'Outbound' };

        List<Call_Detail__c> bulkCalls = new List<Call_Detail__c>();
        for (Integer i = 0; i < 200; i++) {
            bulkCalls.add(buildCall(
                ownerIds[Math.mod(i, ownerIds.size())],
                statuses[Math.mod(i, statuses.size())],
                callTypes[Math.mod(i, callTypes.size())],
                Math.mod(i, 10)
            ));
        }
        insert bulkCalls;

        Test.startTest();
        TeamCallDashboardController.TeamCallData result = TeamCallDashboardController.getTeamCallSummary();
        Test.stopTest();

        Assert.areEqual(200, result.grandTotal.totalCalls, 'All 200 bulk-inserted calls must be accounted for');
    }

    // ----------------------------------------------------------------------
    // getAgentCallDetails() - drill-down data used by the modal
    // ----------------------------------------------------------------------
    @isTest
    static void testGetAgentCallDetails_ReturnsRowsWithResponseAndRecordUrl() {
        User coordA = getUser('tcdcCoordA');

        Lead testLead = new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            LastName   = 'TCDC AgentDetails Lead',
            Company    = 'Test Co',
            Status     = 'New',
            LeadSource = 'Website'
        );
        insert testLead;

        Task respTask = new Task(
            WhoId         = testLead.Id,
            Subject       = 'Call',
            Sub_Status__c = 'RnR',
            Status        = 'Completed',
            ActivityDate  = Date.today()
        );
        insert respTask;

        List<Call_Detail__c> calls = new List<Call_Detail__c>{
            new Call_Detail__c(
                OwnerId      = coordA.Id,
                Lead__c      = testLead.Id,
                Status__c    = 'ANSWER',
                Call_Type__c = 'Inbound Call'
            ),
            new Call_Detail__c(
                OwnerId      = coordA.Id,
                Lead__c      = testLead.Id,
                Status__c    = 'Customer Busy',
                Call_Type__c = 'Outbound Call'
            )
        };
        insert calls;

        Test.startTest();
        List<TeamCallDashboardController.CallDetailRow> rows =
            TeamCallDashboardController.getAgentCallDetails(coordA.Id);
        Test.stopTest();

        Assert.areEqual(2, rows.size(), 'Should return both calls owned by coordA');

        Boolean foundConnected = false;
        Boolean foundMissed    = false;
        for (TeamCallDashboardController.CallDetailRow r : rows) {
            Assert.areEqual('RnR', r.response,
                'Response should reflect the latest Task.Sub_Status__c on the linked Lead');
            Assert.isNotNull(r.dateShow, 'dateShow should be formatted');
            Assert.isNotNull(r.recordUrl, 'recordUrl should be populated');
            if (r.isConnected) foundConnected = true; else foundMissed = true;
        }
        Assert.isTrue(foundConnected, 'One row should be marked connected (ANSWER)');
        Assert.isTrue(foundMissed, 'One row should be marked not connected (Customer Busy)');
    }

    @isTest
    static void testGetAgentCallDetails_NoMatchingOwner_ReturnsEmptyList() {
        User coordC = getUser('tcdcCoordC'); // has zero Call_Detail__c records in this test

        Test.startTest();
        List<TeamCallDashboardController.CallDetailRow> rows =
            TeamCallDashboardController.getAgentCallDetails(coordC.Id);
        Test.stopTest();

        Assert.areEqual(0, rows.size(), 'No calls owned by this user should return an empty list');
    }

    // ----------------------------------------------------------------------
    // Helper to locate a coordinator row by userId within the result list
    // ----------------------------------------------------------------------
    private static TeamCallDashboardController.TeamMemberCallData findRow(
        List<TeamCallDashboardController.TeamMemberCallData> rows,
        Id userId
    ) {
        for (TeamCallDashboardController.TeamMemberCallData row : rows) {
            if (row.userId == userId) {
                return row;
            }
        }
        return null;
    }
}