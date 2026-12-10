@isTest
private class DemandNoteServiceTest {

    // ─────────────────────────────────────────────
    // Test Data Factory
    // ─────────────────────────────────────────────
    private static Booking__c createBooking(Boolean withEmail) {
        Project__c proj = new Project__c(Name = 'Test Project');
        insert proj;

        Block__c block = new Block__c(Name = 'Block A', Project__c = proj.Id);
        insert block;

        Floor__c floor = new Floor__c(Name = 'Floor 1', Block__c = block.Id);
        insert floor;

        Unit__c unit = new Unit__c(Name = 'A-101', Floor__c = floor.Id);
        insert unit;

        Booking__c booking = new Booking__c(
            Booking_Form_No__c = 'BF-0001',
            Full_Name__c       = 'John Doe',
            Email_ID__c        = withEmail ? 'john.doe@example.com' : null,
            Project__c         = proj.Id,
            Unit__c            = unit.Id
        );
        insert booking;
        return booking;
    }

    private static List<Booking_Milestone__c> createMilestones(
            Id bookingId, Integer count, Boolean phaseCompleted) {

        List<Booking_Milestone__c> milestones = new List<Booking_Milestone__c>();
        for (Integer i = 1; i <= count; i++) {
            milestones.add(new Booking_Milestone__c(
                Name                         = 'Milestone ' + i,
                Booking__c                   = bookingId,
                Amount__c                    = 50000 * i,
                Amount_with_Interest__c      = 52000 * i,
                Due_Date__c                  = Date.today().addDays(30 * i),
                Payment_Status__c            = 'Due',    // ✅ valid restricted picklist value
                Milestone_Phase_Completed__c = phaseCompleted
            ));
        }
        insert milestones;
        return milestones;
    }

    // ─────────────────────────────────────────────
    // getEligibleMilestones — happy path
    // ─────────────────────────────────────────────
    @isTest
    static void testGetEligibleMilestones_ReturnsPendingOnly() {
        Booking__c booking                   = createBooking(true);
        List<Booking_Milestone__c> eligible  = createMilestones(booking.Id, 2, false);
        List<Booking_Milestone__c> completed = createMilestones(booking.Id, 1, true);

        Test.startTest();
        List<DemandNoteService.MilestoneWrapper> result =
            DemandNoteService.getEligibleMilestones(booking.Id);
        Test.stopTest();

        System.assertEquals(2, result.size(),
            'Only non-completed milestones should be returned');

        DemandNoteService.MilestoneWrapper w = result[0];
        System.assertNotEquals(null, w.id,     'Id should be populated');
        System.assertNotEquals(null, w.name,   'Name should be populated');
        System.assertNotEquals(null, w.amount, 'Amount should be populated');
    }

    // ─────────────────────────────────────────────
    // getEligibleMilestones — null booking Id
    // ─────────────────────────────────────────────
    @isTest
    static void testGetEligibleMilestones_NullBookingId_ThrowsException() {
        Test.startTest();
        try {
            DemandNoteService.getEligibleMilestones(null);
            System.assert(false, 'Expected AuraHandledException');
        } catch (AuraHandledException ex) {
            System.assertNotEquals(null, ex,
                'AuraHandledException should be thrown for null booking Id');
        }
        Test.stopTest();
    }

    // ─────────────────────────────────────────────
    // getEligibleMilestones — no milestones exist
    // ─────────────────────────────────────────────
    @isTest
    static void testGetEligibleMilestones_NoMilestones_ReturnsEmpty() {
        Booking__c booking = createBooking(true);

        Test.startTest();
        List<DemandNoteService.MilestoneWrapper> result =
            DemandNoteService.getEligibleMilestones(booking.Id);
        Test.stopTest();

        System.assertEquals(0, result.size(),
            'Expected empty list when no milestones exist');
    }

    // ─────────────────────────────────────────────
    // generateAndSendDemandNote — happy path
    // ─────────────────────────────────────────────
    @isTest
    static void testGenerateAndSendDemandNote_Success() {
        Booking__c booking                    = createBooking(true);
        List<Booking_Milestone__c> milestones = createMilestones(booking.Id, 2, false);

        List<Id> milestoneIds = new List<Id>();
        for (Booking_Milestone__c m : milestones) {
            milestoneIds.add(m.Id);
        }

        Test.startTest();
        String result = DemandNoteService.generateAndSendDemandNote(
            booking.Id, milestoneIds
        );
        Test.stopTest();

        System.assert(result.contains('sent successfully'),
            'Should confirm successful send');

        List<Booking_Milestone__c> updated = [
            SELECT Milestone_Phase_Completed__c
            FROM Booking_Milestone__c
            WHERE Id IN :milestoneIds
        ];
        for (Booking_Milestone__c m : updated) {
            System.assertEquals(true, m.Milestone_Phase_Completed__c,
                'Milestone should be marked phase completed');
        }

        List<ContentDocumentLink> links = [
            SELECT Id FROM ContentDocumentLink
            WHERE LinkedEntityId = :booking.Id
        ];
        System.assertEquals(1, links.size(),
            'One PDF file should be linked to the booking');
    }

