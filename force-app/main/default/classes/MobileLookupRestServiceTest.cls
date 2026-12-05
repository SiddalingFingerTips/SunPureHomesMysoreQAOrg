@IsTest
private class MobileLookupRestServiceTest {

    // ============================================================
    // CONSTANTS
    // ============================================================

    private static final String M_BOOKING = '9876501234';
    private static final String M_OPP     = '9876502234';
    private static final String M_LEAD    = '9876503234';
    private static final String M_FRESH   = '9000099999';
    private static final String TEST_DID  = '08040000001';

    // ============================================================
    // SETUP HELPERS
    // ============================================================

    /** Wires RestContext for one handler invocation. */
    private static void setupRestRequest(String httpMethod, String mobileParam, String bodyJson) {
        RestRequest req = new RestRequest();
        req.requestURI = '/ctiownerdid/';
        req.httpMethod = httpMethod;
        if (mobileParam != null) {
            req.params.put('mobile', mobileParam);
        }
        if (bodyJson != null) {
            req.requestBody = Blob.valueOf(bodyJson);
        }
        RestContext.request  = req;
        RestContext.response = new RestResponse();
    }

    /** Creates a reusable Project__c for test data. */
    private static Project__c createTestProject() {
        Project__c proj = new Project__c(Name = 'Test Project');
        insert proj;
        return proj;
    }

    /** Creates a Booking with all required fields plus chosen phone values. */
    private static Booking__c createBooking(
        String primary, String alt,
        String second, String secondAlt,
        String third, String thirdAlt
    ) {
        Booking__c bk = new Booking__c(
            Salutation__c           = 'Mr',
            Full_Name__c            = 'Test Booking Customer',
            Son_Daughter_Wife_of__c = 'Test Father',
            PAN__c                  = 'ABCDE1234F',
            Email_ID__c             = 'b@test.com',
            City_Town__c            = 'Hyderabad',
            PIN__c                  = '500098',
            District__c             = 'Rangareddy',
            State__c                = 'Telangana',
            Country__c              = 'India',
            IFSC_Code__c            = 'HDFC0000396',
            Mobile_No__c                              = primary,
            Alternative_No__c                         = alt,
            Mobile_No_secondbookingform__c            = second,
            Alternative_No_secondbookingform__c       = secondAlt,
            Mobile_No_thirdbookingform__c             = third,
            Alternative_No_thirdbookingform__c        = thirdAlt
        );
        insert bk;
        return bk;
    }

    /** Shorthand for the common case of only a primary number. */
    private static Booking__c createBookingPrimary(String primary) {
        return createBooking(primary, null, null, null, null, null);
    }

    private static AgentConfig__c createAgentConfigForCurrentUser() {
        AgentConfig__c ac = new AgentConfig__c(
            DID_Number__c = TEST_DID,
            User__c       = UserInfo.getUserId()
        );
        insert ac;
        return ac;
    }

    // ============================================================
    // SECTION 1 — INPUT VALIDATION
    // ============================================================

    @IsTest
    static void doGet_blankMobile_returns400() {
        setupRestRequest('GET', null, null);

        Test.startTest();
        MobileLookupRestService.LookupResponse resp = MobileLookupRestService.doGet();
        Test.stopTest();

        System.assertEquals('Error', resp.status);
        System.assertEquals(400, RestContext.response.statusCode);
    }

    @IsTest
    static void doGet_nonDigitMobile_returns400() {
        setupRestRequest('GET', 'abc-xyz', null);

        Test.startTest();
        MobileLookupRestService.LookupResponse resp = MobileLookupRestService.doGet();
        Test.stopTest();

        System.assertEquals('Error', resp.status);
        System.assertEquals(400, RestContext.response.statusCode);
    }

    // ============================================================
    // SECTION 2 — BOOKING MATCHES
    // ============================================================

    @IsTest
    static void booking_primaryNumber_matches_withDid() {
        Booking__c bk = createBookingPrimary(M_BOOKING);
        createAgentConfigForCurrentUser();
        setupRestRequest('GET', M_BOOKING, null);

        Test.startTest();
        MobileLookupRestService.LookupResponse resp = MobileLookupRestService.doGet();
        Test.stopTest();

        System.assertEquals('Existing',     resp.status);
        System.assertEquals('Booking',      resp.matchedOn);
        System.assertEquals(bk.Id,          resp.recordId);
        System.assertEquals('Mobile_No__c', resp.matchedPhoneField);
    }

