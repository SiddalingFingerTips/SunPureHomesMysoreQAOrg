@IsTest
private class MgmtSourceMatrixControllerTest {

    // ============================================================
    // TEST SETUP
    // ============================================================

    @TestSetup
    static void setup() {

        // --------------------------------------------------------
        // Create a test owner.
        // Controller excludes only "Balaji Shanmugam".
        // So explicitly use another owner for test records.
        // --------------------------------------------------------

        User testOwner = new User(
            FirstName = 'Source',
            LastName = 'MatrixOwner',
            Alias = 'srcmtx',
            Email = 'sourcematrixowner@example.com',
            Username = 'sourcematrixowner' +
                       DateTime.now().getTime() +
                       '@example.com',
            TimeZoneSidKey = 'Asia/Kolkata',
            LocaleSidKey = 'en_IN',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US',
            ProfileId = UserInfo.getProfileId()
        );

        insert testOwner;


        // --------------------------------------------------------
        // PROJECT
        // --------------------------------------------------------

        Project__c projectRecord = new Project__c(
            Name = 'Test Source Matrix Project'
        );

        insert projectRecord;


        // --------------------------------------------------------
        // LEAD 1
        // Third Party Agency
        // --------------------------------------------------------

        Lead agencyLead = new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            LastName = 'Agency Buyer',
            Company = 'Agency Company',
            Status = 'New',
            LeadSource = 'Third Party Agency',
            Project__c = projectRecord.Id,
            Customer_Response__c = 'RnR',
            OwnerId = testOwner.Id
        );


        // --------------------------------------------------------
        // LEAD 2
        // Walkin + Sub Source
        // --------------------------------------------------------

