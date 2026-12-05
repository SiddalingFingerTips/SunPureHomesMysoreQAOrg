@isTest
private class UnitStageTimelineServiceTest {

    @isTest
    static void currentStatusHasEntryDate() {
        Project__c p = new Project__c(Name = 'Timeline Project');
        insert p;
        Block__c b = new Block__c(Name = 'B', Project__c = p.Id);
        insert b;
        Floor__c f = new Floor__c(Name = 'G', Block__c = b.Id);
        insert f;
        Unit__c u = new Unit__c(Name = 'T1', Floor__c = f.Id, Booking_Status__c = Label.Inventory_Available_Status);
        insert u;

        LeadStageTimelineService.Timeline t = UnitStageTimelineService.getTimeline(u.Id);
        System.assert(!t.stages.isEmpty());
        Boolean found = false;
        for (LeadStageTimelineService.Stage s : t.stages) {
            if (s.value == Label.Inventory_Available_Status) {
                found = true;
                System.assertEquals('current', s.state);
                System.assertNotEquals(null, s.firstEntered);
            }
        }
        System.assert(found);
    }

    @isTest
    static void historyRowsBecomeChanges() {
        LeadStageTimelineService.Change c = UnitStageTimelineService.toChange(System.now(), 'Available', 'Booked', 'Tester');
        System.assertEquals('Booked', c.newValue);
        System.assertEquals('Available', c.oldValue);
        System.assertEquals(null, UnitStageTimelineService.toChange(System.now(), null, null, null).newValue);
    }
}