@isTest
private class RoundRobinServiceTest {

    // Lead inserts enqueue Gallabox (WhatsApp) jobs that call out.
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
        List<User> coordinators = RoundRobinTestData.users(3, 'Coord');
        List<User> managers = RoundRobinTestData.users(2, 'Mgr');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR,
            new List<Id>{ coordinators[0].Id, coordinators[1].Id, coordinators[2].Id });
        RoundRobinTestData.pool(RoundRobinService.SALES_MANAGER,
            new List<Id>{ managers[0].Id, managers[1].Id });
        insert new Project__c(Name = 'RR Project');
    }

    // ------------------------------------------------------------------ helpers

    private static List<Id> coordinators() { return poolUsers(RoundRobinService.SALES_COORDINATOR); }
    private static List<Id> managers() { return poolUsers(RoundRobinService.SALES_MANAGER); }

    private static List<Id> poolUsers(String userType) {
        List<Id> ids = new List<Id>();
        for (Round_Robin_Member__c m : [SELECT User__c FROM Round_Robin_Member__c
                                        WHERE Round_Robin__r.User_Type__c = :userType ORDER BY Name]) {
            ids.add(m.User__c);
        }
        return ids;
    }

    private static Id cachedProjectId;   // queried once: the bulk test builds 200 leads
    private static Id projectId() { if (cachedProjectId == null) cachedProjectId = [SELECT Id FROM Project__c LIMIT 1].Id; return cachedProjectId; }

    private static Lead lead(String name, String phone) {
        return new Lead(LastName = name, Company = 'N/A', Primary_Phone_No__c = phone,
                        Project__c = projectId(), LeadSource = 'Website');
    }

    // Lead names may contain letters only (validation rule): 0 -> A, 27 -> BB ...
    private static String alpha(Integer i) {
        String letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
        Integer n = Math.mod(i, 26);
        return letters.substring(n, n + 1).repeat(i / 26 + 1);
    }

    private static Lead reload(Id leadId) {
        return [SELECT Id, OwnerId, Sales_Coordinator__c, Sales_Manager__c, Lead_Type__c FROM Lead WHERE Id = :leadId];
    }

    private static Site_Visit__c visit(Id leadId) {
        return new Site_Visit__c(Lead__c = leadId, Project__c = projectId(), Status__c = 'Scheduled',
                                 Scheduled_Date_Time__c = System.now().addDays(2));
    }

    private static String reason() {
        return Lead.Lost_Unqualified_Reason__c.getDescribe().getPicklistValues()[0].getValue();
    }

    // ------------------------------------------------------------------ Leads

    @isTest
    static void everyNewLeadRotatesCoordinators() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        List<Id> c = coordinators();
        List<Lead> leads = new List<Lead>();
        for (Integer i = 0; i < 6; i++) leads.add(lead('Rotate ' + alpha(i), '98000000' + (10 + i)));

        Test.startTest();
        insert leads;
        Test.stopTest();

        Map<Id, Integer> perUser = new Map<Id, Integer>();
        for (Lead l : [SELECT OwnerId, Sales_Coordinator__c, Sales_Manager__c FROM Lead WHERE Id IN :leads]) {
            System.assert(c.contains(l.OwnerId), 'Owner from the Sales Coordinator Round Robin.');
            System.assertEquals(l.OwnerId, l.Sales_Coordinator__c, 'Sales Coordinator = Owner.');
            System.assertEquals(null, l.Sales_Manager__c, 'No Sales Manager on Lead creation.');
            perUser.put(l.OwnerId, (perUser.containsKey(l.OwnerId) ? perUser.get(l.OwnerId) : 0) + 1);
        }
        for (Id u : c) System.assertEquals(2, perUser.get(u), 'Even spread A-B-C-A-B-C.');

        // The next Lead continues the line (whoever waited longest)
        Lead next = lead('Next', '9800000099');
        insert next;
        Round_Robin_Member__c oldest = [SELECT User__c FROM Round_Robin_Member__c
                                        WHERE Round_Robin__r.User_Type__c = :RoundRobinService.SALES_COORDINATOR
                                        ORDER BY Last_Assigned_On__c DESC LIMIT 1];
        System.assertEquals(oldest.User__c, reload(next.Id).OwnerId);
    }

    @isTest
    static void inactiveMemberIsSkipped() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        List<Id> c = coordinators();
        Round_Robin_Member__c off = [SELECT Id FROM Round_Robin_Member__c WHERE User__c = :c[1]];
        off.Active__c = false;
        update off;

        List<Lead> leads = new List<Lead>();
        for (Integer i = 0; i < 4; i++) leads.add(lead('Skip ' + alpha(i), '98100000' + (10 + i)));
        insert leads;
        for (Lead l : [SELECT OwnerId FROM Lead WHERE Id IN :leads]) {
            System.assertNotEquals(c[1], l.OwnerId, 'Inactive member gets nothing.');
        }
    }

    @isTest
    static void noActivePoolKeepsOwnerAndLogs() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Round_Robin__c pool = [SELECT Id FROM Round_Robin__c WHERE User_Type__c = :RoundRobinService.SALES_COORDINATOR];
        pool.Active__c = false;
        update pool;

        Lead l = lead('No Pool', '9820000001');
        insert l;
        System.assertEquals(UserInfo.getUserId(), reload(l.Id).OwnerId, 'Owner kept, nothing lost.');
        System.assertEquals(UserInfo.getUserId(), reload(l.Id).Sales_Coordinator__c);
        System.assert([SELECT COUNT() FROM Integration_Log__c WHERE Apex_Class__c = 'RoundRobinService'] > 0);
    }

    @isTest
    static void duplicateInsertUsesNoTurn() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead first = lead('First', '9830000001');
        insert first;
        Id firstOwner = reload(first.Id).OwnerId;

        Lead dup = lead('Dup', '9830000001');          // same mobile: flagged duplicate
        Lead fresh = lead('Fresh', '9830000002');
        Test.startTest();
        insert new List<Lead>{ dup };
        Lead flagged = [SELECT OwnerId, Is_Duplicate__c FROM Lead WHERE Id = :dup.Id];
        System.assertEquals(true, flagged.Is_Duplicate__c);
        System.assertEquals(firstOwner, flagged.OwnerId, 'Duplicate keeps the primary owner.');
        insert fresh;
        Test.stopTest();
        System.assertNotEquals(firstOwner, reload(fresh.Id).OwnerId, 'The duplicate used no rotation turn.');
    }

    @isTest
    static void reOpenedLeadGetsNewCoordinatorAndManager() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Id leadId = LeadEnquiryService.processEnquiries(
            new List<Lead>{ lead('Reopen', '9840000001') }, 'Website')[0].leadId;
        insert visit(leadId);
        Lead before = reload(leadId);
        System.assertNotEquals(null, before.Sales_Manager__c, 'First visit stored the Sales Manager.');

        update new Lead(Id = leadId, Status = 'Unqualified', Lost_Unqualified_Reason__c = reason());
        Test.startTest();
        LeadEnquiryService.EnquiryResult r = LeadEnquiryService.processEnquiries(
            new List<Lead>{ lead('Reopen', '9840000001') }, 'Website')[0];
        Test.stopTest();

        System.assertEquals('Re-Opened', r.leadType);
        Lead after = reload(leadId);
        System.assertNotEquals(before.OwnerId, after.OwnerId, 'New Sales Coordinator.');
        System.assertEquals(after.OwnerId, after.Sales_Coordinator__c);
        System.assertEquals(null, after.Sales_Manager__c, 'Sales Manager cleared.');
        for (Re_Enquiry__c re : [SELECT OwnerId FROM Re_Enquiry__c WHERE Lead__c = :leadId]) {
            System.assertEquals(after.OwnerId, re.OwnerId, 'Re-Enquiries owned by the Lead owner.');
        }

        Site_Visit__c v = visit(leadId);
        insert v;
        Id newManager = [SELECT OwnerId FROM Site_Visit__c WHERE Id = :v.Id].OwnerId;
        System.assertNotEquals(before.Sales_Manager__c, newManager, 'New Sales Manager at the next visit.');
        System.assertEquals(newManager, reload(leadId).Sales_Manager__c);
    }

    // ------------------------------------------------------------------ Site Visits

    @isTest
    static void firstVisitPicksManagerLaterVisitsKeepIt() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = lead('Visits', '9850000001');
        insert l;
        Lead fresh = reload(l.Id);

        Test.startTest();
        insert new List<Site_Visit__c>{ visit(l.Id), visit(l.Id) };   // two in one save
        Site_Visit__c later = visit(l.Id);
        insert later;
        Test.stopTest();

        Id manager = reload(l.Id).Sales_Manager__c;
        System.assert(managers().contains(manager), 'Manager from the Sales Manager Round Robin.');
        for (Site_Visit__c v : [SELECT OwnerId, Sales_Coordinator__c FROM Site_Visit__c WHERE Lead__c = :l.Id]) {
            System.assertEquals(manager, v.OwnerId, 'Every visit of the Lead: the same Sales Manager.');
            System.assertEquals(fresh.Sales_Coordinator__c, v.Sales_Coordinator__c, 'Visit Sales Coordinator = Lead\'s.');
        }
    }

    @isTest
    static void managerCreatingTheVisitTakesIt() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = lead('Walk In', '9860000001');
        insert l;
        Id m2 = managers()[1];
        Site_Visit__c v = visit(l.Id);
        System.runAs(new User(Id = m2)) {
            insert v;
        }
        System.assertEquals(m2, [SELECT OwnerId FROM Site_Visit__c WHERE Id = :v.Id].OwnerId);
        System.assertEquals(m2, reload(l.Id).Sales_Manager__c);
    }

    @isTest
    static void olderLeadKeepsItsVisitManager() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = lead('Legacy', '9870000001');
        insert l;
        Site_Visit__c first = visit(l.Id);
        insert first;
        Id manager = [SELECT OwnerId FROM Site_Visit__c WHERE Id = :first.Id].OwnerId;
        update new Lead(Id = l.Id, Sales_Manager__c = null);   // as before the Round Robin object

        Site_Visit__c second = visit(l.Id);
        insert second;
        System.assertEquals(manager, [SELECT OwnerId FROM Site_Visit__c WHERE Id = :second.Id].OwnerId);
        System.assertEquals(manager, reload(l.Id).Sales_Manager__c, 'Stored on the Lead now.');
    }

    // ------------------------------------------------------------------ Opportunity owner

    @isTest
    static void qualifiedOpportunityGoesToTheSalesManager() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = lead('Qualify', '9880000001');
        insert l;
        insert visit(l.Id);
        Id manager = reload(l.Id).Sales_Manager__c;

        Map<String, Object> values = new Map<String, Object>();
        for (LeadOpportunityService.FieldValue fv : LeadOpportunityService.getDefaults(l.Id).fields) {
            values.put(fv.name, fv.value);
        }
        Test.startTest();
        Id oppId = LeadOpportunityService.createOpportunity(l.Id, JSON.serialize(values));
        Test.stopTest();
        System.assertEquals(manager, [SELECT OwnerId FROM Opportunity WHERE Id = :oppId].OwnerId);
    }

    // ------------------------------------------------------------------ Reassignment

    @isTest
    static void reassignFromLeadKeepsEverythingInStep() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        List<Id> c = coordinators();
        List<Id> m = managers();
        Id leadId = LeadEnquiryService.processEnquiries(
            new List<Lead>{ lead('Reassign', '9890000001') }, 'Website')[0].leadId;
        Site_Visit__c open = visit(leadId);
        Site_Visit__c done = visit(leadId);
        insert new List<Site_Visit__c>{ open, done };
        Id manager = reload(leadId).Sales_Manager__c;
        update new Site_Visit__c(Id = done.Id, Completed_Date_Time__c = System.now());
        Id otherManager = manager == m[0] ? m[1] : m[0];

        Test.startTest();
        // Owner -> Sales Coordinator, Re-Enquiries and open visits' coordinator follow
        Id newOwner = reload(leadId).OwnerId == c[0] ? c[1] : c[0];
        update new Lead(Id = leadId, OwnerId = newOwner);
        System.assertEquals(newOwner, reload(leadId).Sales_Coordinator__c);
        for (Re_Enquiry__c re : [SELECT OwnerId FROM Re_Enquiry__c WHERE Lead__c = :leadId]) {
            System.assertEquals(newOwner, re.OwnerId);
        }
        System.assertEquals(newOwner, [SELECT Sales_Coordinator__c FROM Site_Visit__c WHERE Id = :open.Id].Sales_Coordinator__c);

        // Sales Coordinator field -> Owner follows
        update new Lead(Id = leadId, Sales_Coordinator__c = c[2]);
        System.assertEquals(c[2], reload(leadId).OwnerId);

        // Sales Manager on the Lead -> open visits follow, completed ones do not
        update new Lead(Id = leadId, Sales_Manager__c = otherManager);
        Test.stopTest();
        System.assertEquals(otherManager, [SELECT OwnerId FROM Site_Visit__c WHERE Id = :open.Id].OwnerId);
        System.assertEquals(manager, [SELECT OwnerId FROM Site_Visit__c WHERE Id = :done.Id].OwnerId,
            'Completed visit keeps its owner (history).');
    }

    @isTest
    static void reassignFromVisitAndOpportunity() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        List<Id> m = managers();
        Lead l = lead('Sync', '9890000002');
        insert l;
        Site_Visit__c v1 = visit(l.Id);
        Site_Visit__c v2 = visit(l.Id);
        insert new List<Site_Visit__c>{ v1, v2 };
        Id manager = reload(l.Id).Sales_Manager__c;
        Id other = manager == m[0] ? m[1] : m[0];
        // the Lead's open Opportunity, owned by its Sales Manager (as after a completed visit)
        Opportunity o = LeadOpportunityService.opportunityFromLead(l.Id);
        o.Lead__c = l.Id;
        o.Project__c = projectId();
        o.OwnerId = manager;
        insert o;

        Test.startTest();
        // Site Visit owner -> Lead manager, other open visit and the Opportunity follow
        update new Site_Visit__c(Id = v1.Id, OwnerId = other);
        System.assertEquals(other, reload(l.Id).Sales_Manager__c);
        System.assertEquals(other, [SELECT OwnerId FROM Site_Visit__c WHERE Id = :v2.Id].OwnerId);
        System.assertEquals(other, [SELECT OwnerId FROM Opportunity WHERE Id = :o.Id].OwnerId);

        // Opportunity owner -> Lead manager and open visits follow
        update new Opportunity(Id = o.Id, OwnerId = manager);
        Test.stopTest();
        System.assertEquals(manager, reload(l.Id).Sales_Manager__c);
        for (Site_Visit__c v : [SELECT OwnerId FROM Site_Visit__c WHERE Lead__c = :l.Id]) {
            System.assertEquals(manager, v.OwnerId);
        }
    }

    // ------------------------------------------------------------------ Setup guards / bulk

    @isTest
    static void setupGuards() {
        Database.SaveResult second = Database.insert(
            new Round_Robin__c(User_Type__c = RoundRobinService.SALES_COORDINATOR, Active__c = true), false);
        System.assert(!second.isSuccess(), 'Only one active Round Robin per User Type.');

        Round_Robin__c pool = [SELECT Id FROM Round_Robin__c WHERE User_Type__c = :RoundRobinService.SALES_MANAGER];
        Database.SaveResult dup = Database.insert(
            new Round_Robin_Member__c(Round_Robin__c = pool.Id, User__c = managers()[0]), false);
        System.assert(!dup.isSuccess(), 'Same user only once in a Round Robin.');
    }

    @isTest
    static void bulk200LeadsSpreadEvenly() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        List<Lead> leads = new List<Lead>();
        for (Integer i = 0; i < 200; i++) leads.add(lead('Bulk ' + alpha(i), '97' + String.valueOf(10000000 + i)));
        Test.startTest();
        insert leads;
        Test.stopTest();
        for (AggregateResult ar : [SELECT OwnerId o, COUNT(Id) n FROM Lead WHERE Id IN :leads GROUP BY OwnerId]) {
            Integer n = (Integer) ar.get('n');
            System.assert(n == 66 || n == 67, 'Even spread over 3 coordinators: ' + n);
        }
    }

    @isTest
    static void reopenedLeadOfACoordinatorEntryKeepsThatCoordinator() {
        Id me = UserInfo.getUserId();
        Lead l = new Lead(LastName = 'Reopen Self', Company = 'N/A',
                          Sales_Manager__c = me, Sales_Coordinator__c = null);
        Test.startTest();
        RoundRobinService.assignReopenedTo(new List<Lead>{ l }, me);
        Test.stopTest();
        System.assertEquals(me, l.OwnerId, 'owned by the entering Co-ordinator');
        System.assertEquals(me, l.Sales_Coordinator__c);
        System.assertEquals(null, l.Sales_Manager__c, 'Sales Manager cleared, as for a Round Robin re-open');
        // no user: nothing changes
        Lead other = new Lead(LastName = 'Untouched', Company = 'N/A', Sales_Manager__c = me);
        RoundRobinService.assignReopenedTo(new List<Lead>{ other }, null);
        System.assertEquals(me, other.Sales_Manager__c);
    }
}