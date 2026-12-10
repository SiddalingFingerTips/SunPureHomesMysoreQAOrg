@isTest
private class WebhookLeadPartnerRestServiceTest {

    private static final String KEY_A = 'partner-a-test-key';
    private static final String KEY_B = 'partner-b-test-key';

    @TestSetup
    static void setup() {
        insert new Project__c(Name = 'Curve');
    }

    private static String hash(String plain) {
        return EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Blob.valueOf(plain)));
    }

    private static void partners() {
        LeadIntakeService.partnersOverride = new List<Lead_API_Partner__mdt>{
            new Lead_API_Partner__mdt(DeveloperName = 'Partner_A', Partner_Name__c = 'Partner A',
                API_Key_Hash__c = hash(KEY_A), Active__c = true),
            new Lead_API_Partner__mdt(DeveloperName = 'Partner_B', Partner_Name__c = 'Partner B',
                API_Key_Hash__c = hash(KEY_B), Active__c = false,
                Lead_Source__c = 'Channel Partner', Lead_Sub_Source__c = 'Others')
        };
    }

    private static void request(String body, String key) {
        RestRequest req = new RestRequest();
        req.requestURI = '/services/apexrest/lead/partner';
        req.httpMethod = 'POST';
        if (key != null) req.headers.put('x-api-key', key);
        if (body != null) req.requestBody = Blob.valueOf(body);
        RestContext.request  = req;
        RestContext.response = new RestResponse();
    }

    @isTest
    static void newLead_returns201_andMapsFields() {
        partners();
        request('{"name":"Ravi Kumar","mobileNo":"9876543210","email":"ravi@test.com","projectName":"Curve",'
              + '"city":"Mysore","message":"Need 3BHK","budget":"1 Cr","campaign":"Diwali","partnerLeadId":"P-1"}', KEY_A);

        Test.startTest();
        WebhookLeadPartnerRestService.LeadResponse r = WebhookLeadPartnerRestService.createLead();
        Test.stopTest();

        System.assertEquals(201, RestContext.response.statusCode);
        System.assertEquals(true, r.success);
        System.assertEquals('Lead created successfully', r.message);
        System.assertEquals('Fresh', r.leadType);
        Lead ld = [SELECT FirstName, LastName, Phone, LeadSource, Lead_Sub_Source__c, Project__c,
                          City__c, Price_Range__c, Description, Round_Robin__c
                   FROM Lead WHERE Id = :r.leadId];
        System.assertEquals('Ravi', ld.FirstName);
        System.assertEquals('Kumar', ld.LastName);
        System.assertEquals('Third Party Agency', ld.LeadSource);
        System.assertEquals(null, ld.Lead_Sub_Source__c, 'not an allowed Sub Source for Third Party Agency');
        System.assertEquals('Partner A', [SELECT Other_Sub_Source__c FROM Lead WHERE Id = :r.leadId].Other_Sub_Source__c);
        System.assertNotEquals(null, ld.Project__c);
        System.assertEquals('Mysore', ld.City__c);
        System.assertEquals('1 Cr', ld.Price_Range__c);
        System.assertNotEquals(null, [SELECT Budget_Ranges__c FROM Lead WHERE Id = :r.leadId].Budget_Ranges__c,
            'Budget -> Budget Range');
        System.assert(ld.Description.contains('Partner: Partner A'));
        System.assert(ld.Description.contains('Campaign: Diwali'));
        System.assert(ld.Description.contains('Partner Lead Id: P-1'));
        System.assertEquals(true, ld.Round_Robin__c);
    }

    @isTest
    static void repeatCustomer_addsEnquiryToSameLead() {
        partners();
        request('{"name":"Asha Rao","mobileNo":"9876500000"}', KEY_A);
        WebhookLeadPartnerRestService.LeadResponse first = WebhookLeadPartnerRestService.createLead();

        request('{"name":"Asha Rao","mobileNo":"+91 98765 00000"}', KEY_A);
        WebhookLeadPartnerRestService.LeadResponse second = WebhookLeadPartnerRestService.createLead();

        System.assertEquals(201, RestContext.response.statusCode);
        System.assertEquals(first.leadId, second.leadId, 'same customer stays on one Lead');
        System.assertEquals('Re-Engaged', second.leadType);
        System.assert(second.message.startsWith('Enquiry added to existing Lead'));
    }

    @isTest
    static void authErrors_return401AndLog() {
        partners();
        request('{"name":"X","mobileNo":"9876543210"}', null);
        System.assertEquals('Unauthorized: invalid API key', WebhookLeadPartnerRestService.createLead().message);
        System.assertEquals(401, RestContext.response.statusCode);

        request('{"name":"X","mobileNo":"9876543210"}', 'wrong-key');
        WebhookLeadPartnerRestService.createLead();
        System.assertEquals(401, RestContext.response.statusCode);

        // inactive partner is blocked
        request('{"name":"X","mobileNo":"9876543210"}', KEY_B);
        WebhookLeadPartnerRestService.createLead();
        System.assertEquals(401, RestContext.response.statusCode);

        System.assertEquals(0, [SELECT COUNT() FROM Lead]);
        Integration_Log__c log = [SELECT Apex_Class__c, Status_Code__c FROM Integration_Log__c WITH SYSTEM_MODE LIMIT 1];
        System.assertEquals('LeadIntakeService.partner', log.Apex_Class__c);
        System.assertEquals('401', log.Status_Code__c);
    }

    @isTest
    static void validationErrors_return400() {
        partners();
        request(null, KEY_A);
        System.assertEquals('Empty request body', WebhookLeadPartnerRestService.createLead().message);
        System.assertEquals(400, RestContext.response.statusCode);

        request('{bad json', KEY_A);
        System.assert(WebhookLeadPartnerRestService.createLead().message.startsWith('Invalid JSON: '));

        request('{"mobileNo":"9876543210"}', KEY_A);
        System.assertEquals('name is required', WebhookLeadPartnerRestService.createLead().message);

        request('{"name":"X"}', KEY_A);
        System.assertEquals('mobileNo is required', WebhookLeadPartnerRestService.createLead().message);

        request('{"name":"X","mobileNo":"12345"}', KEY_A);
        System.assertEquals('mobileNo must contain at least 10 digits', WebhookLeadPartnerRestService.createLead().message);
        System.assertEquals(400, RestContext.response.statusCode);

        Integration_Log__c log = [SELECT Apex_Class__c FROM Integration_Log__c WITH SYSTEM_MODE ORDER BY CreatedDate DESC LIMIT 1];
        System.assertEquals('LeadIntakeService.partner (Partner A)', log.Apex_Class__c);
    }

    @isTest
    static void saveError_returns500() {
        partners();
        request('{"name":"Bad Email","mobileNo":"9876511111","email":"not-an-email"}', KEY_A);
        WebhookLeadPartnerRestService.LeadResponse r = WebhookLeadPartnerRestService.createLead();
        System.assertEquals(500, RestContext.response.statusCode);
        System.assertEquals(false, r.success);
        System.assert(r.message.startsWith('Error: '));
    }

    @isTest
    static void partnerSourceSettings_areApplied() {
        LeadIntakeService.partnersOverride = new List<Lead_API_Partner__mdt>{
            new Lead_API_Partner__mdt(DeveloperName = 'Partner_C', Partner_Name__c = 'Partner C',
                API_Key_Hash__c = hash(KEY_A), Active__c = true,
                Lead_Source__c = 'Channel Partner', Lead_Sub_Source__c = 'Others')
        };
        request('{"name":"Kiran","mobileNo":"9876522222","projectName":"Unknown"}', KEY_A);
        WebhookLeadPartnerRestService.LeadResponse r = WebhookLeadPartnerRestService.createLead();
        Lead ld = [SELECT LeadSource, Lead_Sub_Source__c, Project__c, Project_Name__c FROM Lead WHERE Id = :r.leadId];
        System.assertEquals('Channel Partner', ld.LeadSource);
        System.assertEquals(null, ld.Lead_Sub_Source__c, 'Channel Partner has no Sub Sources');
        System.assertEquals(null, ld.Project__c);
        System.assertEquals('Unknown', ld.Project_Name__c);
    }
}