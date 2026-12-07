@isTest
private class UnitStatusServiceTest {

    private static String st(Integer i) { return UnitStatusService.order()[i]; }

    @testSetup
    static void setup() {
        Project__c p = new Project__c(Name = 'Status Project');
        insert p;
        Block__c b = new Block__c(Name = 'Plots', Project__c = p.Id);
        insert b;
        Floor__c f = new Floor__c(Name = 'Ground', Block__c = b.Id);
        insert f;
        insert new List<Unit__c>{
            new Unit__c(Name = '1', Floor__c = f.Id, Project_Type__c = 'Plot', Booking_Status__c = st(0)),
            new Unit__c(Name = '2', Floor__c = f.Id, Project_Type__c = 'Plot', Booking_Status__c = st(0)) };
        insert new Opportunity(Name = 'Status Opp', StageName = [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName,
                               CloseDate = Date.today().addDays(30), Project__c = p.Id);
    }

    private static Unit__c unit(String name) {
        return [SELECT Id, Booking_Status__c, Booked_Opportunity__c FROM Unit__c WHERE Name = :name];
    }

    @isTest
    static void quoteBlocksAndRejectReleases() {
        Opportunity o = [SELECT Id, Project__c FROM Opportunity LIMIT 1];
        Unit__c u = unit('1');
        Quote q = new Quote(Name = 'Q1', OpportunityId = o.Id, Unit__c = u.Id, Status = 'Draft');
        insert q;
        System.assertEquals(st(0), unit('1').Booking_Status__c, 'draft quote does not block');
        Test.startTest();
        update new Quote(Id = q.Id, Status = 'Approved');
        System.assertEquals(st(1), unit('1').Booking_Status__c, 'approved quote blocks the unit');
        System.assertEquals(o.Id, unit('1').Booked_Opportunity__c);
        update new Quote(Id = q.Id, Status = 'Rejected');
        Test.stopTest();
        System.assertEquals(st(0), unit('1').Booking_Status__c, 'rejected and nothing else holds it -> Available');
    }

    @isTest
    static void bookingMovesTheUnitForwardOnly() {
        Opportunity o = [SELECT Id, Project__c FROM Opportunity LIMIT 1];
        Unit__c u = unit('2');
        Booking__c b = new Booking__c(Opportunity__c = o.Id, Project__c = o.Project__c, Unit__c = u.Id);
        insert b;
        System.assertEquals(st(2), unit('2').Booking_Status__c, 'booking created -> Booking Pending');
        Test.startTest();
        UnitStatusService.fromBookings(new List<Booking__c>{ new Booking__c(Id = b.Id, Unit__c = u.Id, Opportunity__c = o.Id,
            Stage__c = Label.Unit_Status_Approved_Booking_Stages.split(',')[0].trim()) }, null);
        System.assertEquals(st(3), unit('2').Booking_Status__c, 'approved -> Booked');
        UnitStatusService.fromBookings(new List<Booking__c>{ new Booking__c(Id = b.Id, Unit__c = u.Id, Opportunity__c = o.Id,
            eSign_Status__c = Label.Unit_Status_ESign_Signed) }, null);
        System.assertEquals(st(4), unit('2').Booking_Status__c, 'signed -> Agreement Executed');
        UnitStatusService.fromBookings(new List<Booking__c>{ new Booking__c(Id = b.Id, Unit__c = u.Id, Opportunity__c = o.Id,
            Date_Of_Registration__c = Date.today()) }, null);
        System.assertEquals(st(5), unit('2').Booking_Status__c, 'registered');
        UnitStatusService.fromBookings(new List<Booking__c>{ new Booking__c(Id = b.Id, Unit__c = u.Id, Opportunity__c = o.Id,
            Handover_Date__c = Date.today()) }, null);
        System.assertEquals(st(6), unit('2').Booking_Status__c, 'handed over');
        // never backward
        UnitStatusService.fromBookings(new List<Booking__c>{ new Booking__c(Id = b.Id, Unit__c = u.Id, Opportunity__c = o.Id) }, null);
        Test.stopTest();
        System.assertEquals(st(6), unit('2').Booking_Status__c, 'no move back');
    }
}