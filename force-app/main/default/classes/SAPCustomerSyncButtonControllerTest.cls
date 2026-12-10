/**
 * SAPCustomerSyncButtonControllerTest
 * ─────────────────────────────────────────────────────────────────────────────
 * Covers all three routing branches of the ONE-CODE-PER-CUSTOMER logic:
 *
 *   1. Booking already has SAP_Code__c        -> SAPCustomerChangeQueueable
 *   2. Account (via Quote) has SAP_Code__c    -> no callout, code copied down
 *   3. Neither has a code                     -> SAPMultiApplicantQueueable
 *
 * Plus two edge cases:
 *   4. Booking with no Quote                  -> null-safe, falls to branch 3
 *   5. Unknown Booking Id                     -> raises, does not fail silently
 *
 * ┌─────────────────────────────────────────────────────────────────────────┐
 * │ WHY NO @TestSetup                                                       │
 * │                                                                         │
 * │ @TestSetup commits in its own transaction, so every test method has to   │
 * │ re-query the data it needs. Two earlier versions of this class failed    │
 * │ with "List has no rows for assignment to SObject" because a lookup       │
 * │ assumption did not hold in this org. Building the records inside each    │
 * │ test method keeps the SObject references in memory - there is nothing    │
 * │ to look up, so that whole class of failure is gone. The cost is the      │
 * │ setup runs five times instead of once, which is irrelevant at this size. │
 * │                                                                         │
 * │ The object chain is copied from the org's existing working test          │
 * │ (BookingApprovalEmailControllerTest), so the required fields are the      │
 * │ ones that org actually enforces:                                         │
 * │   Opportunity  needs Project__c                                          │
 * │   Unit__c      needs Name, Project_Type__c, Floor__c                     │
 * │   Booking__c   needs Full_Name__c, Email_ID__c, Unit__c, Project__c       │
 * │   Quote        takes Name + OpportunityId only - AccountId is READ-ONLY   │
 * │                and is derived from the Opportunity                        │
 * │                                                                         │
 * │ Floor__c is the one remaining unknown: the reference test queried an      │
 * │ existing Floor__c instead of creating one, so its required fields are     │
 * │ unverified. If that insert fails, add the field in buildData().          │
 * └─────────────────────────────────────────────────────────────────────────┘
 */
@IsTest
private class SAPCustomerSyncButtonControllerTest {

    private static final String ACCOUNT_SAP_CODE = '0001100011';
    private static final String BOOKING_SAP_CODE = '0002200022';

