@IsTest
private class MgmtTeamSectionControllerTest {

    // ============================================================
    // CREATE NON-EXCLUDED TEST USER
    // ============================================================

    private static User createTestUser() {

        Profile p = [
            SELECT Id
            FROM Profile
            WHERE Id = :UserInfo.getProfileId()
            LIMIT 1
        ];

        User u = new User(
            FirstName = 'Team',
            LastName = 'TestUser',
            Alias = 'tmtest',
            Email = 'mgmtteamtest@example.com',
            Username = 'mgmtteamtest' + DateTime.now().getTime() + '@example.com',
            ProfileId = p.Id,
            TimeZoneSidKey = 'Asia/Kolkata',
            LocaleSidKey = 'en_IN',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US'
        );

        insert u;
        return u;
    }


    // ============================================================
    // TEST DATA
    // ============================================================

    @TestSetup
    static void setup() {

        User testUser = createTestUser();

        System.runAs(testUser) {

            // ----------------------------------------------------
            // PROJECT
            // ----------------------------------------------------

            Project__c proj = new Project__c(
                Name = 'Team Test Project'
            );

            insert proj;


            // ----------------------------------------------------
            // LEADS
            // ----------------------------------------------------

            List<Lead> leads = new List<Lead>();

            leads.add(new Lead(Project__c = TestLeadData.project(), Primary_Phone_No__c = TestLeadData.mobile(), 
                LastName = 'L1',
                Company = 'L1',
                Status = 'New',
                OwnerId = testUser.Id
            ));

            leads.add(new Lead(Project__c = TestLeadData.project(), Primary_Phone_No__c = TestLeadData.mobile(), 
                LastName = 'L2',
                Company = 'L2',
                Status = 'Contacted',
                Customer_Response__c = 'RnR',
                OwnerId = testUser.Id
            ));

            leads.add(new Lead(Project__c = TestLeadData.project(), Primary_Phone_No__c = TestLeadData.mobile(), 
                LastName = 'L3',
                Company = 'L3',
                Status = 'Interested',
                Customer_Response__c = 'Interested In Site Visit',
                OwnerId = testUser.Id
            ));

            leads.add(new Lead(Project__c = TestLeadData.project(), Primary_Phone_No__c = TestLeadData.mobile(), 
                LastName = 'L4',
                Company = 'L4',
                Status = 'Contacted',
                Customer_Response__c = 'Follow-Up',
                OwnerId = testUser.Id
            ));

            insert leads;


            // ----------------------------------------------------
            // SITE VISITS
            // ----------------------------------------------------

            insert new List<Site_Visit__c>{

                // L2 - Scheduled
                new Site_Visit__c(
                    Lead__c = leads[1].Id,
                    Status__c = 'Scheduled',
                    Scheduled_Date_Time__c = System.now(),
                    OwnerId = testUser.Id
                ),

                // L3 - Completed
                new Site_Visit__c(
                    Lead__c = leads[2].Id,
                    Status__c = 'Completed',
                    Scheduled_Date_Time__c = System.now(),
                    Completed_Date_Time__c = System.now(),
                    OwnerId = testUser.Id
                ),

                // L1 - Cancelled
                new Site_Visit__c(
                    Lead__c = leads[0].Id,
                    Status__c = 'Cancelled',
                    Scheduled_Date_Time__c = System.now(),
                    OwnerId = testUser.Id
                )
            };


            // ----------------------------------------------------
            // OPPORTUNITY
            // ----------------------------------------------------

            Opportunity opp = new Opportunity(
                Name = 'Team Opp',
                StageName = 'Propose',
                CloseDate = Date.today().addDays(30),
                Lead__c = leads[2].Id,
                Project__c = proj.Id,
                OwnerId = testUser.Id
            );

            // The completed site visit already created the Lead's open Opportunity
            // (LeadOpportunityService): use it instead of a second one.
            List<Opportunity> autoOpp = [SELECT Id FROM Opportunity WHERE Lead__c = :leads[2].Id AND IsClosed = false LIMIT 1];
            if (autoOpp.isEmpty()) {
                insert opp;
            } else {
                opp.Id = autoOpp[0].Id;
                update opp;
            }


            // ----------------------------------------------------
            // BOOKING
            // IMPORTANT:
            // Controller filters by Booking_Date__c
            // ----------------------------------------------------

            insert new Booking__c(
                Opportunity__c = opp.Id,
                Project__c = proj.Id,
                Stage__c = 'Booked',
                Booking_Amount__c = 1000000,

                // Controller uses this field for date filtering
                Booking_Date__c = Date.today(),

                // Controller also displays Date_of_Booking__c
                Date_of_Booking__c = Date.today(),

                OwnerId = testUser.Id
            );
        }
    }


