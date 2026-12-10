@IsTest
private class BookingMilestoneTriggerHandlerTest {

    @TestSetup
    static void setupData() {

        Project__c project = new Project__c(Name = 'Test Project');
        insert project;

        Block__c block = new Block__c(Name = 'Test Block', Project__c = project.Id);
        insert block;

        Floor__c floor = new Floor__c(Name = 'Test Floor', Block__c = block.Id);
        insert floor;

        Unit__c unit = new Unit__c(Name = 'Test Unit', Floor__c = floor.Id, Booking_Status__c = 'Booked');
        insert unit;

        Opportunity opp = new Opportunity(
            Name = 'Test Opportunity',
            StageName = 'Prospecting',
            CloseDate = Date.today().addDays(30),
            Project__c = project.Id
        );
        insert opp;

        Booking__c booking = new Booking__c(
            Opportunity__c = opp.Id,
            Project__c = project.Id,
            Unit__c = unit.Id
        );
        insert booking;
    }

    @IsTest
    static void testInsertMilestone() {
        Booking__c booking = [SELECT Id FROM Booking__c LIMIT 1];

        Test.startTest();
        Booking_Milestone__c bm = new Booking_Milestone__c(
            Name = 'Milestone 1',
            Booking__c = booking.Id,
            Amount__c = 1000,
            Paid_Amount__c = 400
        );
        insert bm;
        Test.stopTest();

        bm = [SELECT Pending_Amount__c FROM Booking_Milestone__c WHERE Id = :bm.Id];

        Booking__c updatedBooking = [
            SELECT Total_MileStone_Amount__c, Total_MileStone_Paid_Amount__c, Total_MileStone_Pending_Amount__c
            FROM Booking__c WHERE Id = :booking.Id
        ];

        System.assertEquals(1000, updatedBooking.Total_MileStone_Amount__c);
        System.assertEquals(400, updatedBooking.Total_MileStone_Paid_Amount__c);
        System.assertEquals(bm.Pending_Amount__c, updatedBooking.Total_MileStone_Pending_Amount__c);
    }

    @IsTest
    static void testUpdateMilestone() {
        Booking__c booking = [SELECT Id FROM Booking__c LIMIT 1];

        Booking_Milestone__c bm = new Booking_Milestone__c(
            Name = 'Milestone 1',
            Booking__c = booking.Id,
            Amount__c = 1000,
            Paid_Amount__c = 400
        );
        insert bm;

        Test.startTest();
        bm.Paid_Amount__c = 1000;
        update bm;
        Test.stopTest();

        bm = [SELECT Pending_Amount__c FROM Booking_Milestone__c WHERE Id = :bm.Id];

        Booking__c updatedBooking = [
            SELECT Total_MileStone_Paid_Amount__c, Total_MileStone_Pending_Amount__c
            FROM Booking__c WHERE Id = :booking.Id
        ];

        System.assertEquals(1000, updatedBooking.Total_MileStone_Paid_Amount__c);
        System.assertEquals(bm.Pending_Amount__c, updatedBooking.Total_MileStone_Pending_Amount__c);
    }

    @IsTest
    static void testDeleteMilestone() {
        Booking__c booking = [SELECT Id FROM Booking__c LIMIT 1];

        Booking_Milestone__c bm = new Booking_Milestone__c(
            Name = 'Milestone 1',
            Booking__c = booking.Id,
            Amount__c = 1000,
            Paid_Amount__c = 400
        );
        insert bm;

        Test.startTest();
        delete bm;
        Test.stopTest();

        Booking__c updatedBooking = [
            SELECT Total_MileStone_Amount__c, Total_MileStone_Paid_Amount__c, Total_MileStone_Pending_Amount__c
            FROM Booking__c WHERE Id = :booking.Id
        ];

        System.assertEquals(0, updatedBooking.Total_MileStone_Amount__c);
        System.assertEquals(0, updatedBooking.Total_MileStone_Paid_Amount__c);
        System.assertEquals(0, updatedBooking.Total_MileStone_Pending_Amount__c);
    }

    @IsTest
    static void testUndeleteMilestone() {
        Booking__c booking = [SELECT Id FROM Booking__c LIMIT 1];

        Booking_Milestone__c bm = new Booking_Milestone__c(
            Name = 'Milestone 1',
            Booking__c = booking.Id,
            Amount__c = 1000,
            Paid_Amount__c = 400
        );
        insert bm;
        delete bm;

        Test.startTest();
        undelete bm;
        Test.stopTest();

        bm = [SELECT Pending_Amount__c FROM Booking_Milestone__c WHERE Id = :bm.Id];

        Booking__c updatedBooking = [
            SELECT Total_MileStone_Amount__c, Total_MileStone_Paid_Amount__c, Total_MileStone_Pending_Amount__c
            FROM Booking__c WHERE Id = :booking.Id
        ];

        System.assertEquals(1000, updatedBooking.Total_MileStone_Amount__c);
        System.assertEquals(400, updatedBooking.Total_MileStone_Paid_Amount__c);
        System.assertEquals(bm.Pending_Amount__c, updatedBooking.Total_MileStone_Pending_Amount__c);
    }
}