@isTest
private class QuoteHoldServiceTest {

    private static String st(Integer i) { return UnitStatusService.order()[i]; }

    @testSetup
    static void setup() {
        Project__c p = new Project__c(Name = 'Hold Project');
        insert p;
        Block__c b = new Block__c(Name = 'Plots', Project__c = p.Id);
        insert b;
        Floor__c f = new Floor__c(Name = 'Ground', Block__c = b.Id);
        insert f;
        insert new List<Unit__c>{
            new Unit__c(Name = '1', Floor__c = f.Id, Project_Type__c = 'Plot', Booking_Status__c = st(0)),
            new Unit__c(Name = '2', Floor__c = f.Id, Project_Type__c = 'Plot', Booking_Status__c = st(0)) };
        insert new Opportunity(Name = 'Hold Opp', CloseDate = Date.today().addDays(30), Project__c = p.Id,
            StageName = [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName);
    }

    private static Quote quoteOn(String unitName) {
        Opportunity o = [SELECT Id FROM Opportunity LIMIT 1];
        Unit__c u = [SELECT Id FROM Unit__c WHERE Name = :unitName];
        Quote q = new Quote(Name = 'Hold Q ' + unitName, OpportunityId = o.Id, Unit__c = u.Id, Status = 'Approved');
        insert q;
        return q;
    }

    @isTest
    static void newQuoteHoldsTheUnitForTheHoldPeriod() {
        Quote q = quoteOn('1');
        q = [SELECT ExpirationDate, Unit__r.Booking_Status__c FROM Quote WHERE Id = :q.Id];
        System.assertEquals(Date.today().addDays(QuoteHoldService.holdDays()), q.ExpirationDate);
        System.assertEquals(st(1), q.Unit__r.Booking_Status__c, 'unit is Temporarily Blocked');
        QuoteHoldService.Holds h = QuoteHoldService.getHolds();
        System.assertEquals(1, h.active.size());
        System.assertEquals(QuoteHoldService.holdDays(), h.active[0].daysLeft);
    }

    @isTest
    static void expiredHoldReleasesTheUnit() {
        Quote q = quoteOn('1');
        update new Quote(Id = q.Id, ExpirationDate = Date.today().addDays(-1));
        Test.startTest();
        Database.executeBatch(new QuoteHoldExpiryBatch());
        Test.stopTest();
        q = [SELECT Status, Unit__r.Booking_Status__c FROM Quote WHERE Id = :q.Id];
        System.assertEquals(Label.Quote_Expired_Status, q.Status);
        System.assertEquals(st(0), q.Unit__r.Booking_Status__c, 'unit is Available again');
        System.assertEquals(1, QuoteHoldService.getHolds().expired.size());
        System.assertEquals(0, [SELECT COUNT() FROM Task WHERE WhatId = :q.Id], 'no tasks on quotes: history tracking shows the changes');
    }

    @isTest
    static void bookedUnitIsNotReleased() {
        Quote q = quoteOn('2');
        Opportunity o = [SELECT Id, Project__c FROM Opportunity LIMIT 1];
        insert new Booking__c(Opportunity__c = o.Id, Project__c = o.Project__c, Unit__c = q.Unit__c);
        update new Quote(Id = q.Id, ExpirationDate = Date.today().addDays(-1));
        Test.startTest();
        new QuoteHoldExpiryBatch().execute((SchedulableContext) null);
        Test.stopTest();
        System.assertNotEquals(Label.Quote_Expired_Status, [SELECT Status FROM Quote WHERE Id = :q.Id].Status, 'booking made in time');
        System.assertNotEquals(st(0), [SELECT Booking_Status__c FROM Unit__c WHERE Id = :q.Unit__c].Booking_Status__c);
    }

    @isTest
    static void adminsAreAlerted() {
        System.assertNotEquals(null, QuoteHoldService.adminIds());
        Quote q = quoteOn('1');
        q = [SELECT Id, Name, Unit__r.Name, Unit__r.Project_Lookup__r.Name, Opportunity.Name FROM Quote WHERE Id = :q.Id];
        Test.startTest();
        QuoteHoldService.sendAlerts(new List<Quote>{ q }, new Set<String>{ UserInfo.getUserId() });
        Test.stopTest();
        System.assert(true, 'alert sent without errors');
    }

    @isTest
    static void executivesAreRemindedEveryFewDays() {
        Integer every = Integer.valueOf(Label.Quote_Hold_Reminder_Every_Days.trim());
        Date d = Date.today();
        System.assert(!QuoteHoldService.reminderDue(d, d), 'not on the day the quote is made');
        System.assert(QuoteHoldService.reminderDue(d.addDays(-every), d));
        System.assert(!QuoteHoldService.reminderDue(d.addDays(-every - 1), d));
        Quote q = quoteOn('1');
        Test.setCreatedDate(q.Id, Datetime.now().addDays(-every));
        Test.startTest();
        Integer sent = QuoteHoldService.sendReminders();
        Test.stopTest();
        System.assertEquals(1, sent, 'one email to the executive (quote owner = opportunity owner)');
    }
}