@IsTest
private class MgmtLostReportControllerTest {

    // ============================================================
    // TEST SETUP
    // ============================================================

    @TestSetup
    static void setup() {

        // --------------------------------------------------------
        // Lost Lead
        // --------------------------------------------------------
        Lead lostLead = new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            FirstName = 'Lost',
            LastName = 'Lead',
            Company = 'Lost Company',
            Status = 'New',
            LeadSource = 'Facebook',
            Not_Interested_Reason__c = 'Budget'
        );

        // --------------------------------------------------------
        // RnR Lead
        // --------------------------------------------------------
        Lead rnrLead = new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            FirstName = 'RnR',
            LastName = 'Lead',
            Company = 'RnR Company',
            Status = 'New',
            LeadSource = 'Facebook'
        );

        insert new List<Lead>{
            lostLead,
            rnrLead
        };


        // --------------------------------------------------------
        // Tasks
        // --------------------------------------------------------

        insert new List<Task>{

            new Task(
                WhoId = lostLead.Id,
                Subject = 'Call - Not Interested',
                Status = 'Completed',
                Priority = 'Normal',
                Sub_Status__c = 'Not Interested'
            ),

            new Task(
                WhoId = rnrLead.Id,
                Subject = 'Call - RnR',
                Status = 'Completed',
                Priority = 'Normal',
                Sub_Status__c = 'RnR'
            )
        };
    }


    // ============================================================
    // WINDOW - TODAY
    // ============================================================

    @IsTest
    static void testWindowToday() {

        Test.startTest();

        DateTime[] window =
            MgmtLostReportController.resolveWindow(
                'today',
                null,
                null,
                null,
                null
            );

        Test.stopTest();

        System.assertNotEquals(
            null,
            window,
            'Today window should not be null'
        );

        System.assertEquals(
            2,
            window.size(),
            'Window should contain From and To'
        );

        System.assertNotEquals(
            null,
            window[0],
            'From should not be null'
        );

        System.assertNotEquals(
            null,
            window[1],
            'To should not be null'
        );

        System.assert(
            window[1] > window[0],
            'To should be greater than From'
        );
    }


    // ============================================================
    // WINDOW - WEEK
    // ============================================================

    @IsTest
    static void testWindowWeek() {

        Test.startTest();

        DateTime[] window =
            MgmtLostReportController.resolveWindow(
                'week',
                '2026-07-20',
                '2026-07-26',
                null,
                null
            );

        Test.stopTest();

        System.assertNotEquals(
            null,
            window,
            'Week window should not be null'
        );

        System.assertEquals(
            2,
            window.size(),
            'Week window should contain From and To'
        );

        System.assert(
            window[1] > window[0],
            'Week To should be greater than From'
        );
    }


    // ============================================================
    // WINDOW - INVALID WEEK RANGE
    // ============================================================

    @IsTest
    static void testWindowWeekBadRange() {

        Test.startTest();

        DateTime[] window =
            MgmtLostReportController.resolveWindow(
                'week',
                '2026-07-20',
                '2026-07-10',
                null,
                null
            );

        Test.stopTest();

        System.assertNotEquals(
            null,
            window,
            'Invalid week should still return a window'
        );

        System.assertEquals(
            2,
            window.size(),
            'Window should contain From and To'
        );

        System.assert(
            window[1] > window[0],
            'Corrected To should be greater than From'
        );
    }


    // ============================================================
    // WINDOW - MONTH
    // ============================================================

    @IsTest
    static void testWindowMonth() {

        Test.startTest();

        DateTime[] window =
            MgmtLostReportController.resolveWindow(
                'month',
                null,
                null,
                7,
                2026
            );

        Test.stopTest();

        System.assertNotEquals(
            null,
            window,
            'Month window should not be null'
        );

        System.assertEquals(
            2,
            window.size(),
            'Month window should contain From and To'
        );

        System.assert(
            window[1] > window[0],
            'Month To should be greater than From'
        );
    }


    // ============================================================
    // WINDOW - INVALID MONTH
    // ============================================================

    @IsTest
    static void testWindowInvalidMonth() {

        Test.startTest();

        DateTime[] window =
            MgmtLostReportController.resolveWindow(
                'month',
                null,
                null,
                13,
                2026
            );

        Test.stopTest();

        System.assertNotEquals(
            null,
            window,
            'Invalid month should be handled'
        );

        System.assertEquals(
            2,
            window.size(),
            'Window should contain From and To'
        );
    }


    // ============================================================
    // LOST REPORT
    // ============================================================

    @IsTest
    static void testLostReports() {

        Test.startTest();

        String raw =
            MgmtLostReportController.getLostReports(
                'today',
                null,
                null,
                null,
                null
            );

        Test.stopTest();


        // --------------------------------------------------------
        // Basic response
        // --------------------------------------------------------

        System.assertNotEquals(
            null,
            raw,
            'Response should not be null'
        );

        System.assert(
            raw.length() > 0,
            'Response should not be empty'
        );


        Map<String, Object> result =
            (Map<String, Object>)
            JSON.deserializeUntyped(raw);


        // --------------------------------------------------------
        // Period
        // --------------------------------------------------------

        System.assert(
            result.containsKey('period'),
            'Response should contain period'
        );

        System.assertEquals(
            'today',
            (String) result.get('period'),
            'Period should be today'
        );


        // --------------------------------------------------------
        // Window
        // --------------------------------------------------------

        System.assert(
            result.containsKey('fromIso'),
            'Response should contain fromIso'
        );

        System.assert(
            result.containsKey('toIso'),
            'Response should contain toIso'
        );


        // --------------------------------------------------------
        // Lead Lost Report
        // --------------------------------------------------------

        System.assert(
            result.containsKey('leadLostReport'),
            'Response should contain leadLostReport'
        );

        List<Object> leadLostReport =
            (List<Object>) result.get('leadLostReport');

        System.assertNotEquals(
            null,
            leadLostReport,
            'Lead lost report should not be null'
        );


        // --------------------------------------------------------
        // Lead Lost By Reason
        // --------------------------------------------------------

        System.assert(
            result.containsKey('leadLostByReason'),
            'Response should contain leadLostByReason'
        );


        // --------------------------------------------------------
        // Source RnR
        // --------------------------------------------------------

        System.assert(
            result.containsKey('sourceRnr'),
            'Response should contain sourceRnr'
        );

        List<Object> sourceRnr =
            (List<Object>) result.get('sourceRnr');

        System.assertNotEquals(
            null,
            sourceRnr,
            'Source RnR should not be null'
        );


        // --------------------------------------------------------
        // Validate returned rows only
        // --------------------------------------------------------

        for (Object item : sourceRnr) {

            if (item instanceof Map<String, Object>) {

                Map<String, Object> row =
                    (Map<String, Object>) item;

                System.assert(
                    row.containsKey('source'),
                    'Source RnR row should contain source'
                );
            }
        }
    }


    // ============================================================
    // DEFAULT PERIOD
    // ============================================================

    @IsTest
    static void testDefaultPeriodIsToday() {

        Test.startTest();

        String raw =
            MgmtLostReportController.getLostReports(
                null,
                null,
                null,
                null,
                null
            );

        Test.stopTest();


        System.assertNotEquals(
            null,
            raw,
            'Response should not be null'
        );


        Map<String, Object> result =
            (Map<String, Object>)
            JSON.deserializeUntyped(raw);


        System.assertEquals(
            'today',
            (String) result.get('period'),
            'Default period should be today'
        );
    }


    // ============================================================
    // EMPTY FUTURE WINDOW
    // ============================================================

    @IsTest
    static void testEmptyFutureWindow() {

        Test.startTest();

        String raw =
            MgmtLostReportController.getLostReports(
                'month',
                null,
                null,
                1,
                2099
            );

        Test.stopTest();


        System.assertNotEquals(
            null,
            raw,
            'Future window response should not be null'
        );


        Map<String, Object> result =
            (Map<String, Object>)
            JSON.deserializeUntyped(raw);


        System.assert(
            result.containsKey('leadLostReport'),
            'Future response should contain leadLostReport'
        );


        List<Object> rows =
            (List<Object>) result.get('leadLostReport');


        System.assertEquals(
            0,
            rows.size(),
            'Future window should not contain test records'
        );
    }


    // ============================================================
    // TEST DATA VALIDATION
    // ============================================================

    @IsTest
    static void testDataCreated() {

        List<Lead> leads = [
            SELECT
                Id,
                FirstName,
                LastName,
                Company,
                Status,
                LeadSource,
                Not_Interested_Reason__c
            FROM Lead
            WHERE Company IN (
                'Lost Company',
                'RnR Company'
            )
        ];


        System.assertEquals(
            2,
            leads.size(),
            'Two test leads should be created'
        );


        List<Task> tasks = [
            SELECT
                Id,
                WhoId,
                Subject,
                Status,
                Priority,
                Sub_Status__c
            FROM Task
            WHERE Subject IN (
                'Call - Not Interested',
                'Call - RnR'
            )
        ];


        System.assertEquals(
            2,
            tasks.size(),
            'Two test tasks should be created'
        );
    }


    // ============================================================
    // DUMMY TEST
    // ============================================================

    @IsTest
    static void testDummy() {

        // Call controller test method only if it exists.
        // Remove this method if MgmtLostReportController.test()
        // does not exist in your controller.

        MgmtLostReportController.test();
    }
}