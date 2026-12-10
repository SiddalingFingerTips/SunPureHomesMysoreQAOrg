@isTest
private class LeegalityESignServiceTest {

    /* ================= Test data & helpers ================= */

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

    private static Booking__c makeBooking(Boolean withSecondApplicant) {
        Booking__c b = new Booking__c(
            Full_Name__c  = 'Revati',
            Email_ID__c   = 'revati@example.com',
            Mobile_No__c  = '+91 98765-43210'
        );
        if (withSecondApplicant) {
            b.Full_Name_secondbookingform__c  = 'Second Applicant';
            b.E_mail_ID_secondbookingform__c  = 'second@example.com';
            b.Mobile_No_secondbookingform__c  = '9876500000';
        }
        insert b;
        return b;
    }

    private static void makeESignConfig() {
        insert new Esigning_User__c(
            Name              = 'Booking Form',
            Business_Head__c  = UserInfo.getUserId(),
            Finance_Head__c   = UserInfo.getUserId()
        );
    }

    private static void attachBookingForm(Id bookingId, String title) {
        insert new ContentVersion(
            Title        = title,
            PathOnClient = title + '.pdf',
            VersionData  = Blob.valueOf('%PDF-1.4 test booking form'),
            FirstPublishLocationId = bookingId
        );
    }

    /* ---------------- Configurable callout mock ---------------- */

    private class MockLeegality implements HttpCalloutMock {
        Integer httpCode      = 200;
        Integer statusFlag    = 1;      // Leegality "status"
        Integer inviteeCount  = 4;      // invitees echoed in data
        Boolean captureBody   = true;
        String  lastRequestBody;

        public HttpResponse respond(HttpRequest req) {
            if (captureBody) lastRequestBody = req.getBody();

            HttpResponse res = new HttpResponse();
            res.setStatusCode(httpCode);
            res.setHeader('Content-Type', 'application/json');

            if (httpCode != 200) {
                res.setBody('{"error":"server error"}');
                return res;
            }

            List<String> invs = new List<String>();
            for (Integer i = 0; i < inviteeCount; i++) {
                invs.add('{"name":"Inv' + i + '","email":"inv' + i + '@example.com",' +
                         '"phone":"987650000' + i + '",' +
                         '"signUrl":"https://sandbox.leegality.com/sign/url' + i + '",' +
                         '"active":' + (i == 0 ? 'true' : 'false') + ',' +
                         '"expiryDate":"2026-07-30T18:29:59Z"}');
            }

            // messages as OBJECTS — the real-world shape that broke strict parsing
            res.setBody('{"data":{"documentId":"DOC_TEST_123","irn":"x",' +
                        '"invitees":[' + String.join(invs, ',') + ']},' +
                        '"messages":[{"code":"simpleWorkFlow.success",' +
                        '"message":"Invitations sent successfully."}],' +
                        '"status":' + statusFlag + '}');
            return res;
        }
    }

    /* ================= Send tests ================= */

    @isTest
    static void testSendSuccess_withBusinessHead() {
        injectConfig();
        makeESignConfig();
        Booking__c b = makeBooking(false);
        attachBookingForm(b.Id, 'BookingForm_Revati_2026-07-02');

        MockLeegality mock = new MockLeegality();
        mock.inviteeCount = 3;                       // Owner + BH + 1 applicant
        Test.setMock(HttpCalloutMock.class, mock);

        Test.startTest();
        String docId = LeegalityESignService.sendForESign(b.Id, true);
        Test.stopTest();

        System.assertEquals('DOC_TEST_123', docId, 'documentId should be returned');

        // Writeback assertions
        Booking__c after = [SELECT Leegality_Document_Id__c, eSign_Status__c
                            FROM Booking__c WHERE Id = :b.Id];
        System.assertEquals('DOC_TEST_123', after.Leegality_Document_Id__c);
        System.assertEquals('Sent', after.eSign_Status__c);

        // Request body assertions: order = Owner first, applicant last; phone normalized
        // NOTE: body uses JSON.serialize (compact) — no spaces around colons
        System.assert(mock.lastRequestBody.contains('"profileId":"testProf"'),
            'profileId must come from injected config');
        System.assert(mock.lastRequestBody.contains('"irn":"' + b.Id + '"'),
            'irn must be the Booking Id');
        System.assert(mock.lastRequestBody.contains('"9876543210"'),
            'phone must be normalized to bare 10 digits');
        Integer ownerPos     = mock.lastRequestBody.indexOf(UserInfo.getName());
        Integer applicantPos = mock.lastRequestBody.indexOf('Revati');
        System.assert(ownerPos != -1 && applicantPos != -1 && ownerPos < applicantPos,
            'Owner must appear before applicants in the payload');
    }

