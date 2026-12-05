@isTest
private class PreSalesReportServiceTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse(); res.setStatusCode(200); res.setBody('{}'); return res;
        }
    }

    @testSetup
    static void setup() {
        List<User> coordinators = RoundRobinTestData.users(1, 'PsrCoord');
        List<User> managers = RoundRobinTestData.users(1, 'PsrMgr');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id });
        RoundRobinTestData.pool(RoundRobinService.SALES_MANAGER, new List<Id>{ managers[0].Id });
        insert new Project__c(Name = 'Report Project');
    }

    @isTest
    static void allCardsForAnAdmin() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Id projectId = [SELECT Id FROM Project__c LIMIT 1].Id;
        List<Lead> leads = new List<Lead>{
            new Lead(LastName = 'Psr One', Company = 'N/A', Primary_Phone_No__c = '9111100401', Project__c = projectId, LeadSource = 'Website', Rating = 'Hot'),
            new Lead(LastName = 'Psr Two', Company = 'N/A', Primary_Phone_No__c = '9111100402', Project__c = projectId, LeadSource = 'Website'),
            new Lead(LastName = 'Psr Three', Company = 'N/A', Primary_Phone_No__c = '9111100403', Project__c = projectId, LeadSource = 'Facebook')
        };
        insert leads;
        Datetime now = System.now();
        // one met, one breached + escalated + reminded, one unattended
        update new List<Lead>{
            new Lead(Id = leads[0].Id, Assigned_Date_Time__c = now.addMinutes(-60), First_Call_Date_Time__c = now.addMinutes(-50),
                     First_Response_Time_Mins__c = 10, SLA_Breached__c = false),
            new Lead(Id = leads[1].Id, Assigned_Date_Time__c = now.addMinutes(-120), SLA_Due__c = now.addMinutes(-90),
                     SLA_Breached__c = true, SLA_Escalated__c = true, SLA_Reminder_Count__c = 3, Inactive__c = true, Inactivity_Notified__c = true)
        };
        Site_Visit__c v = new Site_Visit__c(Lead__c = leads[2].Id, Scheduled_Date_Time__c = now.addHours(2));
        insert v;
        // missed = open follow-up dated before today (same rule as report Activities_Missed)
        insert new Follow_Up__c(Lead__c = leads[2].Id, Scheduled_Date__c = now.addDays(-1), Status__c = 'Planned', Follow_Up_Type__c = 'Call');
        insert new Call_Detail__c(Lead__c = leads[0].Id, Start_Time__c = now.addMinutes(-50));
        // calls = logged Call activities (same rule as report Day_Wise_Call_Activity)
        insert new Task(WhoId = leads[0].Id, Subject = 'Call', TaskSubtype = 'Call', Status = 'Completed', ActivityDate = Date.today());

        Test.startTest();
        PreSalesReportService.Result r = PreSalesReportService.getData('THIS_MONTH', null, null);
        Test.stopTest();

        Map<String, PreSalesReportService.Section> byKey = new Map<String, PreSalesReportService.Section>();
        for (PreSalesReportService.Section s : r.sections) byKey.put(s.key, s);
        System.assertEquals(25, r.sections.size(), 'all BRD 4.3 cards: ' + byKey.keySet());
        System.assertEquals(3, byKey.get('allocation').total);
        System.assertEquals(3, byKey.get('statusBreakup').total);
        System.assertEquals(1, byKey.get('exceedingSla').total);
        System.assertEquals(1, byKey.get('withinSla').total);
        System.assertEquals(10, byKey.get('avgResponse').total);
        System.assertEquals(50, byKey.get('slaExec').total, 'one met of two decided');
        System.assertEquals(1, byKey.get('unattendedAlerts').total);
        System.assertEquals(1, byKey.get('breachEsc').total);
        System.assertEquals(1, byKey.get('inactive2').total);
        System.assertEquals(1, byKey.get('svScheduled').total);
        // yesterday is in this month except on the 1st
        if (Date.today().day() > 1) System.assert(byKey.get('activitiesMissed').total >= 1);
        System.assert(byKey.get('dayCalls').total >= 1);
        System.assertEquals('kpi', byKey.get('slaSummary').kind);
    }

    @isTest
    static void customRangeAndBadInput() {
        Test.startTest();
        PreSalesReportService.Result range = PreSalesReportService.getData('CUSTOM', Date.today().addDays(1), Date.today().addDays(-1));
        Test.stopTest();
        System.assertEquals('CUSTOM', range.period);
        System.assertEquals(25, range.sections.size());
    }

    @isTest
    static void missingDatesFallBackToThisMonth() {
        System.assertEquals('THIS_MONTH', PreSalesReportService.getData('CUSTOM', null, Date.today()).period);
    }
}