@isTest
private class UserProjectReportControllerTest {

    // ==========================================
    // TEST DATA SETUP
    // ==========================================

    @TestSetup
    static void setupData() {

        List<Project__c> projects = new List<Project__c>();
        projects.add(new Project__c(Name = 'Project Alpha'));
        projects.add(new Project__c(Name = 'Project Beta'));
        insert projects;

        Profile p = [
            SELECT Id
            FROM Profile
            WHERE Name = 'Standard User'
            LIMIT 1
        ];

        List<User> users = new List<User>();
        users.add(new User(
            FirstName        = 'Test',
            LastName         = 'UserOne',
            Email            = 'testuserone@testorg.com',
            Username         = 'testuserone@testorg.com.test',
            Alias            = 'tuse1',
            TimeZoneSidKey   = 'Asia/Kolkata',
            LocaleSidKey     = 'en_US',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US',
            ProfileId        = p.Id,
            Sales_Co_ordinators__c = true,
            IsActive         = true
        ));
        users.add(new User(
            FirstName        = 'Test',
            LastName         = 'UserTwo',
            Email            = 'testusertwo@testorg.com',
            Username         = 'testusertwo@testorg.com.test',
            Alias            = 'tuse2',
            TimeZoneSidKey   = 'Asia/Kolkata',
            LocaleSidKey     = 'en_US',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US',
            ProfileId        = p.Id,
            Sales_Co_ordinators__c = true,
            IsActive         = true
        ));
        insert users;

        List<Lead> leads = new List<Lead>();
        leads.add(new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            FirstName  = 'Lead', LastName = 'One',
            Company    = 'Company A',
            Project__c = projects[0].Id,
            OwnerId    = users[0].Id,
            Status     = 'New'
        ));
        leads.add(new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            FirstName  = 'Lead', LastName = 'Two',
            Company    = 'Company B',
            Project__c = projects[0].Id,
            OwnerId    = users[0].Id,
            Status     = 'Interested'
        ));
        leads.add(new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            FirstName  = 'Lead', LastName = 'Three',
            Company    = 'Company C',
            Project__c = projects[1].Id,
            OwnerId    = users[1].Id,
            Status     = 'New'
        ));
        leads.add(new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            FirstName  = 'Lead', LastName = 'Four',
            Company    = 'Company D',
            Project__c = projects[1].Id,
            OwnerId    = users[1].Id,
            Status     = 'Working'
        ));
        insert leads;

        List<Task> tasks = new List<Task>();
        tasks.add(new Task(
            WhoId          = leads[0].Id,
            Subject        = 'Call',
            Sub_Status__c  = 'RnR',
            Status         = 'Completed'
        ));
        tasks.add(new Task(
            WhoId          = leads[1].Id,
            Subject        = 'Call',
            Sub_Status__c  = 'Follow-Up',
            Status         = 'Completed'
        ));
        tasks.add(new Task(
            WhoId          = leads[2].Id,
            Subject        = 'Call',
            Sub_Status__c  = 'Poor',
            Status         = 'Completed'
        ));
        tasks.add(new Task(
            WhoId          = leads[3].Id,
            Subject        = 'Call',
            Sub_Status__c  = 'Interested In Site Visit',
            Status         = 'Completed'
        ));
        insert tasks;
    }

    // ==========================================
    // TEST GET REPORT NOT NULL
    // ==========================================

    @isTest
    static void testGetReportNotNull() {
        Test.startTest();
        List<UserProjectReportController.ReportRow> result =
            UserProjectReportController.getReport();
        Test.stopTest();

        System.assertNotEquals(null, result, 'Result should not be null');
    }

    // ==========================================
    // TEST REPORT HAS ROWS
    // ==========================================

    @isTest
    static void testReportHasRows() {
        Test.startTest();
        List<UserProjectReportController.ReportRow> result =
            UserProjectReportController.getReport();
        Test.stopTest();

        System.assert(result.size() > 0, 'Result should have at least one row');
    }

    // ==========================================
    // TEST METRICS ARE PRESENT
    // ==========================================

    @isTest
    static void testMetricsArePresent() {
        Test.startTest();
        List<UserProjectReportController.ReportRow> result =
            UserProjectReportController.getReport();
        Test.stopTest();

        Set<String> metricsFound = new Set<String>();
        for (UserProjectReportController.ReportRow row : result) {
            metricsFound.add(row.metricName);
        }

        System.assert(metricsFound.contains('RNR'),                    'RNR metric should exist');
        System.assert(metricsFound.contains('Poor'),                   'Poor metric should exist');
        System.assert(metricsFound.contains('Follow-Up'),              'Follow-Up metric should exist');
        System.assert(metricsFound.contains('Interested In Site Visit'),'Interested In Site Visit metric should exist');
        System.assert(metricsFound.contains('Not Called'),             'Not Called metric should exist');
        System.assert(metricsFound.contains('Interested'),             'Interested metric should exist');
        System.assert(metricsFound.contains('Not Interested'),         'Not Interested metric should exist');
    }

    // ==========================================
    // TEST PROJECT COUNTS MAP NOT NULL
    // ==========================================

    @isTest
    static void testProjectCountsNotNull() {
        Test.startTest();
        List<UserProjectReportController.ReportRow> result =
            UserProjectReportController.getReport();
        Test.stopTest();

        for (UserProjectReportController.ReportRow row : result) {
            System.assertNotEquals(
                null,
                row.projectCounts,
                'projectCounts map should not be null for row: ' + row.metricName
            );
        }
    }

    // ==========================================
    // TEST PROJECT COUNTS CONTAIN PROJECTS
    // ==========================================

    @isTest
    static void testProjectCountsContainProjects() {
        Test.startTest();
        List<UserProjectReportController.ReportRow> result =
            UserProjectReportController.getReport();
        Test.stopTest();

        for (UserProjectReportController.ReportRow row : result) {
            System.assert(
                row.projectCounts.containsKey('Project Alpha'),
                'Row should contain Project Alpha'
            );
            System.assert(
                row.projectCounts.containsKey('Project Beta'),
                'Row should contain Project Beta'
            );
        }
    }

    // ==========================================
    // TEST WRAPPER DEFAULTS
    // ==========================================

    @isTest
    static void testWrapperDefaults() {
        UserProjectReportController.ReportRow row =
            new UserProjectReportController.ReportRow();

        System.assertNotEquals(null, row.projectCounts, 'projectCounts should be initialized');
        System.assertEquals(0, row.projectCounts.size(), 'projectCounts should be empty by default');
    }

    // ==========================================
    // ✅ FIXED: getReportForVF now returns List<ReportRowVF>
    // ==========================================

    @isTest
    static void testGetReportForVF() {
        UserProjectReportController ctrl = new UserProjectReportController();

        Test.startTest();

        // ✅ Correct type — ReportRowVF not ReportRow
        List<UserProjectReportController.ReportRowVF> result =
            ctrl.getReportForVF();

        List<String> projectNames = ctrl.getProjectNames();

        Test.stopTest();

        System.assertNotEquals(null, result,       'VF report should not be null');
        System.assertNotEquals(null, projectNames, 'Project names should not be null');
        System.assert(projectNames.contains('Project Alpha'), 'Project Alpha should be in project names');
        System.assert(projectNames.contains('Project Beta'),  'Project Beta should be in project names');
    }

    // ==========================================
    // ✅ NEW: Test showUser flag is set correctly
    // ==========================================

    @isTest
    static void testShowUserFlag() {
        UserProjectReportController ctrl = new UserProjectReportController();

        Test.startTest();
        List<UserProjectReportController.ReportRowVF> result = ctrl.getReportForVF();
        Test.stopTest();

        // Group rows by user and verify showUser is true only on the first row
        String lastUser = '';
        for (UserProjectReportController.ReportRowVF row : result) {
            if (row.userName != lastUser) {
                System.assertEquals(
                    true,
                    row.showUser,
                    'showUser should be true on first row for user: ' + row.userName
                );
                lastUser = row.userName;
            } else {
                System.assertEquals(
                    false,
                    row.showUser,
                    'showUser should be false on repeated rows for user: ' + row.userName
                );
            }
        }
    }

    // ==========================================
    // ✅ NEW: Test rowTotal is non-negative
    // ==========================================

    @isTest
    static void testRowTotalNonNegative() {
        UserProjectReportController ctrl = new UserProjectReportController();

        Test.startTest();
        List<UserProjectReportController.ReportRowVF> result = ctrl.getReportForVF();
        Test.stopTest();

        for (UserProjectReportController.ReportRowVF row : result) {
            System.assert(
                row.rowTotal >= 0,
                'rowTotal should never be negative for row: ' + row.metricName
            );
        }
    }

    // ==========================================
    // ✅ NEW: Test getColumnTotals returns map with all projects
    // ==========================================

    @isTest
    static void testGetColumnTotals() {
        UserProjectReportController ctrl = new UserProjectReportController();

        Test.startTest();
        Map<String, Integer> colTotals = ctrl.getColumnTotals();
        Test.stopTest();

        System.assertNotEquals(null, colTotals, 'Column totals should not be null');
        System.assert(
            colTotals.containsKey('Project Alpha'),
            'Column totals should contain Project Alpha'
        );
        System.assert(
            colTotals.containsKey('Project Beta'),
            'Column totals should contain Project Beta'
        );
        for (Integer val : colTotals.values()) {
            System.assert(val >= 0, 'Column total values should be non-negative');
        }
    }

    // ==========================================
    // ✅ NEW: Test getGrandTotal is non-negative
    // ==========================================

    @isTest
    static void testGetGrandTotal() {
        UserProjectReportController ctrl = new UserProjectReportController();

        Test.startTest();
        Integer grandTotal = ctrl.getGrandTotal();
        Test.stopTest();

        System.assert(grandTotal >= 0, 'Grand total should be non-negative');
    }

    // ==========================================
    // TEST NO LEADS SCENARIO
    // ==========================================

    @isTest
    static void testNoLeads() {
        delete [SELECT Id FROM Task];
        delete [SELECT Id FROM Lead];

        Test.startTest();
        List<UserProjectReportController.ReportRow> result =
            UserProjectReportController.getReport();
        Test.stopTest();

        System.assertNotEquals(null, result, 'Result should not be null even with no leads');

        for (UserProjectReportController.ReportRow row : result) {
            for (String proj : row.projectCounts.keySet()) {
                System.assertEquals(
                    0,
                    row.projectCounts.get(proj),
                    'All counts should be 0 when no leads exist'
                );
            }
        }
    }

    // ==========================================
    // TEST NO USERS SCENARIO
    // ==========================================

    @isTest
    static void testNoUsers() {
        List<User> users = [
            SELECT Id, Sales_Co_ordinators__c
            FROM User
            WHERE Sales_Co_ordinators__c = true
            AND IsActive = true
        ];
        for (User u : users) {
            u.Sales_Co_ordinators__c = false;
        }
        update users;

        Test.startTest();
        List<UserProjectReportController.ReportRow> result =
            UserProjectReportController.getReport();
        Test.stopTest();

        System.assertNotEquals(null, result, 'Result should not be null even with no users');
        System.assertEquals(0, result.size(), 'Result should be empty when no sales coordinator users exist');
    }
}