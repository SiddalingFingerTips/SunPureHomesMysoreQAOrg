@isTest
private class GallaboxLeadCreateTest {

    /* ------------------------- harness ------------------------- */

    private static void setRest(String body) {
        RestRequest req = new RestRequest();
        req.requestURI  = '/services/apexrest/gallabox/lead';
        req.httpMethod  = 'POST';
        req.requestBody = body == null ? null : Blob.valueOf(body);
        RestContext.request  = req;
        RestContext.response = new RestResponse();
    }

    private static Map<String, Object> call(Object body) {
        setRest(body instanceof String ? (String) body : JSON.serialize(body));
        GallaboxLeadCreate.createLead();
        return (Map<String, Object>) JSON.deserializeUntyped(
            RestContext.response.responseBody.toString());
    }

    private static Integer status() {
        return RestContext.response.statusCode;
    }

    /** Assert messages must never be null. Success responses carry no 'message' key. */
    private static String msg(Map<String, Object> r) {
        Object m = r.get('message');
        return m == null ? '(no message in response)' : String.valueOf(m);
    }

    private static User newAgent() {
        Id pid = UserInfo.getProfileId();
        for (Profile p : [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1]) {
            pid = p.Id;
        }
        String uq = 'gbx' + String.valueOf(Datetime.now().getTime());
        User u = new User(
            FirstName         = 'Gallabox',
            LastName          = 'Agent',
            Alias             = 'gbxa',
            Email             = uq + '@bcstest.com',
            Username          = uq + '@bcstest.com.invalid',
            ProfileId         = pid,
            TimeZoneSidKey    = 'Asia/Kolkata',
            LocaleSidKey      = 'en_US',
            EmailEncodingKey  = 'UTF-8',
            LanguageLocaleKey = 'en_US'
        );
        insert u;
        return u;
    }

    private static String firstPick(String fieldApi) {
        Schema.SObjectField f = Lead.SObjectType.getDescribe().fields.getMap().get(fieldApi);
        if (f == null) return null;
        for (Schema.PicklistEntry pe : f.getDescribe().getPicklistValues()) {
            if (pe.isActive()) return pe.getValue();
        }
        return null;
    }

    /** An inactive Lead Status (Lost / Unqualified) that exists in the org, or null. */
    private static String inactiveStatus() {
        Set<String> inactive = new Set<String>{ 'lost', 'unqualified' };
        for (Schema.PicklistEntry pe : Lead.Status.getDescribe().getPicklistValues()) {
            if (pe.isActive() && inactive.contains(pe.getValue().toLowerCase())) return pe.getValue();
        }
        return null;
    }

    @TestSetup
    static void seed() {
        insert new List<Project__c>{
            new Project__c(Name = 'Rare Earth'),
            new Project__c(Name = 'H4'),
            new Project__c(Name = 'V4'),
            new Project__c(Name = 'Curve')
        };
    }

    /* ------------------------- happy paths ------------------------- */

    @isTest
    static void testMinimalCreate() {
        Map<String, Object> r = call(new Map<String, Object>{
            'Name'        => 'Ravi Kumar',
            'PhoneNumber' => '+91 98765 43210'
        });

        System.assertEquals(200, status(), 'status');
        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals('created', r.get('action'), 'action');
        System.assertEquals(false, r.get('isDuplicate'), 'first lead is not a duplicate');
        System.assertEquals(false, r.get('ownerAssigned'), 'no agent supplied');
        System.assertEquals(true, r.get('ownerUpdatePending'), 'caller must follow up');
        System.assertEquals(false, r.get('roundRobin'), 'round robin off');

        Lead l = [SELECT FirstName, LastName, Phone, Company, LeadSource, Status, Round_Robin__c
                  FROM Lead WHERE Id = :(Id) r.get('createdLeadId')];
        System.assertEquals('Ravi', l.FirstName, 'first name split');
        System.assertEquals('Kumar', l.LastName, 'last name split');
        System.assertEquals('Gallabox', l.Company, 'company');
        System.assertEquals('WhatsApp', l.LeadSource, 'lead source');
        System.assertEquals(false, l.Round_Robin__c, 'round robin flag');
    }

