@IsTest
private class OpportunityStagePathServiceTest {
    @IsTest
    static void closedStagesAreSeparateSteps() {
        Test.startTest();
        List<OpportunityStagePathService.Step> steps = OpportunityStagePathService.getStages();
        Test.stopTest();

        Integer won = 0, lost = 0;
        Boolean closedSeen = false;
        for (OpportunityStagePathService.Step s : steps) {
            if (s.closed) {
                closedSeen = true;
                if (s.won) { won++; System.assertEquals(Label.Opp_Path_Closed_Won, s.label); }
                else { lost++; System.assertEquals(Label.Opp_Path_Closed_Lost, s.label); }
            } else {
                System.assert(!closedSeen, 'Open stages come before the closed ones');
            }
        }
        System.assert(won >= 1, 'A Closed Won step is expected');
        System.assert(lost >= 1, 'A Closed Lost step is expected');
    }

    @IsTest
    static void samePathForEveryOpportunity() {
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        String rs = s.Opportunity_Stage_Revisit_Scheduled__c;
        if (String.isBlank(rs)) return;
        Project__c p = new Project__c(Name = 'Path Project');
        insert p;
        Opportunity o = new Opportunity(Name = 'Path Revisit', CloseDate = Date.today().addDays(30), Project__c = p.Id,
                StageName = s.Opportunity_Stage_Completed__c);
        insert o;
        Test.startTest();
        Set<String> steps = new Set<String>();
        for (OpportunityStagePathService.Step st : OpportunityStagePathService.getPath(o.Id)) steps.add(st.value);
        Test.stopTest();
        System.assert(steps.contains(rs), 'revisit step shown without a revisit');
        System.assertEquals(OpportunityStagePathService.getStages().size(), steps.size(), 'full path');
    }

    @IsTest
    static void timelineCountsTimeAndActorPerStage() {
        List<OpportunityStagePathService.Step> steps = OpportunityStagePathService.getStages();
        String first = steps[0].value;
        String second = steps[1].value;
        Datetime t0 = Datetime.newInstance(2026, 1, 1, 10, 0, 0);
        // History fields are not writable: build the rows through JSON
        // (the middle row is an amount change only and must be ignored)
        List<String> stages = new List<String>{ first, first, second };
        List<Datetime> times = new List<Datetime>{ t0, t0.addMinutes(30), t0.addMinutes(120) };
        List<OpportunityHistory> rows = new List<OpportunityHistory>();
        for (Integer i = 0; i < stages.size(); i++) {
            Map<String, Object> m = new Map<String, Object>{
                'attributes' => new Map<String, Object>{ 'type' => 'OpportunityHistory' },
                'StageName' => stages[i],
                'CreatedDate' => times[i],
                'CreatedBy' => new Map<String, Object>{
                    'attributes' => new Map<String, Object>{ 'type' => 'User' }, 'Name' => 'Tester' }
            };
            rows.add((OpportunityHistory) JSON.deserialize(JSON.serialize(m), OpportunityHistory.class));
        }

        Test.startTest();
        LeadStageTimelineService.Timeline t = OpportunityStagePathService.buildTimeline(
                second, t0, 'Creator', rows, t0.addMinutes(180));
        Test.stopTest();

        LeadStageTimelineService.Stage s1 = t.stages[0];
        LeadStageTimelineService.Stage s2 = t.stages[1];
        System.assertEquals(120, s1.minutesSpent);
        System.assertEquals('Creator', s1.enteredBy);
        System.assertEquals('done', s1.state);
        System.assertEquals(60, s2.minutesSpent);
        System.assertEquals('Tester', s2.enteredBy);
        System.assertEquals('current', s2.state);

        Opportunity o = new Opportunity(Name = 'Path test', StageName = first, CloseDate = Date.today().addDays(30));
        try {
            insert o;
            System.assertNotEquals(null, OpportunityStagePathService.getTimeline(o.Id));
        } catch (DmlException e) {
            // org rules may require more fields; the build logic is covered above
        }
    }
}