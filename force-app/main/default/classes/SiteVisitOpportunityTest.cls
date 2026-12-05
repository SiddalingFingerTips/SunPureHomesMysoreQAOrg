@isTest
private class SiteVisitOpportunityTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setBody('{}');
            return res;
        }
    }

    @testSetup
    static void setup() {
        List<User> coordinators = RoundRobinTestData.users(1, 'SvCoord');
        List<User> managers = RoundRobinTestData.users(2, 'SvMgr');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id });
        RoundRobinTestData.pool(RoundRobinService.SALES_MANAGER, new List<Id>{ managers[0].Id, managers[1].Id });
        insert new Project__c(Name = 'SV Project');
    }

    private static Id projectId() { return [SELECT Id FROM Project__c LIMIT 1].Id; }

    private static Lead newLead() {
        Lead l = new Lead(LastName = 'Visit Lead', Company = 'N/A', Primary_Phone_No__c = '9333300011',
                          Project__c = projectId(), LeadSource = 'Website');
        insert l;
        return l;
    }

    private static Site_Visit__c visit(Id leadId) {
        return new Site_Visit__c(Lead__c = leadId, Project__c = projectId(), Status__c = 'Scheduled',
                                 Scheduled_Date_Time__c = System.now().addDays(2));
    }

    /** Completed visit with the outcome the visit rule asks for (picklist values from the org). */
    private static Site_Visit__c completed(Id visitId) {
        return new Site_Visit__c(Id = visitId, Status__c = SiteVisitNotificationService.setting().Completed_Status__c,
            Customer_Feedback__c = 'Liked the unit', Visit_Rating__c = firstValue(Site_Visit__c.Visit_Rating__c),
            Next_Action__c = firstValue(Site_Visit__c.Next_Action__c), Expected_Closure__c = firstValue(Site_Visit__c.Expected_Closure__c));
    }

    private static String firstValue(Schema.SObjectField f) {
        for (Schema.PicklistEntry e : f.getDescribe().getPicklistValues()) if (e.isActive()) return e.getValue();
        return null;
    }

    /** Scheduled first visit, then completed: the Opportunity comes at completion. */
    private static Site_Visit__c completedFirstVisit(Id leadId) {
        Site_Visit__c v = visit(leadId);
        insert v;
        update completed(v.Id);
        return v;
    }

    private static Set<Id> managers() {
        Set<Id> ids = new Set<Id>();
        for (Round_Robin_Member__c m : [SELECT User__c FROM Round_Robin_Member__c
                                        WHERE Round_Robin__r.User_Type__c = :RoundRobinService.SALES_MANAGER]) {
            ids.add(m.User__c);
        }
        return ids;
    }

    @isTest
    static void completedVisitCreatesOpportunityForVisitOwner() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead();

        Test.startTest();
        Site_Visit__c v = visit(l.Id);
        insert v;
        System.assertEquals(0, [SELECT COUNT() FROM Opportunity WHERE Lead__c = :l.Id], 'scheduled visit: no Opportunity yet');
        update completed(v.Id);
        Test.stopTest();

        v = [SELECT OwnerId, Opportunity__c FROM Site_Visit__c WHERE Id = :v.Id];
        System.assert(managers().contains(v.OwnerId), 'visit owner from the Sales Manager Round Robin');
        List<Opportunity> opps = [SELECT Id, OwnerId, Lead__c, IsClosed FROM Opportunity WHERE Lead__c = :l.Id];
        System.assertEquals(1, opps.size(), 'Opportunity created when the visit is completed');
        System.assertEquals(v.OwnerId, opps[0].OwnerId, 'Opportunity owner = site visit owner');
        System.assertEquals(opps[0].Id, v.Opportunity__c, 'visit linked to the Opportunity');
        // The visit flow moves the Lead along the path, but never to Qualified
        String qualified = [SELECT ApiName FROM LeadStatus WHERE IsConverted = true ORDER BY SortOrder LIMIT 1].ApiName;
        System.assertNotEquals(qualified, [SELECT Status FROM Lead WHERE Id = :l.Id].Status, 'Lead not qualified by the visit');
    }

    @isTest
    static void revisitReusesOpenOpportunityAndPathStaysEditable() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead();
        completedFirstVisit(l.Id);

        Test.startTest();
        Site_Visit__c second = visit(l.Id);
        insert second;
        // Lead not qualified yet: its status can still move along the path
        update new Lead(Id = l.Id, Status = 'Contacted');
        Test.stopTest();

        System.assertEquals(1, [SELECT COUNT() FROM Opportunity WHERE Lead__c = :l.Id], 'no second Opportunity');
        Id oppId = [SELECT Id FROM Opportunity WHERE Lead__c = :l.Id].Id;
        System.assertEquals(oppId, [SELECT Opportunity__c FROM Site_Visit__c WHERE Id = :second.Id].Opportunity__c);
        System.assertEquals('Contacted', [SELECT Status FROM Lead WHERE Id = :l.Id].Status, 'status not locked before qualifying');

        LeadOpportunityService.Defaults d = LeadOpportunityService.getQualificationInfo(l.Id);
        System.assertEquals(LeadOpportunityService.STATE_OPEN, d.opportunityState);
        System.assertEquals(null, d.blockedMessage, 'qualify is allowed: it uses the site visit Opportunity');
    }

    @isTest
    static void qualifyingUsesTheSiteVisitOpportunity() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead();
        completedFirstVisit(l.Id);
        Opportunity before = [SELECT Id, OwnerId FROM Opportunity WHERE Lead__c = :l.Id];

        Test.startTest();
        Id oppId = LeadOpportunityService.createOpportunity(l.Id, '{}');
        Test.stopTest();

        System.assertEquals(before.Id, oppId, 'same Opportunity, no new one');
        System.assertEquals(1, [SELECT COUNT() FROM Opportunity WHERE Lead__c = :l.Id]);
        System.assertEquals(before.OwnerId, [SELECT OwnerId FROM Opportunity WHERE Id = :oppId].OwnerId, 'owner unchanged');
        String qualified = [SELECT ApiName FROM LeadStatus WHERE IsConverted = true ORDER BY SortOrder LIMIT 1].ApiName;
        System.assertEquals(qualified, [SELECT Status FROM Lead WHERE Id = :l.Id].Status, 'Lead qualified');
    }
}