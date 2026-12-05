@isTest
private class WebhookLeadaajneethRestServiceTest {

    private static final String VALID_KEY = 'aajneeti';

    // ---------- helpers ----------

    private static void setRequest(String jsonBody, String apiKey) {
        // Key check against a hash we control, independent of the org's label value.
        WebhookLeadaajneethRestService.expectedKeyHash = EncodingUtil.convertToHex(
            Crypto.generateDigest('SHA-256', Blob.valueOf(VALID_KEY))
        );
        RestRequest req = new RestRequest();
        req.requestURI = '/services/apexrest/lead/aajneeth';
        req.httpMethod = 'POST';
        if (apiKey != null) {
            req.headers.put('x-api-key', apiKey);
        }
        if (jsonBody != null) {
            req.requestBody = Blob.valueOf(jsonBody);
        }
        RestContext.request  = req;
        RestContext.response = new RestResponse();
    }

    private static String buildBody(String name, String mobile, String email,
                                    String city, String prefs, String projectName) {
        Map<String, Object> m = new Map<String, Object>{
            'name'        => name,
            'mobileNo'    => mobile,
            'email'       => email,
            'city'        => city,
            'preferences' => prefs,
            'projectName' => projectName
        };
        return JSON.serialize(m);
    }

    // ---------- tests ----------

    @isTest
    static void testMissingApiKey() {
        setRequest(buildBody('Rohan', '9513339727', null, null, null, null), null);

        Test.startTest();
        WebhookLeadaajneethRestService.LeadResponse resp =
            WebhookLeadaajneethRestService.createLead();
        Test.stopTest();

        System.assertEquals(false, resp.success);
        System.assertEquals(401, RestContext.response.statusCode);
        System.assert(resp.message.contains('Unauthorized'));
    }

    @isTest
    static void testInvalidApiKey() {
        setRequest(buildBody('Rohan', '9513339727', null, null, null, null), 'wrong-key');

        Test.startTest();
        WebhookLeadaajneethRestService.LeadResponse resp =
            WebhookLeadaajneethRestService.createLead();
        Test.stopTest();

        System.assertEquals(false, resp.success);
        System.assertEquals(401, RestContext.response.statusCode);
    }

    @isTest
    static void testEmptyBody() {
        setRequest(null, VALID_KEY);

        Test.startTest();
        WebhookLeadaajneethRestService.LeadResponse resp =
            WebhookLeadaajneethRestService.createLead();
        Test.stopTest();

        System.assertEquals(false, resp.success);
        System.assertEquals(400, RestContext.response.statusCode);
        System.assert(resp.message.contains('Empty request body'));
    }

    @isTest
    static void testMissingName() {
        setRequest(buildBody(null, '9513339727', null, null, null, null), VALID_KEY);

        Test.startTest();
        WebhookLeadaajneethRestService.LeadResponse resp =
            WebhookLeadaajneethRestService.createLead();
        Test.stopTest();

        System.assertEquals(false, resp.success);
        System.assertEquals(400, RestContext.response.statusCode);
        System.assert(resp.message.contains('name is required'));
    }

    @isTest
    static void testMissingMobile() {
        setRequest(buildBody('Rohan', null, null, null, null, null), VALID_KEY);

        Test.startTest();
        WebhookLeadaajneethRestService.LeadResponse resp =
            WebhookLeadaajneethRestService.createLead();
        Test.stopTest();

        System.assertEquals(false, resp.success);
        System.assertEquals(400, RestContext.response.statusCode);
        System.assert(resp.message.contains('mobileNo is required'));
    }

