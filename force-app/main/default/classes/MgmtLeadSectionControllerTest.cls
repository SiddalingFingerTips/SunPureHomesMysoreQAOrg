@IsTest
private class MgmtLeadSectionControllerTest {

    // ============================================================
    // TEST USER
    // ============================================================

    private static User getTestUser() {
        return [
            SELECT Id, Name
            FROM User
            WHERE Username = 'mgmt.lead.test.user@example.com'
            LIMIT 1
        ];
    }


    // ============================================================
    // TEST DATA
    // ============================================================

    @TestSetup
    static void setup() {

        // --------------------------------------------------------
        // Create a user whose name is NOT excluded by controller
        // --------------------------------------------------------

        Profile p = [
            SELECT Id
            FROM Profile
            WHERE Id = :UserInfo.getProfileId()
            LIMIT 1
        ];

        User testUser = new User(
            FirstName = 'Mgmt',
            LastName = 'LeadTest',
            Alias = 'mgttest',
            Email = 'mgmt.lead.test.user@example.com',
            Username = 'mgmt.lead.test.user@example.com',
            ProfileId = p.Id,
            TimeZoneSidKey = 'Asia/Kolkata',
            LocaleSidKey = 'en_IN',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US'
        );

        insert testUser;


        // --------------------------------------------------------
        // Create Lead data
        // --------------------------------------------------------

        List<Lead> leads = new List<Lead>();

        Lead alpha = mk(
            'Alpha',
            'New',
            'Website',
            'Mysore'
        );

        Lead beta = mk(
            'Beta',
            'Contacted',
            'Website',
            'Mysore'
        );

        Lead gamma = mk(
            'Gamma',
            'Interested',
            'Third Party Agency',
            'Bangalore'
        );

        gamma.Customer_Response__c = 'Follow-Up';


        Lead delta = mk(
            'Delta',
            'Not Interested',
            'Third Party Agency',
            null
        );

        delta.Not_Interested_Reason__c = 'Budget mismatch';
        delta.Customer_Response__c = 'Poor';


        Lead echo = mk(
            'Echo',
            'New',
            null,
            'Bangalore'
        );


        leads.add(alpha);
        leads.add(beta);
        leads.add(gamma);
        leads.add(delta);
        leads.add(echo);


        // --------------------------------------------------------
        // Run as NON-EXCLUDED user
        // --------------------------------------------------------

        System.runAs(testUser) {

            insert leads;

            // The Follow-Up response sets Contacted (flow Lead_Rating_from_Customer_Response);
            // Gamma is an Interested Lead whose last response is Follow-Up.
            update new Lead(Id = gamma.Id, Status = 'Interested');


            // ----------------------------------------------------
            // Old Lead
            // ----------------------------------------------------

            Lead oldLead = mk(
                'Zulu',
                'New',
                'Website',
                'Mysore'
            );

            insert oldLead;

            Test.setCreatedDate(
                oldLead.Id,
                System.now().addDays(-60)
            );


            // ----------------------------------------------------
            // Site Visits
            // ----------------------------------------------------

            insert new List<Site_Visit__c>{

                new Site_Visit__c(
                    Lead__c = alpha.Id,
                    Status__c = 'Rescheduled'
                ),

                new Site_Visit__c(
                    Lead__c = alpha.Id,
                    Status__c = 'Cancelled'
                ),

                new Site_Visit__c(
                    Lead__c = beta.Id,
                    Status__c = 'Scheduled'
                ),

                new Site_Visit__c(
                    Lead__c = gamma.Id,
                    Status__c = 'Completed'
                )
            };
        }
    }


    // ============================================================
    // HELPER
    // ============================================================

    private static Lead mk(
        String lname,
        String status,
        String src,
        String city
    ) {

        return new Lead(Project__c = TestLeadData.project(), Primary_Phone_No__c = TestLeadData.mobile(), 
            LastName = lname,
            Company = lname,
            Status = status,
            LeadSource = src,
            City__c = city
        );
    }


    // ============================================================
    // WINDOW TEST - TODAY
    // ============================================================

