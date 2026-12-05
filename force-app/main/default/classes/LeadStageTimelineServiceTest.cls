@isTest
private class LeadStageTimelineServiceTest {

    private static List<List<String>> order() {
        return new List<List<String>>{
            new List<String>{ 'New', 'New' }, new List<String>{ 'Contacted', 'Contacted' },
            new List<String>{ 'Interested', 'Interested' }, new List<String>{ 'Follow-Up', 'Follow-Up' },
            new List<String>{ 'Lost', 'Lost' }
        };
    }

    @isTest
    static void buildsStagesDurationsAndJourney() {
        Datetime t0 = Datetime.newInstanceGmt(2026, 11, 20, 5, 0, 0);
        List<LeadStageTimelineService.Change> changes = new List<LeadStageTimelineService.Change>{
            new LeadStageTimelineService.Change('Owner', t0.addMinutes(5), 'Admin', 'Mehnaz', 'Admin'),
            new LeadStageTimelineService.Change('Status', t0.addMinutes(60), 'New', 'Interested', 'Mehnaz'),
            new LeadStageTimelineService.Change('Status', t0.addMinutes(180), 'Interested', 'New', 'Mehnaz'),
            new LeadStageTimelineService.Change('Status', t0.addMinutes(240), 'New', 'Interested', 'Mehnaz')
        };
        LeadStageTimelineService.Timeline t = LeadStageTimelineService.build(
            'Interested', t0, 'Admin', changes, t0.addMinutes(300), order());

        Map<String, LeadStageTimelineService.Stage> s = new Map<String, LeadStageTimelineService.Stage>();
        for (LeadStageTimelineService.Stage x : t.stages) s.put(x.value, x);
        System.assertEquals('done', s.get('New').state);
        System.assertEquals(2, s.get('New').visits);
        System.assertEquals(60 + 60, s.get('New').minutesSpent);
        System.assertEquals('skipped', s.get('Contacted').state);
        System.assertEquals('current', s.get('Interested').state);
        System.assertEquals(120 + 60, s.get('Interested').minutesSpent);
        System.assertEquals('upcoming', s.get('Lost').state);
        System.assertEquals(t0, s.get('New').firstEntered);

        System.assertEquals(5, t.events.size());                 // created + owner + 3 stage moves
        System.assertEquals('Created', t.events[0].kind);
        System.assertEquals('Owner', t.events[1].kind);
        System.assertEquals(55, t.events[2].minutesSincePrevious);
        System.assertEquals(300, t.totalMinutes);
    }

    @isTest
    static void liveLeadWithoutHistory() {
        Lead l = new Lead(LastName = 'Timeline', Company = 'N/A', Phone = '9444400011', Round_Robin__c = false);
        LeadSlaService.settingOverride = new Lead_SLA_Setting__mdt(Active__c = false);
        Test.setMock(HttpCalloutMock.class, new OkMock());
        insert l;
        LeadStageTimelineService.Timeline t = LeadStageTimelineService.getTimeline(l.Id);
        System.assertEquals(1, t.events.size());
        System.assert(!t.stages.isEmpty());
        System.assert(!LeadStageTimelineService.statusOrder().isEmpty());
    }

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse r = new HttpResponse();
            r.setStatusCode(200);
            r.setBody('{}');
            return r;
        }
    }
}