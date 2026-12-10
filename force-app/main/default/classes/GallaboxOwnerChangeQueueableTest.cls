@IsTest
private class GallaboxOwnerChangeQueueableTest {

    // Gallabox_Setting__mdt.getInstance('Default') reads real org metadata and
    // cannot be inserted in a test. All three endpoints must be configured or
    // the class short-circuits and these methods cover almost nothing.
    private static Boolean settingReady() {
        Gallabox_Setting__mdt s = Gallabox_Setting__mdt.getInstance('Default');
        return s != null
            && String.isNotBlank(s.EndPoint2__c)
            && String.isNotBlank(s.EndPoint3__c)
            && String.isNotBlank(s.AccountId__c)
            && String.isNotBlank(s.Channel_Id__c);
    }

    /**
     * One mock for the whole sequence, dispatching on the endpoint:
     *   contacts/upsert -> configurable upsert status
     *   /users          -> configurable user list
     *   /assign         -> configurable assign status
     * The Lead insert in each test also fires the welcome-template callout,
     * which falls through to the 200 default.
     */
    private class SequenceMock implements HttpCalloutMock {
        Integer upsertStatus;
        Integer assignStatus;
        Integer userListStatus;
        String  ownerEmailInUserList;   // null -> owner absent from the list

        SequenceMock(Integer upsertStatus, Integer userListStatus,
                     Integer assignStatus, String ownerEmailInUserList) {
            this.upsertStatus         = upsertStatus;
            this.userListStatus       = userListStatus;
            this.assignStatus         = assignStatus;
            this.ownerEmailInUserList = ownerEmailInUserList;
        }

        public HttpResponse respond(HttpRequest req) {
            String url = req.getEndpoint();
            HttpResponse res = new HttpResponse();

            if (url.contains('contacts/upsert')) {
                res.setStatusCode(upsertStatus);
                res.setBody(upsertStatus == 200
                    ? '{"accountId":"acc123","name":"Test","phone":["919876543210"]}'
                    : '{"status":"BAD_REQUEST","message":"invalid contactOwnerId"}');
                return res;
            }

            if (url.endsWith('/users')) {
                res.setStatusCode(userListStatus);
                if (userListStatus != 200) {
                    res.setBody('{"status":"FORBIDDEN","message":"bad credentials"}');
                } else if (String.isBlank(ownerEmailInUserList)) {
                    res.setBody('[{"id":"gbOther","email":"someone.else@example.com"}]');
                } else {
                    res.setBody('[{"id":"gbUser1","email":"' + ownerEmailInUserList + '"},' +
                                ' {"id":"gbOther","email":"someone.else@example.com"}]');
                }
                return res;
            }

            if (url.contains('/assign')) {
                res.setStatusCode(assignStatus);
                if (assignStatus == 422) {
                    res.setBody('{"status":"UNPROCESSABLE_ENTITY",' +
                                '"message":"Conversation that you are trying to assign is not open"}');
                } else if (assignStatus == 404) {
                    res.setBody('{"status":"NOT_FOUND","message":"No conversation"}');
                } else if (assignStatus >= 200 && assignStatus < 300) {
                    res.setBody('{"id":"conv123","assignedTo":"gbUser1"}');
                } else {
                    res.setBody('{"status":"ERROR","message":"assign failed"}');
                }
                return res;
            }

            // Welcome-template callout from GallaboxLeadCreationQueueable.
            res.setStatusCode(202);
            res.setBody('{"status":"ACCEPTED"}');
            return res;
        }
    }

    private class AssignExceptionMock implements HttpCalloutMock {
        String ownerEmail;
        AssignExceptionMock(String ownerEmail) { this.ownerEmail = ownerEmail; }

        public HttpResponse respond(HttpRequest req) {
            String url = req.getEndpoint();
            HttpResponse res = new HttpResponse();

            if (url.contains('/assign')) {
                throw new CalloutException('Read timed out');
            }
            if (url.endsWith('/users')) {
                res.setStatusCode(200);
                res.setBody('[{"id":"gbUser1","email":"' + ownerEmail + '"}]');
                return res;
            }
            res.setStatusCode(200);
            res.setBody('{"accountId":"acc123"}');
            return res;
        }
    }

    // ---------- helpers ----------

