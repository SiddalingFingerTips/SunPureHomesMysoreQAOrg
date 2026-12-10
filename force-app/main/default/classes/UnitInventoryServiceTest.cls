@isTest
private class UnitInventoryServiceTest {

    private static String st(Integer i) { return UnitStatusService.order()[i]; }

    @testSetup
    static void setup() {
        Project__c p = new Project__c(Name = 'Inventory Project');
        insert p;
        Block__c b = new Block__c(Name = 'Plots', Project__c = p.Id);
        insert b;
        Floor__c f = new Floor__c(Name = 'Ground', Block__c = b.Id);
        insert f;
        insert new List<Unit__c>{
            new Unit__c(Name = '1', Floor__c = f.Id, Project_Type__c = 'Plot', Booking_Status__c = st(0)),
            new Unit__c(Name = '2', Floor__c = f.Id, Project_Type__c = 'Plot', Booking_Status__c = st(0)) };
        insert new Opportunity(Name = 'Inv Opp', CloseDate = Date.today().addDays(30), Project__c = p.Id,
            StageName = [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName);
    }

    @isTest
    static void unitCannotBeBookedTwice() {
        Opportunity o = [SELECT Id, Project__c FROM Opportunity LIMIT 1];
        Unit__c u = [SELECT Id FROM Unit__c WHERE Name = '1'];
        insert new Booking__c(Opportunity__c = o.Id, Project__c = o.Project__c, Unit__c = u.Id);
        Test.startTest();
        Database.SaveResult second = Database.insert(new Booking__c(Opportunity__c = o.Id, Project__c = o.Project__c, Unit__c = u.Id), false);
        // two in one save on a free unit: only one goes through
        Unit__c u2 = [SELECT Id FROM Unit__c WHERE Name = '2'];
        List<Database.SaveResult> pair = Database.insert(new List<Booking__c>{
            new Booking__c(Opportunity__c = o.Id, Project__c = o.Project__c, Unit__c = u2.Id),
            new Booking__c(Opportunity__c = o.Id, Project__c = o.Project__c, Unit__c = u2.Id) }, false);
        Test.stopTest();
        System.assert(!second.isSuccess(), 'second active booking on the same unit is refused');
        System.assert(pair[0].isSuccess() != pair[1].isSuccess(), 'one per unit in a batch too');
    }

    @isTest
    static void statusChangesAreLoggedWithTheirTransaction() {
        Opportunity o = [SELECT Id, Project__c FROM Opportunity LIMIT 1];
        Unit__c u = [SELECT Id FROM Unit__c WHERE Name = '1'];
        Test.startTest();
        Quote q = new Quote(Name = 'Inv Q', OpportunityId = o.Id, Unit__c = u.Id, Status = 'Approved');
        insert q;                                                   // -> Temporarily Blocked (Quote)
        Booking__c b = new Booking__c(Opportunity__c = o.Id, Project__c = o.Project__c, Unit__c = u.Id);
        insert b;                                                   // -> Booking Pending (Booking)
        update new Unit__c(Id = u.Id, Booking_Status__c = 'On Hold');   // -> manual
        Test.stopTest();
        List<Unit_Status_History__c> h = [SELECT Old_Status__c, New_Status__c, Source__c, Quote__c, Booking__c, Opportunity__c
                                          FROM Unit_Status_History__c WHERE Unit__c = :u.Id ORDER BY Name];
        System.assertEquals(3, h.size(), 'one row per status change: ' + h);
        System.assertEquals(Label.Unit_History_Source_Quote, h[0].Source__c);
        System.assertEquals(q.Id, h[0].Quote__c);
        System.assertEquals(st(1), h[0].New_Status__c);
        System.assertEquals(Label.Unit_History_Source_Booking, h[1].Source__c);
        System.assertEquals(b.Id, h[1].Booking__c);
        System.assertEquals(Label.Unit_History_Source_Manual, h[2].Source__c);
        System.assertEquals(o.Id, h[2].Opportunity__c, 'manual change keeps the booked opportunity');
    }
}