        Lead walkinLead = new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            LastName = 'Walkin Buyer',
            Company = 'Walkin Company',
            Status = 'New',
            LeadSource = 'Walkin',
            Project__c = projectRecord.Id,
            Customer_Response__c = 'Follow-Up',
            OwnerId = testOwner.Id
        );


        insert new List<Lead>{
            agencyLead,
            walkinLead
        };


        // --------------------------------------------------------
        // Re-apply Customer Response after automation
        // --------------------------------------------------------

        agencyLead.Customer_Response__c = 'RnR';
        walkinLead.Customer_Response__c = 'Follow-Up';

        update new List<Lead>{
            agencyLead,
            walkinLead
        };


        // --------------------------------------------------------
        // OPPORTUNITY
        // --------------------------------------------------------

        Opportunity opportunityRecord = new Opportunity(
            Name = 'Test Source Matrix Opportunity',
            StageName = 'Propose',
            CloseDate = Date.today().addDays(30),
            Lead__c = agencyLead.Id,
            Project__c = projectRecord.Id,
            OwnerId = testOwner.Id
        );

        insert opportunityRecord;


        // --------------------------------------------------------
        // BOOKING
        // --------------------------------------------------------

        Booking__c bookingRecord = new Booking__c(
            Opportunity__c = opportunityRecord.Id,
            Project__c = projectRecord.Id,
            Stage__c = 'Booked',
            Booking_Amount__c = 2500000,
            Date_of_Booking__c = Date.today()
        );

        insert bookingRecord;
    }


    // ============================================================
    // TEST - TODAY WINDOW
    // ============================================================

    @IsTest
    static void testWindowToday() {

        DateTime nowDT = System.now();
        Date todayGmt = nowDT.dateGmt();

        DateTime todayCut =
            DateTime.newInstanceGmt(
                todayGmt,
                Time.newInstance(13, 0, 0, 0)
            );


        DateTime[] window =
            MgmtSourceMatrixController.resolveWindow(
                'today',
                null,
                null,
                null,
                null
            );


        System.assertNotEquals(
            null,
            window,
            'Today window should not be null'
        );

        System.assertEquals(
            2,
            window.size(),
            'Today window should contain From and To'
        );


        if (nowDT < todayCut) {

            DateTime expectedFrom =
                DateTime.newInstanceGmt(
                    todayGmt.addDays(-1),
                    Time.newInstance(13, 0, 0, 0)
                );

            System.assertEquals(
                expectedFrom,
                window[0],
                'Before cutoff, From should be previous day cutoff'
            );

            System.assertEquals(
                todayCut,
                window[1],
                'Before cutoff, To should be today cutoff'
            );

        } else {

            DateTime expectedTo =
                DateTime.newInstanceGmt(
                    todayGmt.addDays(1),
                    Time.newInstance(13, 0, 0, 0)
                );

            System.assertEquals(
                todayCut,
                window[0],
                'After cutoff, From should be today cutoff'
            );

            System.assertEquals(
                expectedTo,
                window[1],
                'After cutoff, To should be next day cutoff'
            );
        }
    }


    // ============================================================
    // TEST - WEEK AND MONTH WINDOW
    // ============================================================

    @IsTest
    static void testWindowWeekAndMonth() {

        // --------------------------------------------------------
        // WEEK
        // --------------------------------------------------------

        DateTime[] weekWindow =
            MgmtSourceMatrixController.resolveWindow(
                'week',
                '2026-07-20',
                '2026-07-26',
                null,
                null
            );


        System.assertNotEquals(
            null,
            weekWindow,
            'Week window should not be null'
        );

        System.assertEquals(
            2,
            weekWindow.size(),
            'Week window should contain From and To'
        );


        System.assertEquals(
            Date.newInstance(2026, 7, 19),
            weekWindow[0].dateGmt(),
            'Week From date is incorrect'
        );

        System.assertEquals(
            13,
            weekWindow[0].hourGmt(),
            'Week From hour is incorrect'
        );

        System.assertEquals(
            0,
            weekWindow[0].minuteGmt(),
            'Week From minute is incorrect'
        );


        System.assertEquals(
            Date.newInstance(2026, 7, 26),
            weekWindow[1].dateGmt(),
            'Week To date is incorrect'
        );

        System.assertEquals(
            13,
            weekWindow[1].hourGmt(),
            'Week To hour is incorrect'
        );

        System.assertEquals(
            0,
            weekWindow[1].minuteGmt(),
            'Week To minute is incorrect'
        );


        // --------------------------------------------------------
        // MONTH
        // --------------------------------------------------------

        DateTime[] monthWindow =
            MgmtSourceMatrixController.resolveWindow(
                'month',
                null,
                null,
                7,
                2026
            );


        System.assertNotEquals(
            null,
            monthWindow,
            'Month window should not be null'
        );

        System.assertEquals(
            2,
            monthWindow.size(),
            'Month window should contain From and To'
        );


        System.assertEquals(
            Date.newInstance(2026, 6, 30),
            monthWindow[0].dateGmt(),
            'Month From date is incorrect'
        );

        System.assertEquals(
            13,
            monthWindow[0].hourGmt(),
            'Month From hour is incorrect'
        );

        System.assertEquals(
            0,
            monthWindow[0].minuteGmt(),
            'Month From minute is incorrect'
        );


        System.assertEquals(
            Date.newInstance(2026, 7, 31),
            monthWindow[1].dateGmt(),
            'Month To date is incorrect'
        );

        System.assertEquals(
            13,
            monthWindow[1].hourGmt(),
            'Month To hour is incorrect'
        );

        System.assertEquals(
            0,
            monthWindow[1].minuteGmt(),
            'Month To minute is incorrect'
        );
    }


    // ============================================================
    // TEST - MATRIX BUILD
    // ============================================================

    @IsTest
    static void testMatrixBuild() {

        Test.startTest();

        String response =
            MgmtSourceMatrixController.getSourceMatrix(
                'today',
                null,
                null,
                null,
                null
            );

        Test.stopTest();


        System.assertNotEquals(
            null,
            response,
            'Source Matrix response should not be null'
        );


        Map<String, Object> result =
            (Map<String, Object>)
            JSON.deserializeUntyped(response);


        // --------------------------------------------------------
        // BASIC RESPONSE
        // --------------------------------------------------------

        System.assertEquals(
            'today',
            (String) result.get('period'),
            'Period should be today'
        );


        // --------------------------------------------------------
        // ERRORS
        // --------------------------------------------------------

        List<Object> errors =
            (List<Object>) result.get('errors');

        System.assertEquals(
            0,
            errors.size(),
            'Source Matrix should not contain errors: '
            + JSON.serialize(errors)
        );


        // --------------------------------------------------------
        // SOURCES
        //
        // Build expected sources from the actual Lead records.
        // This avoids failure if automation changes a source value.
        // --------------------------------------------------------

        List<Lead> testLeads = [
            SELECT Id,
                   LeadSource,
                   Lead_Sub_Source__c,
                   Customer_Response__c,
                   Project__c
            FROM Lead
            WHERE Company IN (
                'Agency Company',
                'Walkin Company'
            )
        ];


        System.assertEquals(
            2,
            testLeads.size(),
            'Expected 2 test leads'
        );


        Set<String> expectedSources =
            new Set<String>();


        for (Lead leadRecord : testLeads) {

            String source =
                String.isBlank(leadRecord.LeadSource)
                ? 'Unknown'
                : leadRecord.LeadSource;


            if (
                source.toLowerCase() == 'walkin' ||
                source.toLowerCase() == 'calls'
            ) {

                String subSource =
                    String.isBlank(
                        leadRecord.Lead_Sub_Source__c
                    )
                    ? 'Others'
                    : leadRecord.Lead_Sub_Source__c;


                source =
                    subSource +
                    ' (' +
                    source +
                    ')';
            }


            expectedSources.add(source);
        }


        List<Object> sources =
            (List<Object>) result.get('sources');


        System.assertNotEquals(
            null,
            sources,
            'Sources should not be null'
        );


        for (String expectedSource : expectedSources) {

            System.assert(
                sources.contains(expectedSource),
                'Expected source not found: '
                + expectedSource
                + '. Actual sources: '
                + JSON.serialize(sources)
            );
        }


        // --------------------------------------------------------
        // PROJECTS
        // --------------------------------------------------------

        List<Object> projects =
            (List<Object>) result.get('projects');


        System.assertEquals(
            1,
            projects.size(),
            'Expected exactly one project. Actual: '
            + JSON.serialize(projects)
        );


        Map<String, Object> project =
            (Map<String, Object>) projects[0];


        System.assertEquals(
            'Test Source Matrix Project',
            (String) project.get('projectName'),
            'Project name is incorrect'
        );


        // --------------------------------------------------------
        // PROJECT TOTAL
        // --------------------------------------------------------

        Map<String, Object> projectTotal =
            (Map<String, Object>) project.get('total');


        System.assertEquals(
            2,
            (Integer) projectTotal.get('leads'),
            'Project should contain 2 leads'
        );


        System.assertEquals(
            1,
            (Integer) projectTotal.get('rnr'),
            'Project RnR count should be 1'
        );


        System.assertEquals(
            1,
            (Integer) projectTotal.get('followUp'),
            'Project Follow-Up count should be 1'
        );


        // --------------------------------------------------------
        // SALE
        // --------------------------------------------------------

        System.assertEquals(
            1,
            (Integer) projectTotal.get('sale'),
            'Project sale count should be 1'
        );


        // --------------------------------------------------------
        // GRAND TOTAL
        // --------------------------------------------------------

        Map<String, Object> grand =
            (Map<String, Object>) result.get('grand');


        System.assertNotEquals(
            null,
            grand,
            'Grand row should not be null'
        );


        System.assertEquals(
            'All Projects',
            (String) grand.get('projectName'),
            'Grand project name is incorrect'
        );


        Map<String, Object> grandTotal =
            (Map<String, Object>) grand.get('total');


        System.assertEquals(
            2,
            (Integer) grandTotal.get('leads'),
            'Grand total leads should be 2'
        );


        System.assertEquals(
            1,
            (Integer) grandTotal.get('rnr'),
            'Grand total RnR should be 1'
        );


        System.assertEquals(
            1,
            (Integer) grandTotal.get('followUp'),
            'Grand total Follow-Up should be 1'
        );


        System.assertEquals(
            1,
            (Integer) grandTotal.get('sale'),
            'Grand total sale should be 1'
        );
    }


    // ============================================================
    // TEST - EMPTY WINDOW
    // ============================================================

    @IsTest
    static void testEmptyWindowNoProjectLeads() {

        Test.startTest();

        String response =
            MgmtSourceMatrixController.getSourceMatrix(
                'month',
                null,
                null,
                1,
                2000
            );

        Test.stopTest();


        System.assertNotEquals(
            null,
            response,
            'Empty window response should not be null'
        );


        Map<String, Object> result =
            (Map<String, Object>)
            JSON.deserializeUntyped(response);


        List<Object> projects =
            (List<Object>) result.get('projects');


        System.assertEquals(
            0,
            projects.size(),
            'No projects should be returned for empty window'
        );


        System.assertEquals(
            null,
            result.get('grand'),
            'Grand should be null when no project leads exist'
        );
    }


    // ============================================================
    // TEST - DEFAULT PERIOD
    // ============================================================

    @IsTest
    static void testDefaultPeriodIsToday() {

        String response =
            MgmtSourceMatrixController.getSourceMatrix(
                null,
                null,
                null,
                null,
                null
            );


        System.assertNotEquals(
            null,
            response,
            'Default response should not be null'
        );


        Map<String, Object> result =
            (Map<String, Object>)
            JSON.deserializeUntyped(response);


        System.assertEquals(
            'today',
            (String) result.get('period'),
            'Default period should be today'
        );
    }
}