    @IsTest
    static void testWindowToday() {

        DateTime[] w =
            MgmtLeadSectionController.resolveWindow(
                'today',
                null,
                null,
                null,
                null
            );

        System.assertEquals(
            24,
            (Integer)(
                (w[1].getTime() - w[0].getTime())
                / 3600000
            ),
            'Today window should be 24 hours'
        );

        System.assertEquals(
            13,
            w[0].hourGmt(),
            'Cutoff hour should be 13 UTC'
        );

        System.assertEquals(
            13,
            w[1].hourGmt(),
            'Cutoff hour should be 13 UTC'
        );

        System.assert(
            System.now() >= w[0] &&
            System.now() <= w[1],
            'Current time should be inside today window'
        );
    }


    // ============================================================
    // WINDOW TEST - WEEK
    // ============================================================

    @IsTest
    static void testWindowWeekFromTo() {

        Date fromD = Date.newInstance(
            2026,
            7,
            20
        );

        Date toD = Date.newInstance(
            2026,
            7,
            26
        );


        DateTime[] w =
            MgmtLeadSectionController.resolveWindow(
                'week',
                '2026-07-20',
                '2026-07-26',
                null,
                null
            );


        System.assertEquals(
            fromD.addDays(-1),
            w[0].dateGmt(),
            'Week starts one day before From'
        );

        System.assertEquals(
            toD,
            w[1].dateGmt(),
            'Week ends on To'
        );

        System.assertEquals(
            13,
            w[0].hourGmt(),
            'From cutoff should be 13 UTC'
        );

        System.assertEquals(
            13,
            w[1].hourGmt(),
            'To cutoff should be 13 UTC'
        );
    }


    // ============================================================
    // WINDOW TEST - INVALID WEEK RANGE
    // ============================================================

    @IsTest
    static void testWindowWeekBadRangeSelfHeals() {

        DateTime[] w =
            MgmtLeadSectionController.resolveWindow(
                'week',
                '2026-07-20',
                '2026-07-10',
                null,
                null
            );


        System.assertEquals(
            Date.newInstance(
                2026,
                7,
                26
            ),
            w[1].dateGmt(),
            'Invalid To should self-heal to From + 6 days'
        );
    }


    // ============================================================
    // WINDOW TEST - MONTH
    // ============================================================

    @IsTest
    static void testWindowMonthSelectors() {

        DateTime[] w =
            MgmtLeadSectionController.resolveWindow(
                'month',
                null,
                null,
                7,
                2026
            );


        System.assertEquals(
            Date.newInstance(
                2026,
                6,
                30
            ),
            w[0].dateGmt(),
            'Month should start at previous month end'
        );


        System.assertEquals(
            Date.newInstance(
                2026,
                7,
                31
            ),
            w[1].dateGmt(),
            'Month should end at selected month end'
        );


        System.assertEquals(
            13,
            w[0].hourGmt()
        );


        System.assertEquals(
            13,
            w[1].hourGmt()
        );
    }


    // ============================================================
    // LEAD SECTION - TODAY
    // ============================================================

    @IsTest
    static void testTodayCountsSplitsEngagement() {

        Test.startTest();

        Map<String,Object> r =
            (Map<String,Object>)
            JSON.deserializeUntyped(
                MgmtLeadSectionController.getLeadSection(
                    'today',
                    null,
                    null,
                    null,
                    null
                )
            );

        Test.stopTest();


        // --------------------------------------------------------
        // Lead counts
        // --------------------------------------------------------

        System.assertEquals(
            5,
            (Integer)r.get('totalLeads'),
            'Five current-window Leads should be returned'
        );


        System.assertEquals(
            2,
            (Integer)r.get('newLeads'),
            'Alpha + Echo'
        );


        System.assertEquals(
            1,
            (Integer)r.get('contacted'),
            'Beta'
        );


        System.assertEquals(
            1,
            (Integer)r.get('interested'),
            'Gamma'
        );


        System.assertEquals(
            1,
            (Integer)r.get('notInterested'),
            'Delta'
        );


        // --------------------------------------------------------
        // Site Visit
        // --------------------------------------------------------

        System.assertEquals(
            2,
            (Integer)r.get('svScheduled'),
            'Alpha Rescheduled + Beta Scheduled'
        );


        System.assertEquals(
            1,
            (Integer)r.get('svDone'),
            'Gamma Completed'
        );


        // --------------------------------------------------------
        // Customer Response
        // --------------------------------------------------------

        System.assertEquals(
            0,
            (Integer)r.get('rnr'),
            'No RnR'
        );


        System.assertEquals(
            1,
            (Integer)r.get('followUp'),
            'Gamma Follow-Up'
        );


        System.assertEquals(
            1,
            (Integer)r.get('poor'),
            'Delta Poor'
        );


        // --------------------------------------------------------
        // Status split
        // --------------------------------------------------------

        Integer sum = 0;

        for (Object o :
             (List<Object>)r.get('statusSplit')) {

            Map<String,Object> row =
                (Map<String,Object>)o;

            sum += (Integer)row.get('count');
        }


        System.assertEquals(
            5,
            sum,
            'Status split should equal total leads'
        );
    }


