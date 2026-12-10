@isTest
private class LeegalityWebhookReceiverTest {

    private static final String SALT   = 'TEST_SALT_123';
    private static final String DOC_ID = 'DOCTEST0001';

    /* ---------------- Helpers ---------------- */

    private static void injectConfig(String salt) {
        LeegalityESignService.cachedCfg = new Leegality_Setting__mdt(
            DeveloperName        = 'Sandbox',
            Base_URL__c          = 'https://sandbox.leegality.com',
            Auth_Token__c        = 'TEST_TOKEN',
            Private_Salt__c      = salt,
            Profile_Id__c        = 'testProf',
            Esign_Config_Name__c = 'Booking Form'
        );
    }

    private static Booking__c makeBooking() {
        Booking__c b = new Booking__c(Full_Name__c = 'Revati', eSign_Status__c = 'Sent');
        insert b;
        return b;
    }

    private static String mac(String docId) {
        return EncodingUtil.convertToHex(
            Crypto.generateMac('hmacSHA1', Blob.valueOf(docId), Blob.valueOf(SALT)));
    }

    private static String payload(String docStatus, String webhookType, String action,
                                  Boolean expired, String irn, String macValue) {
        return JSON.serialize(new Map<String, Object>{
            'webhookType'    => webhookType,
            'documentId'     => DOC_ID,
            'documentStatus' => docStatus,
            'irn'            => irn,
            'mac'            => macValue,
            'messages'       => new List<Object>(),
            'request'        => new Map<String, Object>{
                'inviteeType' => 'Signer',
                'name'        => 'Test Signer',
                'action'      => action,
                'expired'     => expired,
                'rejectionMessage' => null
            }
        });
    }

    /** Sets up RestContext and invokes the receiver. Returns the response. */
    private static RestResponse post(String body) {
        RestRequest req  = new RestRequest();
        req.requestUri   = '/leegality/webhook/';
        req.httpMethod   = 'POST';
        req.requestBody  = Blob.valueOf(body);
        RestContext.request  = req;
        RestContext.response = new RestResponse();
        LeegalityWebhookReceiver.handleWebhook();
        return RestContext.response;
    }

    /** Mock for the Queueable's fetch callouts in the Completed test */
    private class PdfFetchMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setHeader('Content-Type', 'application/pdf');
            res.setBodyAsBlob(Blob.valueOf('%PDF-1.4 signed content'));
            return res;
        }
    }

    /* ================= Security gate tests ================= */

    @isTest
    static void testValidMac_partialSigned_updatesStatusViaTrigger() {
        injectConfig(SALT);
        Booking__c b = makeBooking();

        Test.startTest();
        RestResponse res = post(payload('Sent', 'Success', 'Signed', false, b.Id, mac(DOC_ID)));
        System.assertEquals(200, res.statusCode);
        System.assert(res.responseBody.toString().contains('received'));
        Test.getEventBus().deliver();   // fire LeegalityEventTrigger -> processEvents
        Test.stopTest();

        Booking__c after = [SELECT eSign_Status__c FROM Booking__c WHERE Id = :b.Id];
        System.assertEquals('Partially Signed', after.eSign_Status__c);
    }

    @isTest
    static void testInvalidMac_rejected401_statusUnchanged() {
        injectConfig(SALT);
        Booking__c b = makeBooking();

        Test.startTest();
        RestResponse res = post(payload('Sent', 'Success', 'Signed', false, b.Id,
            'deadbeefdeadbeefdeadbeefdeadbeefdeadbeef'));
        Test.getEventBus().deliver();
        Test.stopTest();

        System.assertEquals(401, res.statusCode);
        System.assert(res.responseBody.toString().contains('invalid mac'));
        Booking__c after = [SELECT eSign_Status__c FROM Booking__c WHERE Id = :b.Id];
        System.assertEquals('Sent', after.eSign_Status__c, 'Forged event must not change status');
    }

    @isTest
    static void testMissingMac_rejected401() {
        injectConfig(SALT);
        Booking__c b = makeBooking();

        RestResponse res = post(payload('Sent', 'Success', 'Signed', false, b.Id, null));
        System.assertEquals(401, res.statusCode);
        System.assert(res.responseBody.toString().contains('missing mac'));
    }

    @isTest
    static void testBlankSalt_failClosed401() {
        injectConfig('');                            // salt not configured
        Booking__c b = makeBooking();

        RestResponse res = post(payload('Sent', 'Success', 'Signed', false, b.Id, mac(DOC_ID)));
        System.assertEquals(401, res.statusCode);
        System.assert(res.responseBody.toString().contains('salt not configured'));
    }

    /* ================= Routing tests ================= */

    @isTest
    static void testWrongObjectIrn_ignored200() {
        injectConfig(SALT);
        makeBooking();

        // Valid mac, but irn is an Account-shaped Id -> ignored
        RestResponse res = post(payload('Sent', 'Success', 'Signed', false,
            '001000000000000AAA', mac(DOC_ID)));
        System.assertEquals(200, res.statusCode);
        System.assert(res.responseBody.toString().contains('ignored'));
    }

    @isTest
    static void testRejectedEvent_setsRejected() {
        injectConfig(SALT);
        Booking__c b = makeBooking();

        Test.startTest();
        post(payload('Sent', 'Error', 'Rejected', false, b.Id, mac(DOC_ID)));
        Test.getEventBus().deliver();
        Test.stopTest();

        System.assertEquals('Rejected',
            [SELECT eSign_Status__c FROM Booking__c WHERE Id = :b.Id].eSign_Status__c);
    }

    @isTest
    static void testExpiredEvent_setsExpired() {
        injectConfig(SALT);
        Booking__c b = makeBooking();

        Test.startTest();
        post(payload('Sent', 'Error', null, true, b.Id, mac(DOC_ID)));
        Test.getEventBus().deliver();
        Test.stopTest();

        System.assertEquals('Expired',
            [SELECT eSign_Status__c FROM Booking__c WHERE Id = :b.Id].eSign_Status__c);
    }

    @isTest
    static void testGarbageBody_500() {
        injectConfig(SALT);
        RestResponse res = post('this is not json');
        System.assertEquals(500, res.statusCode);
    }

    /* ================= End-to-end Completed chain ================= */

    @isTest
    static void testCompleted_fetchesAndAttachesSignedCopy() {
        injectConfig(SALT);
        Booking__c b = makeBooking();
        Test.setMock(HttpCalloutMock.class, new PdfFetchMock());

        Test.startTest();
        RestResponse res = post(payload('Completed', 'Success', 'Signed', false, b.Id, mac(DOC_ID)));
        System.assertEquals(200, res.statusCode);
        Test.getEventBus().deliver();   // trigger runs, enqueues Queueable
        Test.stopTest();                // Queueable executes with the mock

        Booking__c after = [SELECT eSign_Status__c FROM Booking__c WHERE Id = :b.Id];
        System.assertEquals('Signed', after.eSign_Status__c);

        List<ContentDocumentLink> files = [
            SELECT ContentDocument.Title FROM ContentDocumentLink WHERE LinkedEntityId = :b.Id];
        Set<String> titles = new Set<String>();
        for (ContentDocumentLink f : files) titles.add(f.ContentDocument.Title);
        System.assert(titles.contains('Signed_BookingForm_' + DOC_ID),
            'Signed PDF must be attached: ' + titles);
        System.assert(titles.contains('AuditTrail_' + DOC_ID),
            'Audit trail must be attached: ' + titles);
    }
}