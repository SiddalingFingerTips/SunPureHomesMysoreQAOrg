@isTest
private class ProjectDailyReportControllerTest {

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
            Target_for_the_month__c = 20
        ));

        insert projects;

        // CREATE LEADS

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
            Project__c = projects[0].Id,
            Status = 'Interested'
        ));

        leads.add(new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            FirstName = 'Test',
            LastName = 'Lead Three',
            Company = 'Company C',
            Project__c = projects[1].Id,
            Status = 'New'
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

        tasks.add(new Task(
            WhoId = leads[2].Id,
            Subject = 'Call',
            Sub_Status__c = 'Interested In Site Visit',
            Status = 'Completed'
        ));

        insert tasks;

        // CREATE SITE VISITS

        List<Site_Visit__c> svList = new List<Site_Visit__c>();

        svList.add(new Site_Visit__c(
            Lead__c = leads[0].Id,
            Project__c = projects[0].Id,
            Status__c = 'Scheduled'
        ));

        svList.add(new Site_Visit__c(
            Lead__c = leads[1].Id,
            Project__c = projects[0].Id,
            Status__c = 'Completed'
        ));

        insert svList;

        // CREATE OPPORTUNITIES

        List<Opportunity> opps = new List<Opportunity>();

        opps.add(new Opportunity(
            Name = 'Opp One',
            Project__c = projects[0].Id,
            StageName = 'Closed Won',
            CloseDate = Date.today(),
            Closed_Won_Lost_Date__c = Datetime.now(),
            Closure_in_one_week_date__c = Date.today().toStartOfWeek().addDays(2),
            Closure_Expected_in_a_Month_Date__c = Date.today().toStartOfMonth().addDays(5)
        ));

        opps.add(new Opportunity(
            Name = 'Opp Two',
            Project__c = projects[1].Id,
            StageName = 'Closed Lost',
            Lost_Unqualified_Reason__c = Opportunity.Lost_Unqualified_Reason__c.getDescribe().getPicklistValues()[0].getValue(),
            CloseDate = Date.today(),
            Closed_Won_Lost_Date__c = Datetime.now()
        ));

        insert opps;
    }

    // ==========================================
    // TEST GET DAILY REPORT
    // ==========================================

    @isTest
    static void testGetDailyReport() {

        Test.startTest();

        List<ProjectDailyReportController.ProjectReportWrapper> result =
            ProjectDailyReportController.getDailyReport();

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

        List<ProjectDailyReportController.ProjectReportWrapper> result =
            ProjectDailyReportController.getDailyReport();

        Test.stopTest();

        ProjectDailyReportController.ProjectReportWrapper totalRow = null;

        for(ProjectDailyReportController.ProjectReportWrapper row : result) {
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
            totalRow.projectName,
            'Total row projectName should be Total'
        );
    }

    // ==========================================
    // TEST ALL PROJECTS LOADED
    // ==========================================

    @isTest
    static void testAllProjectsLoaded() {

        Test.startTest();

        List<ProjectDailyReportController.ProjectReportWrapper> result =
            ProjectDailyReportController.getDailyReport();

        Test.stopTest();

        // 2 projects + 1 total row
        System.assertEquals(
            3,
            result.size(),
            'Should have 2 project rows + 1 total row'
        );
    }

    // ==========================================
    // TEST WRAPPER DEFAULTS
    // ==========================================

    @isTest
    static void testWrapperDefaults() {

        ProjectDailyReportController.ProjectReportWrapper wrap =
            new ProjectDailyReportController.ProjectReportWrapper();

        System.assertEquals(0, wrap.totalLeads, 'totalLeads default should be 0');
        System.assertEquals(0, wrap.rnr, 'rnr default should be 0');
        System.assertEquals(0, wrap.poor, 'poor default should be 0');
        System.assertEquals(0, wrap.followUp, 'followUp default should be 0');
        System.assertEquals(0, wrap.interestedInSiteVisit, 'interestedInSiteVisit default should be 0');
        System.assertEquals(0, wrap.notCalled, 'notCalled default should be 0');
        System.assertEquals(0, wrap.notInterested, 'notInterested default should be 0');
        System.assertEquals(0, wrap.interested, 'interested default should be 0');
        System.assertEquals(0, wrap.siteVisitScheduled, 'siteVisitScheduled default should be 0');
        System.assertEquals(0, wrap.siteVisitDone, 'siteVisitDone default should be 0');
        System.assertEquals(0, wrap.lost, 'lost default should be 0');
        System.assertEquals(0, wrap.closuresToday, 'closuresToday default should be 0');
        System.assertEquals(0, wrap.closuresWeek, 'closuresWeek default should be 0');
        System.assertEquals(0, wrap.closuresMonth, 'closuresMonth default should be 0');
        System.assertEquals(0, wrap.targetForMonth, 'targetForMonth default should be 0');
        System.assertEquals(false, wrap.isTotal, 'isTotal default should be false');
    }

    // ==========================================
    // TEST TOTAL COUNTS MATCH SUM
    // ==========================================

    @isTest
    static void testTotalCountsMatchSum() {

        Test.startTest();

        List<ProjectDailyReportController.ProjectReportWrapper> result =
            ProjectDailyReportController.getDailyReport();

        Test.stopTest();

        ProjectDailyReportController.ProjectReportWrapper totalRow = null;
        Integer sumLeads = 0;
        Integer sumTarget = 0;

        for(ProjectDailyReportController.ProjectReportWrapper row : result) {
            if(row.isTotal == true) {
                totalRow = row;
            } else {
                sumLeads += row.totalLeads;
                sumTarget += (Integer)row.targetForMonth;
            }
        }

        System.assertNotEquals(null, totalRow, 'Total row must exist');

        System.assertEquals(
            sumLeads,
            totalRow.totalLeads,
            'Total leads should match sum of all project rows'
        );

        System.assertEquals(
            sumTarget,
            (Integer)totalRow.targetForMonth,
            'Total target should match sum of all project rows'
        );
    }
}