    /** Generic SAP success. Both queueables run at Test.stopTest(), and a
     *  callout without a mock throws, so this is registered in every test that
     *  reaches branch 1 or branch 3. */
    private class SapMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setHeader('Content-Type', 'application/json');
            res.setStatusCode(200);
            res.setBody(
                '{"CUSTOMER":"0009900099",' +
                 '"KUNNR":"0009900099",' +
                 '"TYPE":"S",' +
                 '"MESSAGE":"Customer processed successfully",' +
                 '"MESSAGES":[{"TYPE":"S","MESSAGE":"Customer processed successfully"}]}'
            );
            return res;
        }
    }

    /* ═══════════════════════════════ FIXTURE ═══════════════════════════════ */

    /**
     * Builds Project -> Account -> Opportunity -> Quote -> Booking and returns
     * the Booking. Nothing is re-queried afterwards.
     *
     * @param accountSapCode  code to put on the Account, or null for none
     * @param bookingSapCode  code to put on the Booking, or null for none
     * @param withQuote       false to leave Booking__c.Quote__c empty
     *
     * ADD ANY REQUIRED FIELDS FOR YOUR ORG HERE - one insert per object.
     */
    private static Booking__c buildData(String accountSapCode,
                                        String bookingSapCode,
                                        Boolean withQuote) {

        // Object chain mirrored from the org's existing working test
        // (BookingApprovalEmailControllerTest):
        //   Project__c -> Floor__c -> Unit__c
        //   Project__c -> Opportunity -> Quote
        //   all of the above -> Booking__c
        Project__c proj = new Project__c(Name = 'SyncTest Project');
        insert proj;

        // Floor__c is the one object the reference test QUERIED rather than
        // created, so its required fields are unverified. If this insert fails,
        // add the missing field here - it is the only unknown left.
        // Floor__c requires Block__c, so the real hierarchy is
        //   Project__c -> Block__c -> Floor__c -> Unit__c
        // The reference test hid this by querying an existing Floor__c instead
        // of creating one.
        Block__c block = new Block__c(
            Name       = 'SyncTest Block',
            Project__c = proj.Id
        );
        insert block;

        Floor__c floor = new Floor__c(
            Name     = 'SyncTest Floor',
            Block__c = block.Id
        );
        insert floor;

        Unit__c unit = new Unit__c(
            Name            = 'SyncTest Unit 01',
            Project_Type__c = 'Apartment',
            Floor__c        = floor.Id
        );
        insert unit;

        Booking__c bk = new Booking__c(
            Full_Name__c = 'SyncTest Applicant',
            Email_ID__c  = 'synctest@example.com',
            Unit__c      = unit.Id,
            Project__c   = proj.Id
        );

        if (withQuote) {
            Account acc = new Account(Name = 'SyncTest Account');
            if (String.isNotBlank(accountSapCode)) acc.SAP_Code__c = accountSapCode;
            insert acc;

            // AccountId is set on the OPPORTUNITY - that is the only way the
            // Account becomes reachable, because Quote.AccountId is read-only
            // and Salesforce derives it from the Opportunity. The reference test
            // omits AccountId entirely; it is needed here specifically so
            // branch 2 (reuse the Account's code) can be exercised.
            Opportunity opp = new Opportunity(
                Name       = 'SyncTest Opp',
                AccountId  = acc.Id,
                Project__c = proj.Id,
                StageName  = 'Prospecting',
                CloseDate  = Date.today().addDays(30)
            );
            insert opp;

            Quote q = new Quote(
                Name          = 'SyncTest Quote',
                OpportunityId = opp.Id
            );
            insert q;

            bk.Quote__c = q.Id;
        }

        if (String.isNotBlank(bookingSapCode)) bk.SAP_Code__c = bookingSapCode;
        insert bk;
        return bk;
    }

    private static Integer queueableCount() {
        return [SELECT COUNT() FROM AsyncApexJob WHERE JobType = 'Queueable'];
    }

    /* ══════════════ 1. Booking already synced -> CHANGE path ══════════════ */

    @IsTest
    static void bookingWithSapCode_takesChangePath() {
        Booking__c bk = buildData(null, BOOKING_SAP_CODE, true);

        Test.setMock(HttpCalloutMock.class, new SapMock());
        Test.startTest();
        String msg = SAPCustomerSyncButtonController.syncToSap(bk.Id);
        Test.stopTest();   // the enqueued queueable executes here

        System.assert(msg.contains('Customer change'),
            'A Booking that already has an SAP code must take the change path. '
            + 'Got: ' + msg);
        System.assert(msg.contains(BOOKING_SAP_CODE),
            'The message should quote the existing SAP code. Got: ' + msg);
        System.assertEquals(1, queueableCount(),
            'Exactly one queueable should have been enqueued.');
    }

    /* ═══════════ 2. Account already has a code -> REUSE, no callout ═══════ */

    @IsTest
    static void accountWithSapCode_reusesCodeWithoutCallout() {
        Booking__c bk = buildData(ACCOUNT_SAP_CODE, null, true);

        // Guard the fixture before trusting the assertions below: if AccountId
        // did not stick on the Quote, the controller would see a null code and
        // quietly take branch 3 instead - a failure that would look like a
        // controller bug rather than a setup problem.
        Booking__c check = [
            SELECT Quote__r.Account.SAP_Code__c
            FROM   Booking__c WHERE Id = :bk.Id LIMIT 1
        ];
        System.assertEquals(ACCOUNT_SAP_CODE, check.Quote__r.Account.SAP_Code__c,
            'Fixture problem: the Account SAP code is not reachable through '
            + 'Booking__c.Quote__r.Account, so the reuse branch cannot be tested.');

        // Deliberately NO mock: if this branch ever starts calling out, the test
        // fails with a callout exception instead of passing silently.
        Test.startTest();
        String msg = SAPCustomerSyncButtonController.syncToSap(bk.Id);
        Test.stopTest();

        System.assert(msg.contains('reused from Account'),
            'An Account that already has an SAP code should be reused. Got: ' + msg);
        System.assert(msg.contains(ACCOUNT_SAP_CODE),
            'The message should quote the Account SAP code. Got: ' + msg);
        System.assertEquals(0, queueableCount(),
            'The reuse path must NOT enqueue a queueable - that is the whole '
            + 'point of one-code-per-customer.');

        Booking__c after = [
            SELECT SAP_Code__c, SAP_Message__c FROM Booking__c WHERE Id = :bk.Id
        ];
        System.assertEquals(ACCOUNT_SAP_CODE, after.SAP_Code__c,
            'The Account code should have been copied onto the Booking.');
        System.assert(after.SAP_Message__c.contains('No callout made'),
            'SAP_Message__c should record that no callout was made. Got: '
            + after.SAP_Message__c);
    }

    /* ════════════════ 3. Fresh customer -> CREATE path ═══════════════════ */

    @IsTest
    static void noCodeAnywhere_takesCreatePath() {
        Booking__c bk = buildData(null, null, true);

        Test.setMock(HttpCalloutMock.class, new SapMock());
        Test.startTest();
        String msg = SAPCustomerSyncButtonController.syncToSap(bk.Id);
        Test.stopTest();

        System.assert(msg.contains('Customer create'),
            'With no code on the Booking or the Account this should take the '
            + 'create path. Got: ' + msg);
        System.assertEquals(1, queueableCount(),
            'Exactly one queueable should have been enqueued.');
    }

    /* ═════ 4. Booking with no Quote -> null-safe, falls to CREATE path ════ */

    @IsTest
    static void bookingWithoutQuote_fallsToCreatePath() {
        // Exercises the null guard: bk.Quote__r is null, so accountSapCode must
        // resolve to null rather than throwing a NullPointerException.
        Booking__c bk = buildData(null, null, false);

        Test.setMock(HttpCalloutMock.class, new SapMock());
        Test.startTest();
        String msg = SAPCustomerSyncButtonController.syncToSap(bk.Id);
        Test.stopTest();

        System.assert(msg.contains('Customer create'),
            'A Booking with no Quote should still reach the create path. Got: '
            + msg);
    }

    /* ═════════════════ 5. Bad Id -> surfaces, does not swallow ════════════ */

    @IsTest
    static void unknownBookingId_throws() {
        // The controller uses a bare SOQL assignment, so a missing Booking
        // throws QueryException. Asserting that pins the contract: the button
        // shows an error rather than silently doing nothing.
        Id fakeId = Booking__c.SObjectType.getDescribe().getKeyPrefix()
                    + '000000000000AAA';
        Boolean threw = false;
        Test.startTest();
        try {
            SAPCustomerSyncButtonController.syncToSap(fakeId);
        } catch (Exception e) {
            threw = true;
        }
        Test.stopTest();
        System.assert(threw,
            'An unknown Booking Id should raise an error the LWC can show, '
            + 'not return silently.');
    }
}