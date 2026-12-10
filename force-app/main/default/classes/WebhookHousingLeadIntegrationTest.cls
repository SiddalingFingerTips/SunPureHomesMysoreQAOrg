@IsTest
private class WebhookHousingLeadIntegrationTest {

    private static String invokeEndpoint(String jsonBody) {
        RestRequest req = new RestRequest();
        req.requestURI  = '/services/apexrest/housingleads';
        req.httpMethod  = 'POST';
        req.requestBody = Blob.valueOf(jsonBody);

        RestResponse res = new RestResponse();
        RestContext.request  = req;
        RestContext.response = res;

        return WebhookHousingLeadIntegration.createLead();
    }

    private static Map<String, Object> parseResponse(String body) {
        return (Map<String, Object>) JSON.deserializeUntyped(body);
    }

    // Full payload with matching project
    @IsTest
    static void testCreateLead_Success_WithProjectMatch() {
        Project__c proj = new Project__c(Name = 'Skyline Towers');
        insert proj;

        String body = JSON.serialize(new Map<String, Object>{
            'FirstName'             => 'Rahul',
            'LastName'              => 'Sharma',
            'Email'                 => 'rahul@example.com',
            'Phone__c'              => '9876543210',
            'LeadSource'            => 'Housing Premium',
            'Interested_Project__c' => 'Skyline Towers'
        });

        Test.startTest();
        String response = invokeEndpoint(body);
        Test.stopTest();

        System.assertEquals(200, RestContext.response.statusCode);
        Map<String, Object> resp = parseResponse(response);
        System.assertEquals('success', resp.get('status'));
        System.assertNotEquals(null, resp.get('leadId'));

        Lead created = [
            SELECT FirstName, LastName, Email, Phone, LeadSource, Company,
                   Lead_Sub_Source__c, Other_Sub_Source__c, Status, Round_Robin__c, Project__c
            FROM Lead WHERE Id = :(Id) resp.get('leadId')
        ];
        System.assertEquals(null,                created.FirstName);
        System.assertEquals('Rahul Sharma',      created.LastName);
        System.assertEquals('rahul@example.com', created.Email);
        System.assertEquals('9876543210',        created.Phone);
        System.assertEquals('Property Portal',   created.LeadSource);
        System.assertEquals('Housing Lead',      created.Company);
        System.assertEquals('Housing',           created.Lead_Sub_Source__c, 'Housing channel Sub Source');
        System.assertEquals('Housing Premium',   created.Other_Sub_Source__c, 'vendor value kept');
        System.assertEquals('New',               created.Status);
        System.assertEquals(true,                created.Round_Robin__c);
        System.assertEquals(proj.Id,             created.Project__c);

        // No errors from the Housing channel (Round Robin may log its own notices)
        System.assertEquals(0, [SELECT COUNT() FROM Integration_Log__c WHERE Apex_Class__c LIKE 'LeadIntakeService%']);
    }

    // FirstName only
    @IsTest
    static void testCreateLead_Success_FirstNameOnly() {
        String body = JSON.serialize(new Map<String, Object>{
            'FirstName' => 'Priya',
            'Phone__c'  => '9123456789'
        });

        Test.startTest();
        String response = invokeEndpoint(body);
        Test.stopTest();

        System.assertEquals(200, RestContext.response.statusCode);
        Map<String, Object> resp = parseResponse(response);

        Lead created = [SELECT LastName FROM Lead WHERE Id = :(Id) resp.get('leadId')];
        System.assertEquals('Priya', created.LastName);
    }

    //LastName only
    @IsTest
    static void testCreateLead_Success_LastNameOnly() {
        String body = JSON.serialize(new Map<String, Object>{
            'LastName' => 'Singh',
            'Email'    => 'singh@example.com',
            'Phone__c' => '9811122233'   // phone is required on Lead
        });

        Test.startTest();
        String response = invokeEndpoint(body);
        Test.stopTest();

        System.assertEquals(200, RestContext.response.statusCode);
        Lead created = [SELECT LastName FROM Lead LIMIT 1];
        System.assertEquals('Singh', created.LastName);
    }

    // No name at all → falls back to "Housing Lead"
    @IsTest
    static void testCreateLead_Success_NoNameDefaultsToHousingLead() {
        String body = JSON.serialize(new Map<String, Object>{
            'Email'    => 'noname@example.com',
            'Phone__c' => '9876543210'
        });

        Test.startTest();
        String response = invokeEndpoint(body);
        Test.stopTest();

        System.assertEquals(200, RestContext.response.statusCode);
        Lead created = [SELECT LastName FROM Lead LIMIT 1];
        System.assertEquals('Housing Lead', created.LastName);
    }

    // Project name doesn't match — Lead still inserts
    @IsTest
    static void testCreateLead_Success_NoProjectMatch() {
        String body = JSON.serialize(new Map<String, Object>{
            'FirstName'             => 'Test',
            'LastName'              => 'User',
            'Phone__c'              => '9876543210',
            'Interested_Project__c' => 'NonExistentProject'
        });

        Test.startTest();
        String response = invokeEndpoint(body);
        Test.stopTest();

        System.assertEquals(200, RestContext.response.statusCode);
        Lead created = [SELECT Project__c FROM Lead LIMIT 1];
        System.assertEquals(null, created.Project__c);
    }

    // Malformed JSON → catch block triggers → 500 + log
    @IsTest
    static void testCreateLead_Fail_MalformedJson() {
        String body = '{ broken json :: }';

        Test.startTest();
        String response = invokeEndpoint(body);
        Test.stopTest();

        System.assertEquals(500, RestContext.response.statusCode);
        Map<String, Object> resp = parseResponse(response);
        System.assertEquals('error', resp.get('status'));
        System.assertNotEquals(null, resp.get('message'));

        // Verify log captured the failure
        List<Integration_Log__c> logs = [
            SELECT Status_Code__c, Apex_Class__c, JSON__c, Error_Message__c
            FROM Integration_Log__c
        ];
        System.assertEquals(1, logs.size(), 'One log should be created');
        System.assertEquals('500', logs[0].Status_Code__c);
        System.assertEquals('LeadIntakeService.housing', logs[0].Apex_Class__c);
        System.assertEquals(body, logs[0].JSON__c, 'Raw payload should be logged');
        System.assertNotEquals(null, logs[0].Error_Message__c);
    }

    // Empty body → 500 + log
    @IsTest
    static void testCreateLead_Fail_EmptyBody() {
        Test.startTest();
        String response = invokeEndpoint('');
        Test.stopTest();

        System.assertEquals(500, RestContext.response.statusCode);
        System.assertEquals(1, [SELECT COUNT() FROM Integration_Log__c]);
    }
}