    @isTest
    static void testCreateLeadWithProjectMatch() {
        Project__c proj = new Project__c(Name = 'RARE EARTH TEST');
        insert proj;

        setRequest(buildBody('Risabh Kumar', '8513339727', 'risabh@example.com',
                             'Mysore', '3BHK Villa, East Facing', 'RARE EARTH TEST'),
                   VALID_KEY);

        Test.startTest();
        WebhookLeadaajneethRestService.LeadResponse resp =
            WebhookLeadaajneethRestService.createLead();
        Test.stopTest();

        System.assertEquals(true, resp.success, 'Message: ' + resp.message);
        System.assertEquals(201, RestContext.response.statusCode);
        System.assertNotEquals(null, resp.leadId);

        Lead ld = [SELECT FirstName, LastName, Phone, Email, City__c,
                          Interested_to_buy_property_in_Mysore__c,
                          Project__c, Project_Name__c,
                          Company, LeadSource, Lead_Sub_Source__c, Status
                   FROM Lead WHERE Id = :resp.leadId];

        System.assertEquals('Risabh', ld.FirstName);
        System.assertEquals('Kumar', ld.LastName);
        System.assertEquals('8513339727', ld.Phone);
        System.assertEquals('risabh@example.com', ld.Email);
        System.assertEquals('Mysore', ld.City__c);
        System.assertEquals('3BHK Villa, East Facing',
                            ld.Interested_to_buy_property_in_Mysore__c);
        System.assertEquals(proj.Id, ld.Project__c);
        System.assertEquals('RARE EARTH TEST', ld.Project_Name__c);
        System.assertEquals('Kumar', ld.Company);
        System.assertEquals('Third Party Agency', ld.LeadSource);
        System.assertEquals('Aajneeti', ld.Lead_Sub_Source__c);
        System.assertEquals('New', ld.Status);
    }

    @isTest
    static void testCreateLeadProjectNotFound() {
        setRequest(buildBody('Rohan', '9513339727', null, null, null,
                             'NON EXISTENT PROJECT'),
                   VALID_KEY);

        Test.startTest();
        WebhookLeadaajneethRestService.LeadResponse resp =
            WebhookLeadaajneethRestService.createLead();
        Test.stopTest();

        System.assertEquals(true, resp.success, 'Message: ' + resp.message);
        System.assertEquals(201, RestContext.response.statusCode);

        Lead ld = [SELECT Project__c, Project_Name__c, FirstName, LastName
                   FROM Lead WHERE Id = :resp.leadId];
        System.assertEquals(null, ld.Project__c, 'Lookup must stay empty');
        System.assertEquals('NON EXISTENT PROJECT', ld.Project_Name__c,
                            'Raw text must be preserved');
        System.assertEquals(null, ld.FirstName, 'Single-word name has no first name');
        System.assertEquals('Rohan', ld.LastName);
    }

    @isTest
    static void testSingleWordNameNoProject() {
        setRequest(buildBody('Rohan', '9513339727', 'rohan@example.com',
                             'Mysore', 'Villa', null),
                   VALID_KEY);

        Test.startTest();
        WebhookLeadaajneethRestService.LeadResponse resp =
            WebhookLeadaajneethRestService.createLead();
        Test.stopTest();

        System.assertEquals(true, resp.success, 'Message: ' + resp.message);

        Lead ld = [SELECT Project__c, Project_Name__c,
                          Interested_to_buy_property_in_Mysore__c
                   FROM Lead WHERE Id = :resp.leadId];
        System.assertEquals(null, ld.Project__c);
        System.assertEquals(null, ld.Project_Name__c);
        System.assertEquals('Villa', ld.Interested_to_buy_property_in_Mysore__c);
    }

   @isTest
static void testMalformedJson() {
    setRequest('{not valid json', VALID_KEY);

    Test.startTest();
    WebhookLeadaajneethRestService.LeadResponse resp =
        WebhookLeadaajneethRestService.createLead();
    Test.stopTest();

    System.assertEquals(false, resp.success);
    System.assertEquals(400, RestContext.response.statusCode);
    System.assert(resp.message.startsWith('Invalid JSON'));

    // Verify the failure was logged with the raw payload
    List<Integration_Log__c> logs = [
        SELECT JSON__c, Status_Code__c, Apex_Class__c
        FROM Integration_Log__c
        WITH SYSTEM_MODE
    ];
    System.assertEquals(1, logs.size(), 'One integration log expected');
    System.assertEquals('{not valid json', logs[0].JSON__c);
    System.assertEquals('400', logs[0].Status_Code__c);
    System.assertEquals('LeadIntakeService.aajNeeti', logs[0].Apex_Class__c);
}
}