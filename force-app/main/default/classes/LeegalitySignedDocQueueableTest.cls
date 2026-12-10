@isTest
private class LeegalitySignedDocQueueableTest {

    private static final String DOC_ID = 'DOCQTEST01';

    private static void injectConfig() {
        LeegalityESignService.cachedCfg = new Leegality_Setting__mdt(
            DeveloperName        = 'Sandbox',
            Base_URL__c          = 'https://sandbox.leegality.com',
            Auth_Token__c        = 'TEST_TOKEN',
            Private_Salt__c      = 'TEST_SALT',
            Profile_Id__c        = 'testProf',
            Esign_Config_Name__c = 'Booking Form'
        );
    }

    /**
     * SignedBookingFormEmailTrigger fires on ContentVersion insert and requires an
     * Esigning_User__c named 'Booking Form'. Tests don't see org data, so create it.
     */
    private static void makeESignConfig() {
        User u = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        insert new Esigning_User__c(
            Name               = 'Booking Form',
            Business_Head__c   = u.Id,
            Finance_Head__c    = u.Id
        );
    }

    private static Booking__c makeBooking() {
        Booking__c b = new Booking__c(Full_Name__c = 'Revati', eSign_Status__c = 'Partially Signed');
        insert b;
        return b;
    }

    /**
     * Mock with per-downloadType behavior:
     *  mode 'PDF'       -> both calls return PDF bytes
     *  mode 'ERROR'     -> both calls return Leegality's HTTP-200 error JSON
     *  mode 'NO_AUDIT'  -> DOCUMENT returns PDF, AUDIT_TRAIL returns error JSON
     */
    private class FetchMock implements HttpCalloutMock {
        String mode;
        FetchMock(String mode) { this.mode = mode; }

        public HttpResponse respond(HttpRequest req) {
            Boolean isAudit = req.getEndpoint().contains('AUDIT_TRAIL');
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);

            Boolean sendPdf = (mode == 'PDF') || (mode == 'NO_AUDIT' && !isAudit);
            if (sendPdf) {
                res.setHeader('Content-Type', 'application/pdf');
                res.setBodyAsBlob(Blob.valueOf('%PDF-1.4 ' + (isAudit ? 'audit' : 'signed')));
            } else {
                // Leegality error quirk: HTTP 200 with JSON body
                res.setHeader('Content-Type', 'application/json');
                res.setBody('{"data":{},"messages":[{"code":"document.not.completed",' +
                            '"message":"Document is not completed"}],"status":0}');
            }
            return res;
        }
    }

    /* ================= Tests ================= */

    @isTest
    static void testSuccess_attachesBothFilesAndSetsSigned() {
        injectConfig();
        makeESignConfig();
        Booking__c b = makeBooking();
        Test.setMock(HttpCalloutMock.class, new FetchMock('PDF'));

        Test.startTest();
        System.enqueueJob(new LeegalitySignedDocQueueable(b.Id, DOC_ID));
        Test.stopTest();

        System.assertEquals('Signed',
            [SELECT eSign_Status__c FROM Booking__c WHERE Id = :b.Id].eSign_Status__c);
        System.assertEquals(2, [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :b.Id],
            'Signed PDF + audit trail expected');
    }

    @isTest
    static void testErrorJson_abortsWithoutChanges() {
        injectConfig();
        makeESignConfig();
        Booking__c b = makeBooking();
        Test.setMock(HttpCalloutMock.class, new FetchMock('ERROR'));

        Test.startTest();
        System.enqueueJob(new LeegalitySignedDocQueueable(b.Id, DOC_ID));
        Test.stopTest();

        // HTTP 200 + error JSON must be treated as failure: nothing attached, status untouched
        System.assertEquals('Partially Signed',
            [SELECT eSign_Status__c FROM Booking__c WHERE Id = :b.Id].eSign_Status__c);
        System.assertEquals(0, [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :b.Id]);
        System.assertEquals(1, [SELECT COUNT() FROM Integration_Log__c
            WHERE Apex_Class__c = 'LeegalitySignedDocQueueable'], 'Failure should be logged');
    }

    @isTest
    static void testAuditUnavailable_attachesSignedOnly() {
        injectConfig();
        makeESignConfig();
        Booking__c b = makeBooking();
        Test.setMock(HttpCalloutMock.class, new FetchMock('NO_AUDIT'));

        Test.startTest();
        System.enqueueJob(new LeegalitySignedDocQueueable(b.Id, DOC_ID));
        Test.stopTest();

        System.assertEquals('Signed',
            [SELECT eSign_Status__c FROM Booking__c WHERE Id = :b.Id].eSign_Status__c);
        List<ContentDocumentLink> files = [
            SELECT ContentDocument.Title FROM ContentDocumentLink WHERE LinkedEntityId = :b.Id];
        System.assertEquals(1, files.size(), 'Only the signed PDF should attach');
        System.assertEquals('Signed_BookingForm_' + DOC_ID, files[0].ContentDocument.Title);
    }

    @isTest
    static void testDedupe_skipsWhenAlreadyAttached() {
        injectConfig();
        makeESignConfig();
        Booking__c b = makeBooking();

        // Pre-attach a signed copy for this documentId
        insert new ContentVersion(
            Title        = 'Signed_BookingForm_' + DOC_ID,
            PathOnClient = 'Signed_BookingForm_' + DOC_ID + '.pdf',
            VersionData  = Blob.valueOf('%PDF-1.4 existing'),
            FirstPublishLocationId = b.Id
        );
        Test.setMock(HttpCalloutMock.class, new FetchMock('PDF'));

        Test.startTest();
        System.enqueueJob(new LeegalitySignedDocQueueable(b.Id, DOC_ID));
        Test.stopTest();

        // Still exactly 1 file — the duplicate Completed event was skipped
        System.assertEquals(1, [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :b.Id]);
        // Status untouched by the skipped run
        System.assertEquals('Partially Signed',
            [SELECT eSign_Status__c FROM Booking__c WHERE Id = :b.Id].eSign_Status__c);
    }

    @isTest
    static void testIsPdfDetector() {
        System.assertEquals(true,  LeegalitySignedDocQueueable.isPdf(
            Blob.valueOf('%PDF-1.4 x'), null));
        System.assertEquals(true,  LeegalitySignedDocQueueable.isPdf(
            Blob.valueOf('anything'), 'application/pdf'));
        System.assertEquals(false, LeegalitySignedDocQueueable.isPdf(
            Blob.valueOf('{"status":0}'), 'application/json'));
        System.assertEquals(false, LeegalitySignedDocQueueable.isPdf(null, null));
        System.assertEquals(false, LeegalitySignedDocQueueable.isPdf(Blob.valueOf('ab'), null));
    }
}