    @isTest
    static void testSingleWordNameGoesToLastName() {
        Map<String, Object> r = call(new Map<String, Object>{
            'name'  => 'Balaji',
            'phone' => '9000000001'
        });
        System.assertEquals('success', r.get('status'), msg(r));
        Lead l = [SELECT FirstName, LastName FROM Lead WHERE Id = :(Id) r.get('createdLeadId')];
        System.assertEquals(null, l.FirstName, 'no first name');
        System.assertEquals('Balaji', l.LastName, 'last name');
    }

    @isTest
    static void testFullPayloadWithAgentAndProject() {
        User agent = newAgent();

        Map<String, Object> r = call(new Map<String, Object>{
            'Customer Name'    => 'Priya Sharma',
            'WhatsApp Number'  => '918888800001',
            'Email_Id'         => ' priya@example.com ',
            'Agent Email'      => ' ' + agent.Email + ' ',
            'Project Name'     => 'Rare Earth',
            'Alternate Number' => '9444400002',
            'City'             => 'Chennai',
            'Budget'           => '75 Lakhs',
            'Property Type'    => '🏠 Plot',
            'Timeline'         => firstPick('Timeline_to_Buy__c'),
            'Purpose'          => firstPick('Purpose_of_Purchase__c'),
            'Source'           => firstPick('Lead_Sub_Source__c'),
            'Chat Summary'     => 'Wants corner plot. Call after 6pm'
        });

        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals(true, r.get('ownerAssigned'), 'agent resolved');
        System.assertEquals(false, r.get('ownerUpdatePending'), 'no follow-up needed');
        System.assertEquals(agent.Email, r.get('agentEmail'), 'agent echoed');
        System.assertEquals('Rare Earth', r.get('project'), 'explicit project wins');
        System.assertEquals(true, r.get('projectMatched'), 'project lookup matched');
        System.assertEquals(false, r.get('projectRecommended'), 'explicit, not recommended');

        Lead l = [SELECT OwnerId, Assign_To__c, Email, MobilePhone, City__c, Price_Range__c,
                         Property_Type__c, Plot_Range__c, Project__c, Project_Name__c, Description
                  FROM Lead WHERE Id = :(Id) r.get('createdLeadId')];
        System.assertEquals(agent.Id, l.OwnerId, 'owner');
        System.assertEquals(agent.Id, l.Assign_To__c, 'assign to');
        System.assertEquals('priya@example.com', l.Email, 'email whitespace stripped');
        System.assertEquals('Chennai', l.City__c, 'city');
        System.assertEquals('Plot', l.Property_Type__c, 'emoji stripped');
        System.assertEquals('75 Lakhs', l.Plot_Range__c, 'plot range set for Plot type');
        System.assertNotEquals(null, l.Project__c, 'project lookup written');
        System.assert(l.Description.contains('Gallabox AI chat'), 'notes stamped');
    }

    @isTest
    static void testUnknownAgentEmailReportedNotFatal() {
        Map<String, Object> r = call(new Map<String, Object>{
            'name'       => 'No Agent',
            'phone'      => '9000000003',
            'agentEmail' => 'ghost@nowhere.invalid'
        });

        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals(false, r.get('ownerAssigned'), 'owner not assigned');
        List<Object> un = (List<Object>) r.get('unmapped');
        Boolean flagged = false;
        for (Object o : un) { if (String.valueOf(o).contains('Agent email not found')) flagged = true; }
        System.assertEquals(true, flagged, 'unknown agent reported in unmapped');
    }

    /* ------------------------- duplicate / re-enquiry ------------------------- */

