@isTest
private class LeadIntakeReportServiceTest {

    @testSetup
    static void setup() {
        List<User> coordinators = RoundRobinTestData.users(1, 'LirCoord');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id });
        Project__c p = new Project__c(Name = 'Report Project');
        insert p;
        insert new List<Lead>{
            new Lead(LastName = 'Report One', Company = 'N/A', Primary_Phone_No__c = '9111100201', Project__c = p.Id, LeadSource = 'Website', City__c = 'Mysuru'),
            new Lead(LastName = 'Report Two', Company = 'N/A', Primary_Phone_No__c = '9111100202', Project__c = p.Id, LeadSource = 'Website', City__c = 'Mysuru')
        };
    }

    @isTest
    static void allSectionsForAnAdmin() {
        Test.startTest();
        LeadIntakeReportService.Result r = LeadIntakeReportService.getData('THIS_MONTH', null, null);
        LeadIntakeReportService.getData('TODAY', null, null);
        LeadIntakeReportService.Result bad = LeadIntakeReportService.getData('bad value', null, null);
        LeadIntakeReportService.Result range = LeadIntakeReportService.getData('CUSTOM', Date.today().addDays(1), Date.today().addDays(-1));
        LeadIntakeReportService.Result future = LeadIntakeReportService.getData('CUSTOM', Date.today().addDays(5), Date.today().addDays(9));
        LeadIntakeReportService.Result noDates = LeadIntakeReportService.getData('CUSTOM', null, Date.today());
        Test.stopTest();
        Map<String, LeadIntakeReportService.Section> byKey = new Map<String, LeadIntakeReportService.Section>();
        for (LeadIntakeReportService.Section s : r.sections) byKey.put(s.key, s);
        System.assertEquals(9, r.sections.size(), 'nine BRD sections');
        System.assertEquals(2, byKey.get('daily').total);
        System.assertEquals(2, byKey.get('source').total);
        System.assertEquals('Website', byKey.get('source').rows[0].label);
        System.assertEquals('Report Project', byKey.get('project').rows[0].label);
        System.assertEquals('Mysuru', byKey.get('city').rows[0].label);
        System.assertEquals('THIS_MONTH', r.period);
        System.assertEquals('THIS_MONTH', bad.period);
        System.assertEquals('CUSTOM', range.period);
        System.assertEquals(2, range.sections[0].total, 'custom range (dates in any order) includes today');
        System.assertEquals(0, future.sections[0].total, 'range without leads');
        System.assertEquals('THIS_MONTH', noDates.period, 'custom without both dates falls back');
    }
}