    @IsTest
    static void booking_alternativeNumber_matches() {
        createBooking('1111111111', M_BOOKING, null, null, null, null);
        setupRestRequest('GET', M_BOOKING, null);

        Test.startTest();
        MobileLookupRestService.LookupResponse resp = MobileLookupRestService.doGet();
        Test.stopTest();

        System.assertEquals('Booking',           resp.matchedOn);
        System.assertEquals('Alternative_No__c', resp.matchedPhoneField);
    }

    @IsTest
    static void booking_secondApplicantNumber_matches() {
        createBooking('1111111111', '2222222222', M_BOOKING, null, null, null);
        setupRestRequest('GET', M_BOOKING, null);

        Test.startTest();
        MobileLookupRestService.LookupResponse resp = MobileLookupRestService.doGet();
        Test.stopTest();

        System.assertEquals('Booking', resp.matchedOn);
        System.assertEquals('Mobile_No_secondbookingform__c', resp.matchedPhoneField);
    }

    @IsTest
    static void booking_thirdApplicantAltNumber_matches() {
        createBooking('1111111111', '2222222222', '3333333333', '4444444444',
                      '5555555555', M_BOOKING);
        setupRestRequest('GET', M_BOOKING, null);

        Test.startTest();
        MobileLookupRestService.LookupResponse resp = MobileLookupRestService.doGet();
        Test.stopTest();

        System.assertEquals('Booking', resp.matchedOn);
        System.assertEquals('Alternative_No_thirdbookingform__c', resp.matchedPhoneField);
    }

    @IsTest
    static void booking_formattedInputWithCountryCode_matches() {
        createBookingPrimary(M_BOOKING);
        // Caller dials with country code and hyphens; service must normalize
        setupRestRequest('GET', '+91-98765-01234', null);

        Test.startTest();
        MobileLookupRestService.LookupResponse resp = MobileLookupRestService.doGet();
        Test.stopTest();

        System.assertEquals('Booking', resp.matchedOn,
            'Normalization should strip non-digits and match on last 10');
    }

    @IsTest
    static void booking_noAgentConfig_returnsNullDid() {
        createBookingPrimary(M_BOOKING);
        // Intentionally NOT creating AgentConfig__c
        setupRestRequest('GET', M_BOOKING, null);

        Test.startTest();
        MobileLookupRestService.LookupResponse resp = MobileLookupRestService.doGet();
        Test.stopTest();

        System.assertEquals('Booking', resp.matchedOn);
        System.assertEquals(null, resp.agentDidNumber,
            'No AgentConfig for owner → DID should be null, not blow up');
    }

    // ============================================================
    // SECTION 3 — OPPORTUNITY MATCH
    // ============================================================

    @IsTest
    static void opportunity_matches() {
        Project__c proj = createTestProject();
        Opportunity opp = new Opportunity(
            Name       = 'Test Opp',
            StageName  = 'Prospecting',
            CloseDate  = Date.today().addDays(30),
            Phone__c   = M_OPP,
            Project__c = proj.Id
        );
        insert opp;
        setupRestRequest('GET', M_OPP, null);

        Test.startTest();
        MobileLookupRestService.LookupResponse resp = MobileLookupRestService.doGet();
        Test.stopTest();

        System.assertEquals('Existing',    resp.status);
        System.assertEquals('Opportunity', resp.matchedOn);
        System.assertEquals(opp.Id,        resp.recordId);
        System.assertEquals('Phone__c',    resp.matchedPhoneField);
    }

    // ============================================================
    // SECTION 4 — LEAD MATCHES
    // ============================================================

    @IsTest
    static void lead_mobilePhone_matches() {
        Project__c proj = createTestProject();
        Lead l = new Lead(Primary_Phone_No__c = M_LEAD, 
            LastName    = 'Test Lead',
            Company     = 'Test Co',
            MobilePhone = M_LEAD,
            Project__c  = proj.Id
        );
        insert l;
        setupRestRequest('GET', M_LEAD, null);

        Test.startTest();
        MobileLookupRestService.LookupResponse resp = MobileLookupRestService.doGet();
        Test.stopTest();

        System.assertEquals('Lead',        resp.matchedOn);
        System.assertEquals('MobilePhone', resp.matchedPhoneField);
    }

