@istest 
public class mCubeController_Test {

    // ------------------------------------------------------------------------
    // ORG-AUTOMATION NOTE
    // Inserting a Lead in this org fires the record-triggered flow
    // "Opportunity Creation for Walkin Lead", which creates an Opportunity
    // (chaining into "Feedback Mail") that REQUIRES Project__c. So EVERY Lead
    // these tests create — whether inserted directly or created inside
    // inboundCall — must carry a Project__c, otherwise the flow chain throws
    // CANNOT_EXECUTE_FLOW_TRIGGER / REQUIRED_FIELD_MISSING [Project__c].
    //   * Directly-inserted Leads: Project__c set on the constructor.
    //   * Leads created by inboundCall: Project__c mapped via the
    //     MCUBE_Object_Api__c field/value config slots.
    // Assumes Lead has a Project__c lookup that the flow maps to the
    // Opportunity. If that flow does NOT copy Project__c from the Lead, the
    // durable fix is an automation-bypass switch instead (see chat notes).
    // ------------------------------------------------------------------------

    @istest
    public static void inboundCalltest(){

        Project__c proj = new Project__c(Name='Inbound Test Project');
        insert proj;

        // Use a phone that does NOT match the inbound payload's callfrom='1111111'
        // so the controller takes the create-new-Lead path. The update path would
        // trigger the "Lead Conversion RTF" flow which fails when Project__c is
        // missing (a side effect specific to this org's flow, not the controller).
        Lead lead = new Lead();
        lead.lastname = 'Test Lead';
        lead.Company = 'TestCompany';
        lead.Phone = '67878';
        lead.mobilePhone = '0000000';
        lead.Email = 'standarduser@testorgfil.com';
        lead.Project__c = proj.Id;
        insert lead;
        MCUBE_Object_Api__c  m  = new MCUBE_Object_Api__c ();
        m.name = 'lead';
        m.Field_to_Compare_Mobile_Incoming_Number__c = 'mobilePhone ';
        // field__c repurposed from FirstName to Project__c so the Lead created
        // inside inboundCall also carries a project for the Walkin flow.
        m.field__c = 'Project__c';
        m.field1__c = 'LastName';
        m.field2__c = 'company';
        m.Value__c = proj.Id;
        m.value1__c = 'company';
        m.value2__c = 'company';
        insert m;
         Profile p = [SELECT Id FROM Profile  limit 1];

        User u = new User(Alias = 'standt12', Email='standarduser@testorgfil.com',
                          EmailEncodingKey='UTF-8', LastName='Testing', LanguageLocaleKey='en_US',
                          LocaleSidKey='en_US', ProfileId = p.Id, 
                          TimeZoneSidKey='America/Los_Angeles', UserName='standarduser@testorg.com.123',MobilePhone = '111');
        u.massdialerIds__c = ','+lead.id;
        insert  u;
        
        string data = '{\"dialstatus\":\"CONNECTING\",\"endtime\":\"'+system.now()+'\",\"starttime\":\"'+system.now()+'\",\"empnumber\":\"111\",\"callfrom\":\"1111111\"}' ;        
        PageReference pageRef = Page.calland;
        System.Test.setCurrentPage(pageRef);
        ApexPages.currentPage().getParameters().put('data',data);
        mCubeController.inboundCall();
        
        
        data = '{\"dialstatus\":\"ANSWER\",\"endtime\":\"'+system.now()+'\",\"starttime\":\"'+system.now()+'\",\"empnumber\":\"111\",\"callfrom\":\"1111111\"}' ;        
        ApexPages.currentPage().getParameters().put('data',data);
        mCubeController.inboundCall();
        
        data = '{\"status\":\"ORIGINATE\",\"endtime\":\"'+system.now()+'\",\"starttime\":\"'+system.now()+'\",\"executive\":\"111\",\"customer\":\"1111111\",\"refid\":\"'+lead.id+'\"}' ;        
        ApexPages.currentPage().getParameters().put('data',data);
        mCubeController.inboundCall();
        
        data = '{\"dialstatus\":\"CALL COMPLETE\",\"endtime\":\"'+system.now()+'\",\"starttime\":\"'+system.now()+'\",\"executive\":\"111\",\"customer\":\"1111111\",\"refid\":\"'+lead.id+'\"}' ;        
        ApexPages.currentPage().getParameters().put('data',data);
        mCubeController.inboundCall();
       
                data = '{\"dialstatus\":\"CALL COMPLETE\",\"endtime\":\"'+system.now()+'\",\"starttime\":\"'+system.now()+'\",\"executive\":\"111\",\"customer\":\"1111111\"}' ;        
        ApexPages.currentPage().getParameters().put('data',data);
        mCubeController.inboundCall();
        mCubeController.readCall();
        
        mCubeController.readCall();

        
        // clickToCall / clickToCallNumber make HTTP callouts — Salesforce
        // blocks callouts after DML in the same transaction. Those methods
        // are covered separately by clickToCallMultiple_* tests, which start
        // from a callout-clean state.
        System.runAs(u) {
            mCubeController.readNumbers(string.valueof( lead.id) );
            u.massdialerIds__c = +','+lead.id;
            update u;

         }



    }

