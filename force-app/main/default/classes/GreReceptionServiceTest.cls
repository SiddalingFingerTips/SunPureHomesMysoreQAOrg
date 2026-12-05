/**
 * Tests for GreReceptionService (GRE Reception Console) and the GRE parts of SiteVisitCheckInService
 * and RoundRobinService. The running user is the GRE of "GRE Project A" (GRE permission simulated
 * with SiteVisitCheckInService.greOverride).
 */
@isTest
private class GreReceptionServiceTest {

    @testSetup
    static void setup() {
        List<User> coordinators = RoundRobinTestData.users(1, 'GreCoord');
        List<User> managers = RoundRobinTestData.users(2, 'GreMgr');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id });
        RoundRobinTestData.pool(RoundRobinService.SALES_MANAGER, new List<Id>{ managers[0].Id, managers[1].Id });
        insert new List<Project__c>{
            new Project__c(Name = 'GRE Project A', GRE__c = UserInfo.getUserId()),
            new Project__c(Name = 'GRE Project B')
        };
    }

    private static void settings() {
        SiteVisitNotificationService.settingOverride = new Site_Visit_Setting__mdt(
            Active__c = true, Send_Email__c = false, Completed_Status__c = 'Completed',
            Rescheduled_Status__c = 'Rescheduled', New_Visit_Status__c = 'Scheduled',
            Open_Visit_Statuses__c = 'Scheduled,Rescheduled', First_Visit_Type__c = 'First Visit',
            Revisit_Type__c = 'Revisit', Scan_Repeat_Seconds__c = 0, QR_Pass_Template__c = 'SV_QR_Pass',
            Check_Out_Alert_Minutes__c = 120);
        SiteVisitCheckInService.greOverride = true;
        GreReceptionService.adminOverride = false;   // the running (admin) user may hold GRE_Console_Admin
    }

    private static Id projectA() { return [SELECT Id FROM Project__c WHERE Name = 'GRE Project A'].Id; }
    private static Id projectB() { return [SELECT Id FROM Project__c WHERE Name = 'GRE Project B'].Id; }

    private static List<User> managers() {
        return [SELECT Id, Name FROM User WHERE LastName LIKE 'GreMgr%' ORDER BY LastName];
    }

    private static Lead newLead(Id projectId, String mobile) {
        Lead l = new Lead(LastName = 'Existing Customer', Company = 'N/A', Primary_Phone_No__c = mobile,
                          Project__c = projectId, LeadSource = 'Website');
        insert l;
        return [SELECT Id, Lead_Id__c, OwnerId FROM Lead WHERE Id = :l.Id];
    }

    private static Site_Visit__c scheduledVisit(Id leadId, Id projectId) {
        Site_Visit__c v = new Site_Visit__c(Lead__c = leadId, Project__c = projectId, Status__c = 'Scheduled',
                                            Scheduled_Date_Time__c = System.now().addMinutes(30));
        insert v;
        return v;
    }

    private static GreReceptionService.WalkInRequest walkIn(String mobile, String assignment, Id managerId) {
        GreReceptionService.WalkInRequest r = new GreReceptionService.WalkInRequest();
        r.customerName = 'Vikram Singh';
        r.mobile = mobile;
        r.email = 'vikram.walkin@example.com';
        r.projectId = projectA();
        r.assignment = assignment;
        r.salesManagerId = managerId;
        r.remarks = 'Came with family';
        return r;
    }

    // ------------------------------------------------------------ Scenario 3 - walk-in
    @isTest
    static void walkInRoundRobinCreatesLeadAndCompletedVisitForTheSalesManager() {
        settings();
        String mobile = TestLeadData.mobile();
        Test.startTest();
        GreReceptionService.ActionResult r = GreReceptionService.registerWalkIn(
            walkIn('+91 ' + mobile, GreReceptionService.ASSIGN_ROUND_ROBIN, null));
        Test.stopTest();

        System.assertEquals(true, r.success, r.message);
        Set<Id> managerIds = new Map<Id, User>(managers()).keySet();
        Lead l = [SELECT OwnerId, Sales_Manager__c, Sales_Coordinator__c, LeadSource, Sales_Manager_Assignment__c,
                         Primary_Phone_No__c, Lead_Type__c FROM Lead WHERE Id = :r.leadId];
        System.assert(managerIds.contains(l.OwnerId), 'lead owner = a Sales Manager (D-5)');
        System.assertEquals(l.OwnerId, l.Sales_Manager__c);
        System.assertEquals(null, l.Sales_Coordinator__c, 'no Sales Co-ordinator on a GRE walk-in (D-20)');
        System.assertEquals('Walkin', l.LeadSource);
        System.assertEquals('Round Robin', l.Sales_Manager_Assignment__c);
        System.assertEquals(mobile, l.Primary_Phone_No__c);

        Site_Visit__c v = [SELECT Status__c, Visit_Source__c, Visit_Type__c, OwnerId, Completed_By_Scan__c,
                                  Checked_In_By__c, Customer_Check_In__c, Completed_Date_Time__c, Site_Visit_Remarks__c
                           FROM Site_Visit__c WHERE Id = :r.visitId];
        System.assertEquals('Completed', v.Status__c);
        System.assertEquals('GRE Walk-in', v.Visit_Source__c);
        System.assertEquals(l.OwnerId, v.OwnerId, 'visit credit = the same Sales Manager');
        System.assertEquals(true, v.Completed_By_Scan__c, 'checked in: outcome entered later by the SM (D-1)');
        System.assertEquals(UserInfo.getUserId(), v.Checked_In_By__c, 'GRE attribution');
        System.assertNotEquals(null, v.Customer_Check_In__c);
        System.assertEquals('Came with family', v.Site_Visit_Remarks__c);
        System.assertEquals(1, [SELECT COUNT() FROM Lead WHERE Primary_Phone_No__c = :mobile]);
    }

    @isTest
    static void walkInManualUsesTheChosenSalesManager() {
        settings();
        User chosen = managers()[1];
        Test.startTest();
        GreReceptionService.ActionResult r = GreReceptionService.registerWalkIn(
            walkIn(TestLeadData.mobile(), GreReceptionService.ASSIGN_MANUAL, chosen.Id));
        Test.stopTest();
        System.assertEquals(true, r.success, r.message);
        Lead l = [SELECT OwnerId, Sales_Manager_Assignment__c FROM Lead WHERE Id = :r.leadId];
        System.assertEquals(chosen.Id, l.OwnerId);
        System.assertEquals('Manual', l.Sales_Manager_Assignment__c);
        System.assertEquals(chosen.Id, [SELECT OwnerId FROM Site_Visit__c WHERE Id = :r.visitId].OwnerId);
        System.assertEquals(chosen.Name, r.salesManagerName);
    }

    @isTest
    static void walkInManualRefusesAUserWhoIsNotASalesManager() {
        settings();
        Id coordinator = [SELECT Id FROM User WHERE LastName LIKE 'GreCoord%' LIMIT 1].Id;
        String mobile = TestLeadData.mobile();
        GreReceptionService.ActionResult r = GreReceptionService.registerWalkIn(
            walkIn(mobile, GreReceptionService.ASSIGN_MANUAL, coordinator));
        System.assertEquals(false, r.success);
        System.assertEquals(Label.GRE_Invalid_Sales_Manager, r.message);
        System.assertEquals(0, [SELECT COUNT() FROM Lead WHERE Primary_Phone_No__c = :mobile], 'nothing saved');
    }

    @isTest
    static void walkInForAnExistingCustomerIsRefused() {
        settings();
        String mine = TestLeadData.mobile();
        String other = TestLeadData.mobile();
        Lead inMyProject = newLead(projectA(), mine);
        newLead(projectB(), other);

        GreReceptionService.ActionResult r1 = GreReceptionService.registerWalkIn(
            walkIn(mine, GreReceptionService.ASSIGN_ROUND_ROBIN, null));
        System.assertEquals('ALREADY_REGISTERED', r1.stage);
        System.assert(r1.message.contains(inMyProject.Lead_Id__c), r1.message);

        GreReceptionService.WalkInRequest req = walkIn(other, GreReceptionService.ASSIGN_ROUND_ROBIN, null);
        req.email = null;
        GreReceptionService.ActionResult r2 = GreReceptionService.registerWalkIn(req);
        System.assertEquals('OTHER_PROJECT', r2.stage, 'D-17');
        System.assertEquals(Label.GRE_Exists_Other_Project, r2.message);
        System.assertEquals(1, [SELECT COUNT() FROM Lead WHERE Primary_Phone_No__c = :mine]);
        System.assertEquals(1, [SELECT COUNT() FROM Lead WHERE Primary_Phone_No__c = :other]);
    }

    @isTest
    static void walkInValidatesInput() {
        settings();
        GreReceptionService.WalkInRequest bad = walkIn('12345', GreReceptionService.ASSIGN_ROUND_ROBIN, null);
        System.assertEquals(Label.GRE_Mobile_Invalid, GreReceptionService.registerWalkIn(bad).message);
        GreReceptionService.WalkInRequest noName = walkIn(TestLeadData.mobile(), GreReceptionService.ASSIGN_ROUND_ROBIN, null);
        noName.customerName = '  ';
        System.assertEquals(Label.GRE_Name_Required, GreReceptionService.registerWalkIn(noName).message);
        GreReceptionService.WalkInRequest otherProject = walkIn(TestLeadData.mobile(), GreReceptionService.ASSIGN_ROUND_ROBIN, null);
        otherProject.projectId = projectB();
        System.assertEquals(Label.GRE_Not_Your_Project, GreReceptionService.registerWalkIn(otherProject).message);
        System.assertEquals(null, GreReceptionService.tenDigitMobile('5123456789'), 'not an Indian mobile');
        System.assertEquals('9876543210', GreReceptionService.tenDigitMobile('+91 98765-43210'));
    }

    @isTest
    static void walkInWithoutSalesManagerPoolSavesNothing() {
        settings();
        delete [SELECT Id FROM Round_Robin__c WHERE User_Type__c = :RoundRobinService.SALES_MANAGER];
        String mobile = TestLeadData.mobile();
        GreReceptionService.ActionResult r = GreReceptionService.registerWalkIn(
            walkIn(mobile, GreReceptionService.ASSIGN_ROUND_ROBIN, null));
        System.assertEquals(false, r.success);
        System.assertEquals(Label.GRE_No_Sales_Manager, r.message);
        System.assertEquals(0, [SELECT COUNT() FROM Lead WHERE Primary_Phone_No__c = :mobile]);
    }

    // ------------------------------------------------------------ Scenario 2 - existing lead, no visit
    @isTest
    static void createAndCompleteVisitKeepsLeadSourceAndBlocksSameDayDuplicate() {
        settings();
        Lead l = newLead(projectA(), TestLeadData.mobile());
        Test.startTest();
        GreReceptionService.ActionResult r = GreReceptionService.createAndCompleteVisit(l.Id, projectA(), 'Walked in again');
        System.assertEquals(true, r.success, r.message);
        GreReceptionService.ActionResult again = GreReceptionService.createAndCompleteVisit(l.Id, projectA(), 'Second time');
        Test.stopTest();
        System.assertEquals('SAME_DAY', again.stage, 'D-18');
        System.assertEquals(1, [SELECT COUNT() FROM Site_Visit__c WHERE Lead__c = :l.Id]);
        Lead after = [SELECT LeadSource, OwnerId FROM Lead WHERE Id = :l.Id];
        System.assertEquals('Website', after.LeadSource, 'Lead Source unchanged (Scenario 2)');
        System.assertEquals(l.OwnerId, after.OwnerId, 'owner unchanged');
        Site_Visit__c v = [SELECT Status__c, Completed_By_Scan__c, Checked_In_By__c FROM Site_Visit__c WHERE Id = :r.visitId];
        System.assertEquals('Completed', v.Status__c);
        System.assertEquals(true, v.Completed_By_Scan__c);
        System.assertEquals(UserInfo.getUserId(), v.Checked_In_By__c);
    }

    @isTest
    static void createAndCompleteVisitRefusesWhenAVisitIsOpenOrRemarksMissing() {
        settings();
        Lead l = newLead(projectA(), TestLeadData.mobile());
        Site_Visit__c open = scheduledVisit(l.Id, projectA());
        GreReceptionService.ActionResult r = GreReceptionService.createAndCompleteVisit(l.Id, projectA(), 'x');
        System.assertEquals('OPEN_VISIT', r.stage, r.message);
        System.assertEquals(Label.GRE_Remarks_Required,
            GreReceptionService.createAndCompleteVisit(l.Id, projectA(), ' ').message);
        Lead notMine = newLead(projectB(), TestLeadData.mobile());
        System.assertEquals(Label.GRE_Not_Found,
            GreReceptionService.createAndCompleteVisit(notMine.Id, projectA(), 'x').message);
    }

    // ------------------------------------------------------------ Scenario 1 - scheduled visit
    @isTest
    static void manualCheckInCompletesTheScheduledVisitOnce() {
        settings();
        Lead l = newLead(projectA(), TestLeadData.mobile());
        Site_Visit__c v = scheduledVisit(l.Id, projectA());
        Test.startTest();
        GreReceptionService.ActionResult r = GreReceptionService.manualCheckIn(v.Id, 'Arrived with spouse');
        GreReceptionService.ActionResult again = GreReceptionService.manualCheckIn(v.Id, 'Again');
        Test.stopTest();
        System.assertEquals(true, r.success, r.message);
        System.assertEquals(SiteVisitCheckInService.STAGE_ALREADY_COMPLETED, again.stage);
        Site_Visit__c after = [SELECT Status__c, Completed_By_Scan__c, Checked_In_By__c, Customer_Check_In__c,
                                      QR_Last_Scan_Id__c, Site_Visit_Remarks__c, Check_Out_Due__c
                               FROM Site_Visit__c WHERE Id = :v.Id];
        System.assertEquals('Completed', after.Status__c);
        System.assertEquals(true, after.Completed_By_Scan__c);
        System.assertEquals(UserInfo.getUserId(), after.Checked_In_By__c);
        System.assertNotEquals(null, after.Customer_Check_In__c);
        System.assertNotEquals(null, after.Check_Out_Due__c, 'outcome due for the Sales Manager');
        System.assertEquals(null, after.QR_Last_Scan_Id__c, 'manual check-in has no scan id');
        System.assert(after.Site_Visit_Remarks__c.contains('Arrived with spouse'));
        System.assertEquals(Label.GRE_Remarks_Required, GreReceptionService.manualCheckIn(v.Id, '').message);
    }

    /** Leads in one save (the Lead / Site Visit trigger chains are long - bulk keeps tests within limits). */
    private static List<Lead> newLeads(List<Id> projectIds) {
        List<Lead> leads = new List<Lead>();
        for (Integer i = 0; i < projectIds.size(); i++) {
            leads.add(new Lead(LastName = 'Bulk Customer ' + TestLeadData.letters(i), Company = 'N/A',
                               Primary_Phone_No__c = TestLeadData.mobile(), Project__c = projectIds[i], LeadSource = 'Website'));
        }
        insert leads;
        return [SELECT Id, Lead_Id__c, OwnerId, Primary_Phone_No__c, Project__c FROM Lead WHERE Id IN :leads ORDER BY LastName];
    }

    private static List<Site_Visit__c> scheduledVisits(List<Lead> leads) {
        List<Site_Visit__c> visits = new List<Site_Visit__c>();
        for (Lead l : leads) {
            visits.add(new Site_Visit__c(Lead__c = l.Id, Project__c = l.Project__c, Status__c = 'Scheduled',
                                         Scheduled_Date_Time__c = System.now().addMinutes(30)));
        }
        insert visits;
        return visits;
    }

    @isTest
    static void greCanScanOnlyVisitsOfTheirProjects() {
        settings();
        List<Lead> leads = newLeads(new List<Id>{ projectA(), projectB() });   // [0] mine, [1] other project
        Test.startTest();
        Integer before = QrCodeService.issuedTokens.size();
        List<Site_Visit__c> visits = scheduledVisits(leads);
        String code = QrCodeService.issuedTokens[before];
        String otherCode = QrCodeService.issuedTokens[before + 1];
        Site_Visit__c v = visits[0];
        Site_Visit__c otherVisit = visits[1];
        GreReceptionService.ActionResult r = GreReceptionService.scan(code, 'gre-scan-1');
        GreReceptionService.ActionResult refused = GreReceptionService.scan(otherCode, 'gre-scan-2');
        Test.stopTest();
        System.assertEquals(true, r.success, r.message);
        System.assertEquals(UserInfo.getUserId(), [SELECT Checked_In_By__c FROM Site_Visit__c WHERE Id = :v.Id].Checked_In_By__c);
        System.assertEquals(false, refused.success);
        System.assertEquals(Label.SV_Scan_Not_Assigned, refused.message);
        System.assertEquals('Scheduled', [SELECT Status__c FROM Site_Visit__c WHERE Id = :otherVisit.Id].Status__c);
    }

    // ------------------------------------------------------------ Read
    @isTest
    static void searchByMobileAndLeadIdIsLimitedToTheGresProjects() {
        settings();
        Id a = projectA();
        List<Lead> leads = newLeads(new List<Id>{ a, a, projectB() });   // [0] with visit, [1] no visit, [2] other project
        String mobile = leads[0].Primary_Phone_No__c;
        Lead noVisit = leads[1];
        String otherMobile = leads[2].Primary_Phone_No__c;
        Test.startTest();
        scheduledVisits(new List<Lead>{ leads[0] });

        GreReceptionService.SearchResult byPhone = GreReceptionService.search('+91 ' + mobile, projectA());
        System.assertEquals(1, byPhone.customers.size());
        System.assertEquals(GreReceptionService.ACTION_CHECK_IN, byPhone.customers[0].action);
        System.assertNotEquals(null, byPhone.customers[0].openVisit);

        GreReceptionService.SearchResult byId = GreReceptionService.search(noVisit.Lead_Id__c, projectA());
        System.assertEquals(1, byId.customers.size());
        System.assertEquals(GreReceptionService.ACTION_CREATE, byId.customers[0].action);
        System.assertEquals('First Visit', byId.customers[0].suggestedVisitType);

        GreReceptionService.SearchResult elsewhere = GreReceptionService.search(otherMobile, projectA());
        System.assertEquals(0, elsewhere.customers.size());
        System.assertEquals(Label.GRE_Exists_Other_Project, elsewhere.message, 'D-17');

        System.assertEquals(0, GreReceptionService.search('9000000000', projectA()).customers.size());
        Test.stopTest();
    }

    @isTest
    static void todayListCountsFiltersAndContext() {
        settings();
        Lead a = newLeads(new List<Id>{ projectA() })[0];
        scheduledVisits(new List<Lead>{ a });
        Test.startTest();
        GreReceptionService.ActionResult walk = GreReceptionService.registerWalkIn(
            walkIn(TestLeadData.mobile(), GreReceptionService.ASSIGN_ROUND_ROBIN, null));
        Test.stopTest();
        System.assertEquals(true, walk.success, walk.message);

        GreReceptionService.TodayPage all = GreReceptionService.getTodayVisits(projectA(), 'ALL', 'customer', 'desc', 1, 10);
        System.assertEquals(2, all.counts.today);
        System.assertEquals(1, all.counts.awaiting);
        System.assertEquals(1, all.counts.completed);
        System.assertEquals(1, all.counts.walkIns);
        System.assertEquals(1, all.counts.scheduled, 'filter pill count');
        System.assertEquals(0, all.counts.rescheduled);
        System.assertEquals(2, all.rows.size());
        System.assertEquals(1, GreReceptionService.getTodayVisits(projectA(), 'WALKIN', null, null, 1, 10).total);
        System.assertEquals(1, GreReceptionService.getTodayVisits(projectA(), 'SCHEDULED', 'status', 'asc', 1, 10).total);
        System.assertEquals(1, GreReceptionService.getTodayVisits(projectA(), 'ALL', 'scheduled', 'asc', 2, 1).rows.size());

        GreReceptionService.Context c = GreReceptionService.getContext();
        System.assertEquals(1, c.projects.size(), 'only the GRE project');
        System.assertEquals(2, c.projects[0].todayCount);
        System.assertEquals(1, c.projects[0].awaitingCount);
        System.assertEquals(2, GreReceptionService.getSalesManagers().size());
    }

    @isTest
    static void nonGreAndForeignProjectAreRefused() {
        settings();
        SiteVisitCheckInService.greOverride = false;
        try {
            GreReceptionService.getContext();
            System.assert(false, 'non-GRE must be refused');
        } catch (AuraHandledException e) {
            System.assertEquals(Label.GRE_Not_GRE, e.getMessage());
        }
        SiteVisitCheckInService.greOverride = true;
        try {
            GreReceptionService.getTodayVisits(projectB(), 'ALL', null, null, 1, 10);
            System.assert(false, 'foreign project must be refused');
        } catch (AuraHandledException e) {
            System.assertEquals(Label.GRE_Not_Your_Project, e.getMessage());
        }
    }

    // ------------------------------------------------------------ Phase 7 additions
    /** A real GRE: GRE Profile (no View All) + permission set GRE_Reception_Console, GRE of project A. */
    private static User realGre() {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'GRE Profile' LIMIT 1];
        PermissionSet ps = [SELECT Id FROM PermissionSet WHERE Name = 'GRE_Reception_Console' LIMIT 1];
        String unique = String.valueOf(Crypto.getRandomInteger()).replace('-', '');
        User u = new User(LastName = 'Real GRE', Alias = 'realgre', Email = 'realgre@gre.test',
            Username = 'realgre.' + unique + '@gre.test', ProfileId = p.Id, TimeZoneSidKey = 'Asia/Kolkata',
            LocaleSidKey = 'en_IN', EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US');
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert u;
            insert new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.Id);
        }
        update new Project__c(Id = projectA(), GRE__c = u.Id);
        return u;
    }

    @isTest
    static void realGreUserRunsTheWholeFlowWithOnlyTheirProjectsAccess() {
        settings();
        SiteVisitCheckInService.greOverride = null;   // the real Custom Permission decides
        User gre = realGre();
        List<Lead> leads = newLeads(new List<Id>{ projectA(), projectB() });   // owned by the Sales Co-ordinator
        Site_Visit__c v = scheduledVisits(new List<Lead>{ leads[0] })[0];
        GreReceptionService.ActionResult walk;

        System.runAs(gre) {
            Test.startTest();
            GreReceptionService.Context c = GreReceptionService.getContext();
            System.assertEquals(1, c.projects.size(), 'only the mapped project');
            System.assertEquals(1, GreReceptionService.search(leads[0].Primary_Phone_No__c, projectA()).customers.size());
            System.assertEquals(Label.GRE_Exists_Other_Project,
                GreReceptionService.search(leads[1].Primary_Phone_No__c, projectA()).message, 'other project not visible');
            GreReceptionService.ActionResult checkIn = GreReceptionService.manualCheckIn(v.Id, 'Arrived');
            System.assertEquals(true, checkIn.success, checkIn.message);
            walk = GreReceptionService.registerWalkIn(
                walkIn(TestLeadData.mobile(), GreReceptionService.ASSIGN_ROUND_ROBIN, null));
            System.assertEquals(true, walk.success, walk.message);
            Test.stopTest();
            // record access through GreSharingService (no View All on the GRE profile)
            System.assertEquals(1, [SELECT COUNT() FROM Lead WHERE Id = :leads[0].Id], 'own project lead visible');
            System.assertEquals(0, [SELECT COUNT() FROM Lead WHERE Id = :leads[1].Id], 'other project lead hidden');
            System.assertEquals(1, [SELECT COUNT() FROM Site_Visit__c WHERE Id = :walk.visitId], 'walk-in visit visible');
        }
        Site_Visit__c walkVisit = [SELECT OwnerId, Opportunity__c, Status__c, Checked_In_By__c FROM Site_Visit__c WHERE Id = :walk.visitId];
        System.assertNotEquals(null, walkVisit.Opportunity__c, 'first visit created the Opportunity for the Sales Manager');
        System.assertEquals(gre.Id, walkVisit.Checked_In_By__c);
        Lead walkLead = [SELECT CreatedById, OwnerId FROM Lead WHERE Id = :walk.leadId];
        System.assertEquals(gre.Id, walkLead.CreatedById, 'GRE attribution');
        System.assertNotEquals(gre.Id, walkLead.OwnerId, 'credit stays with the Sales Manager');
    }

    /** Incident 02-12-2026: LeadTrigger lost its GRE sharing line -> walk-in failed in LeadOpportunityService.prefill. */
    @isTest
    static void realGreWalkInWorksEvenWithoutTheLeadTriggerShare() {
        settings();
        SiteVisitCheckInService.greOverride = null;
        User gre = realGre();
        GreSharingService.leadSyncOff = true;   // as if LeadTrigger had no GRE sharing line
        GreReceptionService.ActionResult walk;
        System.runAs(gre) {
            Test.startTest();
            walk = GreReceptionService.registerWalkIn(
                walkIn(TestLeadData.mobile(), GreReceptionService.ASSIGN_ROUND_ROBIN, null));
            Test.stopTest();
            System.assertEquals(true, walk.success, walk.message);
            System.assertEquals(1, [SELECT COUNT() FROM Lead WHERE Id = :walk.leadId], 'GRE can read the walk-in lead');
        }
        System.assertNotEquals(null, [SELECT Opportunity__c FROM Site_Visit__c WHERE Id = :walk.visitId].Opportunity__c,
            'Opportunity created for the Sales Manager');
    }

    @isTest
    static void greCannotChangeTheLeadSource() {
        settings();
        SiteVisitCheckInService.greOverride = null;
        User gre = realGre();
        Lead l = newLeads(new List<Id>{ projectA() })[0];
        System.runAs(gre) {
            Boolean blocked = false;
            try {
                update new Lead(Id = l.Id, LeadSource = 'Walkin');
            } catch (DmlException e) {
                // Q-18 (credit work): the general Lead Source guard refuses it first; the GRE rule stays as a second lock
                blocked = e.getMessage().contains('cannot be changed by a GRE')
                    || e.getMessage().contains(Label.Lead_Source_Change_Not_Allowed);
            }
            System.assert(blocked, 'GRE_Cannot_Change_Lead_Source (D-8)');
        }
        System.assertEquals('Website', [SELECT LeadSource FROM Lead WHERE Id = :l.Id].LeadSource);
        SalesCreditService.leadSourceOverride = true;   // an administrator with Lead_Source_Correction
        update new Lead(Id = l.Id, LeadSource = 'Walkin');   // other users are not affected
        System.assertEquals('Walkin', [SELECT LeadSource FROM Lead WHERE Id = :l.Id].LeadSource);
    }

    @isTest
    static void inactiveSalesManagerCannotBeChosen() {
        settings();
        User off = managers()[1];
        List<Round_Robin_Member__c> members = [SELECT Id, Active__c FROM Round_Robin_Member__c WHERE User__c = :off.Id];
        for (Round_Robin_Member__c m : members) m.Active__c = false;
        update members;
        String mobile = TestLeadData.mobile();
        GreReceptionService.ActionResult r = GreReceptionService.registerWalkIn(
            walkIn(mobile, GreReceptionService.ASSIGN_MANUAL, off.Id));
        System.assertEquals(Label.GRE_Invalid_Sales_Manager, r.message);
        System.assertEquals(0, [SELECT COUNT() FROM Lead WHERE Primary_Phone_No__c = :mobile]);
        System.assertEquals(1, GreReceptionService.getSalesManagers().size(), 'inactive member not offered');
    }

    @isTest
    static void revisitIsSuggestedAfterAnEarlierCompletedVisit() {
        settings();
        Lead l = newLeads(new List<Id>{ projectA() })[0];
        Datetime yesterday = System.now().addDays(-1);
        insert new Site_Visit__c(Lead__c = l.Id, Project__c = projectA(), Status__c = 'Completed',
            Visit_Source__c = 'GRE Walk-in', Scheduled_Date_Time__c = yesterday, Completed_Date_Time__c = yesterday);
        Test.startTest();
        GreReceptionService.SearchResult res = GreReceptionService.search(l.Lead_Id__c, projectA());
        System.assertEquals(1, res.customers.size());
        System.assertEquals('Revisit', res.customers[0].suggestedVisitType);
        System.assertEquals(1, res.customers[0].completedVisits, 'visit count');
        System.assertEquals(GreReceptionService.ACTION_CREATE, res.customers[0].action, 'genuine re-visit allowed');
        GreReceptionService.ActionResult r = GreReceptionService.createAndCompleteVisit(l.Id, projectA(), 'Came back');
        Test.stopTest();
        System.assertEquals(true, r.success, r.message);
        System.assertEquals('Revisit', [SELECT Visit_Type__c FROM Site_Visit__c WHERE Id = :r.visitId].Visit_Type__c);
    }

    @isTest
    static void consoleAdminSeesAllActiveProjectsWithoutTheGreLock() {
        settings();
        SiteVisitCheckInService.greOverride = false;      // not a GRE
        GreReceptionService.adminOverride = true;         // console admin
        update new List<Project__c>{
            new Project__c(Id = projectA(), Status__c = 'Active'),
            new Project__c(Id = projectB(), Status__c = 'Active') };
        List<Lead> leads = newLeads(new List<Id>{ projectB() });   // a project without the running user as GRE
        Test.startTest();
        GreReceptionService.Context c = GreReceptionService.getContext();
        System.assertEquals('Admin', c.role);
        System.assert(c.projects.size() >= 2, 'all active projects');
        System.assertEquals(1, GreReceptionService.search(leads[0].Primary_Phone_No__c, projectB()).customers.size(),
            'admin finds leads of any active project');
        GreReceptionService.WalkInRequest req = walkIn(TestLeadData.mobile(), GreReceptionService.ASSIGN_ROUND_ROBIN, null);
        req.projectId = projectB();
        GreReceptionService.ActionResult r = GreReceptionService.registerWalkIn(req);
        Test.stopTest();
        System.assertEquals(true, r.success, r.message);
        SalesCreditService.leadSourceOverride = true;   // Q-18: admins change an existing Lead Source with Lead_Source_Correction
        update new Lead(Id = leads[0].Id, LeadSource = 'Walkin');   // GRE Lead Source lock does not apply to admins
        System.assertEquals('Walkin', [SELECT LeadSource FROM Lead WHERE Id = :leads[0].Id].LeadSource);

        GreReceptionService.adminOverride = false;
        try {
            GreReceptionService.getContext();
            System.assert(false, 'neither GRE nor admin');
        } catch (AuraHandledException e) {
            System.assertEquals(Label.GRE_Not_GRE, e.getMessage());
        }
    }

    @isTest
    static void normalLeadsStillGoToTheSalesCoordinator() {
        settings();
        Lead l = newLead(projectA(), TestLeadData.mobile());
        Id coordinator = [SELECT Id FROM User WHERE LastName LIKE 'GreCoord%' LIMIT 1].Id;
        Lead after = [SELECT OwnerId, Sales_Coordinator__c FROM Lead WHERE Id = :l.Id];
        System.assertEquals(coordinator, after.OwnerId, 'keepPresetOwner off: existing rotation unchanged');
        System.assertEquals(coordinator, after.Sales_Coordinator__c);
    }
}