    // ============================================================
    // DEFAULT PERIOD
    // ============================================================

    @IsTest
    static void testDefaultPeriodIsToday() {

        String raw =
            MgmtLeadSectionController.getLeadSection(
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
    // MONTH TEST
    // ============================================================

    @IsTest
    static void testMonthExcludesBackdatedLead() {

        Date today =
            System.now().dateGmt();


        Map<String,Object> r =
            (Map<String,Object>)
            JSON.deserializeUntyped(
                MgmtLeadSectionController.getLeadSection(
                    'month',
                    null,
                    null,
                    today.month(),
                    today.year()
                )
            );


        System.assertEquals(
            5,
            (Integer)r.get('totalLeads'),
            'Old Zulu Lead should be excluded'
        );
    }


    // ============================================================
    // LEAD DRILL - ALL
    // ============================================================

    @IsTest
    static void testLeadDrillAll() {

        Test.startTest();

        Map<String,Object> r =
            (Map<String,Object>)
            JSON.deserializeUntyped(
                MgmtLeadSectionController.getLeadDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'all',
                    null
                )
            );

        Test.stopTest();


        List<Object> rows =
            (List<Object>)r.get('rows');


        System.assertEquals(
            5,
            rows.size(),
            'All five current Leads should be returned'
        );
    }


    // ============================================================
    // LEAD DRILL - STATUS
    // ============================================================

    @IsTest
    static void testLeadDrillStatus() {

        Map<String,Object> r =
            (Map<String,Object>)
            JSON.deserializeUntyped(
                MgmtLeadSectionController.getLeadDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'status',
                    'New'
                )
            );


        List<Object> rows =
            (List<Object>)r.get('rows');


        System.assertEquals(
            2,
            rows.size(),
            'Alpha + Echo are New'
        );
    }


    // ============================================================
    // LEAD DRILL - SOURCE UNKNOWN
    // ============================================================

    @IsTest
    static void testLeadDrillSourceUnknown() {

        Map<String,Object> r =
            (Map<String,Object>)
            JSON.deserializeUntyped(
                MgmtLeadSectionController.getLeadDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'source',
                    'Unknown'
                )
            );


        List<Object> rows =
            (List<Object>)r.get('rows');


        System.assertEquals(
            1,
            rows.size(),
            'Echo has blank LeadSource'
        );


        Map<String,Object> row =
            (Map<String,Object>)rows[0];