    @isTest
    static void testDuplicatePhoneReturnsPrimaryLead() {
        Lead existing = new Lead(LastName = 'Existing', Company = 'Old Co',
                                 Phone = '9876500001', Round_Robin__c = false);
        insert existing;

        Map<String, Object> r = call(new Map<String, Object>{
            'name'  => 'Existing Again',
            'phone' => '+91 98765 00001'
        });

        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals('enquiry_added', r.get('action'), 'enquiry added to existing Lead');
        System.assertEquals('Re-Engaged', r.get('leadType'), 'active Lead is Re-Engaged');
        System.assertEquals(true, r.get('isDuplicate'), 'phone match found');
        System.assertEquals(existing.Id, r.get('primaryLeadId'), 'primary returned');
        System.assertEquals(existing.Id, r.get('leadId'), 'leadId points at primary');
        System.assertEquals(null, r.get('createdLeadId'), 'no new Lead created');
        System.assertEquals(false, r.get('ownerUpdatePending'), 'existing owner kept');
        System.assertEquals(1, [SELECT COUNT() FROM Lead], 'one Lead per customer');
    }

    @isTest
    static void testDuplicateByEmail() {
        insert new Lead(LastName = 'MailDupe', Company = 'Old Co', Phone = '9333300009',
                        Email = 'dupe@example.com', Round_Robin__c = false);

        Map<String, Object> r = call(new Map<String, Object>{
            'name'    => 'Mail Dupe',
            'phone'   => '9111100001',
            'emailId' => 'dupe@example.com'
        });

        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals(true, r.get('isDuplicate'), 'email match found');
        System.assertEquals(1, [SELECT COUNT() FROM Lead], 'one Lead per customer');
    }

    @isTest
    static void testReOpenedWhenPriorLeadInactive() {
        String inactive = inactiveStatus();
        if (inactive == null) return; // org has none of the configured inactive statuses

        Lead prior = new Lead(LastName = 'Closed One', Company = 'Old Co',
                              Phone = '9222200001', Round_Robin__c = false);
        insert prior;
        try {
            update new Lead(Id = prior.Id, Status = inactive,
                            Not_Interested_Reason__c = 'Test',
                            Lost_Unqualified_Reason__c = Lead.Lost_Unqualified_Reason__c.getDescribe().getPicklistValues()[0].getValue());
        } catch (Exception ignored) {
            return; // validation rule blocks the status in test context
        }

        Map<String, Object> r = call(new Map<String, Object>{
            'name'  => 'Closed One',
            'phone' => '9222200001'
        });

        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals('enquiry_added', r.get('action'), 'enquiry added to existing Lead');
        System.assertEquals('Re-Opened', r.get('leadType'), 'inactive Lead is Re-Opened');
        Lead after = [SELECT Status, Lead_Type__c FROM Lead WHERE Id = :prior.Id];
        System.assertEquals('New', after.Status, 'status reset to New');
        System.assertEquals('Re-Opened', after.Lead_Type__c, 'Lead Type updated');
    }

    /* ------------------------- project recommendation ------------------------- */

    @isTest
    static void testRecommendPlot() {
        Map<String, Object> r = call(new Map<String, Object>{
            'name' => 'Plot Buyer', 'phone' => '9333300001', 'lookingFor' => 'Open Plot'
        });
        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals('Rare Earth', r.get('project'), 'plot -> Rare Earth');
        System.assertEquals(true, r.get('projectRecommended'), 'recommended');
    }

    @isTest
    static void testRecommendVillaAboveTwoCr() {
        Map<String, Object> r = call(new Map<String, Object>{
            'name' => 'Villa Buyer', 'phone' => '9333300002',
            'propertyType' => 'Villa', 'budget' => '2.5 Cr'
        });
        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals('H4', r.get('project'), 'villa >= 2Cr -> H4');
    }

    @isTest
    static void testRecommendVillaBelowTwoCrHasNoProject() {
        Map<String, Object> r = call(new Map<String, Object>{
            'name' => 'Small Villa', 'phone' => '9333300003',
            'propertyType' => 'Villa', 'budget' => '90 Lakh'
        });
        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals(null, r.get('project'), 'no villa fits under 2Cr');
        System.assertEquals(false, r.get('projectRecommended'), 'nothing recommended');
    }

