@isTest
private class UserWiseDailyReportPdfControllerTest {

    // ==========================================
    // TEST DATA SETUP
    // ==========================================

    @TestSetup
    static void setupData() {

        // CREATE PROJECTS

        List<Project__c> projects = new List<Project__c>();

        projects.add(new Project__c(
            Name = 'Project Alpha',
            Target_for_the_month__c = 10
        ));

        projects.add(new Project__c(
            Name = 'Project Beta',
            Target_for_the_month__c = 5
        ));

        insert projects;

        // CREATE SALES COORDINATOR USER

        Profile p = [
            SELECT Id
            FROM Profile
            WHERE Name = 'Standard User'
            LIMIT 1
        ];

        User u = new User(
            FirstName = 'Test',
            LastName = 'Coordinator',
            Email = 'testcoord@testorg.com',
            Username = 'testcoord@testorg.com.test',
            Alias = 'tcoord',
            TimeZoneSidKey = 'Asia/Kolkata',
            LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US',
            ProfileId = p.Id,
            Sales_Co_ordinators__c = true,
            IsActive = true
        );

        insert u;

        // CREATE LEADS

        List<Lead> leads = new List<Lead>();

        leads.add(new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            FirstName = 'Lead',
            LastName = 'One',
            Company = 'Company A',
            Project__c = projects[0].Id,
            OwnerId = u.Id,
            Status = 'New'
        ));

        leads.add(new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            FirstName = 'Lead',
            LastName = 'Two',
            Company = 'Company B',
            Project__c = projects[1].Id,
            OwnerId = u.Id,
            Status = 'Interested'
        ));

        insert leads;

        // CREATE TASKS

        List<Task> tasks = new List<Task>();

        tasks.add(new Task(
            WhoId = leads[0].Id,
            Subject = 'Call',
            Sub_Status__c = 'RnR',
            Status = 'Completed'
        ));

        tasks.add(new Task(
            WhoId = leads[1].Id,
            Subject = 'Call',
            Sub_Status__c = 'Follow-Up',
            Status = 'Completed'
        ));

        insert tasks;
    }

    // ==========================================
    // TEST CONSTRUCTOR INITIALIZES CORRECTLY
    // ==========================================

    @isTest
    static void testConstructorInitialization() {

        Test.startTest();

        UserWiseDailyReportPdfController ctrl =
            new UserWiseDailyReportPdfController();

        Test.stopTest();

        System.assertNotEquals(
            null,
            ctrl.reportData,
            'reportData should not be null'
        );

        System.assertNotEquals(
            null,
            ctrl.todayDate,
            'todayDate should not be null'
        );
    }

    // ==========================================
    // TEST TODAY DATE IS CORRECT
    // ==========================================

    @isTest
    static void testTodayDate() {

        Test.startTest();

        UserWiseDailyReportPdfController ctrl =
            new UserWiseDailyReportPdfController();

        Test.stopTest();

        System.assertEquals(
            Date.today().format(),
            ctrl.todayDate,
            'todayDate should match today'
        );
    }

    // ==========================================
    // TEST REPORT DATA HAS ROWS
    // ==========================================

    @isTest
    static void testReportDataHasRows() {

        Test.startTest();

        UserWiseDailyReportPdfController ctrl =
            new UserWiseDailyReportPdfController();

        Test.stopTest();

        System.assert(
            ctrl.reportData.size() > 0,
            'reportData should have at least one row'
        );
    }

    // ==========================================
    // TEST REPORT DATA ROWS ARE VALID
    // ==========================================

    @isTest
    static void testReportDataRowsAreValid() {

        Test.startTest();

        UserWiseDailyReportPdfController ctrl =
            new UserWiseDailyReportPdfController();

        Test.stopTest();

        for(UserWiseDailyReportController.ReportWrapper row
            : ctrl.reportData) {

            System.assertNotEquals(
                null,
                row,
                'Each row should not be null'
            );
        }
    }

    // ==========================================
    // TEST NO LEADS SCENARIO
    // ==========================================

    @isTest
    static void testNoLeads() {

        delete [SELECT Id FROM Task];
        delete [SELECT Id FROM Lead];

        Test.startTest();

        UserWiseDailyReportPdfController ctrl =
            new UserWiseDailyReportPdfController();

        Test.stopTest();

        System.assertNotEquals(
            null,
            ctrl.reportData,
            'reportData should not be null even with no leads'
        );

        System.assertNotEquals(
            null,
            ctrl.todayDate,
            'todayDate should not be null even with no leads'
        );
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

        for(User u : users) {
            u.Sales_Co_ordinators__c = false;
        }

        update users;

        Test.startTest();

        UserWiseDailyReportPdfController ctrl =
            new UserWiseDailyReportPdfController();

        Test.stopTest();

        System.assertNotEquals(
            null,
            ctrl.reportData,
            'reportData should not be null even with no users'
        );

        System.assertEquals(
            Date.today().format(),
            ctrl.todayDate,
            'todayDate should still be set correctly'
        );
    }
}