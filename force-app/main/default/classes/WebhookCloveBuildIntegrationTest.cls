@IsTest
private class WebhookCloveBuildIntegrationTest {

    private static RestResponse invokeEndpoint(String jsonBody) {
        RestRequest req = new RestRequest();
        req.requestURI  = '/services/apexrest/createLead';
        req.httpMethod  = 'POST';
        req.requestBody = Blob.valueOf(jsonBody);

        RestResponse res = new RestResponse();
        RestContext.request  = req;
        RestContext.response = res;

        WebhookCloveBuildIntegration.createLead();
        return res;
    }

    private static Map<String, Object> parseResponse(RestResponse res) {
        return (Map<String, Object>) JSON.deserializeUntyped(res.responseBody.toString());
    }

    // Full payload with matching project
    @IsTest
    static void testCreateLead_Success_WithProjectMatch() {
        Project__c proj = new Project__c(Name = 'Clove Greens');
        insert proj;

        String body = JSON.serialize(new Map<String, Object>{
            'CustomerName' => 'Rahul Sharma',
            'MobileNumber' => '9876543210',
            'EmailId'      => 'rahul@example.com',
            'ProjectName'  => 'Clove Greens',
            'City'         => 'Bangalore',
            'Source'       => 'Website',
            'SubSource'    => 'Google Ads',
            'Type'         => 'Villa',
            'Size'         => '2400 sqft',
            'PlotNo'       => 'A-42',
            'Facing'       => 'East'
        });

        Test.startTest();
        RestResponse res = invokeEndpoint(body);
        Test.stopTest();

        System.assertEquals(200, res.statusCode);
        Map<String, Object> resp = parseResponse(res);
        System.assertEquals('success', resp.get('status'));
        System.assertEquals(true, resp.get('projectMatched'));

        Lead created = [
            SELECT LastName, Phone, Email, City, LeadSource, Company,
                   Lead_Sub_Source__c, Round_Robin__c, Property_Type__c,
                   Size__c, Plot_No__c, Facing__c, Project__c
            FROM Lead WHERE Id = :(Id) resp.get('leadId')
        ];
        System.assertEquals('Rahul Sharma',     created.LastName);
        System.assertEquals('9876543210',       created.Phone);
        System.assertEquals('rahul@example.com',created.Email);
        System.assertEquals('Bangalore',        created.City);
        System.assertEquals('Property Portal',  created.LeadSource);
        System.assertEquals('CloveBuild',       created.Company);
        System.assertEquals('CloveBuild',       created.Lead_Sub_Source__c, 'CloveBuild channel Sub Source');
        System.assertEquals(true,               created.Round_Robin__c);
        System.assertEquals('Villa',            created.Property_Type__c);
        System.assertEquals('2400 sqft',        created.Size__c);
        System.assertEquals('A-42',             created.Plot_No__c);
        // NOTE: original code has bug — Facing__c only set if plotNo is non-blank
        System.assertEquals('East',             created.Facing__c);
        System.assertEquals(proj.Id,            created.Project__c);
    }

    // Project name doesn't match
    @IsTest
    static void testCreateLead_Success_NoProjectMatch() {
        String body = JSON.serialize(new Map<String, Object>{
            'CustomerName' => 'Priya Singh',
            'MobileNumber' => '9123456789',
            'EmailId'      => 'priya@example.com',
            'ProjectName'  => 'NonExistentProject'
        });

        Test.startTest();
        RestResponse res = invokeEndpoint(body);
        Test.stopTest();

        System.assertEquals(200, res.statusCode);
        Map<String, Object> resp = parseResponse(res);
        System.assertEquals('success', resp.get('status'));
        System.assertEquals(false, resp.get('projectMatched'));
    }

    // Blank CustomerName falls back to "Unknown" (original behavior)
    @IsTest
    static void testCreateLead_Success_BlankNameDefaultsToUnknown() {
        String body = JSON.serialize(new Map<String, Object>{
            'CustomerName' => '',
            'MobileNumber' => '9876543210',
            'EmailId'      => 'test@example.com'
        });

        Test.startTest();
        RestResponse res = invokeEndpoint(body);
        Test.stopTest();

        System.assertEquals(200, res.statusCode);
        Map<String, Object> resp = parseResponse(res);
        Lead created = [SELECT LastName FROM Lead WHERE Id = :(Id) resp.get('leadId')];
        System.assertEquals('Unknown', created.LastName);
    }

    //  Minimal payload — all optional fields omitted
    @IsTest
    static void testCreateLead_Success_MinimalPayload() {
        String body = JSON.serialize(new Map<String, Object>{
            'CustomerName' => 'Minimal User',
            'MobileNumber' => '9822233344'   // phone is required on Lead
        });

        Test.startTest();
        RestResponse res = invokeEndpoint(body);
        Test.stopTest();

        System.assertEquals(200, res.statusCode);
        Lead created = [SELECT LastName, Property_Type__c, Size__c, Plot_No__c
                        FROM Lead LIMIT 1];
        System.assertEquals('Minimal User', created.LastName);
        System.assertEquals(null, created.Property_Type__c);
    }

    //  Malformed JSON triggers catch block → 500
    @IsTest
    static void testCreateLead_Fail_MalformedJson() {
        String body = '{ invalid json ]';

        Test.startTest();
        RestResponse res = invokeEndpoint(body);
        Test.stopTest();

        System.assertEquals(500, res.statusCode);
        Map<String, Object> resp = parseResponse(res);
        System.assertEquals('error', resp.get('status'));
        System.assertNotEquals(null, resp.get('message'));
    }
}