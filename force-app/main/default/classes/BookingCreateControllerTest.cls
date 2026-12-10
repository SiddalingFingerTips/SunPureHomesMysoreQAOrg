@isTest
private class BookingCreateControllerTest {

    @testSetup
    static void setupData() {
        Project__c proj = new Project__c(
            Name = 'Test Project',
            Finance_User__c = UserInfo.getUserId(),
            Booking_Amount__c = 100000
        );
        insert proj;

        Block__c block = new Block__c(Name = 'Test Block', Project__c = proj.Id);
        insert block;
        Floor__c floor = new Floor__c(Name = 'Test Floor', Block__c = block.Id);
        insert floor;
        Unit__c unit = new Unit__c(Name = 'Test Unit', Floor__c = floor.Id);
        insert unit;

        Lead ld = new Lead(
            LastName = 'Booking',
            Company = 'TestCo',
            Primary_Phone_No__c = TestLeadData.mobile(),
            Email = 'booking.lead@example.com',
            Project__c = proj.Id
        );
        insert ld;

        Opportunity opp = new Opportunity(
            Name = 'Test Opp',
            StageName = 'Prospecting',
            CloseDate = Date.today().addDays(30),
            Project__c = proj.Id,
            Lead__c = ld.Id
        );
        insert opp;

        Quote q = new Quote(
            Name = 'Test Quote',
            OpportunityId = opp.Id,
            Project__c = proj.Id,
            Unit__c = unit.Id
        );
        insert q;
        q.Status = 'Approved';
        update q;

        insert new List<Payment_Schedule__c>{
            new Payment_Schedule__c(Name = 'ON BOOKING', Quote__c = q.Id, Amount__c = 100000, Payment_Percent__c = 10, S_No__c = 1),
            new Payment_Schedule__c(Name = 'ON AGREEMENT', Quote__c = q.Id, Amount__c = 900000, Payment_Percent__c = 90, S_No__c = 2)
        };
    }

    private static Id quoteId() {
        return [SELECT Id FROM Quote LIMIT 1].Id;
    }

    private static Id proofDocumentId() {
        ContentVersion cv = new ContentVersion(
            Title = 'Proof',
            PathOnClient = 'proof.pdf',
            VersionData = Blob.valueOf('proof of payment')
        );
        insert cv;
        return [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id].ContentDocumentId;
    }

    private static String saveError(Id qId, Date bookingDate, Decimal amount, String ddNo, List<Id> docIds) {
        try {
            BookingCreateController.createBooking(qId, bookingDate, amount, 'RTGS', ddNo, 'CH-1', null, 'Main', docIds);
        } catch (AuraHandledException e) {
            return 'error';
        }
        return null;
    }

    @isTest
    static void contextReturnsQuoteDetailsAndProjectMinimum() {
        Test.startTest();
        BookingCreateController.ContextWrapper ctx = BookingCreateController.getContext(quoteId());
        Test.stopTest();

        System.assertEquals(true, ctx.isApproved);
        System.assertEquals(false, ctx.isBooked);
        System.assertEquals('Test Unit', ctx.unitName);
        System.assertEquals('Test Project', ctx.projectName);
        System.assertEquals(100000, ctx.minBookingAmount);
        System.assert(!ctx.paymentModes.isEmpty(), 'Payment modes should be listed');
        System.assert(ctx.grandTotal != null);
    }

