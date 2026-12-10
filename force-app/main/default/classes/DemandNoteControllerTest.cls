@isTest
private class DemandNoteControllerTest {

    @testSetup
    static void setupData() {
        // 1. Create a Project
        Project__c proj = new Project__c(
            Name = 'Test Project',
            RERA__c = 'RERA123',
            Account_Number__c = '123456789',
            IFSC_Code__c = 'BANK0001'
        );
        insert proj;

        // 2. Create a Booking
        Booking__c b = new Booking__c(
            Project__c = proj.Id,
            Full_Name__c = 'John Doe',
            E_mail_ID__c = 'john@example.com',
            Mobile_No_secondbookingform__c = '9876543210'
        );
        insert b;

        // 3. Create Milestones
        List<Booking_Milestone__c> msList = new List<Booking_Milestone__c>();
        msList.add(new Booking_Milestone__c(
            Booking__c = b.Id,
            Name = 'Milestone 1',
            Amount__c = 100000,
            Due_Date__c = Date.today().addDays(7)
        ));
        msList.add(new Booking_Milestone__c(
            Booking__c = b.Id,
            Name = 'Milestone 2',
            Amount__c = 50000,
            Amount_with_Interest__c = 500,
            Due_Date__c = Date.today().addDays(14)
        ));
        insert msList;
    }

    @isTest
    static void testNewClubbedMode() {
        Booking__c b = [SELECT Id FROM Booking__c LIMIT 1];
        List<Booking_Milestone__c> ms = [SELECT Id FROM Booking_Milestone__c WHERE Booking__c = :b.Id];
        
        String csvIds = ms[0].Id + ',' + ms[1].Id;

        Test.startTest();
        // Set Mock Page Parameters
        PageReference pageRef = Page.DemandNote; // Replace with your actual VF page name
        Test.setCurrentPage(pageRef);
        ApexPages.currentPage().getParameters().put('bookingId', b.Id);
        ApexPages.currentPage().getParameters().put('milestoneIds', csvIds);

        DemandNoteController controller = new DemandNoteController();
        Test.stopTest();

        // Assertions
        System.assertEquals(2, controller.milestones.size(), 'Should have loaded two milestones');
        System.assertEquals(b.Id, controller.booking.Id);
        // 100,000 + 50,000 + 500 = 150,500
        System.assertEquals(150500, controller.subTotal);
        System.assert(controller.subTotalInWords.contains('LAKH'), 'Conversion to words failed');
    }

    @isTest
    static void testOldSingleMode() {
        Booking_Milestone__c m = [SELECT Id, Booking__c FROM Booking_Milestone__c LIMIT 1];

        Test.startTest();
        ApexPages.currentPage().getParameters().put('id', m.Id);
        DemandNoteController controller = new DemandNoteController();
        Test.stopTest();

        // Assertions
        System.assertEquals(1, controller.milestones.size());
        System.assertEquals(m.Booking__c, controller.booking.Id);
        System.assertNotEquals(null, controller.currentMilestone);
    }

    @isTest
    static void testEmptyParameters() {
        Test.startTest();
        // No parameters set
        DemandNoteController controller = new DemandNoteController();
        Test.stopTest();

        // Assertions
        System.assertEquals(null, controller.booking, 'Booking should be null when no params provided');
    }

    @isTest
    static void testWordConversionEdgeCases() {
        // Testing the private method logic via the public subTotal setter logic
        // We can manually trigger calculations if needed or just trust the logic coverage from above.
        DemandNoteController controller = new DemandNoteController();
        
        // Since convertToWords is private, we test via a mock initialization or 
        // by making the method @TestVisible in the class. 
        // Based on existing logic:
        System.assertEquals('ONE LAKH FIFTY THOUSAND FIVE HUNDRED ONLY', controller.convertToWords(150500));
        System.assertEquals('ZERO ONLY', controller.convertToWords(0));
        System.assertEquals('NINE CRORE ONLY', controller.convertToWords(90000000));
    }
}