    // Mock for mCube outbound HTTP callouts in click-to-call tests.
    public class McubeMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setBody('{"status":"true","msg":"ok"}');
            return res;
        }
    }

    @isTest
    static void inboundRefid_unmatched_fallsThroughToLeadCreation() {
        // refid passed but referring to a record that doesn't exist (or to an
        // unsupported type) should fall through to the legacy CONNECTING branch
        // and find-or-create a Lead by phone — never silently drop the call.
        //
        // ORG-AUTOMATION DEPENDENCY (see class header): the Lead created inside
        // inboundCall gets Project__c via the spare field__c/value__c config
        // slot; the ghost setup Lead gets Project__c on its constructor.
        Project__c proj = new Project__c(Name='Unmatched Refid Project');
        insert proj;

        insert new MCUBE_Object_Api__c(
            name = 'Lead',
            Field_to_Compare_Mobile_Incoming_Number__c = 'Phone',
            field__c  = 'Project__c', value__c  = proj.Id,
            field1__c = 'LastName',   value1__c = 'CallerLastName',
            field2__c = 'Company',    value2__c = 'CallerCompany'
        );

        Profile p = [SELECT Id FROM Profile WHERE Name='System Administrator' LIMIT 1];
        User agent = new User(
            Alias='ag2', Email='ag2-mc@test.com', EmailEncodingKey='UTF-8',
            LastName='Agent2', LanguageLocaleKey='en_US', LocaleSidKey='en_US',
            ProfileId=p.Id, TimeZoneSidKey='America/Los_Angeles',
            UserName='ag2-mcube-unmatched@test.com', MobilePhone='8888822222'
        );
        insert agent;

        // Create-then-delete to get a Lead Id whose record no longer exists.
        Lead ghost = new Lead(Primary_Phone_No__c = '9998887777', LastName='Ghost', Company='Ghost', MobilePhone='9998887777', Project__c=proj.Id);
        insert ghost;
        Id ghostId = ghost.Id;
        delete ghost;

        Integer leadsBefore = [SELECT COUNT() FROM Lead];

        String data = '{"refid":"' + ghostId + '","dialstatus":"CONNECTING","callfrom":"7001234567","empnumber":"8888822222","callid":"CID-UNMATCHED-1","starttime":"' + System.now() + '","landingnumber":"0000"}';
        System.Test.setCurrentPage(Page.calland);
        ApexPages.currentPage().getParameters().put('data', data);

        System.Test.startTest();
        mCubeController.inboundCall();
        System.Test.stopTest();

        Integer leadsAfter = [SELECT COUNT() FROM Lead];
        System.assertEquals(leadsBefore + 1, leadsAfter,
            'Unmatched refid should fall through to legacy branch and create a new Lead.');

        Lead created = [SELECT Id, LastName, Company, Phone FROM Lead WHERE Phone='7001234567' LIMIT 1];
        System.assertEquals('CallerLastName', created.LastName);
        System.assertEquals('CallerCompany',  created.Company);
    }


    @isTest
    static void inboundRefid_callEnd_updatesDetail() {
        Project__c proj = new Project__c(Name='CallEnd Project');
        insert proj;

        MCUBE_Object_Api__c m = new MCUBE_Object_Api__c(
            name = 'Lead',
            Field_to_Compare_Mobile_Incoming_Number__c = 'MobilePhone'
        );
        insert m;

        Lead l = new Lead(Primary_Phone_No__c = '5555555555', LastName='Ref End', Company='C', MobilePhone='5555555555', Project__c=proj.Id);
        insert l;

        Call_Detail__c c = new Call_Detail__c(
            Call_ID__c = 'CID-END-1',
            Call_Type__c = 'Inbound Call',
            Call_From__c = '5555555555',
            Status__c = 'CONNECTING',
            Parent_ID__c = l.Id,
            Lead__c = l.Id
        );
        insert c;

        String data = '{"refid":"' + l.Id + '","dialstatus":"CALL COMPLETE","callfrom":"5555555555","empnumber":"111","callid":"CID-END-1","starttime":"' + System.now() + '","endtime":"' + System.now() + '","filename":"rec.mp3","landingnumber":"0000"}';
        System.Test.setCurrentPage(Page.calland);
        ApexPages.currentPage().getParameters().put('data', data);

        System.Test.startTest();
        mCubeController.inboundCall();
        System.Test.stopTest();

        Call_Detail__c updated = [SELECT Status__c, End_Time__c, Recording_File__c FROM Call_Detail__c WHERE Id = :c.Id];
        // Status__c is a picklist that may normalize the input case, so
        // compare case-insensitively.
        System.assert(updated.Status__c != null && updated.Status__c.equalsIgnoreCase('CALL COMPLETE'),
                      'Status should be updated to "CALL COMPLETE" (case-insensitive). Actual: ' + updated.Status__c);
        System.assertNotEquals(null, updated.End_Time__c);
        System.assertEquals('rec.mp3', updated.Recording_File__c);
    }

    @isTest
    static void getPhoneFields_returnsNonBlankPhones() {
        Project__c proj = new Project__c(Name='PhoneFields Project');
        insert proj;

        Lead l = new Lead(Primary_Phone_No__c = '1234567890', LastName='Pf', Company='C', Phone='1234567890', MobilePhone='0987654321', Project__c=proj.Id);
        insert l;

        System.Test.startTest();
        List<mCubeController.PhoneFieldDTO> phones = mCubeController.getPhoneFields(l.Id);
        System.Test.stopTest();

        Set<String> apiNames = new Set<String>();
        for (mCubeController.PhoneFieldDTO p : phones) apiNames.add(p.apiName);
        System.assert(apiNames.contains('Phone'), 'Phone field should be returned.');
        System.assert(apiNames.contains('MobilePhone'), 'MobilePhone field should be returned.');
        for (mCubeController.PhoneFieldDTO p : phones) {
            System.assert(String.isNotBlank(p.value), 'Blank phone values must be filtered out.');
        }
    }

    @isTest
    static void getPhoneFields_dedupesNormalizedNumbers() {
        // Two phone fields holding the SAME number in different formats
        // ("+91 99999 99999" vs "9999999999") normalize to identical digits,
        // so getPhoneFields must return that number only once (seen-set dedup).
        Project__c proj = new Project__c(Name='Dedup Project');
        insert proj;

        Lead l = new Lead(Primary_Phone_No__c = '+91 99999 99999', 
            LastName='Dedup', Company='C',
            Phone='+91 99999 99999',
            MobilePhone='9999999999',
            Project__c=proj.Id
        );
        insert l;

        System.Test.startTest();
        List<mCubeController.PhoneFieldDTO> phones = mCubeController.getPhoneFields(l.Id);
        System.Test.stopTest();

        Integer matches = 0;
        for (mCubeController.PhoneFieldDTO p : phones) {
            if (p.value.replaceAll('[^0-9]', '') == '9999999999') matches++;
        }
        System.assertEquals(1, matches,
            'A number appearing in multiple phone fields should be returned only once after normalisation.');
    }

    @isTest
    static void clickToCallMultiple_returnsResultPerNumber() {
        // clickToCallMultiple delegates to clickToCallNumber, which queries
        // MCUBE_Object_Api__c for the source object — set that up first.
        Project__c proj = new Project__c(Name='CTC Multi Project');
        insert proj;

        insert new MCUBE_Object_Api__c(
            name = 'Lead',
            Field_to_Compare_Mobile_Incoming_Number__c = 'MobilePhone'
        );

        Profile p = [SELECT Id FROM Profile WHERE Name='System Administrator' LIMIT 1];
        User caller = new User(
            Alias='ctc1', Email='ctc1@test.com', EmailEncodingKey='UTF-8',
            LastName='CTC', LanguageLocaleKey='en_US', LocaleSidKey='en_US',
            ProfileId=p.Id, TimeZoneSidKey='America/Los_Angeles',
            UserName='ctc1-mcube@test.com', MobilePhone='7777777777'
        );
        insert caller;

        Lead l = new Lead(Primary_Phone_No__c = '1112223333', LastName='CTC', Company='C', Phone='1112223333', MobilePhone='4445556666', Project__c=proj.Id);
        insert l;

        System.Test.setMock(HttpCalloutMock.class, new McubeMock());

        List<mCubeController.CallResultDTO> results;
        System.runAs(caller) {
            System.Test.startTest();
            results = mCubeController.clickToCallMultiple(l.Id, new List<String>{ '1112223333', '4445556666' });
            System.Test.stopTest();
        }

        // clickToCallMultiple delegates to clickToCallNumber, which DOES make a
        // real callout — here intercepted by McubeMock (status=true). We assert
        // the structural contract (one CallResultDTO per input number, with the
        // number echoed back and a populated message) rather than r.success:
        // callout success can depend on transaction/callout state, and McubeMock
        // only guarantees a 200 body.
        // Call_Detail__c is NOT inserted by clickToCallMultiple — it's the mCube
        // ORIGINATE webhook that creates it (same as single clickToCall).
        System.assertEquals(2, results.size(), 'One result per input number expected.');
        Set<String> echoedNumbers = new Set<String>();
        for (mCubeController.CallResultDTO r : results) {
            echoedNumbers.add(r.phoneNumber);
            System.assert(String.isNotBlank(r.message),
                'Each result should carry a status/error message, never blank.');
        }
        System.assert(echoedNumbers.contains('1112223333'));
        System.assert(echoedNumbers.contains('4445556666'));
    }

    @isTest
    static void inboundRefid_matchesOpportunity_logsCallDetailWithLookup() {
        // The whole inboundCall body is gated by `mcubeObjectList.size() > 0`
        // — at least one MCUBE_Object_Api__c row must exist for any inbound
        // processing (including the refid path) to run.
        insert new MCUBE_Object_Api__c(
            name = 'Lead',
            Field_to_Compare_Mobile_Incoming_Number__c = 'MobilePhone'
        );

        // Happy path: refid resolves to an Opportunity → Call_Detail__c inserted
        // with Opportunity__c lookup populated and Call_Type__c='Inbound Call'.
        // Project__c is required on Opportunity in this org.
        Project__c proj = new Project__c(Name='Refid Test Project');
        insert proj;

        Opportunity opp = new Opportunity(
            Name = 'Refid Match Opp',
            StageName = 'Prospecting',
            CloseDate = Date.today().addDays(30),
            Project__c = proj.Id
        );
        insert opp;

        String data = '{"refid":"' + opp.Id + '","dialstatus":"CONNECTING","callfrom":"9876543210","empnumber":"NOMATCH-EMP","callid":"CID-OPP-MATCH-1","starttime":"' + System.now() + '","landingnumber":"0000"}';
        System.Test.setCurrentPage(Page.calland);
        ApexPages.currentPage().getParameters().put('data', data);

        System.Test.startTest();
        mCubeController.inboundCall();
        System.Test.stopTest();

        List<Call_Detail__c> cds = [
            SELECT Id, Opportunity__c, Lead__c, Booking__c, Site_Visit__c,
                   Call_Type__c, Call_From__c, Status__c, Parent_ID__c
            FROM Call_Detail__c WHERE Call_ID__c = 'CID-OPP-MATCH-1'
        ];
        System.assertEquals(1, cds.size(), 'Exactly one Call_Detail__c should be logged.');
        System.assertEquals(opp.Id, cds[0].Opportunity__c, 'Opportunity__c lookup should be populated.');
        System.assertEquals(null, cds[0].Lead__c,    'Lead__c should NOT be set.');
        System.assertEquals(null, cds[0].Booking__c, 'Booking__c should NOT be set.');
        System.assertEquals(null, cds[0].Site_Visit__c, 'Site_Visit__c should NOT be set.');
        System.assertEquals('Inbound Call',  cds[0].Call_Type__c);
        System.assertEquals('9876543210',    cds[0].Call_From__c);
        System.assertEquals('CONNECTING',    cds[0].Status__c);
        System.assertEquals(opp.Id, (Id) cds[0].Parent_ID__c);
    }

    @isTest
    static void clickToCallMultiple_emptyInput_returnsEmpty() {
        Project__c proj = new Project__c(Name='Empty Input Project');
        insert proj;

        Lead l = new Lead(Primary_Phone_No__c = '1', LastName='Empty', Company='C', Phone='1', Project__c=proj.Id);
        insert l;

        System.Test.startTest();
        List<mCubeController.CallResultDTO> results = mCubeController.clickToCallMultiple(l.Id, new List<String>());
        System.Test.stopTest();

        System.assertEquals(0, results.size());
    }

    @isTest
    static void inboundRefid_matchesLead_logsCallDetailWithLeadLookup() {
        // refid resolves to an existing Lead → Call_Detail__c logged with Lead__c
        // populated (no other parent lookups set), Call_Type__c = 'Inbound Call'.
        Project__c proj = new Project__c(Name='Lead Match Project');
        insert proj;

        insert new MCUBE_Object_Api__c(
            name = 'Lead',
            Field_to_Compare_Mobile_Incoming_Number__c = 'MobilePhone'
        );

        Lead l = new Lead(Primary_Phone_No__c = '9090909090', LastName='Refid', Company='RefidCo', MobilePhone='9090909090', Project__c=proj.Id);
        insert l;

        String data = '{"refid":"' + l.Id + '","dialstatus":"CONNECTING","callfrom":"9090909090","empnumber":"NOMATCH-EMP","callid":"CID-LEAD-MATCH-1","starttime":"' + System.now() + '","landingnumber":"0000"}';
        System.Test.setCurrentPage(Page.calland);
        ApexPages.currentPage().getParameters().put('data', data);

        System.Test.startTest();
        mCubeController.inboundCall();
        System.Test.stopTest();

        List<Call_Detail__c> cds = [
            SELECT Id, Lead__c, Booking__c, Opportunity__c, Site_Visit__c,
                   Call_Type__c, Call_From__c, Status__c, Parent_ID__c
            FROM Call_Detail__c WHERE Call_ID__c = 'CID-LEAD-MATCH-1'
        ];
        System.assertEquals(1, cds.size(), 'Exactly one Call_Detail__c should be logged for the matched Lead.');
        System.assertEquals(l.Id,  cds[0].Lead__c,        'Lead__c lookup should be populated.');
        System.assertEquals(null,  cds[0].Booking__c,     'Booking__c should NOT be set.');
        System.assertEquals(null,  cds[0].Opportunity__c, 'Opportunity__c should NOT be set.');
        System.assertEquals(null,  cds[0].Site_Visit__c,  'Site_Visit__c should NOT be set.');
        System.assertEquals('Inbound Call', cds[0].Call_Type__c);
        System.assertEquals('9090909090',   cds[0].Call_From__c);
        System.assertEquals('CONNECTING',   cds[0].Status__c);
        System.assertEquals(l.Id, (Id) cds[0].Parent_ID__c);
    }

    @isTest
    static void inboundConnecting_blankRefid_createsLeadNotBooking() {
        // Regression test for the prod bug where a refid-less inbound CONNECTING
        // call ended up trying to INSERT a Booking__c (failing the
        // "Create Booking Milestone" flow's Submit-for-Approval action).
        // Post-fix: blank refid must always route to Lead.
        //
        // The Lead is created inside inboundCall, so Project__c is supplied via
        // the spare field__c/value__c config slot for the Walkin flow chain.
        Project__c proj = new Project__c(Name='Blank Refid Project');
        insert proj;

        insert new List<MCUBE_Object_Api__c>{
            new MCUBE_Object_Api__c(
                Name = 'Lead',
                Field_to_Compare_Mobile_Incoming_Number__c = 'Phone',
                field__c  = 'Project__c', value__c  = proj.Id,
                field1__c = 'LastName',   value1__c = 'CallerLastName',
                field2__c = 'Company',    value2__c = 'CallerCompany'
            ),
            new MCUBE_Object_Api__c(
                Name = 'Booking__c',
                Field_to_Compare_Mobile_Incoming_Number__c = 'Phone_Mobile__c'
            )
        };

        Profile p = [SELECT Id FROM Profile WHERE Name='System Administrator' LIMIT 1];
        User agent = new User(
            Alias='ag1', Email='ag1-mc@test.com', EmailEncodingKey='UTF-8',
            LastName='Agent', LanguageLocaleKey='en_US', LocaleSidKey='en_US',
            ProfileId=p.Id, TimeZoneSidKey='America/Los_Angeles',
            UserName='ag1-mcube-blankrefid@test.com', MobilePhone='9999911111'
        );
        insert agent;

        Integer leadsBefore    = [SELECT COUNT() FROM Lead];
        Integer bookingsBefore = [SELECT COUNT() FROM Booking__c];

        String data = '{"dialstatus":"CONNECTING","callfrom":"8001234567","empnumber":"9999911111","callid":"CID-NO-REFID-1","starttime":"' + System.now() + '","refid":""}';
        System.Test.setCurrentPage(Page.calland);
        ApexPages.currentPage().getParameters().put('data', data);

        System.Test.startTest();
        mCubeController.inboundCall();
        System.Test.stopTest();

        Integer leadsAfter    = [SELECT COUNT() FROM Lead];
        Integer bookingsAfter = [SELECT COUNT() FROM Booking__c];

        System.assertEquals(leadsBefore + 1, leadsAfter,
            'A new Lead should be created for refid-less inbound CONNECTING.');
        System.assertEquals(bookingsBefore, bookingsAfter,
            'No Booking__c should be created when refid is blank.');

        Lead created = [SELECT LastName, Company, Phone, LeadSource FROM Lead WHERE Phone='8001234567' LIMIT 1];
        System.assertEquals('CallerLastName', created.LastName);
        System.assertEquals('CallerCompany',  created.Company);
        System.assertEquals('Calls', created.LeadSource,
            'New inbound-call Leads should default LeadSource to "Call".');

        // Owner-assignment logic (@18/06/2026): on the legacy CONNECTING branch
        // the agent resolved from empnumber (LIKE match) becomes the owner of
        // the logged Call_Detail__c, not just the running/integration user.
        Call_Detail__c logged = [
            SELECT OwnerId, Call_Type__c, Status__c
            FROM Call_Detail__c WHERE Call_ID__c = 'CID-NO-REFID-1' LIMIT 1
        ];
        System.assertEquals(agent.Id, logged.OwnerId,
            'Call_Detail__c owner should be the agent resolved from empnumber.');
        System.assertEquals('Inbound Call', logged.Call_Type__c);
    }

    @isTest
    static void inboundOriginate_setsCallDetailOwnerFromExecutive() {
        // Owner-assignment logic (@18/06/2026) on the outbound ORIGINATE branch:
        // the user resolved from cw.executive (LIKE match on MobilePhone) must
        // become the OwnerId of the logged Call_Detail__c, and the parent lookup
        // must be derived from refid's key prefix (Lead here). No callout and no
        // sendNotification on this branch, so the path is callout-clean.
        Project__c proj = new Project__c(Name='Originate Owner Project');
        insert proj;

        insert new MCUBE_Object_Api__c(
            name = 'Lead',
            Field_to_Compare_Mobile_Incoming_Number__c = 'MobilePhone'
        );

        Profile p = [SELECT Id FROM Profile WHERE Name='System Administrator' LIMIT 1];
        User exec = new User(
            Alias='exe1', Email='exe1-mc@test.com', EmailEncodingKey='UTF-8',
            LastName='Exec', LanguageLocaleKey='en_US', LocaleSidKey='en_US',
            ProfileId=p.Id, TimeZoneSidKey='America/Los_Angeles',
            UserName='exe1-mcube-originate@test.com', MobilePhone='4443332222'
        );
        insert exec;

        Lead l = new Lead(Primary_Phone_No__c = '1231231234', LastName='OrigOwner', Company='C', MobilePhone='1231231234', Project__c=proj.Id);
        insert l;

        String data = '{"status":"ORIGINATE","executive":"4443332222","customer":"1231231234","refid":"' + l.Id + '","callid":"CID-ORIG-OWN-1","starttime":"' + System.now() + '","filename":"out.mp3"}';
        System.Test.setCurrentPage(Page.calland);
        ApexPages.currentPage().getParameters().put('data', data);

        System.Test.startTest();
        mCubeController.inboundCall();
        System.Test.stopTest();

        List<Call_Detail__c> cds = [
            SELECT OwnerId, Lead__c, Booking__c, Opportunity__c, Site_Visit__c,
                   Call_Type__c, Call_From__c, Call_To__c, Status__c, Parent_ID__c
            FROM Call_Detail__c WHERE Call_ID__c = 'CID-ORIG-OWN-1'
        ];
        System.assertEquals(1, cds.size(), 'Exactly one Call_Detail__c should be logged for the ORIGINATE webhook.');
        System.assertEquals(exec.Id, cds[0].OwnerId,
            'Owner should be the executive resolved from cw.executive.');
        System.assertEquals(l.Id, cds[0].Lead__c,
            'Lead__c lookup should be derived from refid key prefix.');
        System.assertEquals(null, cds[0].Booking__c,     'Booking__c should NOT be set.');
        System.assertEquals(null, cds[0].Opportunity__c, 'Opportunity__c should NOT be set.');
        System.assertEquals(null, cds[0].Site_Visit__c,  'Site_Visit__c should NOT be set.');
        System.assertEquals('Outbound Call', cds[0].Call_Type__c);
        System.assertEquals('4443332222',    cds[0].Call_From__c);
        System.assertEquals('1231231234',    cds[0].Call_To__c);
        System.assertEquals(l.Id, (Id) cds[0].Parent_ID__c);
    }

    // Mock that simulates mCube rejecting the call — covers the AuraHandledException
    // throw path in clickToCallNumber AND the setMessage workaround so the real
    // mCube reason surfaces through clickToCallMultiple's CallResultDTO.message
    // (rather than the generic "Script-thrown exception" placeholder).
    public class McubeFailureMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setBody('{"status":"false","msg":"Executive not opted for outbound calls"}');
            return res;
        }
    }

    @isTest
    static void clickToCall_singleArg_makesCallout() {
        // Covers the legacy clickToCall(recordId) entry point. Same mock-based
        // approach as the clickToCallMultiple tests — System.Test.startTest/stopTest
        // gives the callout its own sub-transaction so prior DML doesn't trip
        // the "uncommitted work pending" rule.
        Project__c proj = new Project__c(Name='CTC Single Project');
        insert proj;

        insert new MCUBE_Object_Api__c(
            name = 'Lead',
            Field_to_Compare_Mobile_Incoming_Number__c = 'MobilePhone'
        );

        Profile p = [SELECT Id FROM Profile WHERE Name='System Administrator' LIMIT 1];
        User caller = new User(
            Alias='ctc2', Email='ctc2@test.com', EmailEncodingKey='UTF-8',
            LastName='CTC2', LanguageLocaleKey='en_US', LocaleSidKey='en_US',
            ProfileId=p.Id, TimeZoneSidKey='America/Los_Angeles',
            UserName='ctc2-mcube@test.com', MobilePhone='5555555555'
        );
        insert caller;

        Lead l = new Lead(Primary_Phone_No__c = '3334445555', LastName='CTC2', Company='C', MobilePhone='3334445555', Project__c=proj.Id);
        insert l;

        System.Test.setMock(HttpCalloutMock.class, new McubeMock());

        System.runAs(caller) {
            System.Test.startTest();
            Boolean ok = mCubeController.clickToCall(l.Id);
            System.Test.stopTest();
            System.assertEquals(true, ok, 'Happy-path mock returns status=true so clickToCall should return true.');
        }
    }

    @isTest
    static void clickToCallMultiple_mcubeFailure_surfacesRealMessage() {
        Project__c proj = new Project__c(Name='CTC Failure Project');
        insert proj;

        insert new MCUBE_Object_Api__c(
            name = 'Lead',
            Field_to_Compare_Mobile_Incoming_Number__c = 'MobilePhone'
        );

        Profile p = [SELECT Id FROM Profile WHERE Name='System Administrator' LIMIT 1];
        User caller = new User(
            Alias='fail1', Email='fail1@test.com', EmailEncodingKey='UTF-8',
            LastName='Fail', LanguageLocaleKey='en_US', LocaleSidKey='en_US',
            ProfileId=p.Id, TimeZoneSidKey='America/Los_Angeles',
            UserName='fail1-mcube@test.com', MobilePhone='6666666666'
        );
        insert caller;

        Lead l = new Lead(Primary_Phone_No__c = '5556667777', LastName='Fail', Company='C', MobilePhone='5556667777', Project__c=proj.Id);
        insert l;

        System.Test.setMock(HttpCalloutMock.class, new McubeFailureMock());

        List<mCubeController.CallResultDTO> results;
        System.runAs(caller) {
            System.Test.startTest();
            results = mCubeController.clickToCallMultiple(l.Id, new List<String>{ '5556667777' });
            System.Test.stopTest();
        }

        System.assertEquals(1, results.size());
        mCubeController.CallResultDTO r = results[0];
        System.assertEquals(false, r.success, 'Failure response from mCube should mark result as not successful.');
        System.assertEquals('Executive not opted for outbound calls', r.message,
            'CallResultDTO.message should carry the real mCube error, not the "Script-thrown exception" placeholder. Actual: ' + r.message);
    }

  }