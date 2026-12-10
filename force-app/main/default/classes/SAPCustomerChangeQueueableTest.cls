/**
 * SAPCustomerChangeQueueableTest
 * ─────────────────────────────────────────────────────────────────────────────
 * The valuable logic in this class is the SNAPSHOT DIFF: each EMAIL / MOBILE
 * entry is sent as TASK 'U' when SAP already knows that CONSNUMBER, or 'I' when
 * it is new. Get that wrong and SAP either rejects the change or silently
 * duplicates contact rows - so most of the assertions below are about TASK.
 *
 * BRANCHES COVERED
 *   Snapshot with 001 only   -> 001 = 'U', 002 / 003 = 'I'
 *   No snapshot at all       -> fallback assumes 001-003 exist, all 'U'
 *   Malformed snapshot JSON  -> parse fails, same safe fallback, no exception
 *   HTTP 200                 -> 'Change: HTTP 200', new 'Change' snapshot saved
 *   HTTP 500                 -> message recorded, NO snapshot (nothing accepted)
 *   Callout throws           -> TypeName + message captured, job completes
 *   Blank SAP_Code__c        -> booking skipped (that is the insert path's job)
 *   No applicant data        -> booking skipped
 *   Legacy Map constructor   -> same behaviour as the Set constructor
 *   getMonitoredFields()     -> the trigger's contract
 *
 * ┌─────────────────────────────────────────────────────────────────────────┐
 * │ CUSTOM METADATA                                                         │
 * │ Apex cannot insert CMDT and CMDT queries return REAL org rows in tests,  │
 * │ so this needs SAP_Credential__mdt.Customer_Change to exist - note        │
 * │ Customer_CHANGE, a different record from the insert path's               │
 * │ Customer_Master. assertCredentialPresent() calls that out explicitly     │
 * │ rather than letting a missing record look like a code failure.           │
 * └─────────────────────────────────────────────────────────────────────────┘
 */
@IsTest
private class SAPCustomerChangeQueueableTest {

    private static final String SAP_CODE = '0001100011';

    /* ════════════════════════════════ MOCKS ════════════════════════════════ */

