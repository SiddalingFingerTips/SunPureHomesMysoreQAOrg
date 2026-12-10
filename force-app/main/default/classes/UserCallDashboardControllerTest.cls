@isTest
private class UserCallDashboardControllerTest {

    @TestSetup
    static void setup() {
        Site_Visit__c sv = new Site_Visit__c(
            Visit_Type__c = 'First Visit'
        );
        insert sv;

        List<Call_Detail__c> calls = new List<Call_Detail__c>();

        calls.add(new Call_Detail__c(
            Call_Type__c = 'Outbound Call',
            Status__c    = 'Call Complete',
            Call_To__c   = '9876543210',
            Duration__c  = 300,
            Site_Visit__c = sv.Id,
            OwnerId = UserInfo.getUserId()
        ));

        calls.add(new Call_Detail__c(
            Call_Type__c = 'outbound',
            Status__c    = 'Customer Busy',
            Call_To__c   = '1234567890',
            Duration__c  = 0,
            OwnerId = UserInfo.getUserId()
        ));

        calls.add(new Call_Detail__c(
            Call_Type__c = 'INBOUND',
            Status__c    = 'ANSWER',
            Call_From__c = '9988776655',
            Duration__c  = 180,
            OwnerId = UserInfo.getUserId()
        ));

        calls.add(new Call_Detail__c(
            Call_Type__c = 'Inbound Call',
            Status__c    = 'NOANSWER',
            Call_From__c = '9090909090',
            Duration__c  = null,
            OwnerId = UserInfo.getUserId()
        ));

        insert calls;
    }

    @isTest
    static void testGetMyCallSummary_withCalls() {
        Test.startTest();
        UserCallDashboardController.CallSummaryWrapper result =
            UserCallDashboardController.getMyCallSummary();
        Test.stopTest();

        System.assertEquals(4, result.totalCalls, 'Should count all 4 calls in the current window');
        System.assertEquals(2, result.inboundReceived, 'Two inbound calls expected');
        System.assertEquals(1, result.inboundMissed, 'One inbound call was not connected');
        System.assertEquals(2, result.outboundMade, 'Two outbound calls expected');
        System.assertEquals(1, result.outboundConnected, 'One outbound call was connected');
        System.assertEquals(1, result.outboundMissed, 'One outbound call was missed');
        System.assertEquals(2, result.connectedCalls, 'Two total connected calls (1 outbound Call Complete + 1 inbound Answer)');
        System.assert(result.connectPercent > 0, 'Connect percent should be calculated');
        System.assert(result.minutes >= 0, 'Total minutes should never go negative');
    }

    @isTest
    static void testGetMyCallSummary_noCalls() {
        delete [SELECT Id FROM Call_Detail__c];

        Test.startTest();
        UserCallDashboardController.CallSummaryWrapper result =
            UserCallDashboardController.getMyCallSummary();
        Test.stopTest();

        System.assertEquals(0, result.totalCalls);
        System.assertEquals(0, result.connectPercent, 'Should default to 0 when there are no calls, avoiding divide-by-zero');
    }

    @isTest
    static void testGetMyCallSummaryMonthly_withCalls() {
        Test.startTest();
        UserCallDashboardController.CallSummaryWrapper result =
            UserCallDashboardController.getMyCallSummaryMonthly();
        Test.stopTest();

        System.assertEquals(4, result.totalCalls, 'Monthly summary should count all 4 calls created this month');
        System.assert(result.minutes >= 0, 'Monthly total minutes should never go negative');
        System.assert(result.connectPercent >= 0, 'Monthly connect percent should be calculated without error');
    }

    @isTest
    static void testGetMyCallSummaryMonthly_noCalls() {
        delete [SELECT Id FROM Call_Detail__c];

        Test.startTest();
        UserCallDashboardController.CallSummaryWrapper result =
            UserCallDashboardController.getMyCallSummaryMonthly();
        Test.stopTest();

        System.assertEquals(0, result.totalCalls);
        System.assertEquals(0, result.connectPercent);
    }

    @isTest
    static void testGetMyCallSummaryYearly_withCalls() {
        Test.startTest();
        UserCallDashboardController.CallSummaryWrapper result =
            UserCallDashboardController.getMyCallSummaryYearly();
        Test.stopTest();

        System.assertEquals(4, result.totalCalls, 'Yearly summary should count all 4 calls created this year');
        System.assert(result.minutes >= 0, 'Yearly total minutes should never go negative');
        System.assert(result.connectPercent >= 0, 'Yearly connect percent should be calculated without error');
    }