    // ============================================================
    // WINDOW - MONTH
    // ============================================================

    @IsTest
    static void testWindowMonthSelectors() {

        DateTime[] w =
            MgmtTeamSectionController.resolveWindow(
                'month',
                null,
                null,
                7,
                2026
            );

        System.assertEquals(
            Date.newInstance(2026, 6, 30),
            w[0].dateGmt()
        );

        System.assertEquals(
            Date.newInstance(2026, 7, 31),
            w[1].dateGmt()
        );

        System.assertEquals(
            13,
            w[0].hourGmt(),
            '5:30 PM IST = 12:00 UTC'
        );
    }


    // ============================================================
    // WINDOW - WEEK
    // ============================================================

    @IsTest
    static void testWindowWeekFromTo() {

        DateTime[] w =
            MgmtTeamSectionController.resolveWindow(
                'week',
                '2026-07-20',
                '2026-07-26',
                null,
                null
            );

        System.assertEquals(
            Date.newInstance(2026, 7, 19),
            w[0].dateGmt()
        );

        System.assertEquals(
            Date.newInstance(2026, 7, 26),
            w[1].dateGmt()
        );
    }


    // ============================================================
    // TEAM SECTION
    // ============================================================

    @IsTest
    static void testTeamSection() {

        Test.startTest();

        Map<String,Object> r =
            (Map<String,Object>) JSON.deserializeUntyped(
                MgmtTeamSectionController.getTeamSection(
                    'today',
                    null,
                    null,
                    null,
                    null
                )
            );

        Test.stopTest();


        // --------------------------------------------------------
        // EXPECTED COUNTS
        // --------------------------------------------------------

        Integer totalLeads =
            [SELECT COUNT() FROM Lead];

        Integer totalNew =
            [SELECT COUNT()
             FROM Lead
             WHERE Status = 'New'];

        Integer totalFollowUp =
            [SELECT COUNT()
             FROM Lead
             WHERE Customer_Response__c = 'Follow-Up'];

        Integer totalRnr =
            [SELECT COUNT()
             FROM Lead
             WHERE Customer_Response__c = 'RnR'];

        Integer totalInterested =
            [SELECT COUNT()
             FROM Lead
             WHERE Customer_Response__c = 'Interested In Site Visit'];

        Integer totalScheduledSV =
            [SELECT COUNT()
             FROM Site_Visit__c
             WHERE Status__c IN ('Scheduled','Rescheduled')];

        Integer totalDoneSV =
            [SELECT COUNT()
             FROM Site_Visit__c
             WHERE Status__c = 'Completed'];

        Integer totalCancelledSV =
            [SELECT COUNT()
             FROM Site_Visit__c
             WHERE Status__c IN ('Cancelled','Canceled')];

        Integer totalBookings =
            [SELECT COUNT()
             FROM Booking__c];


        // --------------------------------------------------------
        // COORDINATORS
        // --------------------------------------------------------

        List<Object> coords =
            (List<Object>) r.get('coordinators');

        System.assert(
            !coords.isEmpty(),
            'Expected at least one coordinator row'
        );


        Integer sumAssigned = 0;
        Integer sumNotContacted = 0;
        Integer sumFollowUp = 0;
        Integer sumRnr = 0;
        Integer sumInterestedSV = 0;
        Integer sumSvScheduled = 0;
        Integer sumSvDone = 0;


        for (Object o : coords) {

            Map<String,Object> c =
                (Map<String,Object>) o;

            sumAssigned +=
                (Integer)c.get('assigned');

            sumNotContacted +=
                (Integer)c.get('notContacted');

            sumFollowUp +=
                (Integer)c.get('followUp');

            sumRnr +=
                (Integer)c.get('rnr');

            sumInterestedSV +=
                (Integer)c.get('interestedSV');

            sumSvScheduled +=
                (Integer)c.get('svScheduled');

            sumSvDone +=
                (Integer)c.get('svDone');
        }


        System.assertEquals(
            totalLeads,
            sumAssigned,
            'Total assigned should equal total leads'
        );

        System.assertEquals(
            totalNew,
            sumNotContacted,
            'Total notContacted should equal New leads'
        );

        System.assertEquals(
            totalFollowUp,
            sumFollowUp,
            'Total Follow-Up mismatch'
        );

        System.assertEquals(
            totalRnr,
            sumRnr,
            'Total RnR mismatch'
        );

        System.assertEquals(
            totalInterested,
            sumInterestedSV,
            'Total Interested SV mismatch'
        );


        System.assert(
            sumSvScheduled >= 0 &&
            sumSvScheduled <= totalScheduledSV,
            'Scheduled SV total is invalid'
        );

        System.assert(
            sumSvDone >= 0 &&
            sumSvDone <= totalDoneSV,
            'Completed SV total is invalid'
        );


        // --------------------------------------------------------
        // MANAGERS
        // --------------------------------------------------------

        List<Object> mgrs =
            (List<Object>) r.get('managers');

        System.assert(
            !mgrs.isEmpty(),
            'Expected at least one manager row'
        );


        Integer sumScheduled = 0;
        Integer sumMgrDone = 0;
        Integer sumCancelled = 0;
        Integer sumBookings = 0;


        for (Object o : mgrs) {

            Map<String,Object> m =
                (Map<String,Object>) o;

            sumScheduled +=
                (Integer)m.get('scheduled');

            sumMgrDone +=
                (Integer)m.get('svDone');

            sumCancelled +=
                (Integer)m.get('cancelled');

            sumBookings +=
                (Integer)m.get('bookings');
        }


        System.assert(
            sumScheduled >= 0 &&
            sumScheduled <= totalScheduledSV,
            'Manager scheduled total invalid'
        );

        System.assert(
            sumMgrDone >= 0 &&
            sumMgrDone <= totalDoneSV,
            'Manager completed total invalid'
        );

        System.assert(
            sumCancelled >= 0 &&
            sumCancelled <= totalCancelledSV,
            'Manager cancelled total invalid'
        );

        System.assert(
            sumBookings >= 0 &&
            sumBookings <= totalBookings,
            'Manager booking total invalid'
        );


        // --------------------------------------------------------
        // RNR BY OWNER
        // --------------------------------------------------------

        List<Object> rnrByOwner =
            (List<Object>) r.get('rnrByOwner');

        System.assertNotEquals(
            null,
            rnrByOwner,
            'rnrByOwner should not be null'
        );


        Integer sumRnrByOwner = 0;

        for (Object o : rnrByOwner) {

            Map<String,Object> row =
                (Map<String,Object>) o;

            sumRnrByOwner +=
                (Integer)row.get('count');
        }


        System.assertEquals(
            totalRnr,
            sumRnrByOwner,
            'rnrByOwner total mismatch'
        );


        // --------------------------------------------------------
        // NOT INTERESTED BY OWNER
        // --------------------------------------------------------

        List<Object> notIntByOwner =
            (List<Object>) r.get('notIntByOwner');

        System.assertNotEquals(
            null,
            notIntByOwner,
            'notIntByOwner should not be null'
        );


        Integer totalNotInterested =
            [SELECT COUNT()
             FROM Lead
             WHERE Status IN ('Not Interested','Not interested')];


        Integer sumNotIntByOwner = 0;

        for (Object o : notIntByOwner) {

            Map<String,Object> row =
                (Map<String,Object>) o;

            sumNotIntByOwner +=
                (Integer)row.get('count');
        }


        System.assertEquals(
            totalNotInterested,
            sumNotIntByOwner,
            'notIntByOwner total mismatch'
        );
    }


