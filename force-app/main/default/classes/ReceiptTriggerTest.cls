@isTest
private class ReceiptTriggerTest {

    @testSetup
    static void setupData() {
        Project__c proj = new Project__c(Name = 'Test Project');
        insert proj;

        Booking__c booking = new Booking__c(
            Floor__c = '1st Floor',
            Full_Name__c = 'Kumar',
            Aadhaar_No__c = '123456789012',
            Email_ID__c = 'test@example.com'
        );
        insert booking;

        Booking_Milestone__c bm = new Booking_Milestone__c(Name = 'ON BOOKING');
        insert bm;

        Receipt__c receipt = new Receipt__c(
            Booking__c = booking.Id,
            Project__c = proj.Id,
            Milestone__c = bm.Id,
            Amount__c = 500000,
            Mode_of_Payment__c = 'RTGS',
            Transaction_No__c = 'TXN123',
            Deposit_Date__c = Date.today(),
            Status__c = 'Pending',
            Approval_Status__c = 'Pending Approval'
        );
        insert receipt;
    }

    @isTest
    static void noEmailOnInsertOrUnrelatedUpdate() {
        Receipt__c rec = [SELECT Id, Remarks__c FROM Receipt__c LIMIT 1];
        Test.startTest();
        rec.Remarks__c = 'Updated remarks';
        update rec;
        Integer invocations = Limits.getEmailInvocations();
        Test.stopTest();
        System.assertEquals(0, invocations, 'No email should be sent for a non-approval update');
    }

    @isTest
    static void emailQueuedWhenApproved() {
        Receipt__c rec = [SELECT Id FROM Receipt__c LIMIT 1];
        Test.startTest();
        rec.Approval_Status__c = 'Approved';
        update rec;
        Integer queued = Limits.getQueueableJobs();
        Test.stopTest();
        System.assertEquals(1, queued, 'Receipt email job should be queued once on approval');
    }
}