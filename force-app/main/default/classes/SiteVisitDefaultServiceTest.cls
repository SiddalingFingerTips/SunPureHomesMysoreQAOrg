@isTest
private class SiteVisitDefaultServiceTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setBody('{}');
            return res;
        }
    }

    @testSetup
    static void setup() {
        List<User> coordinators = RoundRobinTestData.users(1, 'DfCoord');
        List<User> managers = RoundRobinTestData.users(1, 'DfMgr');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id });
        RoundRobinTestData.pool(RoundRobinService.SALES_MANAGER, new List<Id>{ managers[0].Id });
        insert new Project__c(Name = 'Default Project');
    }

    private static void settings() {
        SiteVisitNotificationService.settingOverride = new Site_Visit_Setting__mdt(
            Active__c = true, Send_Email__c = false, Completed_Status__c = 'Completed',
            Rescheduled_Status__c = 'Rescheduled', Open_Visit_Statuses__c = 'Scheduled,Rescheduled',
            New_Visit_Status__c = 'Scheduled', First_Visit_Type__c = 'First Visit', Revisit_Type__c = 'Revisit');
    }

    @isTest
    static void newVisitTakesLeadDetails() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        settings();
        Project__c p = [SELECT Id FROM Project__c LIMIT 1];
        Lead l = new Lead(LastName = 'Default Lead', Company = 'N/A', Primary_Phone_No__c = '9111100077',
                          Primary_Email_Id__c = 'default.lead@example.com', Project__c = p.Id, LeadSource = 'Website');
        insert l;

        Test.startTest();
        Site_Visit__c first = new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(1));
        insert first;
        Site_Visit__c second = new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(2),
                                                 Phone__c = '9000000000');
        SiteVisitDefaultService.fillFromLead(new List<Site_Visit__c>{ second });
        Test.stopTest();

        Site_Visit__c v = [SELECT Project__c, Phone__c, Email__c, Lead_Source__c, Status__c, Visit_Type__c
                           FROM Site_Visit__c WHERE Id = :first.Id];
        System.assertEquals(p.Id, v.Project__c);
        System.assertEquals('9111100077', v.Phone__c.replaceAll('[^0-9]', '').right(10));
        System.assertEquals('default.lead@example.com', v.Email__c);
        System.assertEquals('Website', v.Lead_Source__c);
        System.assertEquals('Scheduled', v.Status__c);
        System.assertEquals('First Visit', v.Visit_Type__c);

        System.assertEquals('Revisit', second.Visit_Type__c, 'a later visit is a revisit');
        System.assertEquals('9000000000', second.Phone__c, 'a value the user entered is kept');
    }

    @isTest
    static void visitSourceFollowsTheCreator() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        settings();
        String myProfile = [SELECT Profile.Name FROM User WHERE Id = :UserInfo.getUserId()].Profile.Name;
        Project__c p = [SELECT Id FROM Project__c LIMIT 1];
        Lead l = new Lead(LastName = 'Source Lead', Company = 'N/A', Primary_Phone_No__c = '9111100078', Project__c = p.Id, LeadSource = 'Website');
        insert l;
        Test.startTest();
        // creator matches a rule -> that source (also for a revisit); chosen by hand -> kept
        SiteVisitNotificationService.settingOverride.Source_By_User__c = 'Profile:No Such Profile=Other\nProfile:' + myProfile + '=Sales Manager';
        SiteVisitNotificationService.settingOverride.Source_Coordinator__c = 'Scheduled by Co-ordinator';
        Site_Visit__c first = new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(1));
        Site_Visit__c manual = new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(2), Visit_Source__c = 'GRE Walk-in');
        insert new List<Site_Visit__c>{ first, manual };
        // no rule for the creator -> Source - Default
        SiteVisitNotificationService.settingOverride.Source_By_User__c = 'Profile:No Such Profile=Other';
        Site_Visit__c other = new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(3));
        insert other;
        Test.stopTest();
        System.assertEquals('Sales Manager', [SELECT Visit_Source__c FROM Site_Visit__c WHERE Id = :first.Id].Visit_Source__c);
        System.assertEquals('GRE Walk-in', [SELECT Visit_Source__c FROM Site_Visit__c WHERE Id = :manual.Id].Visit_Source__c);
        System.assertEquals('Scheduled by Co-ordinator', [SELECT Visit_Source__c FROM Site_Visit__c WHERE Id = :other.Id].Visit_Source__c);
    }
}