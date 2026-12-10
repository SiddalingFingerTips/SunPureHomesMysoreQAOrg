/**
 * Tests for LeadIntakeService.
 * Contract tests prove each vendor still receives the same status code and
 * response keys after the move to a single service. The per-channel wrapper
 * test classes (Website, AajNeeti, Housing, CloveBuild, Gallabox) keep
 * covering the detailed field mapping.
 */
@isTest
private class LeadIntakeServiceTest {

    private static final String TEST_KEY = 'unit-test-key';

    @TestSetup
    static void setup() {
        insert new Project__c(Name = 'Curve');
    }

    private static void setRequest(String uri, String body, Map<String, String> headers) {
        RestRequest req = new RestRequest();
        req.requestURI = uri;
        req.httpMethod = 'POST';
        if (headers != null) req.headers.putAll(headers);
        if (body != null) req.requestBody = Blob.valueOf(body);
        RestContext.request  = req;
        RestContext.response = new RestResponse();
    }

    private static String hash(String plain) {
        return EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Blob.valueOf(plain)));
    }

    // ---------------- Website / AajNeeti contract ----------------

    @isTest
    static void website_success_returns201AndCreatesLead() {
        setRequest('/services/apexrest/lead/website',
            JSON.serialize(new Map<String, Object>{
                'name' => 'Ravi Kumar', 'mobileNo' => '9876543210', 'projectName' => 'Curve',
                'message' => 'Call me', 'intent' => 'Project queries', 'source' => 'Google'
            }), new Map<String, String>{ 'x-api-key' => TEST_KEY });

        Test.startTest();
        LeadIntakeService.Result r = LeadIntakeService.website(hash(TEST_KEY));
        Test.stopTest();

        System.assertEquals(201, RestContext.response.statusCode);
        System.assertEquals(true, r.success);
        System.assertEquals('Lead created successfully', r.message);
        System.assertEquals('Fresh', r.leadType);
        Lead ld = [SELECT FirstName, LastName, LeadSource, Project__c, Description, Company FROM Lead WHERE Id = :r.leadId];
        System.assertEquals('Ravi', ld.FirstName);
        System.assertEquals('Kumar', ld.LastName);
        System.assertEquals('Website', ld.LeadSource);
        System.assertNotEquals(null, ld.Project__c);
        System.assertEquals('Call me\nIntent: Project queries', ld.Description);
    }

    @isTest
    static void aajneeti_wrongKey_returns401AndLogs() {
        setRequest('/services/apexrest/lead/aajneeth', '{"name":"A","mobileNo":"9876543210"}',
            new Map<String, String>{ 'x-api-key' => 'wrong' });

        Test.startTest();
        LeadIntakeService.Result r = LeadIntakeService.aajNeeti(hash(TEST_KEY));
        Test.stopTest();

        System.assertEquals(401, RestContext.response.statusCode);
        System.assertEquals(false, r.success);
        System.assertEquals('Unauthorized: invalid API key', r.message);
        Integration_Log__c log = [SELECT Apex_Class__c, Status_Code__c FROM Integration_Log__c WITH SYSTEM_MODE LIMIT 1];
        System.assertEquals('LeadIntakeService.aajNeeti', log.Apex_Class__c);
        System.assertEquals('401', log.Status_Code__c);
    }

    @isTest
    static void aajneeti_success_setsAgencySource() {
        setRequest('/services/apexrest/lead/aajneeth',
            '{"name":"Asha","mobileNo":"9876500000","preferences":"Plot","projectName":"Unknown Project"}',
            new Map<String, String>{ 'x-api-key' => TEST_KEY });

        Test.startTest();
        LeadIntakeService.Result r = LeadIntakeService.aajNeeti(hash(TEST_KEY));
        Test.stopTest();

        System.assertEquals(201, RestContext.response.statusCode);
        Lead ld = [SELECT LeadSource, Lead_Sub_Source__c, Project__c, Project_Name__c FROM Lead WHERE Id = :r.leadId];
        System.assertEquals('Third Party Agency', ld.LeadSource);
        System.assertEquals('Aajneeti', ld.Lead_Sub_Source__c);
        System.assertEquals(null, ld.Project__c);
        System.assertEquals('Unknown Project', ld.Project_Name__c);
    }

    @isTest
    static void form_validationMessagesUnchanged() {
        String good = hash(TEST_KEY);
        Map<String, String> h = new Map<String, String>{ 'x-api-key' => TEST_KEY };

        setRequest('/services/apexrest/lead/website', null, h);
        System.assertEquals('Empty request body', LeadIntakeService.website(good).message);
        System.assertEquals(400, RestContext.response.statusCode);

        setRequest('/services/apexrest/lead/website', '{bad json', h);
        System.assert(LeadIntakeService.website(good).message.startsWith('Invalid JSON: '));

        setRequest('/services/apexrest/lead/website', '{"mobileNo":"9876543210"}', h);
        System.assertEquals('name is required', LeadIntakeService.website(good).message);

        setRequest('/services/apexrest/lead/website', '{"name":"X"}', h);
        System.assertEquals('mobileNo is required', LeadIntakeService.website(good).message);
    }

    // ---------------- Housing.com contract ----------------

    @isTest
    static void housing_success_returnsJsonString200() {
        setRequest('/services/apexrest/housingleads',
            '{"FirstName":"Meena","LastName":"R","Phone__c":"9876511111","LeadSource":"Housing Ads","Interested_Project__c":"Curve"}', null);

        Test.startTest();
        String out = LeadIntakeService.housing();
        Test.stopTest();

        System.assertEquals(200, RestContext.response.statusCode);
        Map<String, Object> m = (Map<String, Object>) JSON.deserializeUntyped(out);
        System.assertEquals('success', m.get('status'));
        System.assertEquals('Lead created successfully', m.get('message'));
        Lead ld = [SELECT LastName, LeadSource, Lead_Sub_Source__c, Company, Project__c FROM Lead WHERE Id = :(String) m.get('leadId')];
        System.assertEquals('Meena R', ld.LastName);
        System.assertEquals('Property Portal', ld.LeadSource);
        System.assertEquals('Housing', ld.Lead_Sub_Source__c);
        System.assertEquals('Housing Lead', ld.Company);
        System.assertNotEquals(null, ld.Project__c);
    }

    @isTest
    static void housing_badBody_returns500AndLogs() {
        setRequest('/services/apexrest/housingleads', 'not json', null);
        String out = LeadIntakeService.housing();
        System.assertEquals(500, RestContext.response.statusCode);
        System.assertEquals('error', ((Map<String, Object>) JSON.deserializeUntyped(out)).get('status'));
        System.assertEquals('LeadIntakeService.housing', [SELECT Apex_Class__c FROM Integration_Log__c WITH SYSTEM_MODE LIMIT 1].Apex_Class__c);
    }

    // ---------------- CloveBuild contract ----------------

    @isTest
    static void clovebuild_success_writesBodyWithProjectMatched() {
        setRequest('/services/apexrest/createLead',
            '{"CustomerName":"Kiran","MobileNumber":"9876522222","ProjectName":"Curve","Source":"Web","Type":"Villa"}', null);

        Test.startTest();
        LeadIntakeService.cloveBuild();
        Test.stopTest();

        System.assertEquals(200, RestContext.response.statusCode);
        Map<String, Object> m = (Map<String, Object>) JSON.deserializeUntyped(RestContext.response.responseBody.toString());
        System.assertEquals('success', m.get('status'));
        System.assertEquals(true, m.get('projectMatched'));
        System.assertEquals('Fresh', m.get('leadType'));
        System.assertNotEquals(null, m.get('leadId'));
    }

    @isTest
    static void clovebuild_badBody_returns500() {
        setRequest('/services/apexrest/createLead', '[1,2]', null);
        LeadIntakeService.cloveBuild();
        System.assertEquals(500, RestContext.response.statusCode);
    }

    // ---------------- Gallabox contract ----------------

    @isTest
    static void gallabox_success_responseKeysUnchanged() {
        setRequest('/services/apexrest/gallabox/lead',
            '{"Name":"Suresh Babu","PhoneNumber":"+91 98765 33333","PropertyType":"Plot","Budget":"80 lakh","Timeline":"Immediately"}', null);

        Test.startTest();
        LeadIntakeService.gallabox();
        Test.stopTest();

        System.assertEquals(200, RestContext.response.statusCode);
        Map<String, Object> m = (Map<String, Object>) JSON.deserializeUntyped(RestContext.response.responseBody.toString());
        System.assertEquals('created', m.get('action'));
        System.assertEquals('Fresh', m.get('leadType'));
        for (String k : new List<String>{ 'status','action','leadType','leadId','createdLeadId','primaryLeadId','isDuplicate',
                'matchedLeadCount','project','projectMatched','projectRecommended','roundRobin',
                'ownerAssigned','ownerUpdatePending','agentEmail','unmapped' }) {
            System.assert(m.containsKey(k), 'missing key ' + k);
        }
        System.assertEquals('success', m.get('status'));
        System.assertEquals('Rare Earth', m.get('project'));
        System.assertEquals(true, m.get('projectRecommended'));
        Lead ld = [SELECT LeadSource, Round_Robin__c, Plot_Range__c FROM Lead WHERE Id = :(String) m.get('createdLeadId')];
        System.assertEquals('WhatsApp', ld.LeadSource);
        System.assertEquals(false, ld.Round_Robin__c);
        System.assertEquals('80 lakh', ld.Plot_Range__c);
    }

    @isTest
    static void gallabox_validationErrors() {
        setRequest('/services/apexrest/gallabox/lead', '', null);
        LeadIntakeService.gallabox();
        System.assertEquals(400, RestContext.response.statusCode);

        setRequest('/services/apexrest/gallabox/lead', '{"Name":"X"}', null);
        LeadIntakeService.gallabox();
        System.assertEquals(400, RestContext.response.statusCode);

        setRequest('/services/apexrest/gallabox/lead', '{"Name":"X","Phone":"12345"}', null);
        LeadIntakeService.gallabox();
        Map<String, Object> m = (Map<String, Object>) JSON.deserializeUntyped(RestContext.response.responseBody.toString());
        System.assertEquals('PhoneNumber must contain at least 10 digits', m.get('message'));
        System.assertEquals(false, m.get('retryable'));

        setRequest('/services/apexrest/gallabox/lead', '[]', null);
        LeadIntakeService.gallabox();
        System.assertEquals(400, RestContext.response.statusCode);
    }

    @isTest
    static void gallabox_repeatCustomer_addsEnquiryToExistingLead() {
        setRequest('/services/apexrest/gallabox/lead', '{"Name":"First Visit","Phone":"9876544444"}', null);
        LeadIntakeService.gallabox();
        Map<String, Object> first = (Map<String, Object>) JSON.deserializeUntyped(RestContext.response.responseBody.toString());

        setRequest('/services/apexrest/gallabox/lead', '{"Name":"Second Visit","Phone":"+91 98765 44444"}', null);
        LeadIntakeService.gallabox();
        Map<String, Object> m = (Map<String, Object>) JSON.deserializeUntyped(RestContext.response.responseBody.toString());

        System.assertEquals(200, RestContext.response.statusCode);
        System.assertEquals('enquiry_added', m.get('action'));
        System.assertEquals(true, m.get('isDuplicate'));
        System.assertEquals(first.get('leadId'), m.get('leadId'), 'same customer stays on one Lead');
    }

    @isTest
    static void housing_repeatCustomer_returnsEnquiryMessage() {
        String body = '{"FirstName":"Meena","LastName":"R","Phone__c":"9876511111","LeadSource":"Housing Ads"}';
        setRequest('/services/apexrest/housingleads', body, null);
        LeadIntakeService.housing();
        setRequest('/services/apexrest/housingleads', body, null);
        Map<String, Object> m = (Map<String, Object>) JSON.deserializeUntyped(LeadIntakeService.housing());
        System.assertEquals(200, RestContext.response.statusCode);
        System.assert(((String) m.get('message')).startsWith('Enquiry added to existing Lead'), m.get('message'));
    }

    // ---------------- MCUBE inbound call ----------------

    @isTest
    static void mcube_createCallRecord_buildsLeadAsBefore() {
        MCUBE_Object_Api__c cfg = new MCUBE_Object_Api__c(
            Name = 'Lead', Field_to_Compare_Mobile_Incoming_Number__c = 'Phone',
            field__c = 'LastName', value__c = 'Inbound Caller',
            field1__c = 'Company', value1__c = 'MCUBE');

        Test.startTest();
        SObject rec = LeadIntakeService.createCallRecord(cfg, '9876555555', UserInfo.getUserId(), null, null);
        Test.stopTest();

        Lead ld = [SELECT Phone, LeadSource, Round_Robin__c, OwnerId FROM Lead WHERE Id = :rec.Id];
        System.assertEquals('9876555555', ld.Phone);
        System.assertEquals('Calls', ld.LeadSource);
        System.assertEquals(false, ld.Round_Robin__c);
        System.assertEquals(UserInfo.getUserId(), ld.OwnerId);
    }

    // ---------------- Lead Channel Settings ----------------

    @isTest
    static void channelSettings_overrideSourceCompanyAndRoundRobin() {
        LeadIntakeService.channelOverride = new Map<String, Lead_Channel_Setting__mdt>{
            'Housing' => new Lead_Channel_Setting__mdt(Lead_Source__c = 'Website', Lead_Sub_Source__c = 'Others',
                             Company__c = 'Portal Lead', Round_Robin__c = false)
        };
        setRequest('/services/apexrest/housingleads',
            '{"FirstName":"Meena","LastName":"R","Phone__c":"9876511111","LeadSource":"Housing Ads"}', null);
        Map<String, Object> m = (Map<String, Object>) JSON.deserializeUntyped(LeadIntakeService.housing());

        Lead ld = [SELECT LeadSource, Lead_Sub_Source__c, Company, Round_Robin__c FROM Lead WHERE Id = :(String) m.get('leadId')];
        System.assertEquals('Website', ld.LeadSource);
        System.assertEquals('Others', ld.Lead_Sub_Source__c, 'setting wins over the vendor value');
        System.assertEquals('Portal Lead', ld.Company);
        System.assertEquals(false, ld.Round_Robin__c);
    }

    @isTest
    static void channelSettings_blankKeepsVendorValues() {
        LeadIntakeService.channelOverride = new Map<String, Lead_Channel_Setting__mdt>{
            'CloveBuild' => new Lead_Channel_Setting__mdt(Round_Robin__c = true)
        };
        setRequest('/services/apexrest/createLead',
            '{"CustomerName":"Kiran","MobileNumber":"9876522222","Source":"Website","SubSource":"Others"}', null);
        LeadIntakeService.cloveBuild();
        Map<String, Object> m = (Map<String, Object>) JSON.deserializeUntyped(RestContext.response.responseBody.toString());

        Lead ld = [SELECT LeadSource, Lead_Sub_Source__c, Company, Round_Robin__c FROM Lead WHERE Id = :(String) m.get('leadId')];
        System.assertEquals('Website', ld.LeadSource);
        System.assertEquals('Others', ld.Lead_Sub_Source__c);
        System.assertEquals('Kiran', ld.Company, 'blank Company = customer last name');
        System.assertEquals(true, ld.Round_Robin__c);
    }

    @isTest
    static void channelSettings_missingRecordUsesSafeDefaults() {
        LeadIntakeService.channelOverride = new Map<String, Lead_Channel_Setting__mdt>();   // nothing deployed
        System.assertEquals('Website', LeadIntakeService.channel('Website').Lead_Source__c);
        System.assertEquals('Aajneeti', LeadIntakeService.channel('AajNeeti').Lead_Sub_Source__c);
        System.assertEquals('Housing Lead', LeadIntakeService.channel('Housing').Company__c);
        System.assertEquals('CloveBuild', LeadIntakeService.channel('CloveBuild').Company__c);
        System.assertEquals(false, LeadIntakeService.channel('Gallabox').Round_Robin__c);

        setRequest('/services/apexrest/lead/aajneeth', '{"name":"Asha Rao","mobileNo":"9876500000"}',
            new Map<String, String>{ 'x-api-key' => TEST_KEY });
        LeadIntakeService.Result r = LeadIntakeService.aajNeeti(hash(TEST_KEY));
        Lead ld = [SELECT LeadSource, Lead_Sub_Source__c, Company, Round_Robin__c FROM Lead WHERE Id = :r.leadId];
        System.assertEquals('Third Party Agency', ld.LeadSource);
        System.assertEquals('Aajneeti', ld.Lead_Sub_Source__c);
        System.assertEquals('Rao', ld.Company);
        System.assertEquals(true, ld.Round_Robin__c);
    }

    @isTest
    static void channelSettings_apiKeyHashFromSetting() {
        LeadIntakeService.channelOverride = new Map<String, Lead_Channel_Setting__mdt>{
            'Website' => new Lead_Channel_Setting__mdt(Lead_Source__c = 'Website', Round_Robin__c = true,
                             API_Key_Hash__c = hash('setting-key'))
        };
        Map<String, String> good = new Map<String, String>{ 'x-api-key' => 'setting-key' };
        setRequest('/services/apexrest/lead/website', '{"name":"Ravi Kumar","mobileNo":"9876543210"}', good);
        System.assertEquals(true, LeadIntakeService.website(null).success, 'key hash read from the setting');
        System.assertEquals(201, RestContext.response.statusCode);

        // Placeholder value (as stored in Git) falls back to the Custom Label: the setting key is no longer valid
        LeadIntakeService.channelOverride.get('Website').API_Key_Hash__c = 'REDACTED-set-per-org';
        setRequest('/services/apexrest/lead/website', '{"name":"Ravi Kumar","mobileNo":"9876543210"}', good);
        LeadIntakeService.website(null);
        System.assertEquals(401, RestContext.response.statusCode);
    }

    @isTest
    static void channelSettings_gallaboxFixedSubSource() {
        LeadIntakeService.channelOverride = new Map<String, Lead_Channel_Setting__mdt>{
            'Gallabox' => new Lead_Channel_Setting__mdt(Lead_Source__c = 'WhatsApp', Lead_Sub_Source__c = 'Others',
                              Company__c = 'Gallabox', Round_Robin__c = true)
        };
        setRequest('/services/apexrest/gallabox/lead', '{"Name":"Suresh Babu","Phone":"9876533333","Source":"Google"}', null);
        LeadIntakeService.gallabox();
        Map<String, Object> m = (Map<String, Object>) JSON.deserializeUntyped(RestContext.response.responseBody.toString());
        System.assertEquals(true, m.get('roundRobin'));
        Lead ld = [SELECT Lead_Sub_Source__c, Round_Robin__c, Description FROM Lead WHERE Id = :(String) m.get('leadId')];
        System.assertEquals('Others', ld.Lead_Sub_Source__c);
        System.assertEquals(true, ld.Round_Robin__c);
        System.assert(ld.Description.contains('Heard from: Google'), 'vendor value kept in the description');
    }

    // ---------------- Helpers ----------------

    @isTest
    static void helpers() {
        System.assertEquals(null, LeadIntakeService.splitName('Ravi')[0]);
        System.assertEquals('Ravi', LeadIntakeService.splitName('Ravi')[1]);
        System.assertEquals('Kumar S', LeadIntakeService.splitName('  Ravi   Kumar S ')[1]);

        System.assertEquals(1.5, LeadIntakeService.budgetInCr('1.5 Cr'));
        System.assertEquals(0.8, LeadIntakeService.budgetInCr('80 lakh'));
        System.assertEquals(null, LeadIntakeService.budgetInCr('no idea'));

        // Closest picklist value, else null (strict) / raw text (unrestricted fallback)
        String tl = String.valueOf(Lead.Timeline_to_Buy__c);
        Schema.PicklistEntry firstTl = Lead.Timeline_to_Buy__c.getDescribe().getPicklistValues()[0];
        System.assertEquals(firstTl.getValue(), LeadIntakeService.matchPicklist(tl, 'Within ' + firstTl.getLabel() + ' please'));
        System.assertEquals(null, LeadIntakeService.matchPicklist(tl, 'zz'));
        System.assertEquals(null, LeadIntakeService.matchPicklist(tl, null));

        // Field map: payload keys -> blank Lead fields, converted to the field type
        LeadIntakeService.intakeFieldMapOverride = new List<Lead_Intake_Field_Map__mdt>{
            new Lead_Intake_Field_Map__mdt(Lead_Field__c = String.valueOf(Lead.Occupation__c), Payload_Keys__c = 'occupation,job'),
            new Lead_Intake_Field_Map__mdt(Lead_Field__c = String.valueOf(Lead.Seconday_Email_Id__c), Payload_Keys__c = 'altEmail'),
            new Lead_Intake_Field_Map__mdt(Lead_Field__c = String.valueOf(Lead.PostalCode), Payload_Keys__c = 'pin_code'),
            new Lead_Intake_Field_Map__mdt(Lead_Field__c = String.valueOf(Lead.City__c), Payload_Keys__c = 'city'),
            new Lead_Intake_Field_Map__mdt(Lead_Field__c = 'Not_A_Field__c', Payload_Keys__c = 'x')
        };
        Lead mapped = new Lead(City__c = 'Mysore');
        LeadIntakeService.applyFieldMap(mapped, new Map<String, Object>{
            'Job' => 'Engineer', 'alt_email' => 'bad email', 'Pin Code' => '570001', 'city' => 'Other', 'x' => 'y'
        });
        System.assertEquals('Engineer', mapped.Occupation__c, 'second key matched, case/space ignored');
        System.assertEquals(null, mapped.Seconday_Email_Id__c, 'invalid email skipped');
        System.assertEquals('570001', mapped.PostalCode);
        System.assertEquals('Mysore', mapped.City__c, 'filled field not overwritten');
        LeadIntakeService.applyFieldMap(mapped, null);
        LeadIntakeService.intakeFieldMapOverride = null;

        Map<String, Schema.SObjectField> lf = Lead.SObjectType.getDescribe().fields.getMap();
        System.assertEquals('a@b.co', LeadIntakeService.convertTo(lf.get('Email').getDescribe(), ' a@b.co '));
        System.assertEquals(true, LeadIntakeService.convertTo(lf.get('HasOptedOutOfEmail').getDescribe(), 'Yes'));
        System.assertEquals(5, LeadIntakeService.convertTo(lf.get('NumberOfEmployees').getDescribe(), '5 people'));
        System.assertEquals(null, LeadIntakeService.convertTo(lf.get('NumberOfEmployees').getDescribe(), 'many'));
        System.assertEquals(null, LeadIntakeService.convertTo(lf.get('OwnerId').getDescribe(), 'x'));

        // Shared last step: lookingFor routing, Budget Range from budget text, blanks only
        Lead c1 = new Lead();
        LeadIntakeService.completeLead(c1, new Map<String, Object>{ 'lookingFor' => 'Investment', 'budget' => '80 lakh' }, null);
        System.assertEquals('Investment', c1.Purpose_of_Purchase__c);
        System.assertEquals('80 lakh', c1.Price_Range__c, 'budget key via field map');
        System.assertNotEquals(null, c1.Budget_Ranges__c, 'range derived from budget text');
        Lead c2 = new Lead();
        LeadIntakeService.completeLead(c2, new Map<String, Object>{ 'Looking For' => 'Villa' }, null);
        System.assertEquals('Villa', c2.Interested_In__c);
        Lead c3 = new Lead(Size__c = '2 BHK');
        LeadIntakeService.completeLead(c3, new Map<String, Object>{ 'lookingFor' => '3 BHK' }, null);
        System.assertEquals('2 BHK', c3.Size__c, 'filled field kept');
        Lead c4 = new Lead();
        LeadIntakeService.mapLookingFor(c4, '4 BHK');
        System.assertEquals('4 BHK', c4.Size__c);
        LeadIntakeService.completeLead(new Lead(), null, new Project__c(Name = 'P'));
        // WhatsApp Number: from the payload when sent, else the mobile
        Lead w1 = new Lead(Primary_Phone_No__c = '9876500001');
        LeadIntakeService.completeLead(w1, new Map<String, Object>(), null);
        System.assertEquals('9876500001', w1.WhatsApp_Number__c, 'mobile used when none sent');
        Lead w2 = new Lead(Primary_Phone_No__c = '9876500001');
        LeadIntakeService.completeLead(w2, new Map<String, Object>{ 'whatsappNumber' => '9876500002' }, null);
        System.assertEquals('9876500002', w2.WhatsApp_Number__c, 'sent WhatsApp number kept');

        insert new List<Project__c>{ new Project__c(Name = 'The Zephyr Heights'),
            new Project__c(Name = 'Orchid A'), new Project__c(Name = 'Orchid B') };
        System.assertEquals('The Zephyr Heights', LeadIntakeService.findProject('zephyr', true).Name, 'single partial match');
        System.assertEquals(null, LeadIntakeService.findProject('Orchid', true), 'ambiguous partial match');
        System.assertEquals(null, LeadIntakeService.findProject('Ze', true), 'too short for partial');

        // Sub Source follows the Lead Source dependency; aliases map vendor words; Others is the fallback
        LeadIntakeService.aliasOverride = new List<Lead_Sub_Source_Alias__mdt>{
            new Lead_Sub_Source_Alias__mdt(Sub_Source__c = 'Housing', Aliases__c = 'housing,housingcom'),
            new Lead_Sub_Source_Alias__mdt(Sub_Source__c = 'Facebook / Instagram Ads', Aliases__c = 'facebook,fb,instagram,ig'),
            new Lead_Sub_Source_Alias__mdt(Sub_Source__c = 'Others', Aliases__c = 'others', Is_Fallback__c = true) };
        Lead s1 = new Lead(LeadSource = 'Property Portal', Lead_Sub_Source__c = 'Housing Premium');
        LeadIntakeService.alignSubSource(s1);
        System.assertEquals('Housing', s1.Lead_Sub_Source__c, 'alias inside the vendor text');
        System.assertEquals(null, s1.Other_Sub_Source__c);
        Lead s2 = new Lead(LeadSource = 'Website', Lead_Sub_Source__c = 'google ads');
        LeadIntakeService.alignSubSource(s2);
        System.assertEquals('Google Ads', s2.Lead_Sub_Source__c, 'exact value');
        Lead s3 = new Lead(LeadSource = 'Website', Lead_Sub_Source__c = 'Website');
        LeadIntakeService.alignSubSource(s3);
        System.assertEquals(null, s3.Lead_Sub_Source__c, 'repeat of the source dropped');
        System.assertEquals(null, s3.Other_Sub_Source__c);
        Lead s4 = new Lead(LeadSource = 'WhatsApp', Lead_Sub_Source__c = 'Instagram');
        LeadIntakeService.alignSubSource(s4);
        System.assertEquals('Facebook / Instagram Ads', s4.Lead_Sub_Source__c, 'alias');
        Lead s4b = new Lead(LeadSource = 'WhatsApp', Lead_Sub_Source__c = 'Newspaper');
        LeadIntakeService.alignSubSource(s4b);
        System.assertEquals('Others', s4b.Lead_Sub_Source__c, 'fallback');
        System.assertEquals('Newspaper', s4b.Other_Sub_Source__c, 'text kept');
        Lead s4c = new Lead(LeadSource = 'Walkin', Lead_Sub_Source__c = 'ig');
        LeadIntakeService.alignSubSource(s4c);
        System.assertEquals('Others', s4c.Lead_Sub_Source__c, 'alias value not allowed for Walkin -> fallback');
        Lead s5 = new Lead(Lead_Sub_Source__c = 'Google');
        LeadIntakeService.alignSubSource(s5);
        System.assertEquals('Google', s5.Lead_Sub_Source__c, 'no source: unchanged');
        System.assert(LeadIntakeService.allowedSubSources('Third Party Agency').contains('Aajneeti'));
        System.assertEquals(0, LeadIntakeService.allowedSubSources('No Such Source').size());

        List<Decimal> a = LeadIntakeService.amountsInCr('25-50 lakh');
        System.assertEquals(0.25, a[0], 'unit taken from the next number');
        System.assertEquals(0.5, a[1]);
        System.assertEquals(1.2, LeadIntakeService.amountsInCr('Rs 1.2 Cr')[0]);
        System.assertEquals(0.5, LeadIntakeService.amountsInCr('Below 50')[0], 'no unit: 10+ is lakh');
        System.assertEquals(0, LeadIntakeService.amountsInCr('no idea').size());

        System.assertEquals(null, LeadIntakeService.budgetRange('no idea'));
        System.assertEquals(null, LeadIntakeService.budgetRange(null));
        for (Schema.PicklistEntry pe : Lead.Budget_Ranges__c.getDescribe().getPicklistValues()) {
            if (!pe.isActive()) continue;
            System.assertEquals(pe.getValue(), LeadIntakeService.budgetRange(pe.getLabel()), 'exact value');
            List<Decimal> b = LeadIntakeService.amountsInCr(pe.getLabel());
            if (b.size() == 2) {
                String below = 'Below ' + (b[1] * 100).stripTrailingZeros().toPlainString() + ' lakh';
                System.assertEquals(pe.getValue(), LeadIntakeService.budgetRange(below), below);
            }
            break;
        }

        System.assertEquals('Rare Earth', LeadIntakeService.recommendProject('Plot', null));
        System.assertEquals('H4', LeadIntakeService.recommendProject('Villa', 2.5));
        System.assertEquals('V4', LeadIntakeService.recommendProject('Apartment', 1.5));
        System.assertEquals('Curve', LeadIntakeService.recommendProject('Flat', 0.9));
        System.assertEquals(null, LeadIntakeService.recommendProject(null, 1));

        System.assertEquals(null, LeadIntakeService.resolvePicklist('Timeline_to_Buy__c', null));
        System.assertEquals(null, LeadIntakeService.resolvePicklist('No_Such_Field__c', 'x'));
    }
}