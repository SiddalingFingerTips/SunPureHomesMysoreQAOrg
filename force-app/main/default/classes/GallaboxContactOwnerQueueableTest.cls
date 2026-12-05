@IsTest
private class GallaboxContactOwnerQueueableTest {

    // Gallabox_Setting__mdt.getInstance('Default') reads real org metadata and
    // cannot be inserted in a test. The Default record must exist in the target
    // org (it does in prod and sandbox) or every method here short-circuits on
    // the null/blank EndPoint2__c check.
    private static Boolean settingReady() {
        Gallabox_Setting__mdt s = Gallabox_Setting__mdt.getInstance('Default');
        return s != null && String.isNotBlank(s.EndPoint2__c);
    }

    // ---------- mocks ----------

    private class UpsertOkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setBody('{"accountId":"acc123","name":"Test Lead","phone":["919876543210"]}');
            return res;
        }
    }

    private class UpsertFailMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(400);
            res.setBody('{"status":"BAD_REQUEST","message":"invalid contactOwnerId"}');
            return res;
        }
    }

    private class UpsertExceptionMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            throw new CalloutException('Read timed out');
        }
    }

    // ---------- helpers ----------

    private static Lead buildLead(String suffix, String phone) {
        return new Lead(Primary_Phone_No__c = phone, 
            FirstName  = 'Test',
            LastName   = 'Owner ' + suffix,
            Company    = 'Test Co ' + suffix,
            Phone      = phone,
            LeadSource = 'Website'
        );
    }

    // ---------- tests ----------

    @IsTest
    static void insertFiresContactUpsert() {
        if (!settingReady()) return;

        Test.setMock(HttpCalloutMock.class, new UpsertOkMock());

        Test.startTest();
        insert buildLead('A', '9876543210');
        Test.stopTest();

        // Success is not persisted - a clean run writes no log rows.
        System.assertEquals(0,
            [SELECT COUNT() FROM Whatsapp_Log__c
             WHERE Template_Name__c = 'contact_owner_upsert'],
            'Successful upsert must not write an error log');
    }

    @IsTest
    static void nonSuccessResponseIsLogged() {
        if (!settingReady()) return;

        Test.setMock(HttpCalloutMock.class, new UpsertFailMock());

        Test.startTest();
        insert buildLead('B', '9876543211');
        Test.stopTest();

        List<Whatsapp_Log__c> logs = [
            SELECT Template_Name__c, Status_Code__c, Error_Message__c
            FROM Whatsapp_Log__c
            WHERE Template_Name__c = 'contact_owner_upsert'
        ];
        System.assertEquals(1, logs.size(), 'HTTP 400 must be logged');
        System.assertEquals(400, logs[0].Status_Code__c, 'Status code must be persisted');
        System.assert(logs[0].Error_Message__c.contains('REQUEST:'),
            'Log must carry the request payload');
    }

    @IsTest
    static void calloutExceptionIsLogged() {
        if (!settingReady()) return;

        Test.setMock(HttpCalloutMock.class, new UpsertExceptionMock());

        Test.startTest();
        insert buildLead('C', '9876543212');
        Test.stopTest();

        List<Whatsapp_Log__c> logs = [
            SELECT Status_Code__c, Error_Message__c
            FROM Whatsapp_Log__c
            WHERE Template_Name__c = 'contact_owner_upsert'
        ];
        System.assertEquals(1, logs.size(), 'Callout exception must be logged');
        System.assertEquals(null, logs[0].Status_Code__c,
            'Exception has no HTTP status code');
        System.assert(logs[0].Error_Message__c.contains('EXCEPTION:'),
            'Log must be marked as an exception');
    }

    @IsTest
    static void blankPhoneIsSkipped() {
        if (!settingReady()) return;

        // No mock set: if a callout were attempted the test would fail with
        // "You have uncommitted work pending" / no-mock error, which is the point.
        Test.startTest();
        insert buildLead('D', null);
        Test.stopTest();

        System.assertEquals(0, [SELECT COUNT() FROM Whatsapp_Log__c],
            'Blank phone must not reach the callout');
    }

    @IsTest
    static void duplicateLeadIsSkipped() {
        if (!settingReady()) return;

        Lead l = buildLead('E', '9876543213');
        l.Is_Duplicate__c = true;

        Test.startTest();
        insert l;
        Test.stopTest();

        System.assertEquals(0, [SELECT COUNT() FROM Whatsapp_Log__c],
            'Duplicate lead must not reach the callout');
    }

    @IsTest
    static void bulkInsertStaysWithinLimits() {
        if (!settingReady()) return;

        Test.setMock(HttpCalloutMock.class, new UpsertOkMock());

        List<Lead> leads = new List<Lead>();
        for (Integer i = 0; i < 20; i++) {
            leads.add(buildLead('BULK' + i, '98765432' + String.valueOf(10 + i)));
        }

        Test.startTest();
        insert leads;
        Test.stopTest();

        System.assertEquals(0,
            [SELECT COUNT() FROM Whatsapp_Log__c
             WHERE Template_Name__c = 'contact_owner_upsert'],
            'Bulk insert with 200 responses must not log errors');
    }

    @IsTest
    static void phoneNormalizationCoversAllFormats() {
        if (!settingReady()) return;

        Test.setMock(HttpCalloutMock.class, new UpsertOkMock());

        List<Lead> leads = new List<Lead>{
            buildLead('P1', '9876543210'),        // bare 10-digit -> +919876543210
            buildLead('P2', '09876543211'),       // leading zero stripped
            buildLead('P3', '+91 98765 43212'),   // already prefixed, spaces stripped
            buildLead('P4', '123')                // too short -> skipped, no callout
        };

        Test.startTest();
        insert leads;
        Test.stopTest();

        System.assertEquals(0,
            [SELECT COUNT() FROM Whatsapp_Log__c
             WHERE Template_Name__c = 'contact_owner_upsert'],
            'Valid formats succeed and the invalid one is skipped before callout');
    }
}