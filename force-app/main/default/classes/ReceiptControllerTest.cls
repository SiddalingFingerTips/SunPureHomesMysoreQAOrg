@isTest
public class ReceiptControllerTest {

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

    // ✅ Create Booking Milestone (MASTER object)
    Booking_Milestone__c bm = new Booking_Milestone__c(
        Name = 'Test Milestone'
    );
    insert bm;

    // ✅ Use in Receipt
    Receipt__c receipt = new Receipt__c(
        Booking__c = booking.Id,
        Project__c = proj.Id,
        Milestone__c = bm.Id,
        Amount__c = 150000,
        Mode_of_Payment__c = 'Cash',
        Transaction_No__c = 'TXN123',
        DD_Cheque_Transfer_No__c = 'DD123',
        Deposit_Date__c = Date.today()
    );
    insert receipt;
}

    @isTest
    static void testAllFlow() {

        Receipt__c rec = [SELECT Id FROM Receipt__c LIMIT 1];

        Test.startTest();
        ApexPages.currentPage().getParameters().put('id', rec.Id);
        ReceiptController ctrl = new ReceiptController();
        Test.stopTest();

        System.assert(ctrl.hasReceipt == true);
        System.assertNotEquals(null, ctrl.formattedAmount);
        System.assertNotEquals(null, ctrl.amountInWords);
    }
}