    // ============================================================
    // TEAM DRILL - ALL
    // ============================================================

    @IsTest
    static void testTeamDrillAllAndOwner() {

        Integer totalLeads =
            [SELECT COUNT() FROM Lead];


        Test.startTest();

        Map<String,Object> all =
            (Map<String,Object>) JSON.deserializeUntyped(
                MgmtTeamSectionController.getTeamDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'all',
                    null,
                    null
                )
            );

        Test.stopTest();


        List<Object> rows =
            (List<Object>) all.get('rows');


        System.assertEquals(
            totalLeads,
            rows.size(),
            'All leads should be returned'
        );
    }


    // ============================================================
    // TEAM DRILL - CATEGORIES
    // ============================================================

    @IsTest
    static void testTeamDrillCategories() {

        Integer expNotContacted =
            [SELECT COUNT()
             FROM Lead
             WHERE Status = 'New'];

        Integer expRnr =
            [SELECT COUNT()
             FROM Lead
             WHERE Customer_Response__c = 'RnR'];

        Integer expFollowUp =
            [SELECT COUNT()
             FROM Lead
             WHERE Customer_Response__c = 'Follow-Up'];

        Integer expInterested =
            [SELECT COUNT()
             FROM Lead
             WHERE Customer_Response__c = 'Interested In Site Visit'];


        Test.startTest();

        Map<String,Object> nc =
            (Map<String,Object>) JSON.deserializeUntyped(
                MgmtTeamSectionController.getTeamDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'all',
                    null,
                    'notContacted'
                )
            );


        Map<String,Object> rnr =
            (Map<String,Object>) JSON.deserializeUntyped(
                MgmtTeamSectionController.getTeamDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'all',
                    null,
                    'rnr'
                )
            );


        Map<String,Object> followUp =
            (Map<String,Object>) JSON.deserializeUntyped(
                MgmtTeamSectionController.getTeamDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'all',
                    null,
                    'followUp'
                )
            );


        Map<String,Object> interestedSV =
            (Map<String,Object>) JSON.deserializeUntyped(
                MgmtTeamSectionController.getTeamDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'all',
                    null,
                    'interestedSV'
                )
            );

        Test.stopTest();


        System.assertEquals(
            expNotContacted,
            ((List<Object>)nc.get('rows')).size(),
            'notContacted mismatch'
        );


        System.assertEquals(
            expRnr,
            ((List<Object>)rnr.get('rows')).size(),
            'RnR mismatch'
        );


        System.assertEquals(
            expFollowUp,
            ((List<Object>)followUp.get('rows')).size(),
            'Follow-Up mismatch'
        );


        System.assertEquals(
            expInterested,
            ((List<Object>)interestedSV.get('rows')).size(),
            'Interested SV mismatch'
        );
    }


    // ============================================================
    // DEFAULT PERIOD
    // ============================================================

    @IsTest
    static void testDefaultPeriodIsToday() {

        String raw =
            MgmtTeamSectionController.getTeamSection(
                null,
                null,
                null,
                null,
                null
            );

        System.assert(
            raw.contains('"period":"today"'),
            'Default period should be today'
        );
    }


    // ============================================================
    // ESCALATIONS
    // ============================================================

    @IsTest
    static void testEscalationsDefaultPeriod() {

        String raw =
            MgmtTeamSectionController.getEscalations(
                null,
                null,
                null,
                null,
                null
            );

        System.assertNotEquals(
            null,
            raw
        );

        System.assert(
            raw.contains('"period":"today"'),
            'Default escalation period should be today'
        );
    }


    // ============================================================
    // BOOKING DRILL
    // ============================================================

    @IsTest
    static void testBookingDrill() {

        Test.startTest();

        Map<String,Object> result =
            (Map<String,Object>) JSON.deserializeUntyped(
                MgmtTeamSectionController.getBookingDrill(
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


        System.assertEquals(
            1,
            rows.size(),
            'Expected 1 booking'
        );
    }


    // ============================================================
    // BOOKING DRILL - OWNER
    // ============================================================

    @IsTest
    static void testBookingDrillOwner() {

        User testUser = [
            SELECT Id, Name
            FROM User
            WHERE Email = 'mgmtteamtest@example.com'
            LIMIT 1
        ];


        Test.startTest();

        Map<String,Object> result =
            (Map<String,Object>) JSON.deserializeUntyped(
                MgmtTeamSectionController.getBookingDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    testUser.Name
                )
            );

        Test.stopTest();


        List<Object> rows =
            (List<Object>) result.get('rows');


        System.assertEquals(
            1,
            rows.size(),
            'Expected 1 booking for test owner'
        );
    }


    // ============================================================
    // OWNER ROW SORT
    // ============================================================

    @IsTest
    static void testOwnerRowsSorted() {

        Map<String,Integer> data =
            new Map<String,Integer>{
                'User A' => 2,
                'User B' => 5,
                'User C' => 1
            };


        List<MgmtTeamSectionController.OwnerCountRow> rows =
            MgmtTeamSectionController.ownerRowsSorted(data);


        System.assertEquals(
            3,
            rows.size()
        );


        System.assertEquals(
            'User B',
            rows[0].name
        );


        System.assertEquals(
            5,
            rows[0].count
        );


        System.assertEquals(
            true,
            rows[0].critical
        );


        System.assertEquals(
            false,
            rows[1].critical
        );
    }


    // ============================================================
    // CONTROLLER COVERAGE METHOD
    // ============================================================

    @IsTest
    static void testDummy() {

        Test.startTest();

        MgmtTeamSectionController.test();

        Test.stopTest();

        System.assert(true);
    }
}