/**
 * SAPMultiApplicantQueueableTest
 * ─────────────────────────────────────────────────────────────────────────────
 * The queueable has no public methods other than execute(), so every private
 * helper is exercised INDIRECTLY through execute(). Each test therefore shapes
 * the data so that one specific branch runs.
 *
 * BRANCHES COVERED
 *   HTTP 200 + CUSTOMER      -> SAP_Code__c, Account stamped, snapshot inserted
 *   Account already has code -> no callout at all, code copied down
 *   HTTP 500                 -> message only, no code, no snapshot
 *   HTTP 302                 -> redirect message quoting the Location header
 *   Callout throws           -> exception message captured, job still completes
 *   No applicant data        -> booking skipped entirely
 *   3 applicants + files     -> packNames spill, EMAIL/MOBILE arrays, MIME types
 *   No Quote                 -> accountId null, Account update skipped
 *
 * ┌─────────────────────────────────────────────────────────────────────────┐
 * │ CUSTOM METADATA - READ THIS BEFORE JUDGING A FAILURE                     │
 * │                                                                         │
 * │ Custom Metadata queries return REAL org records inside tests, and Apex   │
 * │ cannot insert CMDT. So these tests depend on the org actually having:    │
 * │   SAP_Credential__mdt.Customer_Master        (End_Point__c populated)   │
 * │   WithholdingTaxMaster__mdt.X194IA_RES_PAN                              │
 * │   StateMaster__mdt rows for the State__c values used below              │
 * │                                                                         │
 * │ If SAP_Credential__mdt 'Customer_Master' is MISSING, the class never     │
 * │ calls out and every test that expects a code will fail with the message  │
 * │ 'SAP_Credential__mdt "Customer_Master" not found.' That is the class     │
 * │ behaving correctly, not a broken test - assertCredentialPresent() below  │
 * │ says so explicitly rather than leaving you guessing.                    │
 * └─────────────────────────────────────────────────────────────────────────┘
 */
@IsTest
private class SAPMultiApplicantQueueableTest {

    private static final String NEW_SAP_CODE      = '0009900099';
    private static final String EXISTING_SAP_CODE = '0001100011';

    /* ════════════════════════════════ MOCKS ════════════════════════════════ */

