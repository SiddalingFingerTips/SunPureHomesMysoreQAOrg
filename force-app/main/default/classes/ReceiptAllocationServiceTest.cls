@isTest
private class ReceiptAllocationServiceTest {

    @testSetup
    static void setupData() {
        Project__c proj = new Project__c(Name = 'Test Project');
        insert proj;

        Opportunity opp = new Opportunity(
            Name = 'Test Opp',
            StageName = 'Prospecting',
            CloseDate = Date.today().addDays(30),
            Project__c = proj.Id
        );
        insert opp;

        Quote q = new Quote(Name = 'Test Quote', OpportunityId = opp.Id);
        insert q;

        Booking__c booking = new Booking__c(
            Floor__c = '1st Floor',
            Full_Name__c = 'Kumar',
            Aadhaar_No__c = '123456789012',
            Email_ID__c = 'test@example.com',
            Quote__c = q.Id
        );
        insert booking;

        // Receipt.Milestone__c is a required master-detail to Booking Milestone.
        insert new Booking_Milestone__c(Name = 'ON BOOKING', Booking__c = booking.Id);

        insert new List<Payment_Schedule__c>{
            new Payment_Schedule__c(Name = 'ON BOOKING', Booking__c = booking.Id, Amount__c = 100000, S_No__c = 1),
            new Payment_Schedule__c(Name = 'ON AGREEMENT', Booking__c = booking.Id, Amount__c = 200000, S_No__c = 2),
            new Payment_Schedule__c(Name = 'ON HANDOVER', Booking__c = booking.Id, Amount__c = 300000, S_No__c = 3)
        };
    }

    private static Receipt__c newReceipt(Decimal amount) {
        Booking__c booking = [SELECT Id FROM Booking__c LIMIT 1];
        Booking_Milestone__c first = [SELECT Id FROM Booking_Milestone__c LIMIT 1];
        Receipt__c rc = new Receipt__c(
            Booking__c = booking.Id,
            Project__c = [SELECT Id FROM Project__c LIMIT 1].Id,
            Milestone__c = first.Id,
            Amount__c = amount,
            Mode_of_Payment__c = 'RTGS',
            Receipt_Date__c = Date.today(),
            Deposit_Date__c = Date.today(),
            Status__c = 'Pending',
            Approval_Status__c = 'Pending Approval'
        );
        insert rc;
        return rc;
    }

    private static void approve(Receipt__c rc) {
        rc.Approval_Status__c = 'Approved';
        update rc;
    }

    private static Map<Integer, Payment_Schedule__c> milestonesBySNo() {
        Map<Integer, Payment_Schedule__c> result = new Map<Integer, Payment_Schedule__c>();
        for (Payment_Schedule__c bm : [
            SELECT S_No__c, Paid_Amount__c, Payment_Status__c, Payment_Date__c FROM Payment_Schedule__c
        ]) {
            result.put(bm.S_No__c.intValue(), bm);
        }
        return result;
    }

    @isTest
    static void noAllocationBeforeApproval() {
        Test.startTest();
        Receipt__c rc = newReceipt(150000);
        rc.Remarks__c = 'Edited';
        update rc;
        Test.stopTest();

        System.assertEquals(0, [SELECT COUNT() FROM Receipt_Line_Item__c]);
        System.assertEquals(null, milestonesBySNo().get(1).Paid_Amount__c);
    }

    @isTest
    static void rejectedReceiptIsNotAllocated() {
        Receipt__c rc = newReceipt(150000);
        Test.startTest();
        rc.Approval_Status__c = 'Rejected';
        update rc;
        Test.stopTest();

        System.assertEquals(0, [SELECT COUNT() FROM Receipt_Line_Item__c]);
    }

    @isTest
    static void approvalAllocatesOldestMilestoneFirst() {
        Receipt__c rc = newReceipt(150000);
        Test.startTest();
        approve(rc);
        Test.stopTest();

        List<Receipt_Line_Item__c> lines = [
            SELECT Allocated_Amount__c, Sequence__c, Payment_Schedule__r.S_No__c
            FROM Receipt_Line_Item__c WHERE Receipt__c = :rc.Id ORDER BY Sequence__c
        ];
        System.assertEquals(2, lines.size());
        System.assertEquals(100000, lines[0].Allocated_Amount__c);
        System.assertEquals(1, lines[0].Payment_Schedule__r.S_No__c);
        System.assertEquals(50000, lines[1].Allocated_Amount__c);
        System.assertEquals(2, lines[1].Payment_Schedule__r.S_No__c);

        Map<Integer, Payment_Schedule__c> bms = milestonesBySNo();
        System.assertEquals(100000, bms.get(1).Paid_Amount__c);
        System.assertEquals('Paid', bms.get(1).Payment_Status__c);
        System.assertEquals(Date.today(), bms.get(1).Payment_Date__c);
        System.assertEquals(50000, bms.get(2).Paid_Amount__c);
        System.assertEquals('Partial', bms.get(2).Payment_Status__c);
        System.assertEquals(null, bms.get(3).Paid_Amount__c);
    }

    @isTest
    static void secondReceiptContinuesFromPartialMilestone() {
        Receipt__c first = newReceipt(150000);
        approve(first);
        Receipt__c second = newReceipt(200000);
        Test.startTest();
        approve(second);
        Test.stopTest();

        List<Receipt_Line_Item__c> lines = [
            SELECT Allocated_Amount__c, Payment_Schedule__r.S_No__c
            FROM Receipt_Line_Item__c WHERE Receipt__c = :second.Id ORDER BY Sequence__c
        ];
        System.assertEquals(2, lines.size());
        System.assertEquals(150000, lines[0].Allocated_Amount__c);
        System.assertEquals(2, lines[0].Payment_Schedule__r.S_No__c);
        System.assertEquals(50000, lines[1].Allocated_Amount__c);
        System.assertEquals(3, lines[1].Payment_Schedule__r.S_No__c);
        System.assertEquals('Paid', milestonesBySNo().get(2).Payment_Status__c);
    }

    @isTest
    static void excessStaysUnallocatedAndReapprovalDoesNotDuplicate() {
        Receipt__c rc = newReceipt(700000);
        Test.startTest();
        approve(rc);
        // Simulate the status flipping away and back: must not allocate twice.
        rc.Approval_Status__c = 'Pending Approval';
        update rc;
        approve(rc);
        Test.stopTest();

        AggregateResult total = [
            SELECT SUM(Allocated_Amount__c) s, COUNT(Id) c FROM Receipt_Line_Item__c WHERE Receipt__c = :rc.Id
        ];
        System.assertEquals(3, (Integer) total.get('c'));
        System.assertEquals(600000, (Decimal) total.get('s'));
        System.assertEquals(300000, milestonesBySNo().get(3).Paid_Amount__c);
    }
}