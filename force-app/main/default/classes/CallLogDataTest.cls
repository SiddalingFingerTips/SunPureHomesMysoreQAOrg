@IsTest
private class CallLogDataTest {

    /** Calls are read back as response / reason / remarks; counts, first calls and follow-ups as the dashboards need them. */
    @IsTest
    static void readsCallsAndFollowUps() {
        Lead l = new Lead(LastName = 'Call Data Lead', Company = 'N/A', Primary_Phone_No__c = '9111100993', LeadSource = 'Website');
        insert l;
        Project__c p = new Project__c(Name = 'Call Data Project');
        insert p;
        Opportunity o = new Opportunity(Name = 'Call Data Opp', CloseDate = Date.today().addDays(30), Lead__c = l.Id, Project__c = p.Id,
            StageName = [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName);
        insert o;
        Activity_Log__c first = CallLogData.call(l.Id, null, 'RnR', 'Not reachable', null);
        first.Logged_At__c = System.now().addHours(-3);
        Activity_Log__c latest = CallLogData.call(l.Id, null, 'Not Interested', 'Budget issues', 'Too costly');
        Activity_Log__c sm = CallLogData.call(null, o.Id, 'Follow-Up', null, null);
        ActivityLogService.moving = true;   // history only: no lead automation
        insert new List<Activity_Log__c>{ first, latest, sm };
        ActivityLogService.moving = false;
        insert new List<Follow_Up__c>{
            new Follow_Up__c(Lead__c = l.Id, Status__c = 'Planned', Follow_Up_Type__c = 'Call', Subject__c = 'Due',
                             Scheduled_Date__c = Datetime.newInstance(Date.today(), Time.newInstance(23, 0, 0, 0))),
            new Follow_Up__c(Opportunity__c = o.Id, Status__c = 'No Response', Follow_Up_Type__c = 'Call', Subject__c = 'Late',
                             Scheduled_Date__c = System.now().addDays(-5)) };

        Datetime f = System.now().addDays(-1), t = System.now().addMinutes(5);
        Test.startTest();
        System.assertEquals('Not Interested', CallLogData.response(latest));
        System.assertEquals('Budget issues', CallLogData.reason(latest));
        System.assertEquals('Too costly', CallLogData.remarks(latest));
        System.assertEquals('RnR', CallLogData.response(new Activity_Log__c(Call_Result__c = 'RnR')), 'old Sub Status alone');
        System.assertEquals(null, CallLogData.reason(new Activity_Log__c(Call_Result__c = 'RnR')));
        System.assertEquals(null, CallLogData.remarks(new Activity_Log__c()));
        System.assertEquals(null, CallLogData.result(null, 'x'));
        System.assertEquals('Not Interested', CallLogData.latestLeadResponse(new Set<Id>{ l.Id }).get(l.Id));
        System.assertEquals(first.Logged_At__c, CallLogData.firstLeadCall(new Set<Id>{ l.Id }).get(l.Id));
        System.assertNotEquals(null, CallLogData.firstOpportunityCall(new Set<Id>{ o.Id }).get(o.Id));
        System.assertEquals(1, CallLogData.callsWith(CallLogData.LEAD_RESPONSE, 'RnR', f, t).size());
        System.assertEquals(1, CallLogData.callsWith(CallLogData.OPP_RESPONSE, 'Follow-Up', f, t).size());
        System.assertEquals(2, CallLogData.leadCallCounts(f, t).get(l.Id));
        System.assertEquals(1, CallLogData.opportunityCallCounts(new Set<Id>{ o.Id }).get(o.Id));
        System.assertEquals(1, CallLogData.openFollowUps(false, false, 10).size(), 'lead follow-up due today');
        System.assertEquals(1, CallLogData.openFollowUps(true, true, 10).size(), 'opportunity follow-up overdue');
        System.assertEquals(Date.today(), CallLogData.dueDate(CallLogData.openFollowUps(false, false, 10)[0]));
        System.assertEquals(0, CallLogData.latestLeadResponse(null).size());
        System.assertEquals(0, CallLogData.firstLeadCall(new Set<Id>()).size());
        System.assertEquals(0, CallLogData.firstOpportunityCall(null).size());
        System.assertEquals(0, CallLogData.opportunityCallCounts(null).size());
        Test.stopTest();
    }
}