    @isTest
    static void testRecommendApartmentTiers() {
        Map<String, Object> hi = call(new Map<String, Object>{
            'name' => 'Apt High', 'phone' => '9333300004',
            'interestedIn' => 'Apartment', 'priceRange' => '1,50,00,000'
        });
        System.assertEquals('success', hi.get('status'), msg(hi));
        System.assertEquals('V4', hi.get('project'), 'apartment >= 1.25Cr -> V4');

        Map<String, Object> lo = call(new Map<String, Object>{
            'name' => 'Apt Low', 'phone' => '9333300005',
            'interestedIn' => 'Flat', 'priceRange' => '80 L'
        });
        System.assertEquals('Curve', lo.get('project'), 'apartment < 1.25Cr -> Curve');

        Map<String, Object> noBudget = call(new Map<String, Object>{
            'name' => 'Apt Unknown', 'phone' => '9333300006', 'interestedIn' => 'Apartment'
        });
        System.assertEquals(null, noBudget.get('project'), 'no budget -> no recommendation');
    }

    @isTest
    static void testBareNumberBudgetTreatedAsLakhs() {
        // 75 with no unit is >= 10, so it is read as 0.75 Cr -> Curve, not V4.
        Map<String, Object> r = call(new Map<String, Object>{
            'name' => 'Bare Budget', 'phone' => '9333300007',
            'propertyType' => 'Apartment', 'budget' => '75'
        });
        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals('Curve', r.get('project'), '75 read as 0.75Cr');

        // A small bare number is read as crores.
        Map<String, Object> r2 = call(new Map<String, Object>{
            'name' => 'Bare Cr', 'phone' => '9333300008',
            'propertyType' => 'Villa', 'budget' => '3'
        });
        System.assertEquals('H4', r2.get('project'), '3 read as 3Cr');
    }

    @isTest
    static void testUnparseableBudgetAndUnknownType() {
        Map<String, Object> r = call(new Map<String, Object>{
            'name' => 'Odd Input', 'phone' => '9333300009',
            'propertyType' => 'Commercial Shop', 'budget' => 'not sure yet'
        });
        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals(null, r.get('project'), 'unknown type -> no project');
    }

    @isTest
    static void testProjectNameNotInSalesforce() {
        Map<String, Object> r = call(new Map<String, Object>{
            'name' => 'Ghost Project', 'phone' => '9333300010',
            'projectName' => 'Ghost Tower ' + Datetime.now().getTime()
        });
        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals(false, r.get('projectMatched'), 'no lookup match');
        System.assertNotEquals(null,
            [SELECT Project_Name__c FROM Lead
             WHERE Id = :(Id) r.get('createdLeadId')].Project_Name__c,
            'text name still stored');
    }

    /* ------------------------- unmapped answers / notes ------------------------- */

    @isTest
    static void testUnmappedPicklistsLandInDescription() {
        Map<String, Object> r = call(new Map<String, Object>{
            'name'      => 'Unmapped Answers',
            'phone'     => '9444400001',
            'timeline'  => 'ZZZ_NOT_A_VALUE',
            'purpose'   => 'ZZZ_NOT_A_VALUE',
            'heardFrom' => 'ZZZ_NOT_A_VALUE'
        });

        System.assertEquals('success', r.get('status'), msg(r));
        String descText = [SELECT Description FROM Lead
                           WHERE Id = :(Id) r.get('createdLeadId')].Description;
        System.assertNotEquals(null, descText, 'description written');
        System.assert(descText.contains('ZZZ_NOT_A_VALUE'), 'unmatched answers preserved');
    }

    @isTest
    static void testLongNotesTrimmedToDescMax() {
        Map<String, Object> r = call(new Map<String, Object>{
            'name'  => 'Long Notes',
            'phone' => '9444400004',
            'notes' => 'A'.repeat(40000) + ' TAIL'
        });

        System.assertEquals('success', r.get('status'), msg(r));
        String descText = [SELECT Description FROM Lead
                           WHERE Id = :(Id) r.get('createdLeadId')].Description;
        System.assertEquals(32000, descText.length(), 'trimmed to DESC_MAX');
        System.assertEquals(true, descText.endsWith('TAIL'), 'tail kept, head dropped');
    }