    @isTest
    static void testSendSuccess_financeHead() {
        injectConfig();
        makeESignConfig();
        Booking__c b = makeBooking(false);
        attachBookingForm(b.Id, 'BookingForm_Revati');

        MockLeegality mock = new MockLeegality();
        mock.inviteeCount = 3;                       // Owner + FH + 1 applicant
        Test.setMock(HttpCalloutMock.class, mock);

        Test.startTest();
        LeegalityESignService.SignResponse resp =
            LeegalityESignService.sendSignRequest(b.Id, false);   // Finance Head branch
        Test.stopTest();

        System.assertEquals(1, resp.status);
        System.assertEquals(3, resp.data.invitees.size());
    }

    @isTest
    static void testExtraProfileInviteesAllowed() {
        injectConfig();
        makeESignConfig();
        Booking__c b = makeBooking(false);
        attachBookingForm(b.Id, 'BookingForm_Revati');

        MockLeegality mock = new MockLeegality();
        mock.inviteeCount = 6;                       // profile echoes extra slots
        Test.setMock(HttpCalloutMock.class, mock);

        Test.startTest();
        LeegalityESignService.SignResponse resp =
            LeegalityESignService.sendSignRequest(b.Id, true);   // sent 3, got 6
        Test.stopTest();

        System.assertEquals(1, resp.status, 'Extra invitees must NOT throw');
        System.assertEquals(6, resp.data.invitees.size());
    }

    @isTest
    static void testDroppedInviteesThrows() {
        injectConfig();
        makeESignConfig();
        Booking__c b = makeBooking(false);
        attachBookingForm(b.Id, 'BookingForm_Revati');

        MockLeegality mock = new MockLeegality();
        mock.inviteeCount = 2;                       // sent 3, only 2 accepted
        Test.setMock(HttpCalloutMock.class, mock);

        Test.startTest();
        try {
            LeegalityESignService.sendSignRequest(b.Id, true);
            System.assert(false, 'Expected ESignException for dropped invitees');
        } catch (LeegalityESignService.ESignException e) {
            System.assert(e.getMessage().contains('accepted only 2 of 3'),
                'Message should report the drop: ' + e.getMessage());
            System.assert(e.getMessage().contains('DOC_TEST_123'),
                'Message should carry the documentId for voiding');
        }
        Test.stopTest();

        // Writeback must NOT have happened
        Booking__c after = [SELECT Leegality_Document_Id__c FROM Booking__c WHERE Id = :b.Id];
        System.assertEquals(null, after.Leegality_Document_Id__c);
    }

    @isTest
    static void testHttpErrorThrows() {
        injectConfig();
        makeESignConfig();
        Booking__c b = makeBooking(false);
        attachBookingForm(b.Id, 'BookingForm_Revati');

        MockLeegality mock = new MockLeegality();
        mock.httpCode = 401;
        Test.setMock(HttpCalloutMock.class, mock);

        Test.startTest();
        try {
            LeegalityESignService.sendSignRequest(b.Id, true);
            System.assert(false, 'Expected ESignException for HTTP 401');
        } catch (LeegalityESignService.ESignException e) {
            System.assert(e.getMessage().contains('401'), e.getMessage());
        }
        Test.stopTest();
    }

    @isTest
    static void testLeegalityStatusZeroThrows() {
        injectConfig();
        makeESignConfig();
        Booking__c b = makeBooking(false);
        attachBookingForm(b.Id, 'BookingForm_Revati');

        MockLeegality mock = new MockLeegality();
        mock.statusFlag = 0;
        Test.setMock(HttpCalloutMock.class, mock);

        Test.startTest();
        try {
            LeegalityESignService.sendSignRequest(b.Id, true);
            System.assert(false, 'Expected ESignException for status 0');
        } catch (LeegalityESignService.ESignException e) {
            System.assert(e.getMessage().contains('Invitations sent successfully.'),
                'Rejection must surface the message OBJECT text: ' + e.getMessage());
        }
        Test.stopTest();
    }