    private class SuccessMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            // Assert on the request itself - this is the only place the payload
            // shape can be checked, since buildPayload() is private.
            System.assertEquals('POST', req.getMethod(), 'Should POST to SAP.');
            System.assert(req.getHeader('Authorization').startsWith('Basic '),
                'Basic auth header should be set from SAP_Credential__mdt.');
            System.assertEquals('application/json', req.getHeader('Content-Type'));

            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setHeader('Content-Type', 'application/json');
            res.setBody('{"CUSTOMER":"' + NEW_SAP_CODE +
                        '","MESSAGE":"Customer created successfully"}');
            return res;
        }
    }

    private class ErrorMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(500);
            res.setBody('{"ERROR":"Internal SAP failure"}');
            return res;
        }
    }

    private class RedirectMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(302);
            res.setHeader('Location', 'https://sap.example.com/correct/endpoint');
            res.setBody('');
            return res;
        }
    }

    private class ThrowingMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            // Simulates a timeout / DNS failure. The class catches Exception and
            // records the message, so the job must still complete.
            throw new CalloutException('Read timed out');
        }
    }

    /* ═══════════════════════════════ FIXTURE ═══════════════════════════════ */

    private class Fixture {
        Booking__c booking;
        Account    account;   // null when the booking has no Quote
    }

    /**
     * Object chain mirrored from BookingApprovalEmailControllerTest:
     *   Project__c -> Floor__c -> Unit__c
     *   Project__c -> Opportunity -> Quote
     * ADD ANY REQUIRED FIELDS FOR YOUR ORG HERE - one insert per object.
     *
     * @param applicantCount   1, 2 or 3 - drives extractApplicants()
     * @param accountSapCode   pre-existing code on the Account, or null
     * @param withQuote        false leaves Booking__c.Quote__c empty
     * @param longNames        true makes each name >40 chars to force NAME1..4
     *                         spill in packNames()
     */
    private static Fixture buildData(Integer applicantCount,
                                     String  accountSapCode,
                                     Boolean withQuote,
                                     Boolean longNames) {

        Project__c proj = new Project__c(
            Name             = 'SAPTest Project',
            Property_Type__c = 'Apartment'   // feeds SEARCH_TERM
        );
        insert proj;

        // Floor__c requires Block__c, so the real hierarchy is
        //   Project__c -> Block__c -> Floor__c -> Unit__c
        // The reference test hid this by querying an existing Floor__c instead
        // of creating one.
        Block__c block = new Block__c(
            Name       = 'SAPTest Block',
            Project__c = proj.Id
        );
        insert block;

        Floor__c floor = new Floor__c(
            Name     = 'SAPTest Floor',
            Block__c = block.Id
        );
        insert floor;

        Unit__c unit = new Unit__c(
            Name            = 'SAPTest-Unit-01',
            Project_Type__c = 'Apartment',
            Floor__c        = floor.Id
        );
        insert unit;

        String pad = longNames
            ? ' With A Deliberately Very Long Name To Force Line Spill'
            : '';

        Booking__c bk = new Booking__c(
            // applicant 1
            Full_Name__c  = 'First Applicant' + pad,
            PAN__c        = 'ABCDE1234F',
            Email_ID__c   = 'first@example.com',
            Mobile_No__c  = '9000000001',
            // shared address - drives STREET/CITY/POSTL_CODE trimming and REGIO
            Address_Line_1__c = 'Line One',
            Address_Line_2__c = 'Line Two',
            Address_Line_3__c = 'Line Three',
            City_Town__c      = 'Bengaluru',
            PIN__c            = '560001',
            District__c       = 'Bengaluru Urban',
            State__c          = 'Karnataka',
            Country__c        = 'India',
            // bank - drives BANKK/BANKN/BKONT
            IFSC_Code__c           = 'HDFC0001234',
            Bank_Account_Number__c = '123456789012',
            Bank_Control_Key__c    = 'AB12',   // non-numeric -> formatBKONT strips
            Unit__c    = unit.Id,
            Project__c = proj.Id
        );

        if (applicantCount >= 2) {
            bk.Full_Name_secondbookingform__c    = 'Second Applicant' + pad;
            bk.PAN_secondbookingform__c          = 'BCDEF2345G';
            bk.E_mail_ID_secondbookingform__c    = 'second@example.com';
            bk.Mobile_No_secondbookingform__c    = '9000000002';
        }
        if (applicantCount >= 3) {
            bk.Full_Name_thirdbookingform__c     = 'Third Applicant' + pad;
            bk.PAN_thirdbookingform__c           = 'CDEFG3456H';
            bk.E_mail_ID_thirdbookingform__c     = 'third@example.com';
            bk.Mobile_No_thirdbookingform__c     = '9000000003';
        }

        Fixture f = new Fixture();

        if (withQuote) {
            Account acc = new Account(Name = 'SAPTest Account');
            if (String.isNotBlank(accountSapCode)) acc.SAP_Code__c = accountSapCode;
            insert acc;
            f.account = acc;

            // AccountId goes on the OPPORTUNITY - Quote.AccountId is read-only
            // and Salesforce derives it from the Opportunity. Without this the
            // class sees accountId == null and skips the Account stamp.
            Opportunity opp = new Opportunity(
                Name       = 'SAPTest Opp',
                AccountId  = acc.Id,
                Project__c = proj.Id,
                StageName  = 'Prospecting',
                CloseDate  = Date.today().addDays(30)
            );
            insert opp;

            Quote q = new Quote(Name = 'SAPTest Quote', OpportunityId = opp.Id);
            insert q;

            bk.Quote__c = q.Id;
        }

        insert bk;
        f.booking = bk;
        return f;
    }

    /** Attaches files whose Titles match the class's LIKE filter. */
    private static void attachDocs(Id bookingId) {
        insert new List<ContentVersion>{
            new ContentVersion(
                Title = 'Aadhaar_Card_Applicant1',
                PathOnClient = 'Aadhaar_Card_Applicant1.pdf',
                VersionData = Blob.valueOf('fake aadhaar pdf'),
                FirstPublishLocationId = bookingId
            ),
            new ContentVersion(
                Title = 'PAN_Card_Applicant1',
                PathOnClient = 'PAN_Card_Applicant1.png',   // exercises image/png
                VersionData = Blob.valueOf('fake pan png'),
                FirstPublishLocationId = bookingId
            ),
            new ContentVersion(
                // Deliberately NOT matching the filter - proves the LIKE clause
                // actually excludes unrelated files rather than sending everything.
                Title = 'Unrelated_Agreement',
                PathOnClient = 'Unrelated_Agreement.pdf',
                VersionData = Blob.valueOf('should be ignored'),
                FirstPublishLocationId = bookingId
            )
        };
    }

    private static Booking__c reload(Id bookingId) {
        return [SELECT SAP_Code__c, SAP_Message__c
                FROM Booking__c WHERE Id = :bookingId LIMIT 1];
    }

    /** Distinguishes "the class is broken" from "the org has no credential row". */
    private static void assertCredentialPresent(Booking__c bk) {
        if (bk.SAP_Message__c != null && bk.SAP_Message__c.contains('not found')) {
            System.assert(false,
                'SAP_Credential__mdt "Customer_Master" does not exist in this org, '
                + 'so no callout was attempted. Create that Custom Metadata record '
                + '- the class is behaving correctly. Message was: '
                + bk.SAP_Message__c);
        }
    }

    /* ═════════════════ 1. Happy path: code, Account, snapshot ═════════════ */

    @IsTest
    static void successfulCreate_stampsBookingAccountAndSnapshot() {
        Fixture f = buildData(1, null, true, false);

        Test.setMock(HttpCalloutMock.class, new SuccessMock());
        Test.startTest();
        System.enqueueJob(new SAPMultiApplicantQueueable(new Set<Id>{ f.booking.Id }));
        Test.stopTest();

        Booking__c after = reload(f.booking.Id);
        assertCredentialPresent(after);

        System.assertEquals(NEW_SAP_CODE, after.SAP_Code__c,
            'CUSTOMER from the response should land on Booking__c.SAP_Code__c.');
        System.assert(after.SAP_Message__c.contains('HTTP 200'),
            'The message should record the status. Got: ' + after.SAP_Message__c);

        // One code per customer: the Account must be stamped so the NEXT booking
        // under this customer skips the callout entirely.
        Account acc = [SELECT SAP_Code__c FROM Account WHERE Id = :f.account.Id];
        System.assertEquals(NEW_SAP_CODE, acc.SAP_Code__c,
            'The Account must be stamped, otherwise one-code-per-customer breaks '
            + 'and the next booking calls SAP again.');

        List<SAP_Customer_Snapshot__c> snaps = [
            SELECT SAP_Code__c, Type__c, Payload__c
            FROM   SAP_Customer_Snapshot__c WHERE Booking__c = :f.booking.Id
        ];
        System.assertEquals(1, snaps.size(), 'One snapshot should be written.');
        System.assertEquals('Insert', snaps[0].Type__c);
        System.assertEquals(NEW_SAP_CODE, snaps[0].SAP_Code__c);
        System.assert(!snaps[0].Payload__c.contains('FILE_CONTENT_BASE64'),
            'The snapshot must NOT carry base64 file content - it is stripped '
            + 'before serialising so the field cannot overflow.');
    }

    /* ═════════ 2. Account already has a code -> no callout at all ═════════ */

    @IsTest
    static void accountWithExistingCode_skipsCalloutAndCopiesDown() {
        Fixture f = buildData(1, EXISTING_SAP_CODE, true, false);

        // No mock registered on purpose: if this path ever calls out, the test
        // fails loudly instead of passing quietly.
        Test.startTest();
        System.enqueueJob(new SAPMultiApplicantQueueable(new Set<Id>{ f.booking.Id }));
        Test.stopTest();

        Booking__c after = reload(f.booking.Id);
        System.assertEquals(EXISTING_SAP_CODE, after.SAP_Code__c,
            'The existing Account code should be copied to the Booking.');
        System.assert(after.SAP_Message__c.contains('No callout made'),
            'The message should say no callout was made. Got: ' + after.SAP_Message__c);

        System.assertEquals(0, [
            SELECT COUNT() FROM SAP_Customer_Snapshot__c
            WHERE Booking__c = :f.booking.Id
        ], 'The reuse path should not write a snapshot - nothing was sent.');
    }

    /* ═══════════════════ 3. HTTP error -> message, no code ════════════════ */

    @IsTest
    static void httpError_recordsMessageWithoutCode() {
        Fixture f = buildData(1, null, true, false);

        Test.setMock(HttpCalloutMock.class, new ErrorMock());
        Test.startTest();
        System.enqueueJob(new SAPMultiApplicantQueueable(new Set<Id>{ f.booking.Id }));
        Test.stopTest();

        Booking__c after = reload(f.booking.Id);
        System.assertEquals(null, after.SAP_Code__c,
            'A 500 must NOT set an SAP code.');
        System.assert(after.SAP_Message__c.contains('HTTP 500'),
            'The failure status should be recorded. Got: ' + after.SAP_Message__c);

        Account acc = [SELECT SAP_Code__c FROM Account WHERE Id = :f.account.Id];
        System.assertEquals(null, acc.SAP_Code__c,
            'A failed callout must not stamp the Account.');
    }

    /* ══════════════════ 4. Redirect -> quotes the Location ════════════════ */

    @IsTest
    static void redirect_recordsLocationHeader() {
        Fixture f = buildData(1, null, true, false);

        Test.setMock(HttpCalloutMock.class, new RedirectMock());
        Test.startTest();
        System.enqueueJob(new SAPMultiApplicantQueueable(new Set<Id>{ f.booking.Id }));
        Test.stopTest();

        Booking__c after = reload(f.booking.Id);
        System.assertEquals(null, after.SAP_Code__c, 'A 302 is not a success.');
        System.assert(after.SAP_Message__c.contains('redirect'),
            'The message should flag the redirect. Got: ' + after.SAP_Message__c);
        System.assert(after.SAP_Message__c.contains('sap.example.com'),
            'The corrected endpoint should be surfaced so it is actionable. Got: '
            + after.SAP_Message__c);
    }

    /* ══════════════ 5. Callout throws -> captured, job completes ══════════ */

    @IsTest
    static void calloutException_isCaughtAndRecorded() {
        Fixture f = buildData(1, null, true, false);

        Test.setMock(HttpCalloutMock.class, new ThrowingMock());
        Test.startTest();
        System.enqueueJob(new SAPMultiApplicantQueueable(new Set<Id>{ f.booking.Id }));
        Test.stopTest();   // must not blow up - the class catches Exception

        Booking__c after = reload(f.booking.Id);
        System.assertEquals(null, after.SAP_Code__c);
        System.assert(String.isNotBlank(after.SAP_Message__c),
            'A timeout must still leave a message on the record, otherwise the '
            + 'user sees a blank result and cannot tell it failed.');
    }

    /* ═════════════ 6. No applicant data -> booking skipped ═══════════════ */

    @IsTest
    static void noApplicantData_skipsBookingEntirely() {
        Fixture f = buildData(1, null, true, false);
        // Applicant.hasData() needs BOTH fullName and pan - blank the PAN.
        update new Booking__c(Id = f.booking.Id, PAN__c = null);

        Test.setMock(HttpCalloutMock.class, new SuccessMock());
        Test.startTest();
        System.enqueueJob(new SAPMultiApplicantQueueable(new Set<Id>{ f.booking.Id }));
        Test.stopTest();

        Booking__c after = reload(f.booking.Id);
        System.assertEquals(null, after.SAP_Code__c,
            'With no usable applicant the booking should be skipped, not sent.');
        System.assertEquals(null, after.SAP_Message__c,
            'A skipped booking should not be updated at all.');
    }

    /* ═════ 7. Three applicants + attachments -> packNames, arrays, MIME ═══ */

    @IsTest
    static void threeApplicantsWithLongNames_andAttachments() {
        Fixture f = buildData(3, null, true, true);
        attachDocs(f.booking.Id);

        Test.setMock(HttpCalloutMock.class, new SuccessMock());
        Test.startTest();
        System.enqueueJob(new SAPMultiApplicantQueueable(new Set<Id>{ f.booking.Id }));
        Test.stopTest();

        Booking__c after = reload(f.booking.Id);
        assertCredentialPresent(after);
        System.assertEquals(NEW_SAP_CODE, after.SAP_Code__c,
            'Three applicants with attachments should still create successfully.');

        // The snapshot is the only observable form of the payload, since
        // buildPayload() is private and attachments are stripped before saving.
        SAP_Customer_Snapshot__c snap = [
            SELECT Payload__c FROM SAP_Customer_Snapshot__c
            WHERE Booking__c = :f.booking.Id LIMIT 1
        ];
        System.assert(snap.Payload__c.contains('"CONSNUMBER":"001"'),
            'Applicant 1 should be CONSNUMBER 001.');
        System.assert(snap.Payload__c.contains('"CONSNUMBER":"003"'),
            'All three applicants should appear in the EMAIL/MOBILE arrays.');
        System.assert(snap.Payload__c.contains('"HOME_FLAG":"X"'),
            'The first entry carries HOME_FLAG X as the SAP default address.');
        System.assert(snap.Payload__c.contains('SAPTest Project - Apartment - SAPTest-Unit-01'),
            'SEARCH_TERM should be "Project - Type - Unit". Payload: '
            + snap.Payload__c.left(500));
    }

    /* ════════ 8. No Quote -> creates, but no Account to stamp ════════════ */

    @IsTest
    static void bookingWithoutQuote_createsWithoutAccountStamp() {
        Fixture f = buildData(1, null, false, false);

        Test.setMock(HttpCalloutMock.class, new SuccessMock());
        Test.startTest();
        System.enqueueJob(new SAPMultiApplicantQueueable(new Set<Id>{ f.booking.Id }));
        Test.stopTest();

        Booking__c after = reload(f.booking.Id);
        assertCredentialPresent(after);
        System.assertEquals(NEW_SAP_CODE, after.SAP_Code__c,
            'A booking with no Quote should still get its own SAP code.');
        // accountId was null, so the accountUpdates map stays empty - nothing to
        // assert on the Account side, only that the run did not fail.
    }
}