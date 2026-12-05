@IsTest
private class OpportunityActivityServiceTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse(); res.setStatusCode(200); res.setBody('{}'); return res;
        }
    }
    @IsTest
    static void returnsLeadAndOpportunityActivities() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Project__c p = new Project__c(Name = 'Activity Project');
        insert p;
        Lead l = new Lead(LastName = 'Activity Test', Company = 'N/A', Primary_Phone_No__c = '9111100801',
                          Project__c = p.Id, LeadSource = 'Website', Round_Robin__c = false);
        insert l;
        Opportunity o = new Opportunity(Name = 'Activity Test', CloseDate = Date.today().addDays(30), Lead__c = l.Id, Project__c = p.Id,
                StageName = [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false
                             ORDER BY SortOrder LIMIT 1].ApiName);
        insert o;
        insert new List<Task>{
            new Task(WhoId = l.Id, Subject = 'Call: test', TaskSubtype = 'Call', Status = 'Completed'),
            new Task(WhoId = l.Id, Subject = 'Email: test', TaskSubtype = 'Email', Status = 'Completed'),
            new Task(WhatId = o.Id, Subject = 'Open task', Status = 'Not Started', ActivityDate = Date.today().addDays(-1))
        };
        insert new Event(WhatId = o.Id, Subject = 'Meeting', StartDateTime = System.now().addHours(2),
                EndDateTime = System.now().addHours(3));

        Test.startTest();
        List<OpportunityActivityService.Item> items = OpportunityActivityService.getActivities(o.Id, null);
        Test.stopTest();

        Map<String, Integer> kinds = new Map<String, Integer>();
        Boolean overdueSeen = false;
        for (OpportunityActivityService.Item i : items) {
            if (i.subject == null || !(i.subject.endsWith('test') || i.subject == 'Open task' || i.subject == 'Meeting')) continue;
            kinds.put(i.kind, (kinds.containsKey(i.kind) ? kinds.get(i.kind) : 0) + 1);
            if (i.overdue) overdueSeen = true;
        }
        System.assertEquals(1, kinds.get('Call'));
        System.assertEquals(1, kinds.get('Email'));
        System.assertEquals(1, kinds.get('Task'));
        System.assertEquals(1, kinds.get('Event'));
        System.assert(overdueSeen, 'The past-due open task is overdue');
    }
}