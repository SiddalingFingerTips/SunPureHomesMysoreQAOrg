@isTest
private class LeadOwnerUpdateAPITest {

    /* ------------------------- helpers ------------------------- */

    private static void setRest(String body) {
        RestRequest req = new RestRequest();
        req.requestURI  = '/services/apexrest/LeadOwnerUpdate/';
        req.httpMethod  = 'POST';
        req.requestBody = body == null ? null : Blob.valueOf(body);
        RestContext.request  = req;
        RestContext.response = new RestResponse();
    }

    private static Lead newLead(String lastName) {
        Lead l = new Lead(Primary_Phone_No__c = TestLeadData.mobile(), LastName = lastName, Company = 'Test Co ' + lastName);
        insert l;
        return l;
    }

      private static User newAgent() {
        Id pid = UserInfo.getProfileId();
        for (Profile p : [SELECT Id, Name FROM Profile
                          WHERE Name IN ('System Administrator', 'System-administrator')
                          LIMIT 1]) {
            pid = p.Id;
        }

        String uq = 'lou' + String.valueOf(Datetime.now().getTime());
        User u = new User(
            FirstName         = 'Owner',
            LastName          = 'Agent',
            Alias             = 'oagt',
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

    /** First active picklist value for a Lead field, or null. */
    private static String firstPick(String fieldApi) {
        Schema.SObjectField f = Lead.SObjectType.getDescribe().fields.getMap().get(fieldApi);
        if (f == null) return null;
        for (Schema.PicklistEntry pe : f.getDescribe().getPicklistValues()) {
            if (pe.isActive()) return pe.getValue();
        }
        return null;
    }

    /* ------------------------- happy path ------------------------- */

    @isTest
    static void testFullUpdateWithOwner() {
        User agent = newAgent();
        Lead l     = newLead('Full');

        Project__c pr = new Project__c(Name = 'BCS Test Project');
        insert pr;

        Boolean svCreated = false;
        try {
            insert new Site_Visit__c(Lead__c = l.Id);
            svCreated = true;
        } catch (Exception ignored) { /* org requires extra fields — skip SV assertions */ }

        Map<String, Object> body = new Map<String, Object>{
            'Lead ID'          => l.Id,
            'Agent Email'      => ' ' + agent.Email + '\n',
            'Email_Id'         => ' buyer@example.com ',
            'Project Name'     => 'BCS Test Project',
            'Alternate Number' => '9876543210',
            'City'             => 'Hyderabad',
            'Budget'           => '50L - 60L',
            'Property Type'    => '🏠 Plot',
            'Timeline'         => firstPick('Timeline_to_Buy__c'),
            'Purpose'          => firstPick('Purpose_of_Purchase__c'),
            'Source'           => firstPick('Lead_Sub_Source__c'),
            'Remarks'          => 'Called\tcustomer\nwants site visit'
        };

        setRest(JSON.serialize(body));
        Test.startTest();
        LeadOwnerUpdateAPI.Res r = LeadOwnerUpdateAPI.updateOwner();
        Test.stopTest();

        System.assertEquals(true, r.success, r.message);
        System.assertEquals(200, RestContext.response.statusCode, 'status');
        System.assertEquals(true, r.ownerAssigned, 'owner should be assigned');
        System.assertEquals(agent.Id, r.ownerId, 'owner id');
        System.assertEquals(true, r.projectMatched, 'project matched');
        System.assertEquals(pr.Id, r.projectId, 'project id');
        System.assert(r.fieldsUpdated.contains('Email'), 'Email updated');
        System.assert(r.fieldsUpdated.contains('Plot_Range__c'), 'plot range set for Plot type');
        System.assert(r.fieldsUpdated.contains('Description'), 'notes appended');

        Lead after = [SELECT OwnerId, Assign_To__c, Round_Robin__c, Email, City__c,
                             Property_Type__c, Project__c, Description
                      FROM Lead WHERE Id = :l.Id];
        System.assertEquals(agent.Id, after.OwnerId, 'lead owner');
        System.assertEquals(agent.Id, after.Assign_To__c, 'assign to');
        System.assertEquals(false, after.Round_Robin__c, 'round robin cleared');
        System.assertEquals('buyer@example.com', after.Email, 'email trimmed');
        System.assertEquals(pr.Id, after.Project__c, 'project lookup');
        System.assert(after.Description.contains('LeadOwnerUpdate'), 'stamp present');

        if (svCreated) {
            // Site Visits stay with the Sales Manager; the new Lead owner is their Sales Coordinator
            System.assertEquals(0, r.siteVisitsUpdated, 'site visit owner not changed by the API');
            System.assertEquals(agent.Id,
                [SELECT Sales_Coordinator__c FROM Site_Visit__c WHERE Lead__c = :l.Id LIMIT 1].Sales_Coordinator__c,
                'site visit Sales Coordinator follows the Lead owner');
        }
    }

    /* ------------------------- owner-less / partial ------------------------- */

    @isTest
    static void testDetailsOnlyNoAgentKey() {
        Lead l = newLead('NoAgent');
        setRest(JSON.serialize(new Map<String, Object>{
            'leadId' => l.Id,
            'city'   => 'Chennai'
        }));

        LeadOwnerUpdateAPI.Res r = LeadOwnerUpdateAPI.updateOwner();

        System.assertEquals(true, r.success, r.message);
        System.assertEquals(false, r.ownerAssigned, 'no owner supplied');
        System.assertEquals(null, r.ownerId, 'owner id null');
        System.assertEquals(0, r.siteVisitsUpdated, 'no SV touched');
        System.assert(r.message.contains('owner not supplied'), 'message notes missing owner');
        System.assertEquals('Chennai', [SELECT City__c FROM Lead WHERE Id = :l.Id].City__c, 'city');
    }

    @isTest
    static void testUnknownAgentEmailStillUpdatesFields() {
        Lead l = newLead('UnknownAgent');
        setRest(JSON.serialize(new Map<String, Object>{
            'leadId'     => l.Id,
            'agentEmail' => 'nobody@nowhere.invalid',
            'budget'     => '80L'
        }));

        LeadOwnerUpdateAPI.Res r = LeadOwnerUpdateAPI.updateOwner();

        System.assertEquals(true, r.success, r.message);
        System.assertEquals(false, r.ownerAssigned, 'owner unchanged');
        Boolean flagged = false;
        for (String u : r.unmapped) { if (u.contains('Agent email not found')) flagged = true; }
        System.assertEquals(true, flagged, 'unknown agent reported in unmapped');
        System.assertEquals('80L',
            [SELECT Price_Range__c FROM Lead WHERE Id = :l.Id].Price_Range__c, 'budget still set');
    }

    @isTest
    static void testNoChangesRequired() {
        Lead l = newLead('NoChange');
        setRest('{"leadId":"' + l.Id + '","notes":"skip","city":"n/a","budget":"null"}');

        LeadOwnerUpdateAPI.Res r = LeadOwnerUpdateAPI.updateOwner();

        System.assertEquals(true, r.success, r.message);
        System.assertEquals(0, r.fieldsUpdated.size(), 'sentinel values ignored');
        System.assert(r.message.contains('No changes required'), r.message);
    }

    @isTest
    static void testSameOwnerNotReassigned() {
        User agent = newAgent();
        Lead l = new Lead(Primary_Phone_No__c = TestLeadData.mobile(), LastName = 'SameOwner', Company = 'Same Co', OwnerId = agent.Id);
        insert l;

        setRest(JSON.serialize(new Map<String, Object>{
            'leadId'     => l.Id,
            'agentEmail' => agent.Email
        }));

        LeadOwnerUpdateAPI.Res r = LeadOwnerUpdateAPI.updateOwner();

        System.assertEquals(true, r.success, r.message);
        System.assertEquals(false, r.ownerAssigned, 'owner already correct');
        System.assertEquals(agent.Id, r.ownerId, 'owner still resolved');
    }

    /* ------------------------- unmapped / project miss ------------------------- */

    @isTest
    static void testProjectNotFoundAndUnmappedPicklists() {
        Lead l = newLead('Unmapped');
        setRest(JSON.serialize(new Map<String, Object>{
            'leadId'       => l.Id,
            'projectName'  => 'Ghost Project ' + Datetime.now().getTime(),
            'timeline'     => 'ZZZ_NOT_A_VALUE',
            'purpose'      => 'ZZZ_NOT_A_VALUE',
            'heardFrom'    => 'ZZZ_NOT_A_VALUE'
        }));

        LeadOwnerUpdateAPI.Res r = LeadOwnerUpdateAPI.updateOwner();

        System.assertEquals(true, r.success, r.message);
        System.assertEquals(false, r.projectMatched, 'ghost project not matched');
        System.assertEquals(null, r.projectId, 'no project id');
        System.assert(r.fieldsUpdated.contains('Project_Name__c'), 'text name still written');
        Boolean flagged = false;
        for (String u : r.unmapped) { if (u.contains('Project not found')) flagged = true; }
        System.assertEquals(true, flagged, 'project miss reported');
        System.assertEquals(true, r.fieldsUpdated.contains('Description'), 'unmapped appended');
    }

    @isTest
    static void testDescriptionKeepTail() {
        Lead l = new Lead(Primary_Phone_No__c = TestLeadData.mobile(), LastName = 'LongDesc', Company = 'Long Co',
                          Description = 'X'.repeat(32000));
        insert l;

        setRest(JSON.serialize(new Map<String, Object>{
            'leadId' => l.Id,
            'notes'  => 'appended tail note'
        }));

        LeadOwnerUpdateAPI.Res r = LeadOwnerUpdateAPI.updateOwner();

        System.assertEquals(true, r.success, r.message);
        Lead after = [SELECT Description FROM Lead WHERE Id = :l.Id];
        System.assertEquals(32000, after.Description.length(), 'trimmed to DESC_MAX');
        System.assertEquals(true, after.Description.endsWith('appended tail note'), 'tail kept');
    }

    /* ------------------------- failure paths ------------------------- */

    @isTest
    static void testEmptyBody() {
        setRest('');
        LeadOwnerUpdateAPI.Res r = LeadOwnerUpdateAPI.updateOwner();
        System.assertEquals(false, r.success, 'empty body rejected');
        System.assertEquals('Empty request body', r.message, 'message');
        System.assertEquals(400, RestContext.response.statusCode, 'status');
    }

    @isTest
    static void testMalformedJson() {
        setRest('{"leadId":');
        LeadOwnerUpdateAPI.Res r = LeadOwnerUpdateAPI.updateOwner();
        System.assertEquals(false, r.success, 'malformed rejected');
        System.assertEquals(true, r.message.startsWith('Malformed JSON body'), r.message);
        System.assertEquals(1,
            [SELECT COUNT() FROM Integration_Log__c WHERE Apex_Class__c = 'LeadOwnerUpdateAPI'],
            'error logged');
    }

    @isTest
    static void testBodyNotAnObject() {
        setRest('["a","b"]');
        LeadOwnerUpdateAPI.Res r = LeadOwnerUpdateAPI.updateOwner();
        System.assertEquals(false, r.success, 'array rejected');
        System.assertEquals('Body must be a JSON object', r.message, 'message');
    }

    @isTest
    static void testMissingLeadId() {
        setRest('{"agentEmail":"a@b.com"}');
        LeadOwnerUpdateAPI.Res r = LeadOwnerUpdateAPI.updateOwner();
        System.assertEquals(false, r.success, 'leadId required');
        System.assertEquals('leadId is required', r.message, 'message');
    }

    @isTest
    static void testInvalidLeadId() {
        setRest('{"leadId":"NOT_AN_ID"}');
        LeadOwnerUpdateAPI.Res r = LeadOwnerUpdateAPI.updateOwner();
        System.assertEquals(false, r.success, 'bad id rejected');
        System.assertEquals(true, r.message.startsWith('Invalid leadId'), r.message);
    }

    @isTest
    static void testIdNotALead() {
        setRest('{"leadId":"' + UserInfo.getUserId() + '"}');
        LeadOwnerUpdateAPI.Res r = LeadOwnerUpdateAPI.updateOwner();
        System.assertEquals(false, r.success, 'wrong sobject rejected');
        System.assertEquals(true, r.message.startsWith('Id is not a Lead'), r.message);
    }

    @isTest
    static void testLeadNotFound() {
        Lead l = newLead('Deleted');
        Id gone = l.Id;
        delete l;
        Database.emptyRecycleBin(new List<Id>{ gone });

        setRest('{"leadId":"' + gone + '"}');
        LeadOwnerUpdateAPI.Res r = LeadOwnerUpdateAPI.updateOwner();

        System.assertEquals(false, r.success, 'missing lead rejected');
        System.assertEquals(true, r.message.startsWith('Lead not found'), r.message);
    }

    @isTest
    static void testConvertedLead() {
        List<LeadStatus> st = [SELECT MasterLabel FROM LeadStatus WHERE IsConverted = true LIMIT 1];
        if (st.isEmpty()) return;

        Lead l = newLead('Converted');
        Database.LeadConvert lc = new Database.LeadConvert();
        lc.setLeadId(l.Id);
        lc.setConvertedStatus(st[0].MasterLabel);
        lc.setDoNotCreateOpportunity(true);
        try {
            Database.convertLead(lc, true);
        } catch (Exception ignored) {
            return; // org validation blocks conversion in test context
        }

        setRest('{"leadId":"' + l.Id + '"}');
        LeadOwnerUpdateAPI.Res r = LeadOwnerUpdateAPI.updateOwner();

        System.assertEquals(false, r.success, 'converted lead rejected');
        System.assertEquals(true, r.message.startsWith('Lead already converted'), r.message);
    }
}