    /**
     * A second active user to reassign to. Created as a real User so the
     * SYSTEM_MODE query inside the queueable resolves a live Email.
     */
    private static User makeUser(String alias) {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1];
        String uniq = alias + DateTime.now().getTime();
        return new User(
            FirstName         = 'GB',
            LastName          = alias,
            Alias             = alias.left(8),
            Email             = uniq + '@gbtest.example.com',
            Username          = uniq + '@gbtest.example.com.sfdctest',
            ProfileId         = p.Id,
            TimeZoneSidKey    = 'Asia/Kolkata',
            LocaleSidKey      = 'en_IN',
            EmailEncodingKey  = 'UTF-8',
            LanguageLocaleKey = 'en_US',
            IsActive          = true
        );
    }

    private static Lead makeLead(String suffix, String phone) {
        Lead l = new Lead(
            FirstName  = 'Change',
            LastName   = 'Test ' + suffix,
            Company    = 'Test Co ' + suffix,
            Phone      = phone,
            LeadSource = 'Website'
        );
        insert l;
        return l;
    }

    private static Integer assignLogCount() {
        return [SELECT COUNT() FROM Whatsapp_Log__c
                WHERE Template_Name__c = 'owner_change_conversation_assign'];
    }

    private static Integer upsertLogCount() {
        return [SELECT COUNT() FROM Whatsapp_Log__c
                WHERE Template_Name__c = 'owner_change_contact_upsert'];
    }

    // ---------- tests ----------

    @IsTest
    static void fullSequenceSucceeds() {
        if (!settingReady()) return;

        User newOwner = makeUser('own1');
        insert newOwner;

        Lead l;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            l = makeLead('A', '9876543210');
        }

        Test.setMock(HttpCalloutMock.class,
            new SequenceMock(200, 200, 200, newOwner.Email));

        Test.startTest();
        update new Lead(Id = l.Id, OwnerId = newOwner.Id);
        Test.stopTest();

        System.assertEquals(0, upsertLogCount(), 'Successful upsert must not log');
        System.assertEquals(0, assignLogCount(), 'Successful assign must not log');
    }

    @IsTest
    static void closedConversation422IsNotLogged() {
        if (!settingReady()) return;

        User newOwner = makeUser('own2');
        insert newOwner;

        Lead l = makeLead('B', '9876543211');

        Test.setMock(HttpCalloutMock.class,
            new SequenceMock(200, 200, 422, newOwner.Email));

        Test.startTest();
        update new Lead(Id = l.Id, OwnerId = newOwner.Id);
        Test.stopTest();

        // The contact upsert already moved ownership; a closed conversation is a
        // normal condition, not an error, and must never flood Whatsapp_Log__c.
        System.assertEquals(0, assignLogCount(),
            'HTTP 422 (conversation not open) must not be persisted');
    }

    @IsTest
    static void noConversation404IsNotLogged() {
        if (!settingReady()) return;

        User newOwner = makeUser('own3');
        insert newOwner;

        Lead l = makeLead('C', '9876543212');

        Test.setMock(HttpCalloutMock.class,
            new SequenceMock(200, 200, 404, newOwner.Email));

        Test.startTest();
        update new Lead(Id = l.Id, OwnerId = newOwner.Id);
        Test.stopTest();

        System.assertEquals(0, assignLogCount(),
            'HTTP 404 (no conversation) must not be persisted');
    }

    @IsTest
    static void failedUpsertSkipsAssign() {
        if (!settingReady()) return;

        User newOwner = makeUser('own4');
        insert newOwner;

        Lead l = makeLead('D', '9876543213');

        Test.setMock(HttpCalloutMock.class,
            new SequenceMock(400, 200, 200, newOwner.Email));

        Test.startTest();
        update new Lead(Id = l.Id, OwnerId = newOwner.Id);
        Test.stopTest();

        System.assertEquals(1, upsertLogCount(), 'Failed upsert must be logged');
        System.assertEquals(0, assignLogCount(),
            'Assign must not run when the upsert failed');
    }

    @IsTest
    static void ownerMissingFromGallaboxIsLogged() {
        if (!settingReady()) return;

        User newOwner = makeUser('own5');
        insert newOwner;

        Lead l = makeLead('E', '9876543214');

        // ownerEmailInUserList = null -> the list contains a different agent only.
        Test.setMock(HttpCalloutMock.class,
            new SequenceMock(200, 200, 200, null));

        Test.startTest();
        update new Lead(Id = l.Id, OwnerId = newOwner.Id);
        Test.stopTest();

        List<Whatsapp_Log__c> logs = [
            SELECT Error_Message__c, Status_Code__c
            FROM Whatsapp_Log__c
            WHERE Template_Name__c = 'owner_change_conversation_assign'
        ];
        System.assertEquals(1, logs.size(),
            'Owner with no Gallabox agent account must be logged');
        System.assert(logs[0].Error_Message__c.contains('No Gallabox user found'),
            'Log must name the cause');
    }

    @IsTest
    static void userListFailureAbortsAssign() {
        if (!settingReady()) return;

        User newOwner = makeUser('own6');
        insert newOwner;

        Lead l = makeLead('F', '9876543215');

        Test.setMock(HttpCalloutMock.class,
            new SequenceMock(200, 403, 200, newOwner.Email));

        Test.startTest();
        update new Lead(Id = l.Id, OwnerId = newOwner.Id);
        Test.stopTest();

        System.assertEquals(0, upsertLogCount(), 'Upsert succeeded, nothing to log');
        System.assertEquals(0, assignLogCount(),
            'Assign is aborted, not attempted, when the user list is unavailable');
    }

    @IsTest
    static void assignHardFailureIsLogged() {
        if (!settingReady()) return;

        User newOwner = makeUser('own7');
        insert newOwner;

        Lead l = makeLead('G', '9876543216');

        Test.setMock(HttpCalloutMock.class,
            new SequenceMock(200, 200, 500, newOwner.Email));

        Test.startTest();
        update new Lead(Id = l.Id, OwnerId = newOwner.Id);
        Test.stopTest();

        List<Whatsapp_Log__c> logs = [
            SELECT Status_Code__c FROM Whatsapp_Log__c
            WHERE Template_Name__c = 'owner_change_conversation_assign'
        ];
        System.assertEquals(1, logs.size(), 'HTTP 500 on assign must be logged');
        System.assertEquals(500, logs[0].Status_Code__c, 'Status code must be persisted');
    }

    @IsTest
    static void assignExceptionIsLogged() {
        if (!settingReady()) return;

        User newOwner = makeUser('own8');
        insert newOwner;

        Lead l = makeLead('H', '9876543217');

        Test.setMock(HttpCalloutMock.class, new AssignExceptionMock(newOwner.Email));

        Test.startTest();
        update new Lead(Id = l.Id, OwnerId = newOwner.Id);
        Test.stopTest();

        List<Whatsapp_Log__c> logs = [
            SELECT Error_Message__c, Status_Code__c
            FROM Whatsapp_Log__c
            WHERE Template_Name__c = 'owner_change_conversation_assign'
        ];
        System.assertEquals(1, logs.size(), 'Callout exception must be logged');
        System.assertEquals(null, logs[0].Status_Code__c, 'Exception has no status code');
        System.assert(logs[0].Error_Message__c.contains('EXCEPTION:'),
            'Log must be marked as an exception');
    }

    @IsTest
    static void nonOwnerFieldUpdateIsSkipped() {
        if (!settingReady()) return;

        Lead l = makeLead('I', '9876543218');

        // No mock: any callout would fail the test, which is the assertion.
        Test.startTest();
        update new Lead(Id = l.Id, Company = 'Renamed Co');
        Test.stopTest();

        System.assertEquals(0, upsertLogCount() + assignLogCount(),
            'A non-owner field change must not trigger any callout');
    }

       @IsTest
    static void queueOwnerIsSkipped() {
        if (!settingReady()) return;

        // Group and QueueSobject are setup objects; Lead is not. Creating the
        // queue inside runAs puts the setup DML in its own context so the
        // subsequent Lead DML does not raise MIXED_DML_OPERATION.
        Group q;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            q = new Group(Name = 'GB Test Queue', Type = 'Queue');
            insert q;
            insert new QueueSobject(QueueId = q.Id, SobjectType = 'Lead');
        }

        Lead l = makeLead('J', '9876543219');

        Test.startTest();
        update new Lead(Id = l.Id, OwnerId = q.Id);
        Test.stopTest();

        System.assertEquals(0, upsertLogCount() + assignLogCount(),
            'A queue owner (00G) has no Gallabox login and must be skipped');
    }
}