    /* ================= Validation-path tests ================= */

    @isTest
    static void testMissingFirstApplicantThrows() {
        injectConfig();
        makeESignConfig();
        Booking__c b = new Booking__c();             // no applicant fields
        insert b;
        attachBookingForm(b.Id, 'BookingForm_X');

        Test.startTest();
        try {
            LeegalityESignService.sendSignRequest(b.Id, true);
            System.assert(false, 'Expected ESignException for missing 1st applicant');
        } catch (LeegalityESignService.ESignException e) {
            System.assert(e.getMessage().contains('1st Applicant'), e.getMessage());
        }
        Test.stopTest();
    }

    @isTest
    static void testMissingBookingFormThrows() {
        injectConfig();
        makeESignConfig();
        Booking__c b = makeBooking(false);
        attachBookingForm(b.Id, 'SomeOtherDoc');     // wrong title prefix

        Test.startTest();
        try {
            LeegalityESignService.sendSignRequest(b.Id, true);
            System.assert(false, 'Expected ESignException for missing BookingForm');
        } catch (LeegalityESignService.ESignException e) {
            System.assert(e.getMessage().contains('BookingForm'), e.getMessage());
        }
        Test.stopTest();
    }

    @isTest
    static void testMissingESignConfigThrows() {
        injectConfig();
        // No Esigning_User__c record created
        Booking__c b = makeBooking(false);
        attachBookingForm(b.Id, 'BookingForm_X');

        Test.startTest();
        try {
            LeegalityESignService.sendSignRequest(b.Id, true);
            System.assert(false, 'Expected ESignException for missing Esigning User');
        } catch (LeegalityESignService.ESignException e) {
            System.assert(e.getMessage().contains('Booking Form'), e.getMessage());
        }
        Test.stopTest();
    }

    /* ================= Preview & helper tests ================= */

    @isTest
    static void testGetSignerPreview_picksHighestVersion() {
        injectConfig();
        makeESignConfig();
        Booking__c b = makeBooking(true);            // 2 applicants
        attachBookingForm(b.Id, 'BookingForm_Revati_2026_07_02_V1');
        attachBookingForm(b.Id, 'BookingForm_Revati_2026_07_02_V2');

        Test.startTest();
        LeegalityESignService.SignerPreview p =
            LeegalityESignService.getSignerPreview(b.Id);
        Test.stopTest();

        System.assertEquals(UserInfo.getName(), p.bookingOwnerName);
        System.assertEquals(2, p.applicants.size());
        System.assertEquals('Revati', p.applicants[0]);
        System.assert(p.bookingFormTitle.endsWith('_V2'),
            'V2 must win over V1: got ' + p.bookingFormTitle);
        System.assertNotEquals(null, p.businessHeadName);
        System.assertNotEquals(null, p.financeHeadName);
    }

    @isTest
    static void testExtractVersion() {
        System.assertEquals(2, LeegalityESignService.extractVersion('BookingForm_Revati_2026_07_02_V2'));
        System.assertEquals(2, LeegalityESignService.extractVersion('BookingForm_Revati_V2.pdf'));
        System.assertEquals(12, LeegalityESignService.extractVersion('BookingForm_x_v12'));
        System.assertEquals(0, LeegalityESignService.extractVersion('BookingForm_Revati_2026-07-02'));
        System.assertEquals(0, LeegalityESignService.extractVersion(null));
    }

    @isTest
    static void testParseResponse_messageShapes() {
        // messages as objects
        LeegalityESignService.SignResponse r1 = LeegalityESignService.parseResponse(
            '{"status":0,"messages":[{"code":"e1","message":"Bad profile"}],"data":null}');
        System.assertEquals(0, r1.status);
        System.assertEquals('Bad profile', r1.messages[0]);

        // messages as plain strings + boolean status
        LeegalityESignService.SignResponse r2 = LeegalityESignService.parseResponse(
            '{"status":true,"messages":["plain text"],"data":{"documentId":"D1","invitees":[]}}');
        System.assertEquals(1, r2.status);
        System.assertEquals('plain text', r2.messages[0]);
        System.assertEquals('D1', r2.data.documentId);
    }
}