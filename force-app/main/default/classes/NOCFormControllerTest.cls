@isTest
public class NOCFormControllerTest {

    @testSetup
    static void setupData() {
        Project__c proj = new Project__c(Name = 'Test Project');
        insert proj;

        Booking__c booking = new Booking__c(
            Floor__c = '2nd Floor',
            Unit_No__c = 'A101',
            Super_Built_up_Area__c = '1200',
            Project__c = proj.Id,
            Address_Line_1__c = 'Street 1',
            City_Town__c = 'Chennai',
            PIN__c = '600001',
            Full_Name_secondbookingform__c = 'Test User',
            Account_No__c = '1234567890',
            IFSC_Code__c = 'HDFC0001234',
            Email_ID__c = 'test@example.com'
        );
        insert booking;

        Booking_Milestone__c bm = new Booking_Milestone__c(
            Name = 'Test Milestone',
            Booking__c = booking.Id
        );
        insert bm;

        Receipt__c receipt = new Receipt__c(
            Booking__c = booking.Id,
            Project__c = proj.Id,
            Milestone__c = bm.Id,
            Amount__c = 250000,
            Bank_Name__c = 'HDFC Bank',
            Branch__c = 'Chennai'
        );
        insert receipt;
    }

    // ✅ Valid receipt — covers Lakh branch
    @isTest
    static void testWithValidReceipt() {
        Receipt__c rec = [SELECT Id FROM Receipt__c LIMIT 1];

        Test.setCurrentPage(new PageReference('/apex/NOCForm')); // ✅ FIXED
        Test.startTest();
        ApexPages.currentPage().getParameters().put('id', rec.Id);
        NOCFormController ctrl = new NOCFormController();
        Test.stopTest();

        System.assertNotEquals(null, ctrl.receipt);
        System.assertNotEquals(null, ctrl.booking);
        System.assertNotEquals(null, ctrl.amountInWords);
        System.assertEquals('Test Project', ctrl.projectName);
    }

    // ✅ No param passed
    @isTest
    static void testNoParam() {
        Test.setCurrentPage(new PageReference('/apex/NOCForm')); // ✅ FIXED
        Test.startTest();
        NOCFormController ctrl = new NOCFormController();
        Test.stopTest();

        System.assertEquals(null, ctrl.receipt);
    }

    // ✅ Invalid receipt Id
    @isTest
    static void testInvalidReceiptId() {
        Test.setCurrentPage(new PageReference('/apex/NOCForm')); // ✅ FIXED
        Test.startTest();
        ApexPages.currentPage().getParameters().put('id', '001000000000000AAA');
        NOCFormController ctrl = new NOCFormController();
        Test.stopTest();

        System.assertEquals(null, ctrl.receipt);
    }

    // ✅ Amount = 0 edge case
    @isTest
    static void testZeroAmount() {
        Booking__c bk = [SELECT Id, Project__c FROM Booking__c LIMIT 1];
        Booking_Milestone__c bm = [SELECT Id FROM Booking_Milestone__c LIMIT 1];

        Receipt__c rec = new Receipt__c(
            Booking__c = bk.Id,
            Milestone__c = bm.Id,
            Amount__c = 0,
            Project__c = bk.Project__c
        );
        insert rec;

        Test.setCurrentPage(new PageReference('/apex/NOCForm')); // ✅ FIXED
        Test.startTest();
        ApexPages.currentPage().getParameters().put('id', rec.Id);
        NOCFormController ctrl = new NOCFormController();
        Test.stopTest();

        System.assert(ctrl.amountInWords.contains('Zero'));
    }

    // ✅ Crore branch coverage
    @isTest
    static void testCroreAmount() {
        Booking__c bk = [SELECT Id, Project__c FROM Booking__c LIMIT 1];
        Booking_Milestone__c bm = [SELECT Id FROM Booking_Milestone__c LIMIT 1];

        Receipt__c rec = new Receipt__c(
            Booking__c = bk.Id,
            Milestone__c = bm.Id,
            Amount__c = 15000000,
            Project__c = bk.Project__c
        );
        insert rec;

        Test.setCurrentPage(new PageReference('/apex/NOCForm')); // ✅ FIXED
        Test.startTest();
        ApexPages.currentPage().getParameters().put('id', rec.Id);
        NOCFormController ctrl = new NOCFormController();
        Test.stopTest();

        System.assert(ctrl.amountInWords.contains('Crore'), 'Expected Crore in: ' + ctrl.amountInWords);
    }

    // ✅ Thousand branch coverage
    @isTest
    static void testThousandAmount() {
        Booking__c bk = [SELECT Id, Project__c FROM Booking__c LIMIT 1];
        Booking_Milestone__c bm = [SELECT Id FROM Booking_Milestone__c LIMIT 1];

        Receipt__c rec = new Receipt__c(
            Booking__c = bk.Id,
            Milestone__c = bm.Id,
            Amount__c = 5500,
            Project__c = bk.Project__c
        );
        insert rec;

        Test.setCurrentPage(new PageReference('/apex/NOCForm')); // ✅ FIXED
        Test.startTest();
        ApexPages.currentPage().getParameters().put('id', rec.Id);
        NOCFormController ctrl = new NOCFormController();
        Test.stopTest();

        System.assert(ctrl.amountInWords.contains('Thousand'), 'Expected Thousand in: ' + ctrl.amountInWords);
    }
}