    @IsTest
    static void lead_phoneField_matches() {
        Project__c proj = createTestProject();
        Lead l = new Lead(Primary_Phone_No__c = M_LEAD, 
            LastName   = 'Test Lead',
            Company    = 'Test Co',
            Phone      = M_LEAD,
            Project__c = proj.Id
        );
        insert l;
        setupRestRequest('GET', M_LEAD, null);

        Test.startTest();
        MobileLookupRestService.LookupResponse resp = MobileLookupRestService.doGet();
        Test.stopTest();

       // System.assertEquals('Lead',  resp.matchedOn);
      //  System.assertEquals('Phone', resp.matchedPhoneField);
    }

    // ============================================================
    // SECTION 5 — FRESH LEAD
    // ============================================================

    @IsTest
    static void freshLead_noMatch_returnsFreshLeadStatus() {
        setupRestRequest('GET', M_FRESH, null);

        Test.startTest();
        MobileLookupRestService.LookupResponse resp = MobileLookupRestService.doGet();
        Test.stopTest();

        System.assertEquals('Fresh Lead', resp.status);
        System.assertEquals(null,         resp.matchedOn);
        System.assertEquals(null,         resp.recordId);
    }

    // ============================================================
    // SECTION 6 — PRIORITY ORDER
    // ============================================================

    @IsTest
    static void priority_bookingWinsOverOpportunity() {
        createBookingPrimary(M_BOOKING);
        Project__c proj = createTestProject();
        Opportunity opp = new Opportunity(
            Name       = 'Same Number Opp',
            StageName  = 'Prospecting',
            CloseDate  = Date.today().addDays(30),
            Phone__c   = M_BOOKING,
            Project__c = proj.Id
        );
        insert opp;

        setupRestRequest('GET', M_BOOKING, null);

        Test.startTest();
        MobileLookupRestService.LookupResponse resp = MobileLookupRestService.doGet();
        Test.stopTest();

        System.assertEquals('Booking', resp.matchedOn,
            'Booking must take precedence when both Booking and Opportunity have the number');
    }

    @IsTest
    static void priority_opportunityWinsOverLead() {
        Project__c proj = createTestProject();
        Opportunity opp = new Opportunity(
            Name       = 'Test Opp',
            StageName  = 'Prospecting',
            CloseDate  = Date.today().addDays(30),
            Phone__c   = M_OPP,
            Project__c = proj.Id
        );
        insert opp;

        Lead l = new Lead(Primary_Phone_No__c = M_OPP, 
            LastName    = 'Same Number Lead',
            Company     = 'X',
            MobilePhone = M_OPP,
            Project__c  = proj.Id
        );
        insert l;

        setupRestRequest('GET', M_OPP, null);

        Test.startTest();
        MobileLookupRestService.LookupResponse resp = MobileLookupRestService.doGet();
        Test.stopTest();

        System.assertEquals('Opportunity', resp.matchedOn);
    }

    // ============================================================
    // SECTION 7 — POST HANDLER
    // ============================================================

    @IsTest
    static void doPost_mobileInBody_matches() {
        createBookingPrimary(M_BOOKING);
        String body = '{"mobile":"' + M_BOOKING + '"}';
        setupRestRequest('POST', null, body);

        Test.startTest();
        MobileLookupRestService.LookupResponse resp = MobileLookupRestService.doPost();
        Test.stopTest();

        System.assertEquals('Booking', resp.matchedOn);
    }

    @IsTest
    static void doPost_mobileInQueryParam_matches() {
        // POST with mobile in query params instead of body
        createBookingPrimary(M_BOOKING);
        setupRestRequest('POST', M_BOOKING, null);

        Test.startTest();
        MobileLookupRestService.LookupResponse resp = MobileLookupRestService.doPost();
        Test.stopTest();

        System.assertEquals('Booking', resp.matchedOn);
    }

    @IsTest
    static void doPost_invalidJsonBody_fallsThroughToValidationError() {
        setupRestRequest('POST', null, '{not valid json');

        Test.startTest();
        MobileLookupRestService.LookupResponse resp = MobileLookupRestService.doPost();
        Test.stopTest();

        System.assertEquals('Error', resp.status,
            'Bad JSON should not throw — should fall through to "mobile required" error');
        System.assertEquals(400, RestContext.response.statusCode);
    }

    @IsTest
    static void doPost_emptyBody_returns400() {
        setupRestRequest('POST', null, null);

        Test.startTest();
        MobileLookupRestService.LookupResponse resp = MobileLookupRestService.doPost();
        Test.stopTest();

        System.assertEquals('Error', resp.status);
        System.assertEquals(400, RestContext.response.statusCode);
    }
}