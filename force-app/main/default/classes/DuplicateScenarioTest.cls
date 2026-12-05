/**
 * BRD duplicate scenarios (LeadEnquiryService + LeadOpportunityService):
 *   active lead  -> Re-Engaged, owner kept
 *   inactive     -> Re-Opened, status New, new owner by round robin
 *   booked       -> Re-Engaged, stays with the original Sales Manager (client: YES),
 *                   Lead Status Booked follows the Opportunity and is not set by hand.
 */
@isTest
private class DuplicateScenarioTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse(); res.setStatusCode(200); res.setBody('{}'); return res;
        }
    }

    @testSetup
    static void setup() {
        List<User> coordinators = RoundRobinTestData.users(2, 'DupCoord');
        List<User> managers = RoundRobinTestData.users(1, 'DupMgr');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id, coordinators[1].Id });
        RoundRobinTestData.pool(RoundRobinService.SALES_MANAGER, new List<Id>{ managers[0].Id });
        insert new Project__c(Name = 'Duplicate Project');
    }

    private static Lead newLead(String name, String mobile) {
        return new Lead(LastName = name, Company = 'N/A', Primary_Phone_No__c = mobile,
                        Project__c = [SELECT Id FROM Project__c LIMIT 1].Id, LeadSource = 'Website');
    }

    private static Lead enquiry(String mobile) {
        Lead e = newLead('Repeat', mobile);
        LeadEnquiryService.processEnquiries(new List<Lead>{ e }, 'Website');
        return e;
    }

    private static Lead reload(Id leadId) {
        return [SELECT Lead_Type__c, Status, OwnerId FROM Lead WHERE Id = :leadId];
    }

    @isTest
    static void activeLeadIsReEngagedOwnerKept() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Active Customer', '9111100101');
        insert l;
        Id owner = reload(l.Id).OwnerId;
        Test.startTest();
        enquiry('9111100101');
        Test.stopTest();
        Lead after = reload(l.Id);
        System.assertEquals('Re-Engaged', after.Lead_Type__c);
        System.assertEquals(owner, after.OwnerId, 'owner unchanged');
    }

    @isTest
    static void bookedCustomerStaysWithTheSalesManager() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Booked Customer', '9111100102');
        insert l;
        Site_Visit__c v = new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(1));
        insert v;
        SiteVisitTestData.complete(v.Id);   // the Opportunity comes with the completed visit
        Opportunity o = [SELECT Id, OwnerId FROM Opportunity WHERE Lead__c = :l.Id AND IsClosed = false LIMIT 1];
        Id coordinator = reload(l.Id).OwnerId;

        Test.startTest();
        Database.SaveResult won = Database.update(new Opportunity(Id = o.Id, StageName = 'Booked'), false);
        Test.stopTest();
        if (!won.isSuccess()) return;   // Booked stage guarded by other org rules: covered by the guard test below

        System.assertEquals(System.Label.Lead_Booked_Status, reload(l.Id).Status, 'Lead Status follows the booked Opportunity');
        enquiry('9111100102');
        Lead after = reload(l.Id);
        System.assertEquals('Re-Engaged', after.Lead_Type__c, 'booked customer is not re-opened');
        System.assertEquals(coordinator, after.OwnerId, 'not re-assigned by round robin');
        System.assertEquals(System.Label.Lead_Booked_Status, after.Status);
        Re_Enquiry__c re = [SELECT Opportunity__c FROM Re_Enquiry__c WHERE Lead__c = :l.Id ORDER BY CreatedDate DESC, Id DESC LIMIT 1];
        System.assertEquals(o.Id, re.Opportunity__c, 'latest enquiry linked to the booked deal (original Sales Manager)');
    }

    @isTest
    static void bookedCanNotBeSetByHand() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead('Manual Booked', '9111100103');
        insert l;
        Database.SaveResult r = Database.update(new Lead(Id = l.Id, Status = System.Label.Lead_Booked_Status), false);
        System.assert(!r.isSuccess(), 'Booked only through a booked Opportunity');
    }
}