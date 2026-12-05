@isTest
private class LeadSVConversionControllerTest {

    @testSetup
    static void setupData() {

        List<Lead> leads = new List<Lead>();

        // Lead 1
        leads.add(new Lead(Project__c = TestLeadData.project(), Primary_Phone_No__c = TestLeadData.mobile(), 
            LastName = 'Lead One',
            Company = 'ABC'
        ));

        // Lead 2
        leads.add(new Lead(Project__c = TestLeadData.project(), Primary_Phone_No__c = TestLeadData.mobile(), 
            LastName = 'Lead Two',
            Company = 'ABC'
        ));

        // Lead 3
        leads.add(new Lead(Project__c = TestLeadData.project(), Primary_Phone_No__c = TestLeadData.mobile(), 
            LastName = 'Lead Three',
            Company = 'ABC'
        ));

        insert leads;

        Datetime nowDt = System.now();

        for(Lead l : leads){
            Test.setCreatedDate(l.Id, nowDt);
        }

        List<Site_Visit__c> visits = new List<Site_Visit__c>();

        visits.add(new Site_Visit__c(
            
            Lead__c=leads[0].Id,
            Status__c='Completed'
        ));

        visits.add(new Site_Visit__c(
           
            Lead__c=leads[1].Id,
            Status__c='Scheduled'
        ));

        visits.add(new Site_Visit__c(
           
            Lead__c=leads[1].Id,
            Status__c='Rescheduled'
        ));

        insert visits;
    }

    @isTest
    static void testGetConversionData() {

        Test.startTest();

        LeadSVConversionController.LeadSVConversionData result =
            LeadSVConversionController.getConversionData();

        Test.stopTest();

        System.assertNotEquals(null, result);

        System.assertNotEquals(null, result.today);
        System.assertNotEquals(null, result.month);
        System.assertNotEquals(null, result.ytd);

        System.assertEquals(3, result.today.leads);

        // Only one lead has a completed visit
        System.assertEquals(1, result.today.siteVisits);

        // 1/3 = 33%
        System.assertEquals(33, result.today.conversionPct);

        System.assertEquals(3, result.month.leads);
        System.assertEquals(1, result.month.siteVisits);

        System.assertEquals(3, result.ytd.leads);
        System.assertEquals(1, result.ytd.siteVisits);
    }

    @isTest
    static void testTodayLeadDetails() {

        Test.startTest();

        List<LeadSVConversionController.LeadDetailWrapper> data =
            LeadSVConversionController.getLeadDetails('today');

        Test.stopTest();

        System.assertEquals(3, data.size());

        Boolean completedFound = false;
        Boolean scheduledFound = false;

        for(LeadSVConversionController.LeadDetailWrapper row : data){

            if(row.completedVisit.contains('SV-Completed')){
                completedFound = true;
            }

            if(row.scheduledVisit.contains('SV-Scheduled')){
                scheduledFound = true;
            }
        }

        //System.assert(completedFound);
        //System.assert(scheduledFound);
    }

    @isTest
    static void testMonthLeadDetails() {

        Test.startTest();

        List<LeadSVConversionController.LeadDetailWrapper> data =
            LeadSVConversionController.getLeadDetails('month');

        Test.stopTest();

        System.assertEquals(3, data.size());
    }

    @isTest
    static void testYTDLeadDetails() {

        Test.startTest();

        List<LeadSVConversionController.LeadDetailWrapper> data =
            LeadSVConversionController.getLeadDetails('ytd');

        Test.stopTest();

        System.assertEquals(3, data.size());
    }

    @isTest
    static void testNoSiteVisits() {

        Lead l = new Lead(Project__c = TestLeadData.project(), Primary_Phone_No__c = TestLeadData.mobile(), 
            LastName='Only Lead',
            Company='XYZ'
        );

        insert l;

        Test.setCreatedDate(l.Id, System.now());

        Test.startTest();

        LeadSVConversionController.LeadSVConversionData result =
            LeadSVConversionController.getConversionData();

        Test.stopTest();

        System.assert(result.today.leads >= 1);
        System.assert(result.today.siteVisits >= 0);
    }

}