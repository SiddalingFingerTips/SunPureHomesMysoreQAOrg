@isTest
private class SiteVisitTimelineServiceTest {

    private static Site_Visit_Setting__mdt settings() {
        Site_Visit_Setting__mdt s = new Site_Visit_Setting__mdt(
            Active__c = true, Send_Email__c = false, New_Visit_Status__c = 'Scheduled',
            Rescheduled_Status__c = 'Rescheduled', Completed_Status__c = 'Completed',
            Open_Visit_Statuses__c = 'Scheduled,Rescheduled');
        SiteVisitNotificationService.settingOverride = s;
        return s;
    }

    private static List<List<String>> order() {
        return new List<List<String>>{
            new List<String>{ 'Scheduled', 'Scheduled' }, new List<String>{ 'Rescheduled', 'Rescheduled' },
            new List<String>{ 'Cancelled', 'Cancelled' }, new List<String>{ 'Completed', 'Completed' } };
    }

    @isTest
    static void completedByQrSkipsRescheduleAndCancel() {
        settings();
        Datetime t0 = Datetime.newInstanceGmt(2030, 1, 10, 4, 0, 0);
        Site_Visit__c v = new Site_Visit__c(Status__c = 'Completed', Scheduled_Date_Time__c = t0.addHours(5),
            Completed_Date_Time__c = t0.addHours(5), Completed_By_Scan__c = true, Scanned_At__c = t0.addHours(5));
        List<LeadStageTimelineService.Change> changes = new List<LeadStageTimelineService.Change>{
            new LeadStageTimelineService.Change('Status', t0.addHours(5), 'Scheduled', 'Completed', 'Site Guest User') };
        Test.startTest();
        SiteVisitTimelineService.Result r = callBuild(v, t0, changes);
        Test.stopTest();

        Map<String, LeadStageTimelineService.Stage> byValue = new Map<String, LeadStageTimelineService.Stage>();
        for (LeadStageTimelineService.Stage s : r.stages) byValue.put(s.value, s);
        System.assertEquals('done', byValue.get('Scheduled').state);
        System.assertEquals('skipped', byValue.get('Rescheduled').state, 'never rescheduled');
        System.assertEquals('skipped', byValue.get('Cancelled').state, 'never cancelled');
        System.assertEquals('current', byValue.get('Completed').state);
        System.assertEquals(300, byValue.get('Scheduled').minutesSpent);
        System.assertEquals('Site Guest User', byValue.get('Completed').enteredBy);
        System.assertEquals(2, r.notes.get('Completed').size(), 'completed time + checked in by QR');
        System.assertEquals(1, r.notes.get('Scheduled').size(), 'visit time');
    }

    @isTest
    static void rescheduledThenCancelledShowsReasons() {
        settings();
        Datetime t0 = Datetime.newInstanceGmt(2030, 1, 10, 4, 0, 0);
        Site_Visit__c v = new Site_Visit__c(Status__c = 'Cancelled', Scheduled_Date_Time__c = t0.addDays(1),
            Re_scheduled_Date_Time__c = t0.addDays(2), Reason_for_Rescheduling__c = 'Customer busy',
            Cancelled_Reason__c = 'Bought elsewhere');
        List<LeadStageTimelineService.Change> changes = new List<LeadStageTimelineService.Change>{
            new LeadStageTimelineService.Change('Status', t0.addHours(1), 'Scheduled', 'Rescheduled', 'Coordinator'),
            new LeadStageTimelineService.Change('Status', t0.addHours(3), 'Rescheduled', 'Cancelled', 'Manager') };
        SiteVisitTimelineService.Result r = callBuild(v, t0, changes);

        System.assertEquals(2, r.notes.get('Rescheduled').size(), 'new time + reason');
        System.assertEquals(1, r.notes.get('Cancelled').size(), 'cancel reason');
        System.assertEquals('upcoming', r.stages[3].state, 'Completed not reached');
    }

    @isTest
    static void picklistOrderAndLiveRecord() {
        settings();
        System.assert(!SiteVisitTimelineService.statusOrder().isEmpty());
        List<User> coordinators = RoundRobinTestData.users(1, 'TlCoord');
        List<User> managers = RoundRobinTestData.users(1, 'TlMgr');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id });
        RoundRobinTestData.pool(RoundRobinService.SALES_MANAGER, new List<Id>{ managers[0].Id });
        Project__c p = new Project__c(Name = 'Timeline Project');
        insert p;
        Lead l = new Lead(LastName = 'Timeline Lead', Company = 'N/A', Primary_Phone_No__c = '9111100099',
                          Project__c = p.Id, LeadSource = 'Website');
        insert l;
        Site_Visit__c v = new Site_Visit__c(Lead__c = l.Id, Project__c = p.Id, Status__c = 'Scheduled',
                                            Scheduled_Date_Time__c = System.now().addDays(1));
        insert v;
        SiteVisitTimelineService.Result r = SiteVisitTimelineService.getTimeline(v.Id);
        System.assert(!r.stages.isEmpty());
    }

    private static SiteVisitTimelineService.Result callBuild(Site_Visit__c v, Datetime createdAt,
                                                             List<LeadStageTimelineService.Change> changes) {
        // CreatedDate / CreatedBy can't be set on a new record: use a JSON copy
        Map<String, Object> m = (Map<String, Object>) JSON.deserializeUntyped(JSON.serialize(v));
        m.put('CreatedDate', createdAt);
        Site_Visit__c withDate = (Site_Visit__c) JSON.deserialize(JSON.serialize(m), Site_Visit__c.class);
        return SiteVisitTimelineService.build(withDate, changes, createdAt.addHours(6), order());
    }
}