        System.assertEquals(
            'Unknown',
            row.get('source'),
            'Blank LeadSource should return Unknown'
        );
    }


    // ============================================================
    // LEAD DRILL - CITY
    // ============================================================

    @IsTest
    static void testLeadDrillCity() {

        Map<String,Object> r =
            (Map<String,Object>)
            JSON.deserializeUntyped(
                MgmtLeadSectionController.getLeadDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'city',
                    'Bangalore'
                )
            );


        List<Object> rows =
            (List<Object>)r.get('rows');


        System.assertEquals(
            2,
            rows.size(),
            'Gamma + Echo are Bangalore'
        );
    }


    // ============================================================
    // LEAD DRILL - CUSTOMER RESPONSE
    // ============================================================

    @IsTest
    static void testLeadDrillCustomerResponseDefaultsToDash() {

        Map<String,Object> r =
            (Map<String,Object>)
            JSON.deserializeUntyped(
                MgmtLeadSectionController.getLeadDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'status',
                    'New'
                )
            );


        List<Object> rows =
            (List<Object>)r.get('rows');


        System.assert(
            !rows.isEmpty(),
            'New Leads should be returned'
        );


        for (Object o : rows) {

            Map<String,Object> row =
                (Map<String,Object>)o;


            System.assertEquals(
                '—',
                row.get('customerResponse'),
                'Blank Customer Response should display —'
            );
        }
    }


    // ============================================================
    // ENGAGEMENT DRILL - FOLLOW UP
    // ============================================================

    @IsTest
    static void testEngagementDrillFollowUp() {

        Map<String,Object> r =
            (Map<String,Object>)
            JSON.deserializeUntyped(
                MgmtLeadSectionController.getEngagementDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'followUp'
                )
            );


        List<Object> rows =
            (List<Object>)r.get('rows');


        System.assertEquals(
            1,
            rows.size(),
            'Gamma should be Follow-Up'
        );


        Map<String,Object> row =
            (Map<String,Object>)rows[0];


        System.assertEquals(
            'Gamma',
            row.get('name')
        );


        System.assertEquals(
            'Interested',
            row.get('status')
        );


        System.assertEquals(
            'Follow-Up',
            row.get('customerResponse')
        );
    }


    // ============================================================
    // ENGAGEMENT DRILL - POOR
    // ============================================================

    @IsTest
    static void testEngagementDrillPoor() {

        Map<String,Object> r =
            (Map<String,Object>)
            JSON.deserializeUntyped(
                MgmtLeadSectionController.getEngagementDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'poor'
                )
            );


        List<Object> rows =
            (List<Object>)r.get('rows');


        System.assertEquals(
            1,
            rows.size(),
            'Delta should be Poor'
        );


        Map<String,Object> row =
            (Map<String,Object>)rows[0];


        System.assertEquals(
            'Delta',
            row.get('name')
        );


        System.assertEquals(
            'Poor',
            row.get('customerResponse')
        );
    }


    // ============================================================
    // ENGAGEMENT DRILL - RNR
    // ============================================================

    @IsTest
    static void testEngagementDrillRnrIsEmpty() {

        Map<String,Object> r =
            (Map<String,Object>)
            JSON.deserializeUntyped(
                MgmtLeadSectionController.getEngagementDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'rnr'
                )
            );


        List<Object> rows =
            (List<Object>)r.get('rows');


        System.assertEquals(
            0,
            rows.size(),
            'No RnR Lead exists'
        );
    }


    // ============================================================
    // ENGAGEMENT DRILL - SV SCHEDULED
    // ============================================================

    @IsTest
    static void testEngagementDrillSvScheduled() {

        Map<String,Object> r =
            (Map<String,Object>)
            JSON.deserializeUntyped(
                MgmtLeadSectionController.getEngagementDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'svScheduled'
                )
            );


        List<Object> rows =
            (List<Object>)r.get('rows');


        System.assertEquals(
            2,
            rows.size(),
            'Alpha Rescheduled + Beta Scheduled'
        );
    }


    // ============================================================
    // ENGAGEMENT DRILL - SV DONE
    // ============================================================

    @IsTest
    static void testEngagementDrillSvDone() {

        Map<String,Object> r =
            (Map<String,Object>)
            JSON.deserializeUntyped(
                MgmtLeadSectionController.getEngagementDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'svDone'
                )
            );


        List<Object> rows =
            (List<Object>)r.get('rows');


        System.assertEquals(
            1,
            rows.size(),
            'Gamma has Completed Site Visit'
        );


        Map<String,Object> row =
            (Map<String,Object>)rows[0];


        System.assertEquals(
            'Gamma',
            row.get('name')
        );


        System.assertEquals(
            'Interested',
            row.get('status')
        );
    }


    // ============================================================
    // SITE VISIT DRILL - SCHEDULED
    // ============================================================

    @IsTest
    static void testSiteVisitDrillScheduled() {

        Map<String,Object> r =
            (Map<String,Object>)
            JSON.deserializeUntyped(
                MgmtLeadSectionController.getSiteVisitDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'svScheduled',
                    null,
                    null
                )
            );


        List<Object> rows =
            (List<Object>)r.get('rows');


        System.assertEquals(
            2,
            rows.size(),
            'Alpha + Beta scheduled/rescheduled'
        );


        for (Object o : rows) {

            Map<String,Object> row =
                (Map<String,Object>)o;


            String status =
                (String)row.get('status');


            System.assert(
                status == 'Scheduled' ||
                status == 'Rescheduled',
                'Status should be Site Visit status'
            );


            System.assert(
                row.get('svId') != null,
                'Site Visit Id should be returned'
            );
        }
    }


    // ============================================================
    // SITE VISIT DRILL - DONE
    // ============================================================

    @IsTest
    static void testSiteVisitDrillDone() {

        Map<String,Object> r =
            (Map<String,Object>)
            JSON.deserializeUntyped(
                MgmtLeadSectionController.getSiteVisitDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'svDone',
                    null,
                    null
                )
            );


        List<Object> rows =
            (List<Object>)r.get('rows');


        System.assertEquals(
            1,
            rows.size(),
            'Gamma has Completed Site Visit'
        );


        Map<String,Object> row =
            (Map<String,Object>)rows[0];


        System.assertEquals(
            'Gamma',
            row.get('name')
        );


        System.assertEquals(
            'Completed',
            row.get('status')
        );


        System.assert(
            row.get('svId') != null,
            'Site Visit Id should be returned'
        );
    }


    // ============================================================
    // SITE VISIT DRILL - CANCELLED
    // ============================================================

    @IsTest
    static void testSiteVisitDrillCancelled() {

        Map<String,Object> r =
            (Map<String,Object>)
            JSON.deserializeUntyped(
                MgmtLeadSectionController.getSiteVisitDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'cancelled',
                    null,
                    null
                )
            );


        List<Object> rows =
            (List<Object>)r.get('rows');


        System.assertEquals(
            1,
            rows.size(),
            'Alpha has one Cancelled Site Visit'
        );


        Map<String,Object> row =
            (Map<String,Object>)rows[0];


        System.assertEquals(
            'Alpha',
            row.get('name')
        );


        System.assertEquals(
            'Cancelled',
            row.get('status')
        );
    }


    // ============================================================
    // SITE VISIT DRILL - UNKNOWN FILTER
    // ============================================================

    @IsTest
    static void testSiteVisitDrillUnknownFilter() {

        Map<String,Object> r =
            (Map<String,Object>)
            JSON.deserializeUntyped(
                MgmtLeadSectionController.getSiteVisitDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'bogus',
                    null,
                    null
                )
            );


        List<Object> rows =
            (List<Object>)r.get('rows');


        // Controller defaults unknown filter to Completed
        System.assertEquals(
            1,
            rows.size(),
            'Unknown filter should default to Completed'
        );


        Map<String,Object> row =
            (Map<String,Object>)rows[0];


        System.assertEquals(
            'Completed',
            row.get('status')
        );
    }


    // ============================================================
    // SITE VISIT DRILL - OWNER FILTER
    // ============================================================

    @IsTest
    static void testSiteVisitDrillOwnerFilter() {

        User u = getTestUser();


        Map<String,Object> r =
            (Map<String,Object>)
            JSON.deserializeUntyped(
                MgmtLeadSectionController.getSiteVisitDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'svScheduled',
                    u.Name,
                    'sv'
                )
            );


        List<Object> rows =
            (List<Object>)r.get('rows');


        System.assertEquals(
            2,
            rows.size(),
            'Test user owns both scheduled Site Visits'
        );
    }


    // ============================================================
    // SITE VISIT DRILL - LEAD OWNER FILTER
    // ============================================================

    @IsTest
    static void testSiteVisitDrillLeadOwnerFilter() {

        User u = getTestUser();


        Map<String,Object> r =
            (Map<String,Object>)
            JSON.deserializeUntyped(
                MgmtLeadSectionController.getSiteVisitDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'svScheduled',
                    u.Name,
                    'lead'
                )
            );


        List<Object> rows =
            (List<Object>)r.get('rows');


        System.assertEquals(
            2,
            rows.size(),
            'Lead owner filter should return Alpha + Beta'
        );
    }


    // ============================================================
    // SITE VISIT DRILL - UNKNOWN OWNER
    // ============================================================

    @IsTest
    static void testSiteVisitDrillUnknownOwnerReturnsEmpty() {

        Map<String,Object> r =
            (Map<String,Object>)
            JSON.deserializeUntyped(
                MgmtLeadSectionController.getSiteVisitDrill(
                    'today',
                    null,
                    null,
                    null,
                    null,
                    'svScheduled',
                    'Some Unknown Owner',
                    'sv'
                )
            );


        List<Object> rows =
            (List<Object>)r.get('rows');


        System.assertEquals(
            0,
            rows.size(),
            'Unknown owner should return no records'
        );
    }
}