    // ─────────────────────────────────────────────
    // generateAndSendDemandNote — null booking Id
    // ─────────────────────────────────────────────
    @isTest
    static void testGenerateAndSendDemandNote_NullBookingId_ThrowsException() {
        Test.startTest();
        try {
            DemandNoteService.generateAndSendDemandNote(
                null, new List<Id>{ '001000000000001' }
            );
            System.assert(false, 'Expected AuraHandledException');
        } catch (AuraHandledException ex) {
            System.assertNotEquals(null, ex,
                'AuraHandledException should be thrown for null booking Id');
        }
        Test.stopTest();
    }

    // ─────────────────────────────────────────────
    // generateAndSendDemandNote — empty milestone list
    // ─────────────────────────────────────────────
    @isTest
    static void testGenerateAndSendDemandNote_EmptyMilestones_ThrowsException() {
        Booking__c booking = createBooking(true);

        Test.startTest();
        try {
            DemandNoteService.generateAndSendDemandNote(booking.Id, new List<Id>());
            System.assert(false, 'Expected AuraHandledException');
        } catch (AuraHandledException ex) {
            System.assertNotEquals(null, ex,
                'AuraHandledException should be thrown for empty milestone list');
        }
        Test.stopTest();
    }

    // ─────────────────────────────────────────────
    // generateAndSendDemandNote — null milestone list
    // ─────────────────────────────────────────────
    @isTest
    static void testGenerateAndSendDemandNote_NullMilestones_ThrowsException() {
        Booking__c booking = createBooking(true);

        Test.startTest();
        try {
            DemandNoteService.generateAndSendDemandNote(booking.Id, null);
            System.assert(false, 'Expected AuraHandledException');
        } catch (AuraHandledException ex) {
            System.assertNotEquals(null, ex,
                'AuraHandledException should be thrown for null milestone list');
        }
        Test.stopTest();
    }

    // ─────────────────────────────────────────────
    // generateAndSendDemandNote — missing customer email
    // ─────────────────────────────────────────────
    @isTest
    static void testGenerateAndSendDemandNote_MissingEmail_ThrowsException() {
        Booking__c booking                    = createBooking(false); // no email
        List<Booking_Milestone__c> milestones = createMilestones(booking.Id, 1, false);

        Test.startTest();
        try {
            DemandNoteService.generateAndSendDemandNote(
                booking.Id, new List<Id>{ milestones[0].Id }
            );
            System.assert(false, 'Expected AuraHandledException for missing email');
        } catch (AuraHandledException ex) {
            System.assertNotEquals(null, ex,
                'AuraHandledException should be thrown for missing email');
        }
        Test.stopTest();
    }

    // ─────────────────────────────────────────────
    // generateAndSendDemandNote — no Booking_Form_No__c
    // ─────────────────────────────────────────────
    @isTest
    static void testGenerateAndSendDemandNote_NoFormNumber_UsesIdInFilename() {
        Project__c proj = new Project__c(Name = 'Proj No Form');
        insert proj;

        Block__c block = new Block__c(Name = 'Block B', Project__c = proj.Id);
        insert block;

        Floor__c floor = new Floor__c(Name = 'Floor 2', Block__c = block.Id);
        insert floor;

        Unit__c unit = new Unit__c(Name = 'B-202', Floor__c = floor.Id);
        insert unit;

        Booking__c booking = new Booking__c(
            Full_Name__c = 'Jane Smith',
            Email_ID__c  = 'jane.smith@example.com',
            Project__c   = proj.Id,
            Unit__c      = unit.Id
        );
        insert booking;

        List<Booking_Milestone__c> milestones = createMilestones(booking.Id, 1, false);

        Test.startTest();
        String result = DemandNoteService.generateAndSendDemandNote(
            booking.Id, new List<Id>{ milestones[0].Id }
        );
        Test.stopTest();

        System.assert(result.contains('sent successfully'),
            'Should succeed without a form number');

        List<ContentDocumentLink> links = [
            SELECT Id FROM ContentDocumentLink WHERE LinkedEntityId = :booking.Id
        ];
        System.assertEquals(1, links.size(), 'PDF file should be saved');
    }
}