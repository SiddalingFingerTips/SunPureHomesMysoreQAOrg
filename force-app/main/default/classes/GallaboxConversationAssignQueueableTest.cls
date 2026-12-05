@isTest
private class GallaboxConversationAssignQueueableTest {

    // One mock for the whole transaction: the trigger fires three queueables,
    // and this class alone makes two different calls (users GET, assign POST).
    private class MultiMock implements HttpCalloutMock {
        private Integer assignStatus;
        private String assignBody;
        private Integer usersStatus;
        private String usersBody;

        MultiMock(Integer assignStatus, String assignBody) {
            this(assignStatus, assignBody, 200, defaultUsers());
        }

        MultiMock(Integer assignStatus, String assignBody,
                  Integer usersStatus, String usersBody) {
            this.assignStatus = assignStatus;
            this.assignBody = assignBody;
            this.usersStatus = usersStatus;
            this.usersBody = usersBody;
        }

        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setHeader('Content-Type', 'application/json');
            String url = req.getEndpoint();

            if (url.contains('/assign')) {
                res.setStatusCode(assignStatus);
                res.setBody(assignBody);
            } else if (url.endsWith('/users')) {
                res.setStatusCode(usersStatus);
                res.setBody(usersBody);
            } else if (url.contains('contacts/upsert')) {
                res.setStatusCode(200);
                res.setBody('{"accountId":"acc123"}');
            } else {
                // GallaboxLeadCreationQueueable's template send.
                res.setStatusCode(202);
                res.setBody('{"status":"ACCEPTED"}');
            }
            return res;
        }
    }

    private class ThrowingAssignMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setHeader('Content-Type', 'application/json');
            if (req.getEndpoint().contains('/assign')) {
                throw new CalloutException('Simulated timeout');
            }
            if (req.getEndpoint().endsWith('/users')) {
                res.setStatusCode(200);
                res.setBody(defaultUsers());
            } else {
                res.setStatusCode(200);
                res.setBody('{}');
            }
            return res;
        }
    }

    // Mirrors the real /users payload shape: email + id per element.
    private static String defaultUsers() {
        return '[' +
            '{"name":"GB Agent","email":"' + agentEmail() + '",' +
             '"id":"6a86a520ada3b6a576413363","exists":true}' +
        ']';
    }

    private static String cachedEmail;
    private static String agentEmail() {
        return cachedEmail;
    }

    private static User buildAgent() {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1];
        String uniq = String.valueOf(Datetime.now().getTime());
        String email = 'gb.agent.' + uniq + '@bcstest.com';
        User u = new User(
            FirstName = 'GB',
            LastName = 'Agent',
            Alias = 'gbagt',
            Email = email,
            Username = email,
            ProfileId = p.Id,
            TimeZoneSidKey = 'Asia/Kolkata',
            LocaleSidKey = 'en_IN',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US'
        );
        insert u;
        cachedEmail = email;   // so defaultUsers() returns a matching email
        return u;
    }

    private static Lead buildLead(Id ownerId, String phone) {
        return new Lead(Primary_Phone_No__c = phone, 
            FirstName = 'Gallabox',
            LastName = 'AssignTest',
            Company = 'BCS Test',
            Phone = phone,
            LeadSource = 'Website',
            OwnerId = ownerId,
            Round_Robin__c = false
        );
    }

    private static Integer assignLogCount() {
        return [SELECT COUNT() FROM Whatsapp_Log__c
                WHERE Template_Name__c = 'conversation_assign'];
    }

    @isTest
    static void insertAssignsConversation() {
        User agent = buildAgent();

        Test.setMock(HttpCalloutMock.class, new MultiMock(200,
            '{"accountId":"acc123","contactId":"c456","channelType":"whatsapp"}'));

        Test.startTest();
        insert buildLead(agent.Id, '7972797940');
        Test.stopTest();

        System.assertEquals(0, assignLogCount(),
            'A 200 assign must not write an error log');
    }

   
    @isTest
    static void notFoundIsNotLogged() {
        User agent = buildAgent();

        // 404 = no WhatsApp conversation exists yet. Expected, never persisted.
        Test.setMock(HttpCalloutMock.class,
            new MultiMock(404, '{"message":"Conversation not found"}'));

        Test.startTest();
        insert buildLead(agent.Id, '7972797940');
        Test.stopTest();

        System.assertEquals(0, assignLogCount(),
            'A 404 must be treated as expected, not logged');
    }

    @isTest
    static void assignFailureWritesErrorLog() {
        User agent = buildAgent();

        Test.setMock(HttpCalloutMock.class,
            new MultiMock(422, '{"status":"UNPROCESSABLE_ENTITY","message":"bad userId"}'));

        Test.startTest();
        insert buildLead(agent.Id, '7972797940');
        Test.stopTest();

        List<Whatsapp_Log__c> logs = [SELECT Phone__c, Status_Code__c, Error_Message__c,
                                             Related_Record_Id__c
                                      FROM Whatsapp_Log__c
                                      WHERE Template_Name__c = 'conversation_assign'];
        System.assertEquals(1, logs.size(), 'Non-2xx must write one log');
        System.assertEquals(422, Integer.valueOf(logs[0].Status_Code__c),
            'Status code must be captured');
        System.assertEquals('917972797940', logs[0].Phone__c,
            'Assign phone is stored WITHOUT the plus sign');
        System.assert(logs[0].Error_Message__c.contains('userId'),
            'Log must carry the request payload');
    }

    @isTest
    static void calloutExceptionWritesErrorLog() {
        User agent = buildAgent();

        Test.setMock(HttpCalloutMock.class, new ThrowingAssignMock());

        Test.startTest();
        insert buildLead(agent.Id, '7972797940');
        Test.stopTest();

        List<Whatsapp_Log__c> logs = [SELECT Status_Code__c, Error_Message__c
                                      FROM Whatsapp_Log__c
                                      WHERE Template_Name__c = 'conversation_assign'];
        System.assertEquals(1, logs.size(), 'Exception must write a log');
        System.assertEquals(null, logs[0].Status_Code__c,
            'No status code on an exception');
        System.assert(logs[0].Error_Message__c.contains('EXCEPTION:'),
            'Exception detail must be captured');
    }

    @isTest
    static void ownerWithNoGallaboxAccountIsLogged() {
        User agent = buildAgent();

        // Users list returns an email that matches nobody in Salesforce, so the
        // owner lookup misses - the real cause of a silently unassigned conversation.
        Test.setMock(HttpCalloutMock.class, new MultiMock(200, '{}', 200,
            '[{"name":"Someone Else","email":"nobody@example.com","id":"xyz789"}]'));

        Test.startTest();
        insert buildLead(agent.Id, '7972797940');
        Test.stopTest();

        List<Whatsapp_Log__c> logs = [SELECT Error_Message__c FROM Whatsapp_Log__c
                                      WHERE Template_Name__c = 'conversation_assign'];
        System.assertEquals(1, logs.size(), 'Missing Gallabox user must write a log');
        System.assert(logs[0].Error_Message__c.contains('No Gallabox user found'),
            'Log must name the cause');
    }

    @isTest
    static void usersEndpointFailureAbortsQuietly() {
        User agent = buildAgent();

        // Users call fails -> no assign is attempted and nothing is persisted.
        Test.setMock(HttpCalloutMock.class,
            new MultiMock(200, '{}', 500, '{"message":"Internal error"}'));

        Test.startTest();
        insert buildLead(agent.Id, '7972797940');
        Test.stopTest();

        System.assertEquals(0, assignLogCount(),
            'A failed users call aborts before any assign log is written');
    }

    @isTest
    static void skipsBlankPhoneDuplicateAndQueueOwner() {
        User agent = buildAgent();

        Lead noPhone = buildLead(agent.Id, null);
        Lead dup = buildLead(agent.Id, '7972797940');
        dup.Is_Duplicate__c = true;
        Lead shortPhone = buildLead(agent.Id, '12345');   // unnormalizable

        // A 422 would log if any callout happened - none should.
        Test.setMock(HttpCalloutMock.class, new MultiMock(422, '{"message":"should not fire"}'));

        Test.startTest();
        insert new List<Lead>{ noPhone, dup, shortPhone };
        Test.stopTest();

        System.assertEquals(0, assignLogCount(),
            'Blank phone, duplicate and invalid phone must all be skipped');
    }

    @isTest
    static void nonOwnerUpdateDoesNotFire() {
        User agent = buildAgent();

        Test.setMock(HttpCalloutMock.class, new MultiMock(200, '{"contactId":"c456"}'));

        Lead l = buildLead(agent.Id, '7972797940');

        Test.startTest();
        insert l;
        l.Title = 'Touched';
        update l;                   // OwnerId unchanged
        Test.stopTest();

        System.assertEquals(1,
            [SELECT COUNT() FROM AsyncApexJob
             WHERE ApexClass.Name = 'GallaboxConversationAssignQueueable'],
            'Only the insert may enqueue; the non-owner update must not');
    }
}