    @isTest
    static void createBookingCreatesBookingReceiptAndSchedule() {
        Id qId = quoteId();
        Id docId = proofDocumentId();

        Test.startTest();
        Id bookingId = BookingCreateController.createBooking(
            qId, Date.today(), 150000, 'RTGS', 'UTR-123', 'CH-1', null, 'Main', new List<Id>{ docId }
        );
        Test.stopTest();

        Booking__c bk = [
            SELECT Stage__c, Booking_Amount__c, Payment_Mode__c, Email_ID__c, Quote__c
            FROM Booking__c WHERE Id = :bookingId
        ];
        System.assertEquals('New', bk.Stage__c);
        System.assertEquals(150000, bk.Booking_Amount__c);
        System.assertEquals('RTGS', bk.Payment_Mode__c);
        System.assertEquals('booking.lead@example.com', bk.Email_ID__c);
        System.assertEquals(qId, bk.Quote__c);

        System.assertEquals(2, [SELECT COUNT() FROM Payment_Schedule__c WHERE Booking__c = :bookingId]);

        Receipt__c rc = [
            SELECT Amount__c, Mode_of_Payment__c, Finance_User__c FROM Receipt__c WHERE Booking__c = :bookingId
        ];
        System.assertEquals(150000, rc.Amount__c);
        System.assertEquals('RTGS', rc.Mode_of_Payment__c);
        System.assertEquals(UserInfo.getUserId(), rc.Finance_User__c);

        System.assertEquals(1, [
            SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :bookingId AND ContentDocumentId = :docId
        ]);
        ContentVersion cv = [SELECT Document_Category__c FROM ContentVersion WHERE ContentDocumentId = :docId AND IsLatest = true];
        System.assertEquals('Payment Proof', cv.Document_Category__c);

        Quote q = [SELECT Status, Booking_Created__c, Opportunity.StageName, Opportunity.Lead__r.Status FROM Quote WHERE Id = :qId];
        System.assertEquals('Booked', q.Status);
        System.assertEquals(true, q.Booking_Created__c);
        System.assertEquals('Booked', q.Opportunity.StageName);
        System.assertEquals('Booked', q.Opportunity.Lead__r.Status);
    }

    @isTest
    static void proofUploadedOnQuoteIsUsedWhenNoFileIdsPassed() {
        Id qId = quoteId();
        Id docId = proofDocumentId();
        insert new ContentDocumentLink(ContentDocumentId = docId, LinkedEntityId = qId, ShareType = 'V');

        Test.startTest();
        Id bookingId = BookingCreateController.createBooking(
            qId, Date.today(), 100000, 'RTGS', 'UTR-124', null, null, null, new List<Id>()
        );
        Test.stopTest();

        System.assertEquals(1, [
            SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :bookingId AND ContentDocumentId = :docId
        ]);
    }

    @isTest
    static void invalidInputIsRejected() {
        Id qId = quoteId();
        List<Id> docs = new List<Id>{ proofDocumentId() };

        Test.startTest();
        System.assertEquals('error', saveError(qId, null, 150000, 'UTR-1', docs), 'Booking Date is required');
        System.assertEquals('error', saveError(qId, Date.today().addDays(1), 150000, 'UTR-1', docs), 'Future date');
        System.assertEquals('error', saveError(qId, Date.today(), 0, 'UTR-1', docs), 'Zero amount');
        System.assertEquals('error', saveError(qId, Date.today(), 150000, ' ', docs), 'Transfer number is required');
        System.assertEquals('error', saveError(qId, Date.today(), 150000, 'UTR-1', null), 'Proof is required');
        System.assertEquals('error', saveError(qId, Date.today(), 50000, 'UTR-1', docs), 'Below project booking amount');
        Test.stopTest();

        System.assertEquals(0, [SELECT COUNT() FROM Booking__c]);
    }

    @isTest
    static void bookingBlockedWhenQuoteNotApprovedOrFinanceUserMissing() {
        Id qId = quoteId();
        List<Id> docs = new List<Id>{ proofDocumentId() };

        Project__c proj = [SELECT Id FROM Project__c LIMIT 1];
        proj.Finance_User__c = null;
        update proj;

        Test.startTest();
        System.assertEquals('error', saveError(qId, Date.today(), 150000, 'UTR-1', docs), 'Finance User is required');

        update new Quote(Id = qId, Status = 'Draft');
        System.assertEquals('error', saveError(qId, Date.today(), 150000, 'UTR-1', docs), 'Quote must be Approved');
        Test.stopTest();

        System.assertEquals(0, [SELECT COUNT() FROM Booking__c]);
    }

    @isTest
    static void bookingBlockedWhenUnitAlreadyBooked() {
        Id qId = quoteId();
        List<Id> docs = new List<Id>{ proofDocumentId() };
        Unit__c unit = [SELECT Id FROM Unit__c LIMIT 1];
        unit.Booking_Status__c = 'Booked';
        update unit;

        Test.startTest();
        System.assertEquals('error', saveError(qId, Date.today(), 150000, 'UTR-1', docs), 'Unit is not available');
        Test.stopTest();

        System.assertEquals(0, [SELECT COUNT() FROM Booking__c]);
    }
}