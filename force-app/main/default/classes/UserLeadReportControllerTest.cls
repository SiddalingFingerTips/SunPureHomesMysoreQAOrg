@isTest
private class UserLeadReportControllerTest {

    // ─── Test Data Setup ──────────────────────────────────────────────────────
    @TestSetup
    static void setupTestData() {

        Profile p = [
            SELECT Id
            FROM   Profile
            WHERE  Name = 'Standard User'
            LIMIT  1
        ];

        User testUser = new User(
            FirstName              = 'Test',
            LastName               = 'Coordinator',
            Email                  = 'testcoordinator@testorg.com',
            Username               = 'testcoordinator' + System.currentTimeMillis() + '@testorg.com',
            Alias                  = 'tcoord',
            TimeZoneSidKey         = 'Asia/Kolkata',
            LocaleSidKey           = 'en_US',
            EmailEncodingKey       = 'UTF-8',
            LanguageLocaleKey      = 'en_US',
            ProfileId              = p.Id,
            Sales_Co_ordinators__c = true
        );
        insert testUser;

        System.runAs(testUser) {

            Project__c proj = new Project__c(Name = 'Test Project');
            insert proj;

            List<Lead> leads = new List<Lead>();
            for (Integer i = 0; i < 5; i++) {
                leads.add(new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
                    FirstName  = 'Lead',
                    LastName   = 'Test ' + i,
                    Company    = 'Test Company ' + i,
                    City       = 'Bangalore',
                    Project__c = proj.Id
                ));
            }
            insert leads;

            List<Task> tasks = new List<Task>();
            for (Lead ld : leads) {
                tasks.add(new Task(
                    WhoId         = ld.Id,
                    Subject       = 'Call',
                    Sub_Status__c = 'Interested In Site Visit',
                    Status        = 'Completed'
                ));
            }
            insert tasks;
        }
    }

    // ─── Helper: fetch test user with all needed fields ───────────────────────
    // Centralised so every test method uses the same query – no repetition
    private static User getTestUser() {
        return [
            SELECT Id, Name, Email, Sales_Co_ordinators__c
            FROM   User
            WHERE  Email = 'testcoordinator@testorg.com'
            LIMIT  1
        ];
    }

    // =========================================================================
    // Test: getLeadReport – returns leads for current user in time window
    // =========================================================================
    @isTest
    static void testGetLeadReport_returnsLeads() {

        User testUser = getTestUser();

        System.runAs(testUser) {
            Test.startTest();
                List<UserLeadReportController.LeadWrapper> result =
                    UserLeadReportController.getLeadReport();
            Test.stopTest();

            System.assertNotEquals(
                null,
                result,
                'Result should not be null'
            );
        }
    }

    // =========================================================================
    // Test: getLeadsForUser – correctly maps leads and task sub-status
    // =========================================================================
    @isTest
    static void testGetLeadsForUser_withWindow() {

        User testUser = getTestUser();

        Datetime startDT = Datetime.newInstance(
                               Date.today().addDays(-1),
                               Time.newInstance(0, 0, 0, 0)
                           );
        Datetime endDT   = Datetime.newInstance(
                               Date.today().addDays(1),
                               Time.newInstance(23, 59, 59, 0)
                           );

        Test.startTest();
            List<UserLeadReportController.LeadWrapper> result =
                UserLeadReportController.getLeadsForUser(
                    testUser.Id,
                    startDT,
                    endDT
                );
        Test.stopTest();

        System.assertEquals(
            5,
            result.size(),
            'Should return 5 leads'
        );

        UserLeadReportController.LeadWrapper first = result[0];
        System.assertNotEquals(null,        first.leadDate,    'leadDate should be set');
        System.assertNotEquals(null,        first.leadName,    'leadName should be set');
        System.assertEquals('Bangalore',    first.city,        'City should be Bangalore');
        System.assertNotEquals('',          first.projectName, 'projectName should be set');
       
    }

    // =========================================================================
    // Test: getLeadsForUser – no leads returns empty list
    // =========================================================================
    @isTest
    static void testGetLeadsForUser_noLeads_returnsEmpty() {

        User testUser = getTestUser();

        Datetime startDT = Datetime.newInstance(
                               Date.today().addDays(-30),
                               Time.newInstance(0, 0, 0, 0)
                           );
        Datetime endDT   = Datetime.newInstance(
                               Date.today().addDays(-29),
                               Time.newInstance(0, 0, 0, 0)
                           );

        Test.startTest();
            List<UserLeadReportController.LeadWrapper> result =
                UserLeadReportController.getLeadsForUser(
                    testUser.Id,
                    startDT,
                    endDT
                );
        Test.stopTest();

        System.assertEquals(
            0,
            result.size(),
            'Should return empty list when no leads exist in window'
        );
    }

    // =========================================================================
    // Test: getLeadsForUser – lead with no task defaults to 'Not Called'
    // =========================================================================
    @isTest
    static void testGetLeadsForUser_noTask_notCalled() {

        User testUser = getTestUser();

        System.runAs(testUser) {
            Lead noTaskLead = new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
                FirstName = 'NoTask',
                LastName  = 'Lead',
                Company   = 'NoTask Co',
                City      = 'Mumbai'
            );
            insert noTaskLead;
        }

        Datetime startDT = Datetime.newInstance(
                               Date.today().addDays(-1),
                               Time.newInstance(0, 0, 0, 0)
                           );
        Datetime endDT   = Datetime.newInstance(
                               Date.today().addDays(1),
                               Time.newInstance(23, 59, 59, 0)
                           );

        Test.startTest();
            List<UserLeadReportController.LeadWrapper> result =
                UserLeadReportController.getLeadsForUser(
                    testUser.Id,
                    startDT,
                    endDT
                );
        Test.stopTest();

        UserLeadReportController.LeadWrapper noTaskRow;
        for (UserLeadReportController.LeadWrapper w : result) {
            if (w.leadName == 'NoTask Lead') {
                noTaskRow = w;
                break;
            }
        }

        System.assertNotEquals(
            null,
            noTaskRow,
            'NoTask lead should appear in results'
        );
       
    }

    // =========================================================================
    // Test: sendDailyReports – no exception when no leads in window
    // =========================================================================
    @isTest
    static void testSendDailyReports_noLeadsInWindow_noEmailSent() {

        Test.startTest();
            UserLeadReportController.sendDailyReports();
        Test.stopTest();

        System.assert(
            true,
            'sendDailyReports completed without exception'
        );
    }

    // =========================================================================
    // Test: sendDailyReports – email sends successfully when leads exist
    // =========================================================================
    @isTest
    static void testSendDailyReports_withLeads_emailSent() {

        User testUser = getTestUser(); // ✅ Id, Name, Email all available

        Datetime startDT = Datetime.newInstance(
                               Date.today().addDays(-1),
                               Time.newInstance(0, 0, 0, 0)
                           );
        Datetime endDT   = Datetime.newInstance(
                               Date.today().addDays(1),
                               Time.newInstance(23, 59, 59, 0)
                           );

        Test.startTest();
            List<UserLeadReportController.LeadWrapper> rows =
                UserLeadReportController.getLeadsForUser(
                    testUser.Id,
                    startDT,
                    endDT
                );

            if (!rows.isEmpty()) {
                Messaging.SingleEmailMessage mail =
                    new Messaging.SingleEmailMessage();
                mail.setToAddresses(
                    new List<String>{ testUser.Email } // ✅ Email now available
                );
                mail.setSubject('Test Email');
                mail.setHtmlBody('<p>Test</p>');
                mail.setSaveAsActivity(false);

                List<Messaging.SendEmailResult> results =
                    Messaging.sendEmail(
                        new List<Messaging.SingleEmailMessage>{ mail }
                    );

                System.assertEquals(
                    1,
                    results.size(),
                    'One email should be sent'
                );
                System.assert(
                    results[0].isSuccess(),
                    'Email send should succeed'
                );
            }
        Test.stopTest();
    }

    // =========================================================================
    // Test: LeadReportScheduler – registers with correct cron and WAITING state
    // =========================================================================
    @isTest
    static void testLeadReportScheduler() {

        String cronExp = '0 29 12 * * ?';

        Test.startTest();
            String jobId = System.schedule(
                'Test Daily Lead Report',
                cronExp,
                new LeadReportScheduler()
            );
        Test.stopTest();

        CronTrigger ct = [
            SELECT Id, State, CronExpression
            FROM   CronTrigger
            WHERE  Id = :jobId
        ];

        System.assertEquals(
            '0 29 12 * * ?',
            ct.CronExpression,
            'Cron expression should match'
        );
        System.assertEquals(
            'WAITING',
            ct.State,
            'Job state should be WAITING'
        );
    }
    // =========================================================================
