@isTest
private class MgmtInventorySectionControllerTest {

    // =========================================================
    // TEST DATA
    // =========================================================
    @testSetup
    static void setup() {

        User currentUser = [
            SELECT Id, ProfileId
            FROM User
            WHERE Id = :UserInfo.getUserId()
            LIMIT 1
        ];

        String uniqueValue =
            String.valueOf(DateTime.now().getTime());

        User testOwner = new User(
            FirstName = 'Test',
            LastName = 'Inventory',
            Alias = 'tinvt',
            Email = 'testinventory' + uniqueValue + '@example.com',
            Username = 'testinventory' + uniqueValue + '@example.com',
            ProfileId = currentUser.ProfileId,
            TimeZoneSidKey = 'Asia/Kolkata',
            LocaleSidKey = 'en_IN',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US'
        );

        insert testOwner;


        // ---------------------------------------------------------
        // PROJECT
        // ---------------------------------------------------------
        Project__c proj = new Project__c(
            Name = 'Test Project'
        );

        insert proj;


        // ---------------------------------------------------------
        // LEAD
        // ---------------------------------------------------------
        Lead ld = new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            LastName = 'Buyer',
            Company = 'Buyer',
            Status = 'New',
            Project__c = proj.Id,
            OwnerId = testOwner.Id
        );

        insert ld;

        // Controller filters Lead using CreatedDate
        Test.setCreatedDate(ld.Id, System.now());


        // ---------------------------------------------------------
        // OPPORTUNITY
        // ---------------------------------------------------------
        Opportunity opp = new Opportunity(
            Name = 'Buyer Opp',
            StageName = 'Propose',
            CloseDate = Date.today().addDays(30),
            Lead__c = ld.Id,
            Project__c = proj.Id,
            OwnerId = testOwner.Id
        );

        insert opp;


        // ---------------------------------------------------------
        // BOOKING
        // ---------------------------------------------------------
        Booking__c booking = new Booking__c(
            Opportunity__c = opp.Id,
            Project__c = proj.Id,
            Stage__c = 'Booked',
            Booking_Amount__c = 2500000,
            Date_of_Booking__c = Date.today(),
            OwnerId = testOwner.Id
        );

        insert booking;

        // Controller filters Booking using CreatedDate
        Test.setCreatedDate(booking.Id, System.now());


        // ---------------------------------------------------------
        // TASK / CALL DISPOSITION
        // ---------------------------------------------------------
        Task taskRecord = new Task(
            WhoId = ld.Id,
            Subject = 'Call',
            Sub_Status__c = 'RnR',
            OwnerId = testOwner.Id
        );

        insert taskRecord;

        Test.setCreatedDate(taskRecord.Id, System.now());
    }


    // =========================================================
    // TEST TODAY WINDOW
    // =========================================================
    @isTest
    static void testWindowToday() {

        DateTime[] window =
            MgmtInventorySectionController.resolveWindow(
                'today',
                null,
                null,
                null,
                null
            );

        System.assertEquals(
            24,
            (Integer)(
                (window[1].getTime() - window[0].getTime())
                / 3600000
            ),
            'Today window should be 24 hours'
        );

        System.assertEquals(
            13,
            window[0].hourGmt(),
            'Today window should start at 13:00 UTC'
        );

        System.assert(
            System.now() >= window[0] &&
            System.now() <= window[1],
            'Current time should be inside today window'
        );
    }


    // =========================================================
    // TEST WEEK WINDOW
    // =========================================================
    @isTest
    static void testWindowWeekFromTo() {

        DateTime[] window =
            MgmtInventorySectionController.resolveWindow(
                'week',
                '2026-07-20',
                '2026-07-26',
                null,
                null
            );

        System.assertEquals(
            Date.newInstance(2026, 7, 19),
            window[0].dateGmt(),
            'Week start is incorrect'
        );

        System.assertEquals(
            Date.newInstance(2026, 7, 26),
            window[1].dateGmt(),
            'Week end is incorrect'
        );
    }


    // =========================================================
    // TEST WEEK INVALID DATE ORDER
    // =========================================================
