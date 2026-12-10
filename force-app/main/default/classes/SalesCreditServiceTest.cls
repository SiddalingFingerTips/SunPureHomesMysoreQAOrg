/**
 * Tests for SalesCreditService (docs/Credit_Management/02_Implementation_Plan.md, section 10).
 * Real users: two Sales Co-ordinators (Sunpure Profile + Sales_Coordinator_Permission_Set) and a
 * Sales Manager (Sales Manager Sunpure Profile + Sales_Manager_Permission_Set). Assertions check
 * the credited user Ids, roles, Completed By and the audit log.
 */
@isTest
private class SalesCreditServiceTest {

    @testSetup
    static void setup() {
        Profile scProfile = [SELECT Id FROM Profile WHERE Name = 'Sunpure Profile' LIMIT 1];
        Profile smProfile = [SELECT Id FROM Profile WHERE Name = 'Sales Manager Sunpure Profile' LIMIT 1];
        Map<String, Id> ps = new Map<String, Id>();
        for (PermissionSet p : [SELECT Id, Name FROM PermissionSet WHERE Name IN
                                ('Sales_Coordinator_Permission_Set', 'Sales_Manager_Permission_Set')]) {
            ps.put(p.Name, p.Id);
        }
        String unique = String.valueOf(Crypto.getRandomInteger()).replace('-', '');
        List<User> users = new List<User>{
            user('Coord One', 'crdone', scProfile.Id, unique),
            user('Coord Two', 'crdtwo', scProfile.Id, unique),
            user('Manager One', 'mgrone', smProfile.Id, unique)
        };
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert users;
            insert new List<PermissionSetAssignment>{
                new PermissionSetAssignment(AssigneeId = users[0].Id, PermissionSetId = ps.get('Sales_Coordinator_Permission_Set')),
                new PermissionSetAssignment(AssigneeId = users[1].Id, PermissionSetId = ps.get('Sales_Coordinator_Permission_Set')),
                new PermissionSetAssignment(AssigneeId = users[2].Id, PermissionSetId = ps.get('Sales_Manager_Permission_Set'))
            };
        }
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ users[0].Id });
        RoundRobinTestData.pool(RoundRobinService.SALES_MANAGER, new List<Id>{ users[2].Id });
        insert new Project__c(Name = 'Credit Project', GRE__c = UserInfo.getUserId());
    }

    private static User user(String lastName, String alias, Id profileId, String unique) {
        return new User(LastName = lastName, Alias = alias, Email = alias + '@credit.test',
            Username = alias + '.' + unique + '@credit.test', ProfileId = profileId, TimeZoneSidKey = 'Asia/Kolkata',
            LocaleSidKey = 'en_IN', EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US');
    }

    private static void settings() {
        SiteVisitNotificationService.settingOverride = new Site_Visit_Setting__mdt(
            Active__c = true, Send_Email__c = false, Completed_Status__c = 'Completed',
            Rescheduled_Status__c = 'Rescheduled', New_Visit_Status__c = 'Scheduled',
            Open_Visit_Statuses__c = 'Scheduled,Rescheduled', First_Visit_Type__c = 'First Visit',
            Revisit_Type__c = 'Revisit', Scan_Repeat_Seconds__c = 0, QR_Pass_Template__c = 'SV_QR_Pass',
            Check_Out_Alert_Minutes__c = 120, First_Visit_Blocked_Profiles__c = 'Sales Manager Sunpure Profile',
            Source_Coordinator__c = 'Scheduled by Co-ordinator',
            Source_By_User__c = 'PermissionSet:GRE_Reception_Console=GRE Walk-in\n'
                + 'PermissionSet:Sales_Coordinator_Permission_Set=Scheduled by Co-ordinator\n'
                + 'PermissionSet:Sales_Manager_Permission_Set=Sales Manager\n'
                + 'Profile:Sales Manager Sunpure Profile=Sales Manager');
        SiteVisitCheckInService.greOverride = true;
        GreReceptionService.adminOverride = false;
        SalesCreditService.correctionOverride = false;
        SalesCreditService.leadSourceOverride = false;
    }

    private static User coordOne() { return [SELECT Id FROM User WHERE Alias = 'crdone' LIMIT 1]; }
    private static User coordTwo() { return [SELECT Id FROM User WHERE Alias = 'crdtwo' LIMIT 1]; }
    private static User manager()  { return [SELECT Id FROM User WHERE Alias = 'mgrone' LIMIT 1]; }
    private static Id project() { return [SELECT Id FROM Project__c WHERE Name = 'Credit Project'].Id; }

    private static Lead lead(String source, String mobile) {
        return new Lead(LastName = 'Credit Customer', Company = 'N/A', Primary_Phone_No__c = mobile,
                        Project__c = project(), LeadSource = source);
    }

    private static Lead reload(Id leadId) {
        return [SELECT Id, OwnerId, Sales_Coordinator__c, Sales_Manager__c, LeadSource, Is_Duplicate__c,
                       Lead_Credit_To__c, Lead_Credit_Role__c, Lead_Credit_Reason__c FROM Lead WHERE Id = :leadId];
    }

    private static List<Site_Visit__c> visitsOf(Id leadId) {
        return [SELECT Id, Status__c, OwnerId, Credit_To__c, Credit_Role__c, Credit_Reason__c, Completed_By__c,
                       Visit_Source__c, Visit_Type__c FROM Site_Visit__c WHERE Lead__c = :leadId ORDER BY CreatedDate, Id];
    }

    private static Integer logs(Id recordId, String code) {
        return [SELECT COUNT() FROM Integration_Log__c WHERE Record_Id__c = :recordId AND Status_Code__c = :code];
    }

    /** Coordinator Two works on Coordinator One's lead (in the org through sharing / the coordinators' visibility). */
    private static void shareWithCoordTwo(Id leadId) {
        insert new LeadShare(LeadId = leadId, UserOrGroupId = coordTwo().Id, LeadAccessLevel = 'Edit');
    }

    private static Site_Visit__c scheduled(Id leadId) {
        return new Site_Visit__c(Lead__c = leadId, Project__c = project(), Status__c = 'Scheduled',
                                 Scheduled_Date_Time__c = System.now().addDays(1));
    }

    // ------------------------------------------------------------------ Lead credit (C-3)
    @isTest
    static void normalLeadIsCreditedToTheRoundRobinCoordinatorAndLogged() {
        settings();
        Lead l = lead('Website', TestLeadData.mobile());
        Test.startTest();
        insert l;
        Test.stopTest();
        Lead saved = reload(l.Id);
        System.assertEquals(coordOne().Id, saved.Lead_Credit_To__c);
        System.assertEquals(SalesCreditService.ROLE_SC, saved.Lead_Credit_Role__c);
        System.assertEquals(1, logs(l.Id, SalesCreditService.LOG_ASSIGNED), 'initial assignment logged');
    }

    @isTest
    static void agentFromAssignToGetsTheCreditAfterTheOwnerFlow() {
        settings();
        Lead l = lead('WhatsApp', TestLeadData.mobile());
        l.Assign_To__c = coordTwo().Id;
        Test.startTest();
        insert l;
        Test.stopTest();
        Lead saved = reload(l.Id);
        System.assertEquals(coordTwo().Id, saved.Lead_Credit_To__c, 'credit = agent (final coordinator), not the round robin pick');
        System.assertEquals(coordTwo().Id, saved.OwnerId, 'Assign_Owner_to_lead applied the agent');
    }

    @isTest
    static void unassignedLeadIsCreditedOnceAtItsFirstCoordinator() {
        settings();
        update [SELECT Id, Active__c FROM Round_Robin_Member__c WHERE User__c = :coordOne().Id];   // keep member
        Lead l = lead('Website', TestLeadData.mobile());
        l.OwnerId = UserInfo.getUserId();
        insert l;
        // simulate a lead that could not be assigned (queue / non-coordinator owner)
        SalesCreditService.internal = true;
        update new Lead(Id = l.Id, Lead_Credit_To__c = null, Lead_Credit_Role__c = SalesCreditService.ROLE_NONE);
        SalesCreditService.internal = false;

        Test.startTest();
        update new Lead(Id = l.Id, OwnerId = coordTwo().Id);
        update new Lead(Id = l.Id, OwnerId = coordOne().Id);
        Test.stopTest();
        Lead saved = reload(l.Id);
        System.assertEquals(coordTwo().Id, saved.Lead_Credit_To__c, 'filled once with the first coordinator');
        System.assertEquals(coordOne().Id, saved.OwnerId, 'later reassignment does not move the credit');
    }

    @isTest
    static void duplicateLeadGetsNoCredit() {
        settings();
        String mobile = TestLeadData.mobile();
        insert lead('Website', mobile);
        Lead dup = lead('Facebook', mobile);
        Test.startTest();
        insert dup;
        Lead saved = reload(dup.Id);
        Test.stopTest();
        System.assertEquals(true, saved.Is_Duplicate__c);
        System.assertEquals(null, saved.Lead_Credit_To__c);
        System.assertEquals(null, saved.Lead_Credit_Role__c);
    }

    @isTest
    static void bulkLeadsAreEachCreditedWithOneLog() {
        settings();
        List<Lead> leads = new List<Lead>();
        for (Integer i = 0; i < 50; i++) {
            Lead l = lead('Website', TestLeadData.mobile());
            l.LastName = 'Bulk Customer ' + TestLeadData.letters(i);
            leads.add(l);
        }
        Test.startTest();
        insert leads;
        Test.stopTest();
        System.assertEquals(50, [SELECT COUNT() FROM Lead WHERE Id IN :leads AND Lead_Credit_To__c = :coordOne().Id]);
        System.assertEquals(50, [SELECT COUNT() FROM Integration_Log__c WHERE Record_Id__c IN :new Map<Id, Lead>(leads).keySet()]);
    }

    // ------------------------------------------------------------------ SM on-site walk-in (C-1, Q-4, Q-12)
    @isTest
    static void salesManagerOnSiteWalkInOwnsAndIsCreditedWithACompletedFirstVisit() {
        settings();
        User sm = manager();
        Lead l = lead('Walkin', TestLeadData.mobile());
        l.Customer_On_Site__c = true;
        Test.startTest();
        System.runAs(sm) { insert l; }
        Test.stopTest();
        Lead saved = reload(l.Id);
        System.assertEquals(sm.Id, saved.OwnerId);
        System.assertEquals(sm.Id, saved.Sales_Manager__c);
        System.assertEquals(null, saved.Sales_Coordinator__c, 'Q-4: no Sales Co-ordinator');
        System.assertEquals(sm.Id, saved.Lead_Credit_To__c);
        System.assertEquals(SalesCreditService.ROLE_SM, saved.Lead_Credit_Role__c);
        List<Site_Visit__c> visits = visitsOf(l.Id);
        System.assertEquals(1, visits.size(), 'one system first visit');
        System.assertEquals('Completed', visits[0].Status__c);
        System.assertEquals(sm.Id, visits[0].Credit_To__c);
        System.assertEquals(SalesCreditService.ROLE_SM, visits[0].Credit_Role__c);
        System.assertEquals(sm.Id, visits[0].Completed_By__c);
        System.assertEquals(sm.Id, visits[0].OwnerId);
    }

    @isTest
    static void onSiteWalkInWithoutProjectIsRefused() {
        settings();
        Lead l = lead('Walkin', TestLeadData.mobile());
        l.Customer_On_Site__c = true;
        l.Project__c = null;
        Boolean refused = false;
        System.runAs(manager()) {
            try { insert l; } catch (DmlException e) { refused = e.getMessage().contains(Label.Credit_OnSite_Project_Required); }
        }
        System.assert(refused, 'project required');
    }

    @isTest
    static void walkInNotOnSiteAndReferralAreNormalLeads() {
        settings();
        Lead notOnSite = lead('Walkin', TestLeadData.mobile());
        Lead referral = lead('Calls', TestLeadData.mobile());
        referral.Lead_Sub_Source__c = 'Referral';
        referral.Customer_On_Site__c = true;   // referrals are skipped this phase
        Test.startTest();
        System.runAs(manager()) { insert new List<Lead>{ notOnSite, referral }; }
        Test.stopTest();
        for (Id leadId : new List<Id>{ notOnSite.Id, referral.Id }) {
            Lead saved = reload(leadId);
            System.assertEquals(coordOne().Id, saved.Lead_Credit_To__c);
            System.assertEquals(0, visitsOf(leadId).size(), 'no automatic visit');
        }
    }

    @isTest
    static void salesManagerCannotScheduleAFirstVisitByHandButCanScheduleARevisit() {
        settings();
        User sm = manager();
        Lead l = lead('Website', TestLeadData.mobile());
        insert l;
        Boolean refused = false;
        System.runAs(sm) {
            try { insert scheduled(l.Id); } catch (DmlException e) { refused = e.getMessage().contains(Label.SV_First_Visit_Not_Allowed); }
        }
        System.assert(refused, 'C-1: manual first visit by a Sales Manager stays blocked');

        Site_Visit__c first = scheduled(l.Id);
        insert first;   // admin
        update new Site_Visit__c(Id = first.Id, Status__c = 'Completed', Visit_Rating__c = 'Warm', Customer_Feedback__c = 'Liked it',
                                 Next_Action__c = 'Re-visit', Expected_Closure__c = 'Within 7 days');
        Test.startTest();
        Site_Visit__c revisit = scheduled(l.Id);
        System.runAs(sm) { insert revisit; }
        Test.stopTest();
        Site_Visit__c saved = [SELECT Credit_To__c, Credit_Role__c FROM Site_Visit__c WHERE Id = :revisit.Id];
        System.assertEquals(sm.Id, saved.Credit_To__c, 'Q-6: revisit credit to the scheduler');
        System.assertEquals(SalesCreditService.ROLE_SM, saved.Credit_Role__c);
    }

    // ------------------------------------------------------------------ duplicates on site (Q-10, R-3, R-4)
    @isTest
    static void onSiteDuplicateCompletesTheExistingScheduledVisitWithoutNewCredit() {
        settings();
        User sm = manager();
        String mobile = TestLeadData.mobile();
        Lead existing = lead('Facebook', mobile);
        insert existing;
        shareWithCoordTwo(existing.Id);
        Site_Visit__c booked = scheduled(existing.Id);
        System.runAs(coordTwo()) { insert booked; }

        Lead dup = lead('Walkin', mobile);
        dup.Customer_On_Site__c = true;
        Test.startTest();
        System.runAs(sm) { insert dup; }
        Test.stopTest();
        List<Site_Visit__c> visits = visitsOf(existing.Id);
        System.assertEquals(1, visits.size(), 'no duplicate visit');
        System.assertEquals('Completed', visits[0].Status__c);
        System.assertEquals(coordTwo().Id, visits[0].Credit_To__c, 'original credit kept');
        System.assertEquals(sm.Id, visits[0].Completed_By__c);
        Lead primary = reload(existing.Id);
        System.assertEquals('Facebook', primary.LeadSource, 'R-2: on-site walk-in keeps the Lead Source');
        System.assertEquals(coordOne().Id, primary.Lead_Credit_To__c, 'lead credit unchanged');
    }

    @isTest
    static void onSiteDuplicateWithoutAVisitGetsOneCompletedVisitForTheLeadOwnerCoordinator() {
        settings();
        String mobile = TestLeadData.mobile();
        Lead existing = lead('Website', mobile);
        insert existing;
        Lead dup = lead('Walkin', mobile);
        dup.Customer_On_Site__c = true;
        Test.startTest();
        System.runAs(manager()) { insert dup; }
        Test.stopTest();
        List<Site_Visit__c> visits = visitsOf(existing.Id);
        System.assertEquals(1, visits.size());
        System.assertEquals('Completed', visits[0].Status__c);
        System.assertEquals(coordOne().Id, visits[0].Credit_To__c, 'R-3: Lead Owner Co-ordinator');
        System.assertEquals(SalesCreditService.ROLE_SC, visits[0].Credit_Role__c);
    }

    // ------------------------------------------------------------------ visits (Q-1, Q-2, Q-3, reschedule)
    @isTest
    static void coordinatorWhoSchedulesGetsTheCreditAndCompletionKeepsIt() {
        settings();
        User sm = manager();
        Lead l = lead('Website', TestLeadData.mobile());
        insert l;   // owned by Coord One
        shareWithCoordTwo(l.Id);
        Site_Visit__c v = scheduled(l.Id);
        System.runAs(coordTwo()) { insert v; }
        Test.startTest();
        System.runAs(sm) {
            update new Site_Visit__c(Id = v.Id, Status__c = 'Completed', Visit_Rating__c = 'Hot', Customer_Feedback__c = 'Good',
                                     Next_Action__c = 'Re-visit', Expected_Closure__c = 'Within 7 days'); // 2026-12-10 Basavaraju H S: 'Booking' removed from Next Action
        }
        update new Site_Visit__c(Id = v.Id, Site_Visit_Remarks__c = 'Follow up later');
        Test.stopTest();
        Site_Visit__c saved = [SELECT Credit_To__c, Credit_Role__c, Completed_By__c FROM Site_Visit__c WHERE Id = :v.Id];
        System.assertEquals(coordTwo().Id, saved.Credit_To__c, 'Q-1: the creating coordinator');
        System.assertEquals(sm.Id, saved.Completed_By__c, 'Completed By = completer');
        System.assertEquals(1, logs(v.Id, SalesCreditService.LOG_ASSIGNED));
        System.assertEquals(0, logs(v.Id, SalesCreditService.LOG_CHANGED), 'no log when nothing changed');
    }

    @isTest
    static void completedByIsNeverOverwritten() {
        settings();
        Lead l = lead('Website', TestLeadData.mobile());
        insert l;
        Site_Visit__c v = scheduled(l.Id);
        insert v;
        update new Site_Visit__c(Id = v.Id, Status__c = 'Completed', Visit_Rating__c = 'Hot', Customer_Feedback__c = 'Good',
                                 Next_Action__c = 'Re-visit', Expected_Closure__c = 'Within 7 days'); // 2026-12-10 Basavaraju H S: 'Booking' removed from Next Action
        Test.startTest();
        update new Site_Visit__c(Id = v.Id, Completed_By__c = coordTwo().Id);
        Test.stopTest();
        System.assertEquals(UserInfo.getUserId(), [SELECT Completed_By__c FROM Site_Visit__c WHERE Id = :v.Id].Completed_By__c);
    }

    @isTest
    static void visitWithoutCreditIsCreditedAtCompletion() {
        settings();
        Lead l = lead('Website', TestLeadData.mobile());
        insert l;
        Site_Visit__c v = scheduled(l.Id);
        insert v;
        SalesCreditService.internal = true;   // like a visit created before go-live
        update new Site_Visit__c(Id = v.Id, Credit_To__c = null, Credit_Role__c = null, Credit_Reason__c = null);
        SalesCreditService.internal = false;
        Test.startTest();
        update new Site_Visit__c(Id = v.Id, Status__c = 'Completed', Visit_Rating__c = 'Hot', Customer_Feedback__c = 'Good',
                                 Next_Action__c = 'Re-visit', Expected_Closure__c = 'Within 7 days'); // 2026-12-10 Basavaraju H S: 'Booking' removed from Next Action
        Test.stopTest();
        Site_Visit__c saved = [SELECT Credit_To__c, Credit_Reason__c FROM Site_Visit__c WHERE Id = :v.Id];
        System.assertEquals(coordOne().Id, saved.Credit_To__c, 'Q-2: the visit Sales Co-ordinator');
        System.assert(saved.Credit_Reason__c.startsWith(SalesCreditService.R_COMPLETION));
    }

    @isTest
    static void rescheduledVisitInheritsTheOriginalCredit() {
        settings();
        Lead l = lead('Website', TestLeadData.mobile());
        insert l;
        shareWithCoordTwo(l.Id);
        Site_Visit__c original = scheduled(l.Id);
        System.runAs(coordTwo()) { insert original; }
        update new Site_Visit__c(Id = original.Id, Status__c = 'Cancelled', Cancellation_Reason__c = 'Customer Postponed',
                                 Cancelled_Date__c = Date.today());
        Test.startTest();
        Site_Visit__c moved = scheduled(l.Id);
        moved.Rescheduled_From__c = original.Id;
        moved.Status__c = 'Rescheduled';
        insert moved;   // as admin (screen flow user)
        Test.stopTest();
        Site_Visit__c saved = [SELECT Credit_To__c, Credit_Role__c, Credit_Reason__c FROM Site_Visit__c WHERE Id = :moved.Id];
        System.assertEquals(coordTwo().Id, saved.Credit_To__c, 'copied from Rescheduled From');
        System.assert(saved.Credit_Reason__c.startsWith(SalesCreditService.R_RESCHEDULED));
    }

    @isTest
    static void greCreateAndCompleteCreditsTheLeadOwnerCoordinator() {
        settings();
        Lead l = lead('Facebook', TestLeadData.mobile());
        insert l;
        Test.startTest();
        GreReceptionService.ActionResult r = GreReceptionService.createAndCompleteVisit(l.Id, project(), 'Walked in');
        Test.stopTest();
        System.assertEquals(true, r.success, r.message);
        Site_Visit__c v = [SELECT Credit_To__c, Credit_Role__c, Completed_By__c FROM Site_Visit__c WHERE Id = :r.visitId];
        System.assertEquals(coordOne().Id, v.Credit_To__c, 'Q-3: Lead Owner Co-ordinator');
        System.assertEquals(UserInfo.getUserId(), v.Completed_By__c, 'the GRE');
        System.assertEquals('Facebook', reload(l.Id).LeadSource, 'Lead Source kept');
    }

    @isTest
    static void greWalkInCreditsTheChosenSalesManagerForLeadAndVisit() {
        settings();
        User sm = manager();
        GreReceptionService.WalkInRequest req = new GreReceptionService.WalkInRequest();
        req.customerName = 'Walk Customer';
        req.mobile = TestLeadData.mobile();
        req.projectId = project();
        req.assignment = GreReceptionService.ASSIGN_MANUAL;
        req.salesManagerId = sm.Id;
        req.remarks = 'With family';
        Test.startTest();
        GreReceptionService.ActionResult r = GreReceptionService.registerWalkIn(req);
        Test.stopTest();
        System.assertEquals(true, r.success, r.message);
        Lead saved = reload(r.leadId);
        System.assertEquals(sm.Id, saved.Lead_Credit_To__c);
        System.assertEquals(SalesCreditService.ROLE_SM, saved.Lead_Credit_Role__c);
        Site_Visit__c v = [SELECT Credit_To__c, Credit_Role__c FROM Site_Visit__c WHERE Id = :r.visitId];
        System.assertEquals(sm.Id, v.Credit_To__c);
        System.assertEquals(SalesCreditService.ROLE_SM, v.Credit_Role__c);
    }

    // ------------------------------------------------------------------ guard, correction, audit (C-2, Q-19)
    @isTest
    static void creditCannotBeEditedWithoutTheCorrectionPermission() {
        settings();
        Lead l = lead('Website', TestLeadData.mobile());
        insert l;
        Test.startTest();
        Database.SaveResult r = Database.update(new Lead(Id = l.Id, Lead_Credit_To__c = coordTwo().Id), false);
        Test.stopTest();
        System.assert(!r.isSuccess());
        System.assert(r.getErrors()[0].getMessage().contains(Label.Credit_Change_Not_Allowed));
    }

    @isTest
    static void correctionNeedsANewReasonAndIsLoggedAsManual() {
        settings();
        SalesCreditService.correctionOverride = true;
        Lead l = lead('Website', TestLeadData.mobile());
        insert l;
        Database.SaveResult noReason = Database.update(new Lead(Id = l.Id, Lead_Credit_To__c = coordTwo().Id), false);
        System.assert(!noReason.isSuccess(), 'reason required');
        Test.startTest();
        SalesCreditService.correctCredit(l.Id, coordTwo().Id, SalesCreditService.ROLE_SC, 'Customer was handled by Coord Two');
        Test.stopTest();
        Lead saved = reload(l.Id);
        System.assertEquals(coordTwo().Id, saved.Lead_Credit_To__c);
        Integration_Log__c log = [SELECT JSON__c FROM Integration_Log__c WHERE Record_Id__c = :l.Id
                                  AND Status_Code__c = :SalesCreditService.LOG_CHANGED LIMIT 1];
        Map<String, Object> details = (Map<String, Object>) JSON.deserializeUntyped(log.JSON__c);
        System.assertEquals(SalesCreditService.METHOD_MANUAL, details.get('method'));
        System.assertEquals(String.valueOf(coordOne().Id), details.get('previousUser'));
        System.assertEquals('Customer was handled by Coord Two', details.get('reason'));
    }

    @isTest
    static void correctionOfALockedCompletedVisitChangesOnlyTheCredit() {
        settings();
        SalesCreditService.correctionOverride = true;
        Lead l = lead('Website', TestLeadData.mobile());
        insert l;
        Site_Visit__c v = scheduled(l.Id);
        insert v;
        update new Site_Visit__c(Id = v.Id, Status__c = 'Completed', Visit_Rating__c = 'Hot', Customer_Feedback__c = 'Good',
                                 Next_Action__c = 'Re-visit', Expected_Closure__c = 'Within 7 days'); // 2026-12-10 Basavaraju H S: 'Booking' removed from Next Action
        Test.startTest();
        SalesCreditService.correctCredit(v.Id, manager().Id, SalesCreditService.ROLE_SM, 'Manager took the visit');
        Test.stopTest();
        Site_Visit__c saved = [SELECT Credit_To__c, Status__c FROM Site_Visit__c WHERE Id = :v.Id];
        System.assertEquals(manager().Id, saved.Credit_To__c);
        System.assertEquals('Completed', saved.Status__c);
        System.assertEquals('Sales Co-ordinator', SalesCreditService.getCredit(l.Id).role);
    }

    @isTest
    static void correctionIsRefusedWithoutPermissionOrWithBadInput() {
        settings();
        Lead l = lead('Website', TestLeadData.mobile());
        insert l;
        Integer refused = 0;
        try { SalesCreditService.correctCredit(l.Id, coordTwo().Id, SalesCreditService.ROLE_SC, 'x'); } catch (AuraHandledException e) { refused++; }
        SalesCreditService.correctionOverride = true;
        try { SalesCreditService.correctCredit(l.Id, coordTwo().Id, 'Boss', 'x'); } catch (AuraHandledException e) { refused++; }
        try { SalesCreditService.correctCredit(l.Id, coordTwo().Id, SalesCreditService.ROLE_SC, ' '); } catch (AuraHandledException e) { refused++; }
        System.assertEquals(3, refused);
        System.assertEquals(false, SalesCreditService.getCredit(l.Id).allowed == false, 'admin override allows');
    }

    @isTest
    static void failedAuditLogRollsBackTheCorrection() {
        settings();
        SalesCreditService.correctionOverride = true;
        Lead l = lead('Website', TestLeadData.mobile());
        insert l;
        SalesCreditService.failLogs = true;
        Boolean failed = false;
        Test.startTest();
        try { SalesCreditService.correctCredit(l.Id, coordTwo().Id, SalesCreditService.ROLE_SC, 'Should roll back'); }
        catch (AuraHandledException e) { failed = true; }
        Test.stopTest();
        SalesCreditService.failLogs = false;
        System.assert(failed);
        System.assertEquals(coordOne().Id, reload(l.Id).Lead_Credit_To__c, 'credit unchanged');
    }

    // ------------------------------------------------------------------ Lead Source (Q-18)
    @isTest
    static void leadSourceOfAnExistingLeadNeedsTheCorrectionPermission() {
        settings();
        Lead l = lead('Website', TestLeadData.mobile());
        insert l;
        Database.SaveResult blocked = Database.update(new Lead(Id = l.Id, LeadSource = 'Facebook'), false);
        System.assert(!blocked.isSuccess());
        System.assert(blocked.getErrors()[0].getMessage().contains(Label.Lead_Source_Change_Not_Allowed));
        SalesCreditService.leadSourceOverride = true;
        Test.startTest();
        update new Lead(Id = l.Id, LeadSource = 'Facebook');
        Test.stopTest();
        System.assertEquals('Facebook', reload(l.Id).LeadSource);
    }

    // ------------------------------------------------------------------ dashboards helper
    @isTest
    static void goLiveDecidesCreditOrOwnerAttribution() {
        SalesCreditService.goLiveOverride = Date.today();
        System.assert(SalesCreditService.useCredit(System.now()));
        System.assert(!SalesCreditService.useCredit(System.now().addDays(-1)));
        System.assertEquals(Date.today(), SalesCreditService.goLiveDate());
    }

    @isTest
    static void dashboardsCountCompletedVisitsForTheCreditedUserAfterGoLive() {
        settings();
        Lead l = lead('Website', TestLeadData.mobile());
        insert l;
        shareWithCoordTwo(l.Id);
        Site_Visit__c v = scheduled(l.Id);
        System.runAs(coordTwo()) { insert v; }
        Site_Visit__c sv = [SELECT CreatedDate, Credit_Role__c, Credit_To__r.Name FROM Site_Visit__c WHERE Id = :v.Id];
        String coordTwoName = [SELECT Name FROM User WHERE Id = :coordTwo().Id].Name;

        SalesCreditService.goLiveOverride = null;   // not live: old owner-based name
        System.assertEquals('Owner Name', SalesCreditService.achievementName(sv, 'Owner Name', SalesCreditService.ROLE_SC));
        SalesCreditService.goLiveOverride = Date.today().addDays(-1);
        System.assertEquals(coordTwoName, SalesCreditService.achievementName(sv, 'Owner Name', SalesCreditService.ROLE_SC),
            'counts for the credited coordinator');
        System.assertEquals(null, SalesCreditService.achievementName(sv, 'Owner Name', SalesCreditService.ROLE_SM),
            'not counted in the Sales Manager table');
    }

    // ---- New Lead form: owner of a manually created Lead (Lead assignment BRD 2.1) ----

    private static String formLead(String lastName, String mobile) {
        return JSON.serialize(new Map<String, Object>{
            'LastName' => lastName, 'Company' => 'N/A', 'Status' => 'New',
            'Primary_Phone_No__c' => mobile, 'Project__c' => project(), 'LeadSource' => 'Calls',
            'Lead_Sub_Source__c' => 'Referral'
        });
    }

    @isTest
    static void formLeadOfACoordinatorStaysWithThatCoordinator() {
        settings();
        User two = coordTwo();   // not in the Round Robin pool: Round Robin would give coordOne
        LeadEnquiryService.EnquiryResult r;
        Test.startTest();
        System.runAs(two) { r = LeadEnquiryService.saveFromForm(formLead('Own Lead', TestLeadData.mobile())); }
        Test.stopTest();
        System.assertEquals(true, r.isNewLead);
        Lead saved = reload(r.leadId);
        System.assertEquals(two.Id, saved.OwnerId, 'own Lead, no Round Robin');
        System.assertEquals(two.Id, saved.Sales_Coordinator__c);
        System.assertEquals(two.Id, saved.Lead_Credit_To__c, 'credit to the Co-ordinator who created it');
        System.assertEquals(false, RoundRobinService.keepPresetOwner, 'flag reset after the save');
    }

    @isTest
    static void formLeadsOfAdminAndSalesManagerUseRoundRobin() {
        settings();
        LeadEnquiryService.EnquiryResult byAdmin;
        LeadEnquiryService.EnquiryResult byManager;
        Test.startTest();
        byAdmin = LeadEnquiryService.saveFromForm(formLead('Admin Lead', TestLeadData.mobile()));
        System.runAs(manager()) { byManager = LeadEnquiryService.saveFromForm(formLead('Manager Lead', TestLeadData.mobile())); }
        Test.stopTest();
        System.assertEquals(coordOne().Id, reload(byAdmin.leadId).OwnerId, 'Admin: Round Robin');
        System.assertEquals(coordOne().Id, reload(byManager.leadId).OwnerId, 'Sales Manager: Round Robin');
    }

    @isTest
    static void lostLeadEnteredByACoordinatorIsReopenedForThatCoordinator() {
        settings();
        User two = coordTwo();
        String mobile = TestLeadData.mobile();
        Lead l = lead('Referral', mobile);
        insert l;
        update new Lead(Id = l.Id, Status = 'Unqualified',
            Lost_Unqualified_Reason__c = Lead.Lost_Unqualified_Reason__c.getDescribe().getPicklistValues()[0].getValue());
        Test.startTest();
        LeadEnquiryService.EnquiryResult r;
        System.runAs(two) { r = LeadEnquiryService.saveFromForm(formLead('Credit Customer', mobile)); }
        Test.stopTest();
        System.assertEquals(l.Id, r.leadId, 'existing customer, no new Lead');
        System.assertEquals('Re-Opened', r.leadType);
        Lead saved = [SELECT OwnerId, Sales_Coordinator__c, Sales_Manager__c, Status FROM Lead WHERE Id = :l.Id];
        System.assertEquals(two.Id, saved.OwnerId, 're-opened for the Co-ordinator who entered it');
        System.assertEquals(two.Id, saved.Sales_Coordinator__c);
        System.assertEquals(null, saved.Sales_Manager__c);
        System.assertEquals(LeadEnquiryService.STATUS_NEW, saved.Status);
    }
}