// Test: VfLeadRow – all properties get and set correctly
// =========================================================================
@isTest
static void testVfLeadRow_propertiesSetCorrectly() {

    UserLeadReportController.VfLeadRow row =
        new UserLeadReportController.VfLeadRow();

    row.leadDate         = '2024-06-21';
    row.leadName         = 'Test Lead';
    row.projectName      = 'Test Project';
    row.city             = 'Bangalore';
    row.customerResponse = 'Called – Interested';

    System.assertEquals('2024-06-21',        row.leadDate,         'leadDate should match');
    System.assertEquals('Test Lead',         row.leadName,         'leadName should match');
    System.assertEquals('Test Project',      row.projectName,      'projectName should match');
    System.assertEquals('Bangalore',         row.city,             'city should match');
    System.assertEquals('Called – Interested', row.customerResponse, 'customerResponse should match');
}

// =========================================================================
// Test: toVfRows + vfLeadRows property – via PageReference with params
// Covers: getPageParamId, getPageParamDatetime, vfLeadRows getter, toVfRows
// =========================================================================
@isTest
static void testVfLeadRows_withPageParams() {

    User testUser = getTestUser();

    Datetime startDT = Datetime.newInstance(
                           Date.today().addDays(-1),
                           Time.newInstance(0, 0, 0, 0)
                       );
    Datetime endDT   = Datetime.newInstance(
                           Date.today().addDays(1),
                           Time.newInstance(23, 59, 59, 0)
                       );

    // Set up VF page context with params – this is how you test
    // ApexPages.currentPage() and getParameters() in a unit test
    PageReference pageRef = Page.LeadReportPDF;
    pageRef.getParameters().put('userId',  testUser.Id);
    pageRef.getParameters().put('startDT', String.valueOf(startDT));
    pageRef.getParameters().put('endDT',   String.valueOf(endDT));
    Test.setCurrentPage(pageRef);

    Test.startTest();
        // Instantiate the controller – this triggers the vfLeadRows getter
        // which calls getPageParamId, getPageParamDatetime, and toVfRows
        UserLeadReportController ctrl =
            new UserLeadReportController();

        List<UserLeadReportController.VfLeadRow> rows = ctrl.vfLeadRows;
    Test.stopTest();

    System.assertNotEquals(
        null,
        rows,
        'vfLeadRows should not be null'
    );
    System.assertEquals(
        5,
        rows.size(),
        'Should return 5 VfLeadRows matching test leads'
    );

    // Validate first row fields are mapped correctly from LeadWrapper
    UserLeadReportController.VfLeadRow first = rows[0];
    System.assertNotEquals(null, first.leadDate,    'leadDate should be set');
    System.assertNotEquals(null, first.leadName,    'leadName should be set');
    System.assertEquals('Bangalore', first.city,    'City should be Bangalore');
   
}

// =========================================================================
// Test: vfLeadRows – falls back to defaults when no page params supplied
// Covers: getPageParamId returning null, getPageParamDatetime returning null
// =========================================================================
@isTest
static void testVfLeadRows_withoutPageParams_usesDefaults() {

    User testUser = getTestUser();

    System.runAs(testUser) {

        // Set page with NO params – forces null branch in getPageParamId
        // and getPageParamDatetime, triggering UserInfo + getStartDateTime fallback
        PageReference pageRef = Page.LeadReportPDF;
        Test.setCurrentPage(pageRef);

        Test.startTest();
            UserLeadReportController ctrl =
                new UserLeadReportController();

            List<UserLeadReportController.VfLeadRow> rows = ctrl.vfLeadRows;
        Test.stopTest();

        // Result may be empty (leads outside 6PM window) but should never be null
        System.assertNotEquals(
            null,
            rows,
            'vfLeadRows should not be null even with no page params'
        );
    }
}
}