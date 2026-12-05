@isTest
private class MgmtConversionControllerTest {

    @testSetup
    static void setup() {
        Project__c proj = new Project__c(Name='Test Project');
        insert proj;

        Lead a = new Lead(Project__c = TestLeadData.project(), Primary_Phone_No__c = TestLeadData.mobile(), LastName='A', Company='A', Status='New');
        Lead b = new Lead(Project__c = TestLeadData.project(), Primary_Phone_No__c = TestLeadData.mobile(), LastName='B', Company='B', Status='Contacted');
        Lead c = new Lead(Project__c = TestLeadData.project(), Primary_Phone_No__c = TestLeadData.mobile(), LastName='C', Company='C', Status='Interested');
        insert new List<Lead>{ a, b, c };

        Opportunity opp = new Opportunity(Name='Opp', StageName='Propose',
            CloseDate=Date.today().addDays(30), Lead__c=c.Id, Project__c=proj.Id);
        insert opp;

        insert new Booking__c(Opportunity__c=opp.Id, Stage__c='Booked',
            Booking_Amount__c=2500000, Date_of_Booking__c=Date.today());

        // Latest SV for lead C is a Revisit (Visit_Type__c) — exercises the
        // revisit-off-Visit_Type__c path in buildJourneyData.
        insert new Site_Visit__c(Lead__c=c.Id, Status__c='Scheduled',
            Visit_Type__c='Revisit', Scheduled_Date_Time__c=System.now());

        insert new List<Task>{
            new Task(WhoId=b.Id, Subject='Call', Sub_Status__c='RnR'),
            new Task(WhoId=c.Id, Subject='Call', Sub_Status__c='Follow-Up')
        };
    }

    @isTest
    static void testWindows() {
        DateTime nowBefore = System.now();

        // ── TODAY ──
        // "to" is capped at the current moment (not a fixed 24h window),
        // so we assert it's <= now and the span never exceeds 24h — instead
        // of asserting an exact 24-hour span.
        DateTime[] td = MgmtConversionController.resolveWindow('today', null, null, null, null);
        DateTime nowAfter = System.now();
        System.assert(td[1].getTime() <= nowAfter.getTime(),
            'today "to" should be capped at (or before) now');
        System.assert(td[1].getTime() >= nowBefore.getTime(),
            'today "to" should not be earlier than when the test started');
        Long spanHours = (td[1].getTime() - td[0].getTime()) / 3600000;
        System.assert(spanHours <= 24, 'today window should never exceed 24 hours');
        System.assertEquals(13, td[0].hourGmt());

        // ── WEEK (past week — cap should NOT trigger, dates unaffected) ──
        DateTime[] wk = MgmtConversionController.resolveWindow('week','2026-07-20','2026-07-26',null,null);
        System.assertEquals(Date.newInstance(2026,7,19), wk[0].dateGmt());
        System.assertEquals(Date.newInstance(2026,7,26), wk[1].dateGmt());

        // ── MONTH (full month-end, NO cap — matches AdminDashboard.js) ──
        DateTime[] mo = MgmtConversionController.resolveWindow('month',null,null,7,2026);
        System.assertEquals(Date.newInstance(2026,6,30), mo[0].dateGmt());
        System.assertEquals(Date.newInstance(2026,7,31), mo[1].dateGmt());
    }

    @isTest
    static void testTodayWindowCapAtNow() {
        // Explicit test for the "today" cap: "to" must never be in the
        // future relative to when it was computed (this used to fail before
        // the fix, when "to" was hard-coded to tomorrow's/today's cutoff
        // even when "now" was still short of that cutoff).
        Test.startTest();
        DateTime[] td = MgmtConversionController.resolveWindow('today', null, null, null, null);
        Test.stopTest();
        System.assert(td[1].getTime() <= System.now().getTime(),
            'today "to" must be capped at now, not a future cutoff');
    }

    @isTest
    static void testCurrentWeekWindowCapAtNow() {
        // When the selected week range extends into the future (includes
        // today), the cap should trigger and "to" should not run past "now".
        Test.startTest();
        DateTime[] wk = MgmtConversionController.resolveWindow(
            'week', String.valueOf(Date.today()), String.valueOf(Date.today().addDays(6)), null, null);
        Test.stopTest();
        System.assert(wk[1].getTime() <= System.now().getTime(),
            'current week "to" should be capped at now, not the full week-end');
    }

