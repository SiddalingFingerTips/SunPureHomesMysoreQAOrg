@isTest
private class UnassignedLeadServiceTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse r = new HttpResponse();
            r.setStatusCode(200);
            r.setBody('{}');
            return r;
        }
    }

    private static User newUser(String alias, Boolean available) {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
        return new User(Username = alias + '.' + Crypto.getRandomInteger() + '@unassigned.test', LastName = alias,
            Email = alias + '@unassigned.test', Alias = alias.left(8), ProfileId = p.Id,
            TimeZoneSidKey = 'Asia/Kolkata', LocaleSidKey = 'en_IN', LanguageLocaleKey = 'en_US',
            EmailEncodingKey = 'UTF-8', Available__c = available);
    }

    /** Queue + Sales Coordinator pool with one UNAVAILABLE coordinator -> new leads land in the queue. */
    private static Map<String, Id> setup() {
        Map<String, Id> ids = new Map<String, Id>();
        Group q = new Group(Name = 'Test Bucket', DeveloperName = 'Unassigned_Test_X1', Type = 'Queue');
        User coord = newUser('uncoord', false);
        User other = newUser('unother', true);
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert q;
            insert new QueueSobject(QueueId = q.Id, SobjectType = 'Lead');
            insert new List<User>{ coord, other };
        }
        LeadSlaService.settingOverride = new Lead_SLA_Setting__mdt(Active__c = false,
            Unassigned_Queue__c = q.DeveloperName, Unassigned_Lead_List_Limit__c = 200,
            Notification_Type__c = 'Lead_SLA_Alert');
        Round_Robin__c pool = new Round_Robin__c(User_Type__c = RoundRobinService.SALES_COORDINATOR, Active__c = true);
        insert pool;
        insert new Round_Robin_Member__c(Round_Robin__c = pool.Id, User__c = coord.Id, Active__c = true);
        ids.put('queue', q.Id); ids.put('coord', coord.Id); ids.put('other', other.Id);
        return ids;
    }

    @isTest
    static void adminSeesQueueAndBulkReassigns() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Map<String, Id> ids = setup();
        List<Lead> leads = new List<Lead>();
        for (Integer i = 0; i < 3; i++) {
            leads.add(new Lead(LastName = 'Bucket ' + new List<String>{ 'A', 'B', 'C' }[i], Company = 'N/A', Phone = '9555500' + i + '00',
                               LeadSource = 'Website', Round_Robin__c = false));
        }
        insert leads;
        // Leads parked in the unassigned bucket (routing itself is covered by RoundRobinServiceTest).
        for (Lead l : leads) l.OwnerId = ids.get('queue');
        update leads;
        System.assertEquals(3, [SELECT COUNT() FROM Lead WHERE OwnerId = :ids.get('queue')], 'leads in the unassigned queue');

        Test.startTest();
        UnassignedLeadService.State s = UnassignedLeadService.getState();   // running user = admin
        System.assertEquals(true, s.canReassign);
        System.assertEquals(3, s.leads.size());
        System.assertEquals(1, s.coordinators.size());
        List<Id> leadIds = new List<Id>();
        for (UnassignedLeadService.LeadRow r : s.leads) leadIds.add(r.id);
        UnassignedLeadService.Result r = UnassignedLeadService.reassign(leadIds, ids.get('coord'));
        Test.stopTest();

        System.assertEquals(3, r.assigned);
        System.assertEquals(3, [SELECT COUNT() FROM Lead WHERE OwnerId = :ids.get('coord')]);
    }

    @isTest
    static void rejectsNonCoordinatorAndNonMember() {
        Map<String, Id> ids = setup();
        Boolean badTarget = false;
        try {
            UnassignedLeadService.reassign(new List<Id>(), ids.get('other'));
        } catch (AuraHandledException e) {
            badTarget = true;
        }
        System.assert(badTarget, 'only Sales Coordinators can receive leads');

        User outsider = [SELECT Id FROM User WHERE Id = :ids.get('other')];
        System.runAs(outsider) {
            System.assertEquals(false, UnassignedLeadService.getState().canReassign);
            Boolean blocked = false;
            try {
                UnassignedLeadService.reassign(new List<Id>(), ids.get('coord'));
            } catch (AuraHandledException e) {
                blocked = true;
            }
            System.assert(blocked, 'non queue members cannot reassign');
        }
    }

    @isTest
    static void adminSeesInactiveLeadsAndReassigns() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Map<String, Id> ids = setup();
        Lead active = new Lead(LastName = 'Active Lead', Company = 'N/A', Phone = '9111100501', Round_Robin__c = false, OwnerId = UserInfo.getUserId());
        Lead idle = new Lead(LastName = 'Idle Lead', Company = 'N/A', Phone = '9111100502', Round_Robin__c = false, OwnerId = UserInfo.getUserId());
        insert new List<Lead>{ active, idle };
        update new List<Lead>{ new Lead(Id = active.Id, OwnerId = UserInfo.getUserId()),
                               new Lead(Id = idle.Id, OwnerId = UserInfo.getUserId(), Inactive__c = true) };

        Test.startTest();
        UnassignedLeadService.State s = UnassignedLeadService.getStateFor(UnassignedLeadService.MODE_INACTIVE);
        System.assert(s.canReassign);
        System.assertEquals(1, s.leads.size(), 'only the inactive lead');
        System.assertEquals(idle.Id, s.leads[0].id);
        System.assertNotEquals(null, s.leads[0].owner);
        System.assertNotEquals(null, s.leads[0].ownerProfile);
        UnassignedLeadService.Result r = UnassignedLeadService.reassignFor(new List<Id>{ idle.Id, active.Id }, ids.get('coord'),
                                                                          UnassignedLeadService.MODE_INACTIVE);
        Test.stopTest();

        System.assertEquals(1, r.assigned, 'active lead is not touched: ' + r.errors);
        Lead after = [SELECT OwnerId, Inactive__c FROM Lead WHERE Id = :idle.Id];
        System.assertEquals(ids.get('coord'), after.OwnerId);
        System.assertEquals(false, after.Inactive__c, 'new owner starts fresh');
        System.assertEquals(UserInfo.getUserId(), [SELECT OwnerId FROM Lead WHERE Id = :active.Id].OwnerId);
    }
}