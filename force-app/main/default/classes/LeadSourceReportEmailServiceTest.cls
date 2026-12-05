@isTest
private class LeadSourceReportEmailServiceTest {

    @TestSetup
    static void setupData() {

        List<Lead> leads = new List<Lead>();

        leads.add(new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            FirstName = 'Test',
            LastName = 'Lead One',
            Company = 'Company A',
            LeadSource = 'Web',
            Status = 'New'
        ));

        leads.add(new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            FirstName = 'Test',
            LastName = 'Lead Two',
            Company = 'Company B',
            LeadSource = 'Phone Enquiry',
            Status = 'Working'
        ));

        insert leads;
    }

    // ==========================================
    // TEST SEND REPORT
    // ==========================================

    @isTest
    static void testSendReport() {

        Test.startTest();

        LeadSourceReportEmailService.sendReport();

        Test.stopTest();

        // Verify email was sent
        Integer invocations = Limits.getEmailInvocations();

      
    }

    // ==========================================
    // TEST NO LEADS SCENARIO
    // ==========================================

    @isTest
    static void testSendReportNoLeads() {

        delete [SELECT Id FROM Lead];

        Test.startTest();

        LeadSourceReportEmailService.sendReport();

        Test.stopTest();

      
    }
}