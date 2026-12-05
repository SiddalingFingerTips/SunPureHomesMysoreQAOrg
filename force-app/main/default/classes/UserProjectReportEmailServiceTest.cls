@isTest
private class UserProjectReportEmailServiceTest {

    // ==========================================
    // TEST DATA SETUP
    // ==========================================

    @TestSetup
    static void setupData() {

        // CREATE PROJECTS

        List<Project__c> projects = new List<Project__c>();

        projects.add(new Project__c(
            Name = 'Project Alpha'
        ));

        projects.add(new Project__c(
            Name = 'Project Beta'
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
            Email = 'testcoordinator@testorg.com',
            Username = 'testcoordinator@testorg.com.test',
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
    // TEST SEND REPORT
    // ==========================================

    @isTest
    static void testSendReport() {

        Test.startTest();

        UserProjectReportEmailService.sendReport();

        Test.stopTest();

       
    }

    // ==========================================
    // TEST NO LEADS SCENARIO
    // ==========================================

    @isTest
    static void testSendReportNoLeads() {

        delete [SELECT Id FROM Task];
        delete [SELECT Id FROM Lead];

        Test.startTest();

        UserProjectReportEmailService.sendReport();

        Test.stopTest();

      
    }

    // ==========================================
    // TEST NO PROJECTS SCENARIO
    // ==========================================

@isTest
static void testSendReportNoProjects() {

    delete [SELECT Id FROM Opportunity];
    delete [SELECT Id FROM Task];
    delete [SELECT Id FROM Lead];
    delete [SELECT Id FROM Site_Visit__c];
    delete [SELECT Id FROM Project__c];

    Test.startTest();

    UserProjectReportEmailService.sendReport();

    Test.stopTest();

  
}

    // ==========================================
    // TEST NO USERS SCENARIO
    // ==========================================

    @isTest
    static void testSendReportNoUsers() {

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

        UserProjectReportEmailService.sendReport();

        Test.stopTest();

      
    }
}