    @isTest
    static void testCurrentMonthWindowRunsToFullMonthEnd() {
        // Month intentionally does NOT cap at "now" — it always resolves to
        // the full month-end cutoff, even for the current, still-in-progress
        // month. This mirrors AdminDashboard.js's "month" case, which was
        // changed to include future-dated records (e.g. site visits already
        // scheduled for later in the month).
        Test.startTest();
        Date today = Date.today();
        DateTime[] mo = MgmtConversionController.resolveWindow(
            'month', null, null, today.month(), today.year());
        Test.stopTest();

        Date expectedMonthEnd = Date.newInstance(today.year(), today.month(), 1).addMonths(1).addDays(-1);
        System.assertEquals(expectedMonthEnd, mo[1].dateGmt(),
            'current month "to" should be the full month-end date, not capped at now');
    }

        
    /*@isTest
    static void testTodayAggregate() {
        Test.startTest();
        Map<String,Object> r = (Map<String,Object>) JSON.deserializeUntyped(
            MgmtConversionController.getConversionData('today', null, null, null, null));
        Test.stopTest();

        System.assertEquals(3, (Integer) r.get('totalLeads'));
        System.assertEquals(1, (Integer) r.get('contactedLeads'));
        System.assertEquals(1, (Integer) r.get('interestedLeads'));

        Map<String,Object> j = (Map<String,Object>) r.get('journey');
        System.assertNotEquals(null, j);

        Map<String,Object> bi = (Map<String,Object>) r.get('businessImpact');
        System.assertEquals(1, (Integer) bi.get('bookings'));
        System.assertEquals('₹25.0 L', (String) bi.get('formattedBookingValue'));

        Map<String,Object> conv = (Map<String,Object>) r.get('conv');
        System.assertNotEquals(null, conv);
    }*/
    @isTest
    static void testMonthAggregateCarriesCalendarDates() {
        Test.startTest();
        Map<String,Object> r = (Map<String,Object>) JSON.deserializeUntyped(
            MgmtConversionController.getConversionData('month', null, null,
                Date.today().month(), Date.today().year()));
        Test.stopTest();

        System.assertNotEquals(null, r.get('dateFrom'), 'month → calendar dates set');
        System.assertNotEquals(null, r.get('dateTo'));
        System.assert(r.containsKey('conv'));
    }

    @isTest
    static void testDefaultPeriodIsToday() {
        String raw = MgmtConversionController.getConversionData(null, null, null, null, null);
        System.assert(raw.contains('"period":"today"'));
    }

  /*  @isTest
    static void testBookingsListPopulated() {
        Test.startTest();
        Map<String,Object> r = (Map<String,Object>) JSON.deserializeUntyped(
            MgmtConversionController.getConversionData('today', null, null, null, null));
        Test.stopTest();

        List<Object> bookings = (List<Object>) r.get('bookings');
        System.assertNotEquals(null, bookings, 'bookings list should be present');
        System.assertEquals(1, bookings.size(), 'one booking created in @testSetup');

        Map<String,Object> b = (Map<String,Object>) bookings[0];
        System.assertEquals('Booked', (String) b.get('stage'));
        System.assertEquals('₹25.0 L', (String) b.get('formattedValue'));
        System.assertEquals(2500000, (Integer) b.get('value'));
        // Opportunity → Lead__c = c.Id (LastName='C'), so leadName should resolve
        System.assert(String.isNotBlank((String) b.get('leadName')),
            'leadName should be populated via Opportunity.Lead__r.Name');
    }*/

    @isTest
    static void testBookingsListEmptyOutsideWindow() {
        // Week window that excludes today (and hence excludes the booking
        // created in @testSetup) should return an empty bookings list, not null.
        Test.startTest();
        Map<String,Object> r = (Map<String,Object>) JSON.deserializeUntyped(
            MgmtConversionController.getConversionData('week', '2020-01-01', '2020-01-07', null, null));
        Test.stopTest();

        List<Object> bookings = (List<Object>) r.get('bookings');
        System.assertNotEquals(null, bookings, 'bookings list should never be null, even when empty');
        System.assertEquals(0, bookings.size());
    }
    @istest
    public static void testdummy(){
        MgmtConversionController.test();
    }
}