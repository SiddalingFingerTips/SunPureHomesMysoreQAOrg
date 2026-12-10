@isTest
private class WebhookLeadWebsiteRestServiceTest {

    private static final String VALID_KEY   = 'unit-test-plain-key';
    private static final String INVALID_KEY = 'wrong-key';

    @TestSetup
    static void makeData() {
        insert new Project__c(Name = 'Curve');
    }

    // Points the service's key check at a hash we control, so the authorised
    // path is reachable without knowing the production plain key.
    private static void authorise() {
        WebhookLeadWebsiteRestService.expectedKeyHash = EncodingUtil.convertToHex(
            Crypto.generateDigest('SHA-256', Blob.valueOf(VALID_KEY))
        );
    }

    private static void buildRequest(String body, String apiKey) {
        RestRequest req = new RestRequest();
        req.requestURI = '/services/apexrest/lead/website';
        req.httpMethod = 'POST';
        if (apiKey != null) {
            req.addHeader('x-api-key', apiKey);
        }
        if (body != null) {
            req.requestBody = Blob.valueOf(body);
        }
        RestContext.request  = req;
        RestContext.response = new RestResponse();
    }

    @isTest
    static void testFullPayloadWithMatchingProject() {
        authorise();
        String body = JSON.serialize(new Map<String, Object>{
            'name'                => 'John Doe',
            'mobileNo'            => ' +91 9876543210 ',
            'email'               => ' john@example.com ',
            'projectName'         => ' Curve ',
            'message'             => 'Please call me regarding 2BHK availability',
            'intent'              => 'Project queries',
            'timelineToBuy'       => 'Immediately',
            'budget'              => 'Below 50 lakh',
            'city'                => 'Mysore',
            'lookingFor'          => 'Investment',
            'preferredTimeToCall' => 'Morning',
            'source'              => 'Google'
        });
        buildRequest(body, VALID_KEY);

        Test.startTest();
        WebhookLeadWebsiteRestService.LeadResponse resp =
            WebhookLeadWebsiteRestService.createLead();
        Test.stopTest();

        System.assertEquals(true, resp.success, 'Should succeed');
        System.assertNotEquals(null, resp.leadId, 'Lead Id expected');
        System.assertEquals(201, RestContext.response.statusCode, 'Expected 201');

        Lead ld = [
            SELECT FirstName, LastName, Company, Phone, Email, Description,
                   Project__c, Project_Name__c, LeadSource, Lead_Sub_Source__c,
                   Status, Timeline_to_Buy__c, Price_Range__c, City__c,
                   Interested_In__c, Preferred_time_call__c, Purpose_of_Purchase__c, Budget_Ranges__c
            FROM Lead WHERE Id = :resp.leadId
        ];
        System.assertEquals('Investment', ld.Purpose_of_Purchase__c, 'lookingFor -> Purpose of Purchase');
        System.assertNotEquals('Investment', ld.Interested_In__c, 'Purpose value not put in Interested In');
        System.assertEquals('Below 50 lakh', ld.Price_Range__c, 'Budget text kept');
        System.assertNotEquals(null, ld.Budget_Ranges__c, 'Budget -> Budget Range');
        System.assertEquals('John', ld.FirstName, 'First name from split');
        System.assertEquals('Doe',  ld.LastName,  'Last name from split');
        System.assertEquals('Doe',  ld.Company,   'Company mirrors last name');
        System.assertEquals('+91 9876543210', ld.Phone, 'Phone trimmed');
        System.assertEquals('john@example.com', ld.Email, 'Email trimmed');
        System.assertEquals('Website', ld.LeadSource, 'LeadSource hardcoded');
        System.assertEquals('Google Ads',  ld.Lead_Sub_Source__c, 'Sub source from payload');
        System.assertEquals('New',     ld.Status, 'Status hardcoded');
        System.assertEquals('Curve',   ld.Project_Name__c, 'Resolved project name');
        System.assertNotEquals(null,   ld.Project__c, 'Project lookup resolved');
        System.assert(ld.Description.contains('2BHK availability'), 'Message in description');
        System.assert(ld.Description.contains('Intent: Project queries'), 'Intent in description');
    }

