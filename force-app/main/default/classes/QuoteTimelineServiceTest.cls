@isTest
private class QuoteTimelineServiceTest {

    @isTest
    static void quoteTimelineShowsCreatedEmailBookingAndLogs() {
        Project__c p = new Project__c(Name = 'Timeline Project');
        insert p;
        Block__c b = new Block__c(Name = 'Plots', Project__c = p.Id);
        insert b;
        Floor__c f = new Floor__c(Name = 'Ground', Block__c = b.Id);
        insert f;
        Unit__c u = new Unit__c(Name = '1', Floor__c = f.Id, Project_Type__c = 'Plot',
                                Booking_Status__c = UnitStatusService.order()[0]);
        insert u;
        Opportunity o = new Opportunity(Name = 'Timeline Opp', CloseDate = Date.today().addDays(30), Project__c = p.Id,
            StageName = [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName);
        insert o;
        Quote q = new Quote(Name = 'Timeline Q', OpportunityId = o.Id, Unit__c = u.Id, Status = 'Approved');
        insert q;
        insert ActivityLogService.row(q.Id, ActivityLogService.EMAIL, 'Cost sheet', 'To: a@example.com', null);
        insert new Booking__c(Opportunity__c = o.Id, Project__c = p.Id, Unit__c = u.Id, Quote__c = q.Id);
        insert ActivityLogService.row(q.Id, ActivityLogService.NOTE, 'Old note', null, null);
        insert new Event(WhatId = q.Id, Subject = 'Meeting', StartDateTime = System.now().addHours(1),
                         EndDateTime = System.now().addHours(2));

        Test.startTest();
        List<OpportunityActivityService.Item> items = QuoteTimelineService.getActivities(q.Id, null);
        Test.stopTest();

        Map<String, Integer> kinds = new Map<String, Integer>();
        String bookingName = [SELECT Name FROM Booking__c LIMIT 1].Name;
        Boolean created = false, booking = false;
        for (OpportunityActivityService.Item i : items) {
            kinds.put(i.kind, (kinds.containsKey(i.kind) ? kinds.get(i.kind) : 0) + 1);
            if (i.id == q.Id) created = true;
            if (i.subject != null && i.subject.contains(bookingName)) booking = true;
        }
        System.assert(created, 'quote created entry');
        System.assert(booking, 'booking entry');
        System.assert(kinds.get('Email') >= 1);
        System.assert(kinds.get('Event') >= 1);
        System.assert(kinds.get('Note') >= 1, 'Activity Log on the quote');
    }

    @isTest
    static void fieldChangesAndApprovalSteps() {
        Datetime now = System.now();
        System.assertEquals(null, QuoteTimelineService.change(null, 'created', null, null, now, 'A'));
        System.assertEquals(null, QuoteTimelineService.change(null, 'Unit__c', null, UserInfo.getUserId(), now, 'A'));
        OpportunityActivityService.Item s = QuoteTimelineService.change(null, 'Status', 'In Review', 'Approved', now, 'A');
        System.assert(s.subject.contains('Approved') && s.subject.contains('In Review'), s.subject);
        System.assert(s.noLink);
        System.assert(QuoteTimelineService.change(null, 'Discount_Amount__c', null, 1000.5, now, 'A').subject.contains('1,000.5')
                      || QuoteTimelineService.change(null, 'Discount_Amount__c', null, 1000.5, now, 'A').subject.contains('1000.5'));
        System.assertNotEquals(null, QuoteTimelineService.change(null, 'ExpirationDate', Date.today(), Date.today().addDays(1), now, 'A'));
        System.assertNotEquals(null, QuoteTimelineService.change(null, 'Unknown_Field', now, null, now, 'A'));
        System.assert(QuoteTimelineService.step(null, 'Started', 'pls', now, 'B').subject.contains(Label.QTL_Submitted));
        System.assert(QuoteTimelineService.step(null, 'Approved', null, now, 'B').subject.contains('Approved'));
        System.assert(QuoteTimelineService.step(null, 'Removed', null, now, 'B').subject.contains(Label.QTL_Recalled));
        System.assertEquals(null, QuoteTimelineService.change(null, 'locked', null, null, now, 'A'));
    }
}