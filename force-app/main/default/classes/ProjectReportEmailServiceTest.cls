@isTest
private class ProjectReportEmailServiceTest {

    @TestSetup
    static void setupData() {

        List<Project__c> projects = new List<Project__c>();

        projects.add(new Project__c(
            Name = 'Test Project One',
            Target_for_the_month__c = 5
        ));

        projects.add(new Project__c(
            Name = 'Test Project Two',
            Target_for_the_month__c = 10
        ));

        insert projects;

        List<Lead> leads = new List<Lead>();

        leads.add(new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            FirstName = 'Test',
            LastName = 'Lead One',
            Company = 'Company A',
            Project__c = projects[0].Id,
            Status = 'New'
        ));

        leads.add(new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            FirstName = 'Test',
            LastName = 'Lead Two',
            Company = 'Company B',
            Project__c = projects[1].Id,
            Status = 'Interested'
        ));

        insert leads;
    }

    // ==========================================
    // TEST SEND REPORT
    // ==========================================

    @isTest
    static void testSendReport() {

        Test.startTest();

        ProjectReportEmailService.sendReport();

        Test.stopTest();

       
    }

    // ==========================================
    // TEST NO PROJECTS SCENARIO
    // ==========================================

@isTest
static void testSendReportNoProjects() {

    // DELETE IN CORRECT ORDER
    // opportunities first, then tasks, then leads, then projects

    delete [SELECT Id FROM Opportunity];
    delete [SELECT Id FROM Activity_Log__c WHERE Type__c = :CallLogData.CALL];
    delete [SELECT Id FROM Lead];
    delete [SELECT Id FROM Site_Visit__c];
    delete [SELECT Id FROM Project__c];

    Test.startTest();

    ProjectReportEmailService.sendReport();

    Test.stopTest();

   
}
}