    @isTest
    static void testProjectNameNotFoundLeavesLookupNull() {
        authorise();
        String body = JSON.serialize(new Map<String, Object>{
            'name'        => 'Jane Smith',
            'mobileNo'    => '9876500000',
            'projectName' => 'Nonexistent Tower'
        });
        buildRequest(body, VALID_KEY);

        Test.startTest();
        WebhookLeadWebsiteRestService.LeadResponse resp =
            WebhookLeadWebsiteRestService.createLead();
        Test.stopTest();

        System.assertEquals(true, resp.success, 'Should still create the lead');
        Lead ld = [SELECT Project__c, Project_Name__c FROM Lead WHERE Id = :resp.leadId];
        System.assertEquals(null, ld.Project__c, 'Lookup must stay null');
        System.assertEquals('Nonexistent Tower', ld.Project_Name__c, 'Raw name retained');
    }

    @isTest
    static void testSingleTokenNameGoesToLastName() {
        authorise();
        String body = JSON.serialize(new Map<String, Object>{
            'name'     => 'Nishanth',
            'mobileNo' => '917397633654'
        });
        buildRequest(body, VALID_KEY);

        Test.startTest();
        WebhookLeadWebsiteRestService.LeadResponse resp =
            WebhookLeadWebsiteRestService.createLead();
        Test.stopTest();

        System.assertEquals(true, resp.success, 'Should succeed');
        Lead ld = [SELECT FirstName, LastName, Email, Description,
                          Project_Name__c FROM Lead WHERE Id = :resp.leadId];
        System.assertEquals(null, ld.FirstName, 'No first name when no space');
        System.assertEquals('Nishanth', ld.LastName, 'Whole string to LastName');
        System.assertEquals(null, ld.Email, 'Email omitted');
        System.assertEquals(null, ld.Description, 'No description parts supplied');
        System.assertEquals(null, ld.Project_Name__c, 'No project supplied');
    }

    @isTest
    static void testLeadingSpaceNameNotSplit() {
        authorise();
        // indexOf(' ') == 0 after trim is impossible, but a name whose only space
        // is at position 0 pre-trim confirms the spaceIdx > 0 guard.
        String body = JSON.serialize(new Map<String, Object>{
            'name'     => '  Ravi  ',
            'mobileNo' => '9000000001'
        });
        buildRequest(body, VALID_KEY);

        Test.startTest();
        WebhookLeadWebsiteRestService.createLead();
        Test.stopTest();

        Lead ld = [SELECT FirstName, LastName FROM Lead LIMIT 1];
        System.assertEquals(null, ld.FirstName, 'No split expected');
        System.assertEquals('Ravi', ld.LastName, 'Trimmed single token');
    }

    @isTest
    static void testInvalidApiKeyReturns401AndLogs() {
        authorise();
        buildRequest('{"name":"X","mobileNo":"1"}', INVALID_KEY);

        Test.startTest();
        WebhookLeadWebsiteRestService.LeadResponse resp =
            WebhookLeadWebsiteRestService.createLead();
        Test.stopTest();

        System.assertEquals(false, resp.success, 'Must be rejected');
        System.assertEquals(401, RestContext.response.statusCode, 'Expected 401');
        System.assertEquals(0, [SELECT COUNT() FROM Lead], 'No lead on auth failure');
        System.assertEquals(1, [SELECT COUNT() FROM Integration_Log__c
                                WHERE Status_Code__c = '401' WITH SYSTEM_MODE], 'Failure logged');
    }

    @isTest
    static void testMissingApiKeyHeaderReturns401() {
        authorise();
        buildRequest('{"name":"X","mobileNo":"1"}', null);

        Test.startTest();
        WebhookLeadWebsiteRestService.LeadResponse resp =
            WebhookLeadWebsiteRestService.createLead();
        Test.stopTest();

        System.assertEquals(false, resp.success, 'Blank key rejected');
        System.assertEquals(401, RestContext.response.statusCode, 'Expected 401');
    }