    @isTest
    static void testGetMyCallSummaryYearly_noCalls() {
        delete [SELECT Id FROM Call_Detail__c];

        Test.startTest();
        UserCallDashboardController.CallSummaryWrapper result =
            UserCallDashboardController.getMyCallSummaryYearly();
        Test.stopTest();

        System.assertEquals(0, result.totalCalls);
        System.assertEquals(0, result.connectPercent);
    }

    @isTest
    static void testGetMyCallDetails_returnsRowsWithNormalizedSource() {
        Test.startTest();
        UserCallDashboardController.CallDetailResult result =
            UserCallDashboardController.getMyCallDetails();
        Test.stopTest();

        System.assertEquals(4, result.totalCount, 'Should return all 4 detail rows');
        System.assertEquals(4, result.rows.size());
        System.assertNotEquals(null, result.fromLabel);
        System.assertNotEquals(null, result.toLabel);

        Set<String> sources = new Set<String>();
        for (UserCallDashboardController.CallDetailRow r : result.rows) {
            if (r.source != null) sources.add(r.source);
        }
        System.assert(sources.contains('Inbound'), 'Normalized inbound label expected');
        System.assert(sources.contains('Outbound'), 'Normalized outbound label expected');

        for (UserCallDashboardController.CallDetailRow r : result.rows) {
            System.assertNotEquals(null, r.phone, 'Phone should be populated for every row');
        }
    }

    @isTest
    static void testGetMyCallDetails_noCalls() {
        delete [SELECT Id FROM Call_Detail__c];

        Test.startTest();
        UserCallDashboardController.CallDetailResult result =
            UserCallDashboardController.getMyCallDetails();
        Test.stopTest();

        System.assertEquals(0, result.totalCount);
        System.assertEquals(0, result.rows.size());
    }

    @isTest
    static void testGetMyCallDetails_durationHandledWhenNull() {
        Test.startTest();
        UserCallDashboardController.CallDetailResult result =
            UserCallDashboardController.getMyCallDetails();
        Test.stopTest();

        Boolean foundNullDuration = false;
        for (UserCallDashboardController.CallDetailRow r : result.rows) {
            if (r.durationMinutes == null) foundNullDuration = true;
        }
        System.assert(foundNullDuration, 'At least one row should have a null duration, and it should not throw');
    }

    @isTest
    static void testGetMyCallDetails_siteVisitTypePopulated() {
        Test.startTest();
        UserCallDashboardController.CallDetailResult result =
            UserCallDashboardController.getMyCallDetails();
        Test.stopTest();

        Boolean foundVisitType = false;
        for (UserCallDashboardController.CallDetailRow r : result.rows) {
            if (r.siteVisitType == 'First Visit') foundVisitType = true;
        }
        System.assert(foundVisitType, 'At least one row should carry the linked Site Visit type');
    }

    @isTest
    static void testGetMyCallDetailsByPeriod_today() {
        Test.startTest();
        UserCallDashboardController.CallDetailResult result =
            UserCallDashboardController.getMyCallDetailsByPeriod('today');
        Test.stopTest();

        System.assertEquals(4, result.totalCount, 'Today period should return all 4 calls created today');
        System.assertNotEquals(null, result.fromLabel);
        System.assertNotEquals(null, result.toLabel);
    }

    @isTest
    static void testGetMyCallDetailsByPeriod_month() {
        Test.startTest();
        UserCallDashboardController.CallDetailResult result =
            UserCallDashboardController.getMyCallDetailsByPeriod('month');
        Test.stopTest();

        System.assertEquals(4, result.totalCount, 'Month period should return all 4 calls created this month');
        System.assertNotEquals(null, result.fromLabel);
        System.assertNotEquals(null, result.toLabel);
    }

    @isTest
    static void testGetMyCallDetailsByPeriod_year() {
        Test.startTest();
        UserCallDashboardController.CallDetailResult result =
            UserCallDashboardController.getMyCallDetailsByPeriod('year');
        Test.stopTest();

        System.assertEquals(4, result.totalCount, 'Year period should return all 4 calls created this year');
        System.assertNotEquals(null, result.fromLabel);
        System.assertNotEquals(null, result.toLabel);
    }

    @isTest
    static void testGetMyCallDetailsByPeriod_noCalls() {
        delete [SELECT Id FROM Call_Detail__c];

        Test.startTest();
        UserCallDashboardController.CallDetailResult todayResult =
            UserCallDashboardController.getMyCallDetailsByPeriod('today');
        UserCallDashboardController.CallDetailResult monthResult =
            UserCallDashboardController.getMyCallDetailsByPeriod('month');
        UserCallDashboardController.CallDetailResult yearResult =
            UserCallDashboardController.getMyCallDetailsByPeriod('year');
        Test.stopTest();

        System.assertEquals(0, todayResult.totalCount);
        System.assertEquals(0, monthResult.totalCount);
        System.assertEquals(0, yearResult.totalCount);
    }
}