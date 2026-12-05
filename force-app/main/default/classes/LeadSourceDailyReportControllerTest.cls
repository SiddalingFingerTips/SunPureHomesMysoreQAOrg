@isTest
private class LeadSourceDailyReportControllerTest {

    @TestSetup
    static void setupData() {

        // CREATE PROJECT FIRST
        // (required by "Feedback Mail" flow on Lead insert)

        Project__c project = new Project__c(
            Name = 'Test Project'
        );

        insert project;

        // CREATE LEADS WITH DIFFERENT SOURCES

        List<Lead> leads = new List<Lead>();

        leads.add(new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            FirstName = 'Test',
            LastName = 'Lead One',
            Company = 'Company A',
            LeadSource = 'Web',
            Project__c = project.Id,
            Status = 'New'
        ));

        leads.add(new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            FirstName = 'Test',
            LastName = 'Lead Two',
            Company = 'Company B',
            LeadSource = 'Web',
            Project__c = project.Id,
            Status = 'Working'
        ));

        leads.add(new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            FirstName = 'Test',
            LastName = 'Lead Three',
            Company = 'Company C',
            LeadSource = 'Phone Enquiry',
            Project__c = project.Id,
            Status = 'New'
        ));

        leads.add(new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            FirstName = 'Test',
            LastName = 'Lead Four',
            Company = 'Company D',
            LeadSource = null,
            Project__c = project.Id,
            Status = 'New'
        ));

        insert leads;

        // CREATE TASKS FOR LEADS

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

        tasks.add(new Task(
            WhoId = leads[2].Id,
            Subject = 'Call',
            Sub_Status__c = 'Poor',
            Status = 'Completed'
        ));

        insert tasks;

        // CREATE SITE VISITS

        List<Site_Visit__c> svList = new List<Site_Visit__c>();

        svList.add(new Site_Visit__c(
            Lead__c = leads[0].Id,
            Status__c = 'Scheduled',
             Project__c = project.Id
        ));

        svList.add(new Site_Visit__c(
            Lead__c = leads[1].Id,
            Status__c = 'Completed',
             Project__c = project.Id
        ));

        insert svList;
    }

    // ==========================================
    // TEST GET REPORT
    // ==========================================

    @isTest
    static void testGetReport() {

        Test.startTest();

        List<LeadSourceDailyReportController.SourceReportWrapper> result =
            LeadSourceDailyReportController.getReport();

        Test.stopTest();

        System.assertNotEquals(
            null,
            result,
            'Result should not be null'
        );

        System.assert(
            result.size() > 0,
            'Result should have at least one row'
        );
    }

    // ==========================================
    // TEST TOTAL ROW EXISTS
    // ==========================================

    @isTest
    static void testTotalRowExists() {

        Test.startTest();

        List<LeadSourceDailyReportController.SourceReportWrapper> result =
            LeadSourceDailyReportController.getReport();

        Test.stopTest();

        LeadSourceDailyReportController.SourceReportWrapper totalRow = null;

        for(LeadSourceDailyReportController.SourceReportWrapper row : result) {
            if(row.isTotal == true) {
                totalRow = row;
                break;
            }
        }

        System.assertNotEquals(
            null,
            totalRow,
            'Total row should exist'
        );

        System.assertEquals(
            'Total',
            totalRow.leadSource,
            'Total row leadSource should be Total'
        );
    }

    // ==========================================
    // TEST BLANK SOURCE EXISTS
    // ==========================================

    @isTest
    static void testBlankSourceExists() {

        Test.startTest();

        List<LeadSourceDailyReportController.SourceReportWrapper> result =
            LeadSourceDailyReportController.getReport();

        Test.stopTest();

        Boolean blankFound = false;

        for(LeadSourceDailyReportController.SourceReportWrapper row : result) {
            if(row.leadSource == 'Blank') {
                blankFound = true;
                break;
            }
        }

        System.assert(
            blankFound,
            'Blank source row should exist'
        );
    }

    // ==========================================
    // TEST WRAPPER DEFAULTS
    // ==========================================

    @isTest
    static void testWrapperDefaults() {

        LeadSourceDailyReportController.SourceReportWrapper wrap =
            new LeadSourceDailyReportController.SourceReportWrapper();

        System.assertEquals(0, wrap.leads, 'leads default should be 0');
        System.assertEquals(0, wrap.notCalled, 'notCalled default should be 0');
        System.assertEquals(0, wrap.rnr, 'rnr default should be 0');
        System.assertEquals(0, wrap.poor, 'poor default should be 0');
        System.assertEquals(0, wrap.notInterested, 'notInterested default should be 0');
        System.assertEquals(0, wrap.followUp, 'followUp default should be 0');
        System.assertEquals(0, wrap.siteVisitScheduled, 'siteVisitScheduled default should be 0');
        System.assertEquals(0, wrap.siteVisitDone, 'siteVisitDone default should be 0');
        System.assertEquals(false, wrap.isTotal, 'isTotal default should be false');
    }

    // ==========================================
    // TEST TOTAL COUNTS ARE CORRECT
    // ==========================================

    @isTest
    static void testTotalCounts() {

        Test.startTest();

        List<LeadSourceDailyReportController.SourceReportWrapper> result =
            LeadSourceDailyReportController.getReport();

        Test.stopTest();

        LeadSourceDailyReportController.SourceReportWrapper totalRow = null;

        for(LeadSourceDailyReportController.SourceReportWrapper row : result) {
            if(row.isTotal == true) {
                totalRow = row;
                break;
            }
        }

        System.assertNotEquals(null, totalRow, 'Total row must exist');

        Integer sumLeads = 0;

        for(LeadSourceDailyReportController.SourceReportWrapper row : result) {
            if(row.isTotal == false) {
                sumLeads += row.leads;
            }
        }

        System.assertEquals(
            sumLeads,
            totalRow.leads,
            'Total leads should match sum of all rows'
        );
    }
}