    @isTest
    static void testEmptyBodyReturns400() {
        authorise();
        buildRequest(null, VALID_KEY);

        Test.startTest();
        WebhookLeadWebsiteRestService.LeadResponse resp =
            WebhookLeadWebsiteRestService.createLead();
        Test.stopTest();

        System.assertEquals(false, resp.success, 'Empty body rejected');
        System.assertEquals(400, RestContext.response.statusCode, 'Expected 400');
        System.assertEquals('Empty request body', resp.message, 'Message match');
    }

    @isTest
    static void testMalformedJsonReturns400() {
        authorise();
        buildRequest('{"name":"John", this is not json}', VALID_KEY);

        Test.startTest();
        WebhookLeadWebsiteRestService.LeadResponse resp =
            WebhookLeadWebsiteRestService.createLead();
        Test.stopTest();

        System.assertEquals(false, resp.success, 'Bad JSON rejected');
        System.assertEquals(400, RestContext.response.statusCode, 'Expected 400');
        System.assert(resp.message.startsWith('Invalid JSON'), 'Parse error surfaced');
        System.assertEquals(1, [SELECT COUNT() FROM Integration_Log__c], 'Parse failure logged');
    }

    @isTest
    static void testMissingNameReturns400() {
        authorise();
        buildRequest('{"mobileNo":"9876543210"}', VALID_KEY);

        Test.startTest();
        WebhookLeadWebsiteRestService.LeadResponse resp =
            WebhookLeadWebsiteRestService.createLead();
        Test.stopTest();

        System.assertEquals(false, resp.success, 'Name required');
        System.assertEquals(400, RestContext.response.statusCode, 'Expected 400');
        System.assertEquals('name is required', resp.message, 'Message match');
    }

    @isTest
    static void testMissingMobileReturns400() {
        authorise();
        buildRequest('{"name":"John Doe"}', VALID_KEY);

        Test.startTest();
        WebhookLeadWebsiteRestService.LeadResponse resp =
            WebhookLeadWebsiteRestService.createLead();
        Test.stopTest();

        System.assertEquals(false, resp.success, 'Mobile required');
        System.assertEquals(400, RestContext.response.statusCode, 'Expected 400');
        System.assertEquals('mobileNo is required', resp.message, 'Message match');
    }

    @isTest
    static void testDmlFailureReturns500AndLogs() {
        authorise();
        // Lead.LastName caps at 80 chars; a longer single token forces
        // STRING_TOO_LONG, exercising the outer catch and the 500 path.
        String longName = 'A'.repeat(120);
        buildRequest(JSON.serialize(new Map<String, Object>{
            'name'     => longName,
            'mobileNo' => '9876543210'
        }), VALID_KEY);

        Test.startTest();
        WebhookLeadWebsiteRestService.LeadResponse resp =
            WebhookLeadWebsiteRestService.createLead();
        Test.stopTest();

        System.assertEquals(false, resp.success, 'DML must fail');
        System.assertEquals(500, RestContext.response.statusCode, 'Expected 500');
        System.assert(resp.message.startsWith('Error:'), 'Error prefix present');
        System.assertEquals(0, [SELECT COUNT() FROM Lead], 'No lead persisted');

        Integration_Log__c log = [
            SELECT Apex_Class__c, Status_Code__c, Error_Message__c, JSON__c
            FROM Integration_Log__c WITH SYSTEM_MODE LIMIT 1
        ];
        System.assertEquals('LeadIntakeService.website', log.Apex_Class__c, 'Class logged');
        System.assertEquals('500', log.Status_Code__c, 'Status logged');
        System.assert(log.Error_Message__c.contains('Type:'), 'Structured error message');
        System.assertNotEquals(null, log.JSON__c, 'Request body captured');
    }
}