@isTest
static void testWindowWeekInvalidDateOrder() {

    DateTime[] window =
        MgmtInventorySectionController.resolveWindow(
            'week',
            '2026-07-26',
            '2026-07-20',
            null,
            null
        );

    // When toD < fromD, controller sets:
    // toD = fromD.addDays(6)
    System.assertEquals(
        Date.newInstance(2026, 7, 25),
        window[0].dateGmt(),
        'Window start should be one day before from date'
    );

    System.assertEquals(
        Date.newInstance(2026, 8, 1),
        window[1].dateGmt(),
        'Window end should be from date + 6 days'
    );
}


    // =========================================================
    // TEST WEEK INVALID DATE STRINGS
    // =========================================================
    @isTest
    static void testWindowWeekInvalidDates() {

        DateTime[] window =
            MgmtInventorySectionController.resolveWindow(
                'week',
                'INVALID',
                'INVALID',
                null,
                null
            );

        System.assertNotEquals(
            null,
            window,
            'Window should still be returned'
        );

        System.assertNotEquals(
            null,
            window[0],
            'Window start should not be null'
        );

        System.assertNotEquals(
            null,
            window[1],
            'Window end should not be null'
        );
    }


    // =========================================================
    // TEST MONTH WINDOW
    // =========================================================
    @isTest
    static void testWindowMonthSelectors() {

        DateTime[] window =
            MgmtInventorySectionController.resolveWindow(
                'month',
                null,
                null,
                7,
                2026
            );

        System.assertEquals(
            Date.newInstance(2026, 6, 30),
            window[0].dateGmt(),
            'Month start is incorrect'
        );

        System.assertEquals(
            Date.newInstance(2026, 7, 31),
            window[1].dateGmt(),
            'Month end is incorrect'
        );
    }


    // =========================================================
    // TEST MONTH DEFAULT VALUES
    // =========================================================
    @isTest
    static void testWindowMonthDefaults() {

        DateTime[] window =
            MgmtInventorySectionController.resolveWindow(
                'month',
                null,
                null,
                null,
                null
            );

        System.assertNotEquals(
            null,
            window,
            'Month window should be returned'
        );

        System.assertNotEquals(
            null,
            window[0]
        );

        System.assertNotEquals(
            null,
            window[1]
        );
    }


    // =========================================================
    // TEST BOOKINGS + CONVERSIONS
    // =========================================================
    @isTest
    static void testBookingsAndConversions() {

        Test.startTest();

        Map<String, Object> result =
            (Map<String, Object>) JSON.deserializeUntyped(
                MgmtInventorySectionController.getInventorySection(
                    'today',
                    null,
                    null,
                    null,
                    null
                )
            );

        Test.stopTest();


        System.assertEquals(
            1,
            (Integer) result.get('totalBookings'),
            'Expected one booking'
        );

        System.assertEquals(
            '₹25.0 L',
            (String) result.get('formattedTotalValue'),
            'Booking amount formatting is incorrect'
        );


        List<Object> bookings =
            (List<Object>) result.get('bookings');

        System.assertEquals(
            1,
            bookings.size(),
            'Expected one booking row'
        );


        Map<String, Object> booking =
            (Map<String, Object>) bookings[0];


        System.assertEquals(
            'Buyer',
            (String) booking.get('leadName')
        );

        System.assertEquals(
            'Booked',
            (String) booking.get('stage')
        );

        System.assertEquals(
            'Test Project',
            (String) booking.get('projectName')
        );

        System.assert(
            result.containsKey('inventory'),
            'Inventory list should be present'
        );

        System.assert(
            result.containsKey('projects'),
            'Projects list should be present'
        );
    }


    // =========================================================
    // TEST PROJECT SUMMARY
    // =========================================================
    @isTest
    static void testProjectSummary() {

        Test.startTest();

        Map<String, Object> result =
            (Map<String, Object>) JSON.deserializeUntyped(
                MgmtInventorySectionController.getInventorySection(
                    'today',
                    null,
                    null,
                    null,
                    null
                )
            );

        Test.stopTest();


        List<Object> projects =
            (List<Object>) result.get('projects');


        System.assert(
            !projects.isEmpty(),
            'Project rows expected'
        );


        Boolean foundProject = false;


        for (Object obj : projects) {

            Map<String, Object> project =
                (Map<String, Object>) obj;


            if (
                (String) project.get('projectName')
                == 'Test Project'
            ) {

                foundProject = true;


                System.assertEquals(
                    1,
                    (Integer) project.get('leads'),
                    'Expected one lead'
                );


                System.assertEquals(
                    1,
                    (Integer) project.get('bookings'),
                    'Expected one booking'
                );


                System.assertEquals(
                    100,
                    (Integer) project.get('convPct'),
                    'Expected 100% conversion'
                );


                break;
            }
        }


        System.assert(
            foundProject,
            'Test Project should exist in project summary'
        );
    }


    // =========================================================
    // TEST INVENTORY BUCKETS
    // =========================================================
    @isTest
    static void testInventoryBuckets() {

        Project__c projectRecord = [
            SELECT Id, Name
            FROM Project__c
            WHERE Name = 'Test Project'
            LIMIT 1
        ];


        Map<String, Schema.SObjectType> globalDescribe =
            Schema.getGlobalDescribe();


        if (!globalDescribe.containsKey('Unit__c')) {
            return;
        }


        Schema.SObjectType unitType =
            globalDescribe.get('Unit__c');


        Map<String, Schema.SObjectField> fields =
            unitType.getDescribe().fields.getMap();


        String statusField = null;


        if (fields.containsKey('booking_status__c')) {

            statusField = 'Booking_Status__c';

        } else if (fields.containsKey('status__c')) {

            statusField = 'Status__c';
        }


        String projectField = null;


        for (
            String fieldName :
            new List<String>{
                'Project_Lookup__c',
                'Project__c'
            }
        ) {

            if (
                fields.containsKey(fieldName.toLowerCase()) &&
                fields
                    .get(fieldName.toLowerCase())
                    .getDescribe()
                    .isCreateable()
            ) {

                projectField = fieldName;
                break;
            }
        }


        System.assertNotEquals(
            null,
            projectField,
            'No writable project field found on Unit__c'
        );


        List<SObject> units =
            new List<SObject>();


        for (
            String status :
            new List<String>{
                'Available',
                'Sold',
                'Blocked',
                'On Hold',
                null
            }
        ) {

            SObject unit =
                unitType.newSObject();


            unit.put(
                projectField,
                projectRecord.Id
            );


            if (
                statusField != null &&
                status != null
            ) {

                unit.put(
                    statusField,
                    status
                );
            }


            units.add(unit);
        }


        Test.startTest();

        List<MgmtInventorySectionController.InventoryRow> rows =
            MgmtInventorySectionController.buildInventory(
                units,
                new List<String>{ projectField },
                statusField
            );

        Test.stopTest();


        System.assertEquals(
            1,
            rows.size()
        );


        MgmtInventorySectionController.InventoryRow row =
            rows[0];


        System.assertEquals(
            'Test Project',
            row.projectName
        );

        System.assertEquals(
            5,
            row.total
        );

        System.assertEquals(
            2,
            row.available
        );

        System.assertEquals(
            1,
            row.booked
        );

        System.assertEquals(
            2,
            row.blocked
        );

        System.assertEquals(
            40,
            row.availablePct
        );
    }


    // =========================================================
    // TEST INVENTORY STATUS BRANCHES
    // =========================================================
    @isTest
    static void testInventoryAllStatusBranches() {

        Project__c projectRecord = [
            SELECT Id
            FROM Project__c
            WHERE Name = 'Test Project'
            LIMIT 1
        ];


        Map<String, Schema.SObjectType> globalDescribe =
            Schema.getGlobalDescribe();


        if (!globalDescribe.containsKey('Unit__c')) {
            return;
        }


        Schema.SObjectType unitType =
            globalDescribe.get('Unit__c');


        Map<String, Schema.SObjectField> fields =
            unitType.getDescribe().fields.getMap();


        String statusField = null;


        if (fields.containsKey('booking_status__c')) {

            statusField = 'Booking_Status__c';

        } else if (fields.containsKey('status__c')) {

            statusField = 'Status__c';
        }


        String projectField = null;


        for (
            String fieldName :
            new List<String>{
                'Project_Lookup__c',
                'Project__c'
            }
        ) {

            if (
                fields.containsKey(fieldName.toLowerCase()) &&
                fields
                    .get(fieldName.toLowerCase())
                    .getDescribe()
                    .isCreateable()
            ) {

                projectField = fieldName;
                break;
            }
        }


        if (projectField == null) {
            return;
        }


        List<SObject> units =
            new List<SObject>();


        for (
            String status :
            new List<String>{
                'Unsold',
                'Available',
                'Open',
                'Sold',
                'Booked',
                'Blocked',
                'On Hold',
                'Reserved',
                'Not Open',
                'Unknown'
            }
        ) {

            SObject unit =
                unitType.newSObject();


            unit.put(
                projectField,
                projectRecord.Id
            );


            if (statusField != null) {

                unit.put(
                    statusField,
                    status
                );
            }


            units.add(unit);
        }


        Test.startTest();

        List<MgmtInventorySectionController.InventoryRow> rows =
            MgmtInventorySectionController.buildInventory(
                units,
                new List<String>{ projectField },
                statusField
            );

        Test.stopTest();


        System.assertEquals(
            1,
            rows.size()
        );

        System.assertEquals(
            10,
            rows[0].total
        );
    }


    // =========================================================
    // TEST MULTIPLE INVENTORY PROJECTS
    // =========================================================
    @isTest
    static void testInventoryMultipleProjects() {

        Project__c project1 = [
            SELECT Id
            FROM Project__c
            WHERE Name = 'Test Project'
            LIMIT 1
        ];


        Project__c project2 = new Project__c(
            Name = 'Second Test Project'
        );

        insert project2;


        Map<String, Schema.SObjectType> globalDescribe =
            Schema.getGlobalDescribe();


        if (!globalDescribe.containsKey('Unit__c')) {
            return;
        }


        Schema.SObjectType unitType =
            globalDescribe.get('Unit__c');


        Map<String, Schema.SObjectField> fields =
            unitType.getDescribe().fields.getMap();


        String projectField = null;


        for (
            String fieldName :
            new List<String>{
                'Project_Lookup__c',
                'Project__c'
            }
        ) {

            if (
                fields.containsKey(fieldName.toLowerCase()) &&
                fields
                    .get(fieldName.toLowerCase())
                    .getDescribe()
                    .isCreateable()
            ) {

                projectField = fieldName;
                break;
            }
        }


        if (projectField == null) {
            return;
        }


        SObject unit1 =
            unitType.newSObject();

        unit1.put(
            projectField,
            project1.Id
        );


        SObject unit2 =
            unitType.newSObject();

        unit2.put(
            projectField,
            project2.Id
        );


        Test.startTest();

        List<MgmtInventorySectionController.InventoryRow> rows =
            MgmtInventorySectionController.buildInventory(
                new List<SObject>{
                    unit1,
                    unit2
                },
                new List<String>{ projectField },
                null
            );

        Test.stopTest();


        System.assertEquals(
            2,
            rows.size(),
            'Expected two inventory project rows'
        );
    }


    // =========================================================
    // TEST HTML PROJECT LINK
    // =========================================================
    @isTest
    static void testInventoryHtmlLinkParsing() {

        Project__c projectRecord = [
            SELECT Id, Name
            FROM Project__c
            WHERE Name = 'Test Project'
            LIMIT 1
        ];


        Map<String, Schema.SObjectType> globalDescribe =
            Schema.getGlobalDescribe();


        if (!globalDescribe.containsKey('Unit__c')) {
            return;
        }


        Schema.SObjectType unitType =
            globalDescribe.get('Unit__c');


        Map<String, Schema.SObjectField> fields =
            unitType.getDescribe().fields.getMap();


        String textField = null;


        if (fields.containsKey('project_name__c')) {

            Schema.DescribeFieldResult describeField =
                fields
                    .get('project_name__c')
                    .getDescribe();


            if (
                describeField.isCreateable() &&
                describeField.getType() ==
                Schema.DisplayType.STRING
            ) {

                textField = 'Project_Name__c';
            }
        }


        if (textField == null) {
            return;
        }


        String html =
            '<a href="/' +
            projectRecord.Id +
            '" target="_blank">' +
            projectRecord.Name +
            '</a>';


        SObject unit =
            unitType.newSObject();


        unit.put(
            textField,
            html
        );


        List<MgmtInventorySectionController.InventoryRow> rows =
            MgmtInventorySectionController.buildInventory(
                new List<SObject>{ unit },
                new List<String>{ textField },
                null
            );


        System.assertEquals(
            1,
            rows.size()
        );


        System.assertEquals(
            'Test Project',
            rows[0].projectName
        );


        System.assertEquals(
            1,
            rows[0].total
        );


        System.assertEquals(
            1,
            rows[0].available
        );
    }


    // =========================================================
    // TEST DEFAULT PERIOD
    // =========================================================
    @isTest
    static void testDefaultPeriodIsToday() {

        String response =
            MgmtInventorySectionController.getInventorySection(
                null,
                null,
                null,
                null,
                null
            );


        System.assert(
            response.contains('"period":"today"'),
            'Blank period should default to today'
        );
    }


    // =========================================================
    // TEST INVENTORY SECTION - WEEK
    // =========================================================
    @isTest
    static void testInventorySectionWeek() {

        Date today = Date.today();


        Test.startTest();

        String response =
            MgmtInventorySectionController.getInventorySection(
                'week',
                String.valueOf(today.addDays(-6)),
                String.valueOf(today),
                null,
                null
            );

        Test.stopTest();


        System.assertNotEquals(
            null,
            response
        );


        System.assert(
            response.contains('"period":"week"'),
            'Response should contain week period'
        );
    }


    // =========================================================
    // TEST INVENTORY SECTION - MONTH
    // =========================================================
    @isTest
    static void testInventorySectionMonth() {

        Date today = Date.today();


        Test.startTest();

        String response =
            MgmtInventorySectionController.getInventorySection(
                'month',
                null,
                null,
                today.month(),
                today.year()
            );

        Test.stopTest();


        System.assertNotEquals(
            null,
            response
        );


        System.assert(
            response.contains('"period":"month"'),
            'Response should contain month period'
        );
    }


    // =========================================================
    // TEST PROJECT LEAD DETAILS - ALL PROJECTS
    // =========================================================
    @isTest
    static void testProjectLeadDetailsAllProjects() {

        Test.startTest();

        Map<String, Object> result =
            (Map<String, Object>) JSON.deserializeUntyped(
                MgmtInventorySectionController.getProjectLeadDetails(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    null
                )
            );

        Test.stopTest();


        List<Object> rows =
            (List<Object>) result.get('rows');


        System.assert(
            !rows.isEmpty(),
            'Expected seeded lead'
        );


        System.assertEquals(
            rows.size(),
            (Integer) result.get('count'),
            'Count should match rows size'
        );


        Boolean foundBuyer = false;


        for (Object obj : rows) {

            Map<String, Object> row =
                (Map<String, Object>) obj;


            if (
                (String) row.get('name')
                == 'Buyer'
            ) {

                foundBuyer = true;


                System.assertEquals(
                    'RnR',
                    (String) row.get('custResponse'),
                    'Customer response should be RnR'
                );


                System.assertEquals(
                    'Test Project',
                    (String) row.get('project'),
                    'Project name should be Test Project'
                );


                break;
            }
        }


        System.assert(
            foundBuyer,
            'Buyer lead should be returned'
        );
    }


    // =========================================================
    // TEST PROJECT LEAD DETAILS - FILTERED PROJECT
    // =========================================================
    @isTest
    static void testProjectLeadDetailsFilteredByProject() {

        Lead ld = [
            SELECT Id, Project__c
            FROM Lead
            WHERE LastName = 'Buyer'
            LIMIT 1
        ];


        Test.startTest();


        // Valid project Id
        Map<String, Object> filteredResult =
            (Map<String, Object>) JSON.deserializeUntyped(
                MgmtInventorySectionController.getProjectLeadDetails(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    ld.Project__c
                )
            );


        // Blank project Id
        Map<String, Object> blankResult =
            (Map<String, Object>) JSON.deserializeUntyped(
                MgmtInventorySectionController.getProjectLeadDetails(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    '   '
                )
            );


        // Empty project
        Project__c emptyProject = new Project__c(
            Name = 'Empty Project'
        );

        insert emptyProject;


        Date today = Date.today();


        Map<String, Object> emptyResult =
            (Map<String, Object>) JSON.deserializeUntyped(
                MgmtInventorySectionController.getProjectLeadDetails(
                    'month',
                    null,
                    null,
                    today.month(),
                    today.year(),
                    emptyProject.Id
                )
            );


        Test.stopTest();


        System.assertEquals(
            1,
            (Integer) filteredResult.get('count'),
            'Filtered project should return one lead'
        );


        System.assertEquals(
            1,
            ((List<Object>) filteredResult.get('rows')).size(),
            'Filtered project should contain one row'
        );


        System.assertEquals(
            1,
            ((List<Object>) blankResult.get('rows')).size(),
            'Blank project should return all leads'
        );


        System.assertEquals(
            0,
            (Integer) emptyResult.get('count'),
            'Empty project should return zero leads'
        );
    }


    // =========================================================
    // TEST PROJECT LEAD DETAILS - INVALID PROJECT ID
    // =========================================================
    @isTest
    static void testProjectLeadDetailsInvalidProjectId() {

        Test.startTest();

        Map<String, Object> result =
            (Map<String, Object>) JSON.deserializeUntyped(
                MgmtInventorySectionController.getProjectLeadDetails(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'INVALID_PROJECT_ID'
                )
            );

        Test.stopTest();


        System.assertNotEquals(
            null,
            result,
            'Result should not be null'
        );


        System.assertEquals(
            1,
            (Integer) result.get('count'),
            'Invalid project id should behave as no project filter'
        );
    }


    // =========================================================
    // TEST PROJECT LEAD DETAILS - WEEK
    // =========================================================
    @isTest
    static void testProjectLeadDetailsWeek() {

        Date today = Date.today();


        Test.startTest();

        Map<String, Object> result =
            (Map<String, Object>) JSON.deserializeUntyped(
                MgmtInventorySectionController.getProjectLeadDetails(
                    'week',
                    String.valueOf(today.addDays(-6)),
                    String.valueOf(today),
                    null,
                    null,
                    null
                )
            );

        Test.stopTest();


        System.assertNotEquals(
            null,
            result
        );


        System.assertEquals(
            1,
            (Integer) result.get('count'),
            'Week should return seeded lead'
        );
    }


    // =========================================================
    // TEST GET BOOKED UNITS - NO UNITS
    // =========================================================
    @isTest
    static void testGetBookedUnitsForProjectNoUnits() {

        Test.startTest();

        Map<String, Object> result =
            (Map<String, Object>) JSON.deserializeUntyped(
                MgmtInventorySectionController.getBookedUnitsForProject(
                    'Test Project'
                )
            );

        Test.stopTest();


        System.assertNotEquals(
            null,
            result,
            'Response should not be null'
        );


        System.assert(
            result.containsKey('rows'),
            'Response should contain rows'
        );


        System.assert(
            result.containsKey('error'),
            'Response should contain error'
        );
    }


    // =========================================================
    // TEST GET BOOKED UNITS - NO PROJECT FILTER
    // =========================================================
    @isTest
    static void testGetBookedUnitsForProjectNoProjectFilter() {

        Test.startTest();

        Map<String, Object> result =
            (Map<String, Object>) JSON.deserializeUntyped(
                MgmtInventorySectionController.getBookedUnitsForProject(
                    'No Project'
                )
            );

        Test.stopTest();


        System.assertNotEquals(
            null,
            result
        );


        System.assert(
            result.containsKey('rows')
        );
    }


    // =========================================================
    // TEST INVENTORY SECTION - UNKNOWN PERIOD
    // =========================================================
    @isTest
    static void testInventorySectionUnknownPeriod() {

        Test.startTest();

        String response =
            MgmtInventorySectionController.getInventorySection(
                'unknown',
                null,
                null,
                null,
                null
            );

        Test.stopTest();


        System.assertNotEquals(
            null,
            response,
            'Response should not be null'
        );


        System.assert(
            response.contains('"period":"unknown"'),
            'Unknown period should be retained'
        );
    }
}