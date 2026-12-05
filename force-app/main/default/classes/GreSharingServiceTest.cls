/**
 * Tests for GreSharingService: the project's GRE gets Edit access to its leads and site visits
 * (Apex managed sharing, RowCause Manual); a changed GRE is recalculated.
 */
@isTest
private class GreSharingServiceTest {

    @testSetup
    static void setup() {
        List<User> coordinators = RoundRobinTestData.users(1, 'ShrCoord');
        List<User> managers = RoundRobinTestData.users(1, 'ShrMgr');
        RoundRobinTestData.users(2, 'ShrGre');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id });
        RoundRobinTestData.pool(RoundRobinService.SALES_MANAGER, new List<Id>{ managers[0].Id });
    }

    private static List<User> gres() {
        return [SELECT Id FROM User WHERE LastName LIKE 'ShrGre%' ORDER BY LastName];
    }

    private static void settings() {
        SiteVisitNotificationService.settingOverride = new Site_Visit_Setting__mdt(
            Active__c = true, Send_Email__c = false, Completed_Status__c = 'Completed',
            Rescheduled_Status__c = 'Rescheduled', New_Visit_Status__c = 'Scheduled',
            Open_Visit_Statuses__c = 'Scheduled,Rescheduled', First_Visit_Type__c = 'First Visit',
            Revisit_Type__c = 'Revisit', QR_Pass_Template__c = 'SV_QR_Pass');
    }

    private static Integer leadShares(Id leadId, Id userId) {
        return [SELECT COUNT() FROM LeadShare WHERE LeadId = :leadId AND UserOrGroupId = :userId
                AND RowCause = :GreSharingService.CAUSE];
    }

    private static Integer visitShares(Id visitId, Id userId) {
        return [SELECT COUNT() FROM Site_Visit__Share WHERE ParentId = :visitId AND UserOrGroupId = :userId
                AND RowCause = :GreSharingService.CAUSE];
    }

    @isTest
    static void newLeadsAndVisitsAreSharedWithTheProjectsGre() {
        settings();
        Id gre = gres()[0].Id;
        Project__c p = new Project__c(Name = 'Shared Project', GRE__c = gre);
        insert p;
        Lead l = new Lead(LastName = 'Share Lead', Company = 'N/A', Primary_Phone_No__c = TestLeadData.mobile(),
                          Project__c = p.Id, LeadSource = 'Website');
        insert l;
        Site_Visit__c v = new Site_Visit__c(Lead__c = l.Id, Project__c = p.Id, Status__c = 'Scheduled',
                                            Scheduled_Date_Time__c = System.now().addMinutes(30));
        Test.startTest();
        insert v;
        Test.stopTest();
        System.assertEquals(1, leadShares(l.Id, gre), 'lead shared with the GRE');
        System.assertEquals(1, visitShares(v.Id, gre), 'visit shared with the GRE');
    }

    @isTest
    static void projectWithoutGreSharesNothing() {
        settings();
        Project__c p = new Project__c(Name = 'No GRE Project');
        insert p;
        Lead l = new Lead(LastName = 'Plain Lead', Company = 'N/A', Primary_Phone_No__c = TestLeadData.mobile(),
                          Project__c = p.Id, LeadSource = 'Website');
        insert l;
        System.assertEquals(0, [SELECT COUNT() FROM LeadShare WHERE LeadId = :l.Id AND RowCause = :GreSharingService.CAUSE]);
    }

    @isTest
    static void changingTheProjectsGreMovesTheShares() {
        settings();
        List<User> g = gres();
        Project__c p = new Project__c(Name = 'Moving Project', GRE__c = g[0].Id);
        insert p;
        Lead l = new Lead(LastName = 'Moving Lead', Company = 'N/A', Primary_Phone_No__c = TestLeadData.mobile(),
                          Project__c = p.Id, LeadSource = 'Website');
        insert l;
        Site_Visit__c v = new Site_Visit__c(Lead__c = l.Id, Project__c = p.Id, Status__c = 'Scheduled',
                                            Scheduled_Date_Time__c = System.now().addMinutes(30));
        insert v;
        System.assertEquals(1, leadShares(l.Id, g[0].Id));

        Test.startTest();
        p.GRE__c = g[1].Id;
        update p;                 // queueable recalculation
        Test.stopTest();

        System.assertEquals(0, leadShares(l.Id, g[0].Id), 'old GRE removed');
        System.assertEquals(0, visitShares(v.Id, g[0].Id), 'old GRE removed');
        System.assertEquals(1, leadShares(l.Id, g[1].Id), 'new GRE shared');
        System.assertEquals(1, visitShares(v.Id, g[1].Id), 'new GRE shared');
    }

    @isTest
    static void ownerChangeKeepsTheGresAccess() {
        settings();
        Id gre = gres()[0].Id;
        Project__c p = new Project__c(Name = 'Owner Change Project', GRE__c = gre);
        insert p;
        Lead l = new Lead(LastName = 'Owner Lead', Company = 'N/A', Primary_Phone_No__c = TestLeadData.mobile(),
                          Project__c = p.Id, LeadSource = 'Website');
        insert l;
        Id manager = [SELECT Id FROM User WHERE LastName LIKE 'ShrMgr%' LIMIT 1].Id;
        Test.startTest();
        update new Lead(Id = l.Id, OwnerId = manager);   // Salesforce drops Manual shares on owner change
        Test.stopTest();
        System.assertEquals(1, leadShares(l.Id, gre), 're-shared after the owner change');
    }
}