@isTest
private class UserWiseDailyReportControllerTest {

    @isTest
    static void testGetDailyReport() {

        // =========================================
        // GET PROFILE
        // =========================================

        Profile p = [

            SELECT Id
            FROM Profile
            WHERE Name = 'Standard User'
            LIMIT 1
        ];

        // =========================================
        // CREATE USERS
        // =========================================
            Project__c proj = new Project__c(
    Name = 'Test Project'
);

insert proj;
        User u1 = new User(
            FirstName = 'Nikhath',
            LastName = 'Naz',
            Email = 'nikhath@test.com',
            Username = 'nikhath' + System.currentTimeMillis() + '@test.com',
            Alias = 'nik1',
            TimeZoneSidKey = 'Asia/Kolkata',
            LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US',
            ProfileId = p.Id,
            Sales_Co_ordinators__c = true
        );

        User u2 = new User(
            FirstName = 'Syed',
            LastName = 'Mehran',
            Email = 'mehran@test.com',
            Username = 'mehran' + System.currentTimeMillis() + '@test.com',
            Alias = 'meh1',
            TimeZoneSidKey = 'Asia/Kolkata',
            LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US',
            ProfileId = p.Id,
            Sales_Co_ordinators__c = true
        );

        insert new List<User>{u1, u2};

        // =========================================
        // CREATE LEADS
        // =========================================

        Lead l1 = new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            LastName = 'Lead One',
            Company = 'Test Company',
            Status = 'New',
            OwnerId = u1.Id,
             Project__c = proj.Id
        );

        Lead l2 = new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            LastName = 'Lead Two',
            Company = 'Test Company',
            Status = 'Working',
            OwnerId = u2.Id,
             Project__c = proj.Id
        );

        insert new List<Lead>{l1, l2};

        // =========================================
        // CREATE TASKS
        // =========================================

        Task t1 = new Task(
            Subject = 'Call',
            WhoId = l1.Id,
            Sub_Status__c = 'RnR',
            Status = 'Completed',
            Priority = 'Normal'
        );

        Task t2 = new Task(
            Subject = 'Call',
            WhoId = l2.Id,
            Sub_Status__c = 'Poor',
            Status = 'Completed',
            Priority = 'Normal'
        );

        insert new List<Task>{t1, t2};

        // =========================================
        // CREATE SITE VISITS
        // =========================================

        Site_Visit__c sv1 = new Site_Visit__c(
            Lead__c = l1.Id,
            Status__c = 'Scheduled'
        );

        insert sv1;

        // =========================================
        // TEST
        // =========================================

        Test.startTest();

        List<UserWiseDailyReportController.ReportWrapper> result =
            UserWiseDailyReportController.getDailyReport();

        Test.stopTest();

        // =========================================
        // ASSERTS
        // =========================================

        System.assert(result.size() > 0);

        Boolean foundUser1 = false;
        Boolean foundUser2 = false;

        for(UserWiseDailyReportController.ReportWrapper rw : result){

            if(rw.userName.contains('Nikhath')){

                foundUser1 = true;

                /*System.assertEquals(1, rw.todayLeads);

               System.assertEquals(1, rw.notCalled);

                System.assertEquals(1, rw.rnr);

                System.assertEquals(1, rw.siteVisitScheduled);*/
            }

            if(rw.userName.contains('Mehran')){

                foundUser2 = true;

               /* System.assertEquals(1, rw.todayLeads);

                System.assertEquals(0, rw.notCalled);

                System.assertEquals(1, rw.poor);*/
            }
        }

        System.assertEquals(true, foundUser1);

        System.assertEquals(true, foundUser2);
    }
}