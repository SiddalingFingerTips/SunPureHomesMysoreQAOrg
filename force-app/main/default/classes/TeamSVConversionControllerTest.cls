@isTest
private class TeamSVConversionControllerTest {

    @testSetup
    static void setupData() {

        User currentUser = [
            SELECT Id ,ProfileId
            FROM User
            WHERE Id = :UserInfo.getUserId()
        ];

        Profile p = [
            SELECT Id
            FROM Profile
            WHERE Id = :currentUser.ProfileId
        ];

        User coordinator = new User(
            Alias='coord',
            Email='coord@test.com',
            EmailEncodingKey='UTF-8',
            LastName='Coordinator',
            LanguageLocaleKey='en_US',
            LocaleSidKey='en_US',
            ProfileId=p.Id,
            TimeZoneSidKey='Asia/Kolkata',
            Username='coord'+System.currentTimeMillis()+'@test.com',
            ManagerId=currentUser.Id,
            Sales_Co_ordinators__c=true
        );

        insert coordinator;

        List<Lead> leads = new List<Lead>();

        leads.add(new Lead(Project__c = TestLeadData.project(), Primary_Phone_No__c = TestLeadData.mobile(), 
            LastName='Lead One',
            Company='ABC',
            OwnerId=currentUser.Id
        ));

        leads.add(new Lead(Project__c = TestLeadData.project(), Primary_Phone_No__c = TestLeadData.mobile(), 
            LastName='Lead Two',
            Company='ABC',
            OwnerId=coordinator.Id
        ));

        leads.add(new Lead(Project__c = TestLeadData.project(), Primary_Phone_No__c = TestLeadData.mobile(), 
            LastName='Lead Three',
            Company='ABC',
            OwnerId=coordinator.Id
        ));

        insert leads;

        Datetime nowDt = System.now();

        for(Lead l : leads){
            Test.setCreatedDate(l.Id, nowDt);
        }

        List<Site_Visit__c> visits = new List<Site_Visit__c>();

        visits.add(new Site_Visit__c(
            Lead__c = leads[0].Id,
            Status__c = 'Completed'
        ));

        visits.add(new Site_Visit__c(
            Lead__c = leads[1].Id,
            Status__c = 'Scheduled'
        ));

        visits.add(new Site_Visit__c(
            Lead__c = leads[1].Id,
            Status__c = 'Rescheduled'
        ));

        insert visits;
    }

    @isTest
    static void testGetTeamConversionData(){

        Test.startTest();

        TeamSVConversionController.TeamConversionData result =
            TeamSVConversionController.getTeamConversionData();

        Test.stopTest();

        System.assertNotEquals(null, result);
        System.assertNotEquals(null, result.teamLead);
        System.assertEquals(1, result.coordinators.size());
    }

    @isTest
    static void testTodayLeadDetails(){

        Test.startTest();

        List<TeamSVConversionController.LeadDetailWrapper> rows =
            TeamSVConversionController.getLeadDetails('today');

        Test.stopTest();

        System.assertEquals(3, rows.size());
    }

    @isTest
    static void testMonthLeadDetails(){

        Test.startTest();

        List<TeamSVConversionController.LeadDetailWrapper> rows =
            TeamSVConversionController.getLeadDetails('month');

        Test.stopTest();

        System.assertEquals(3, rows.size());
    }

    @isTest
    static void testYTDLeadDetails(){

        Test.startTest();

        List<TeamSVConversionController.LeadDetailWrapper> rows =
            TeamSVConversionController.getLeadDetails('ytd');

        Test.stopTest();

        System.assertEquals(3, rows.size());
    }

    @isTest
    static void testNoCoordinator(){

        Test.startTest();

        TeamSVConversionController.TeamConversionData result =
            TeamSVConversionController.getTeamConversionData();

        Test.stopTest();

        System.assertNotEquals(null, result);
    }

}