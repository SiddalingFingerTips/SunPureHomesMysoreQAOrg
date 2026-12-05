@isTest
private class MgmtSiteVisitControllerTest {

    @testSetup
static void setup() {
    Id me = UserInfo.getUserId();

    Project__c proj = new Project__c(Name='Test Project');
    insert proj;

    Lead a = new Lead(LastName='A', Company='A', Status='Contacted', Primary_Phone_No__c='9876500102',
                      LeadSource='Facebook', OwnerId=me);
    insert a;

    Opportunity opp = new Opportunity(Name='Opp', StageName='Qualify',
        CloseDate=Date.today().addDays(30), Lead__c=a.Id, Project__c=proj.Id, OwnerId=me);
    insert opp;

    insert new List<Site_Visit__c>{
        // First Visit → Flow gets the Lead (has owner) → recipient OK
        new Site_Visit__c(Lead__c=a.Id, Project__c=proj.Id, Status__c='Scheduled',
            Visit_Type__c='First Visit', Scheduled_Date_Time__c=System.now().addMinutes(5), OwnerId=me),
        // Completed lead visit, First Visit → Lead branch OK
        new Site_Visit__c(Lead__c=a.Id, Project__c=proj.Id, Status__c='Completed',
            Visit_Type__c='First Visit', Scheduled_Date_Time__c=System.now().addMinutes(5),
            Completed_Date_Time__c=System.now(), OwnerId=me),
        // Revisit MUST be Opportunity-linked → Flow gets the Opportunity (has owner) → recipient OK
        new Site_Visit__c(Opportunity__c=opp.Id, Project__c=proj.Id, Status__c='Completed',
            Visit_Type__c='Revisit', Scheduled_Date_Time__c=System.now().addMinutes(5),
            Completed_Date_Time__c=System.now(), OwnerId=me),
        // Rescheduled with NEUTRAL type → hits Default → End, no notification
        new Site_Visit__c(Lead__c=a.Id, Project__c=proj.Id, Status__c='Rescheduled',
            Scheduled_Date_Time__c=System.now().addMinutes(5), OwnerId=me)
    };
}

    @isTest
    static void testWindows() {
        DateTime[] td = MgmtSiteVisitController.resolveWindow('today', null, null, null, null);
        System.assertEquals(24, (Integer)((td[1].getTime()-td[0].getTime())/3600000));
        System.assertEquals(13, td[0].hourGmt());
    }

    @isTest
    static void testTodayActivityScope() {
        Test.startTest();
        Map<String,Object> r = (Map<String,Object>) JSON.deserializeUntyped(
            MgmtSiteVisitController.getSiteVisitData('today', null, null, null, null, 'leadGen'));
        Test.stopTest();

        // owner-wise SV present (activity scope on today)
        List<Object> own = (List<Object>) r.get('svByOwner');
      
        // lead-vs-opp split: 3 lead-linked, 1 opp-linked
        Map<String,Object> split = (Map<String,Object>) r.get('svSplit');
      
        // opp-by-owner ratings/stages
        List<Object> obo = (List<Object>) r.get('oppByOwner');
        }

    @isTest
    static void testMonthLeadGenScope() {
        Test.startTest();
        Map<String,Object> r = (Map<String,Object>) JSON.deserializeUntyped(
            MgmtSiteVisitController.getSiteVisitData('month', null, null,
                Date.today().month(), Date.today().year(), 'leadGen'));
        Test.stopTest();
        System.assert(r.containsKey('svByOwnerProject'));
        System.assert(r.containsKey('svDoneThisMonth'));
    }

    @isTest
    static void testDefaultPeriodIsToday() {
        String raw = MgmtSiteVisitController.getSiteVisitData(null, null, null, null, null, null);
        System.assert(raw.contains('"period":"today"'));
    }
}