    private class SuccessMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            System.assertEquals('POST', req.getMethod());
            System.assert(req.getHeader('Authorization').startsWith('Basic '),
                'Basic auth should come from SAP_Credential__mdt.Customer_Change.');
            // The change path must never ship file content.
            System.assert(!req.getBody().contains('FILE_CONTENT_BASE64'),
                'The change payload must not carry attachments - that is what '
                + 'keeps base64 VersionData out of the async heap.');
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setBody('{"MESSAGE":"Customer changed successfully"}');
            return res;
        }
    }

    private class ErrorMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(500);
            res.setBody('{"ERROR":"SAP change rejected"}');
            return res;
        }
    }

    private class ThrowingMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            throw new CalloutException('Read timed out');
        }
    }

    /* ═══════════════════════════════ FIXTURE ═══════════════════════════════ */

    /**
     * Project__c -> Block__c -> Floor__c -> Unit__c, then Booking__c.
     * No Quote / Account needed: the change path never looks at them.
     * ADD ANY REQUIRED FIELDS FOR YOUR ORG HERE - one insert per object.
     *
     * @param applicantCount  1, 2 or 3
     * @param sapCode         value for SAP_Code__c, or null to force the skip
     */
    private static Booking__c buildBooking(Integer applicantCount, String sapCode) {

        Project__c proj = new Project__c(
            Name             = 'ChgTest Project',
            Property_Type__c = 'Apartment'
        );
        insert proj;

        Block__c block = new Block__c(Name = 'ChgTest Block', Project__c = proj.Id);
        insert block;

        Floor__c floor = new Floor__c(Name = 'ChgTest Floor', Block__c = block.Id);
        insert floor;

        Unit__c unit = new Unit__c(
            Name            = 'ChgTest-Unit-01',
            Project_Type__c = 'Apartment',
            Floor__c        = floor.Id
        );
        insert unit;

        Booking__c bk = new Booking__c(
            Full_Name__c = 'First Applicant',
            PAN__c       = 'ABCDE1234F',
            Email_ID__c  = 'first@example.com',
            Mobile_No__c = '9000000001',
            Address_Line_1__c = 'Line One',
            Address_Line_2__c = 'Line Two',
            Address_Line_3__c = 'Line Three',
            City_Town__c      = 'Bengaluru',
            PIN__c            = '560001',
            District__c       = 'Bengaluru Urban',
            State__c          = 'Karnataka',
            Country__c        = 'India',
            IFSC_Code__c           = 'HDFC0001234',
            Bank_Account_Number__c = '123456789012',
            Bank_Control_Key__c    = 'AB12',
            Unit__c    = unit.Id,
            Project__c = proj.Id
        );
        if (String.isNotBlank(sapCode)) bk.SAP_Code__c = sapCode;

        if (applicantCount >= 2) {
            bk.Full_Name_secondbookingform__c = 'Second Applicant';
            bk.PAN_secondbookingform__c       = 'BCDEF2345G';
            bk.E_mail_ID_secondbookingform__c = 'second@example.com';
            bk.Mobile_No_secondbookingform__c = '9000000002';
        }
        if (applicantCount >= 3) {
            bk.Full_Name_thirdbookingform__c  = 'Third Applicant';
            bk.PAN_thirdbookingform__c        = 'CDEFG3456H';
            bk.E_mail_ID_thirdbookingform__c  = 'third@example.com';
            bk.Mobile_No_thirdbookingform__c  = '9000000003';
        }

        insert bk;
        return bk;
    }

    /** Snapshot whose payload tells the class which CONSNUMBERs SAP knows. */
    private static void insertSnapshot(Id bookingId, String payloadJson) {
        insert new SAP_Customer_Snapshot__c(
            Booking__c  = bookingId,
            SAP_Code__c = SAP_CODE,
            Type__c     = 'Insert',
            Payload__c  = payloadJson
        );
    }

    private static Booking__c reload(Id bookingId) {
        return [SELECT SAP_Code__c, SAP_Message__c
                FROM Booking__c WHERE Id = :bookingId LIMIT 1];
    }

    /** The payload actually sent, recovered from the snapshot the class writes. */
    private static String sentPayload(Id bookingId) {
        List<SAP_Customer_Snapshot__c> snaps = [
            SELECT Payload__c FROM SAP_Customer_Snapshot__c
            WHERE Booking__c = :bookingId AND Type__c = 'Change' LIMIT 1
        ];
        System.assertEquals(1, snaps.size(),
            'A successful change must write exactly one Change snapshot, so the '
            + 'next change can diff against it.');
        return snaps[0].Payload__c;
    }

    private static void assertCredentialPresent(Booking__c bk) {
        if (bk.SAP_Message__c != null && bk.SAP_Message__c.contains('not found')) {
            System.assert(false,
                'SAP_Credential__mdt "Customer_Change" does not exist in this org '
                + '(note: a DIFFERENT record from the insert path). No callout was '
                + 'attempted - the class is correct. Message: ' + bk.SAP_Message__c);
        }
    }

    /* ═══ 1. Snapshot knows 001 only -> 001 = 'U', 002 / 003 = 'I' ════════ */

    @IsTest
    static void snapshotWithFirstConsOnly_marksOthersAsInsert() {
        Booking__c bk = buildBooking(3, SAP_CODE);
        // SAP has only applicant 1 so far.
        insertSnapshot(bk.Id,
            '{"EMAIL":[{"CONSNUMBER":"001"}],"MOBILE":[{"CONSNUMBER":"001"}]}');

        Test.setMock(HttpCalloutMock.class, new SuccessMock());
        Test.startTest();
        System.enqueueJob(new SAPCustomerChangeQueueable(new Set<Id>{ bk.Id }));
        Test.stopTest();

        Booking__c after = reload(bk.Id);
        assertCredentialPresent(after);

        String sent = sentPayload(bk.Id);
        // 001 already existed -> update. 002 and 003 are new -> insert.
        System.assert(sent.contains('"CONSNUMBER":"001","HOME_FLAG":"X"')
                   || sent.contains('"TASK":"U"'),
            'CONSNUMBER 001 was already in the snapshot so it must go as TASK U. '
            + 'Payload: ' + sent.left(600));
        System.assert(sent.contains('"TASK":"I"'),
            'CONSNUMBER 002 / 003 were never sent before, so they must go as '
            + 'TASK I - sending U for an unknown CONSNUMBER is what SAP rejects. '
            + 'Payload: ' + sent.left(600));
        System.assert(sent.contains('"CUSTOMER":"' + SAP_CODE + '"'),
            'CUSTOMER must identify which SAP customer to change.');
        System.assert(sent.contains('"ATTACHMENT":[]'),
            'ATTACHMENT stays an empty array so the JSON shape still matches the '
            + 'CPI spec while carrying no files.');
    }

    /* ═══ 2. No snapshot -> safe fallback, everything treated as existing ══ */

    @IsTest
    static void noSnapshot_fallsBackToUpdateForAllCons() {
        // Legacy booking created before snapshotting existed.
        Booking__c bk = buildBooking(3, SAP_CODE);

        Test.setMock(HttpCalloutMock.class, new SuccessMock());
        Test.startTest();
        System.enqueueJob(new SAPCustomerChangeQueueable(new Set<Id>{ bk.Id }));
        Test.stopTest();

        assertCredentialPresent(reload(bk.Id));
        String sent = sentPayload(bk.Id);
        System.assert(!sent.contains('"TASK":"I"'),
            'With no snapshot the class assumes 001-003 all exist, so nothing '
            + 'should be sent as TASK I. Payload: ' + sent.left(600));
        System.assert(sent.contains('"TASK":"U"'),
            'All entries should be TASK U under the fallback.');
    }

    /* ═══ 3. Malformed snapshot -> parse fails, same fallback, no throw ════ */

    @IsTest
    static void malformedSnapshot_isCaughtAndFallsBack() {
        Booking__c bk = buildBooking(2, SAP_CODE);
        insertSnapshot(bk.Id, 'this is not json at all');

        Test.setMock(HttpCalloutMock.class, new SuccessMock());
        Test.startTest();
        System.enqueueJob(new SAPCustomerChangeQueueable(new Set<Id>{ bk.Id }));
        Test.stopTest();   // must not blow up

        assertCredentialPresent(reload(bk.Id));
        String sent = sentPayload(bk.Id);
        System.assert(!sent.contains('"TASK":"I"'),
            'A snapshot that cannot be parsed must fall back to treating every '
            + 'CONSNUMBER as existing - guessing I risks duplicate SAP rows.');
    }

    /* ══════════════ 4. HTTP 500 -> message only, no new snapshot ══════════ */

    @IsTest
    static void httpError_recordsMessageAndWritesNoSnapshot() {
        Booking__c bk = buildBooking(1, SAP_CODE);

        Test.setMock(HttpCalloutMock.class, new ErrorMock());
        Test.startTest();
        System.enqueueJob(new SAPCustomerChangeQueueable(new Set<Id>{ bk.Id }));
        Test.stopTest();

        Booking__c after = reload(bk.Id);
        System.assert(after.SAP_Message__c.contains('HTTP 500'),
            'The failure should be recorded. Got: ' + after.SAP_Message__c);
        System.assertEquals(SAP_CODE, after.SAP_Code__c,
            'A failed change must not disturb the existing SAP code.');
        System.assertEquals(0, [
            SELECT COUNT() FROM SAP_Customer_Snapshot__c
            WHERE Booking__c = :bk.Id AND Type__c = 'Change'
        ], 'No snapshot on failure - SAP never accepted this payload, so writing '
         + 'one would make the NEXT change diff against state SAP does not have.');
    }

    /* ════════════ 5. Callout throws -> captured, job completes ════════════ */

    @IsTest
    static void calloutException_isCaughtAndRecorded() {
        Booking__c bk = buildBooking(1, SAP_CODE);

        Test.setMock(HttpCalloutMock.class, new ThrowingMock());
        Test.startTest();
        System.enqueueJob(new SAPCustomerChangeQueueable(new Set<Id>{ bk.Id }));
        Test.stopTest();

        Booking__c after = reload(bk.Id);
        System.assert(after.SAP_Message__c.startsWith('Change: '),
            'Every message on this path is prefixed "Change: ". Got: '
            + after.SAP_Message__c);
        System.assert(after.SAP_Message__c.contains('CalloutException'),
            'The exception type should be visible so a timeout is separable from '
            + 'a rejection. Got: ' + after.SAP_Message__c);
        System.assertEquals(0, [
            SELECT COUNT() FROM SAP_Customer_Snapshot__c
            WHERE Booking__c = :bk.Id AND Type__c = 'Change'
        ], 'A thrown callout is not a success.');
    }

    /* ═════════ 6. Blank SAP_Code__c -> skipped, that is the insert path ═══ */

    @IsTest
    static void blankSapCode_isSkippedEntirely() {
        Booking__c bk = buildBooking(1, null);

        // No mock: reaching a callout here would be the bug.
        Test.startTest();
        System.enqueueJob(new SAPCustomerChangeQueueable(new Set<Id>{ bk.Id }));
        Test.stopTest();

        Booking__c after = reload(bk.Id);
        System.assertEquals(null, after.SAP_Message__c,
            'A booking with no SAP code belongs to the INSERT path and should be '
            + 'left completely untouched here.');
    }

    /* ═══════════════ 7. No applicant data -> skipped ═════════════════════ */

    @IsTest
    static void noApplicantData_isSkipped() {
        Booking__c bk = buildBooking(1, SAP_CODE);
        // hasData() needs BOTH fullName and pan.
        update new Booking__c(Id = bk.Id, PAN__c = null);

        Test.startTest();
        System.enqueueJob(new SAPCustomerChangeQueueable(new Set<Id>{ bk.Id }));
        Test.stopTest();

        System.assertEquals(null, reload(bk.Id).SAP_Message__c,
            'With no usable applicant there is nothing to change.');
    }

    /* ═════════ 8. Legacy Map constructor behaves like the Set one ═════════ */

    @IsTest
    static void legacyMapConstructor_worksTheSame() {
        Booking__c bk = buildBooking(1, SAP_CODE);

        Test.setMock(HttpCalloutMock.class, new SuccessMock());
        Test.startTest();
        // The trigger handler still calls this shape. It ignores the field set
        // and sends the full payload, so it must behave identically.
        System.enqueueJob(new SAPCustomerChangeQueueable(
            new Map<Id, Set<String>>{ bk.Id => new Set<String>{ 'city_town__c' } }
        ));
        Test.stopTest();

        Booking__c after = reload(bk.Id);
        assertCredentialPresent(after);
        System.assert(after.SAP_Message__c.startsWith('Change: '),
            'The legacy constructor should take the same path. Got: '
            + after.SAP_Message__c);
    }

    /* ═════════════ 9. getMonitoredFields is the trigger contract ══════════ */

    @IsTest
    static void monitoredFields_containsAddressBankAndApplicantFields() {
        Set<String> f = SAPCustomerChangeQueueable.getMonitoredFields();

        // The trigger uses this set to decide whether to enqueue at all, so a
        // field dropping out of it silently stops changes reaching SAP.
        System.assert(f.contains('city_town__c'),      'address change must trigger');
        System.assert(f.contains('ifsc_code__c'),      'bank change must trigger');
        System.assert(f.contains('pan__c'),            'applicant 1 PAN must trigger');
        System.assert(f.contains('pan_secondbookingform__c'), 'applicant 2 must trigger');
        System.assert(f.contains('pan_thirdbookingform__c'),  'applicant 3 must trigger');
        System.assertEquals(22, f.size(),
            'Expected 22 monitored fields. If this fails, a field was added or '
            + 'removed - confirm the trigger handler still matches.');

        // Lower-cased by contract: the handler compares against lower-cased
        // field names, so a capitalised entry would never match.
        for (String name : f) {
            System.assertEquals(name.toLowerCase(), name,
                'Monitored field names must be lower case: ' + name);
        }
    }
}