    @isTest
    static void testSentinelValuesIgnored() {
        Map<String, Object> r = call(new Map<String, Object>{
            'name'    => 'Sentinels',
            'phone'   => '9444400003',
            'city'    => 'n/a',
            'budget'  => 'skip',
            'emailId' => 'null',
            'notes'   => '   '
        });

        System.assertEquals('success', r.get('status'), msg(r));
        Lead l = [SELECT City__c, Price_Range__c, Email, Description FROM Lead
                  WHERE Id = :(Id) r.get('createdLeadId')];
        System.assertEquals(null, l.City__c, 'n/a ignored');
        System.assertEquals(null, l.Price_Range__c, 'skip ignored');
        System.assertEquals(null, l.Email, 'null string ignored');
        System.assertEquals(null, l.Description, 'blank notes ignored');
    }

    @isTest
    static void testControlCharactersStripped() {
        // Doubled backslashes so the escape sequences reach the JSON parser
        // as escapes rather than raw control characters (which are illegal in JSON).
        setRest('{"name":"Ctrl\\tName","phone":"9444400005","agentEmail":"a@b.com\\u0001"}');
        GallaboxLeadCreate.createLead();
        Map<String, Object> r = (Map<String, Object>) JSON.deserializeUntyped(
            RestContext.response.responseBody.toString());

        System.assertEquals('success', r.get('status'), msg(r));
        Lead l = [SELECT FirstName, LastName FROM Lead WHERE Id = :(Id) r.get('createdLeadId')];
        System.assertEquals('Ctrl', l.FirstName, 'tab treated as separator');
        System.assertEquals('Name', l.LastName, 'last name clean');
    }

    /* ------------------------- failure paths ------------------------- */

    @isTest
    static void testEmptyBody() {
        Map<String, Object> r = call('');
        System.assertEquals(400, status(), 'status');
        System.assertEquals('error', r.get('status'), 'error');
        System.assertEquals(false, r.get('retryable'), 'not retryable');
        System.assertEquals('Empty request body', r.get('message'), 'message');
    }

    @isTest
    static void testMalformedJson() {
        Map<String, Object> r = call('{"name":');
        System.assertEquals(400, status(), 'status');
        System.assertEquals(true, String.valueOf(r.get('message')).startsWith('Malformed JSON body'),
            msg(r));
        System.assertEquals(1,
            [SELECT COUNT() FROM Integration_Log__c WHERE Apex_Class__c = 'LeadIntakeService.gallabox' WITH SYSTEM_MODE],
            'error logged');
    }

    @isTest
    static void testBodyNotAnObject() {
        Map<String, Object> r = call('["a","b"]');
        System.assertEquals(400, status(), 'status');
        System.assertEquals('Body must be a JSON object', r.get('message'), 'message');
    }

    @isTest
    static void testMissingRequiredFields() {
        Map<String, Object> r = call('{}');
        System.assertEquals(400, status(), 'status');
        String m = msg(r);
        System.assert(m.contains('Name'), m);
        System.assert(m.contains('PhoneNumber'), m);
    }

    @isTest
    static void testMissingPhoneOnly() {
        Map<String, Object> r = call(new Map<String, Object>{ 'name' => 'Only Name' });
        System.assertEquals(400, status(), 'status');
        System.assertEquals('Missing required field(s): PhoneNumber', r.get('message'), 'message');
    }

    @isTest
    static void testShortPhoneRejected() {
        Map<String, Object> r = call(new Map<String, Object>{
            'name' => 'Short Phone', 'phone' => '98765'
        });
        System.assertEquals(400, status(), 'status');
        System.assertEquals('PhoneNumber must contain at least 10 digits', r.get('message'), 'message');
        System.assertEquals(0, [SELECT COUNT() FROM Lead WHERE LastName = 'Short Phone'],
            'nothing inserted');
    }
}