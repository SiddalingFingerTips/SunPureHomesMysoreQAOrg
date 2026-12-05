@isTest
private class SiteVisitNotificationServiceTest {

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
        List<User> coordinators = RoundRobinTestData.users(1, 'NtCoord');
        List<User> managers = RoundRobinTestData.users(1, 'NtMgr');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id });
        RoundRobinTestData.pool(RoundRobinService.SALES_MANAGER, new List<Id>{ managers[0].Id });
        insert new Project__c(Name = 'Notify Project');
    }

    private static void settings(String blockedProfiles) {
        SiteVisitNotificationService.settingOverride = new Site_Visit_Setting__mdt(
            Active__c = true, Send_Email__c = true, Notification_Type__c = 'Site_Visit_Alert',
            Rescheduled_Status__c = 'Rescheduled', Completed_Status__c = 'Completed',
            Reschedule_Manager_Template__c = 'SV_Rescheduled_Manager',
            Reschedule_Customer_Template__c = 'SV_Rescheduled_Customer',
            Completed_Coordinator_Template__c = 'SV_Completed_Coordinator',
            First_Visit_Blocked_Profiles__c = blockedProfiles);
    }

    private static Id projectId() { return [SELECT Id FROM Project__c LIMIT 1].Id; }

    private static Lead newLead() {
        Lead l = new Lead(LastName = 'Notify Lead', Company = 'N/A', Primary_Phone_No__c = '9222200011',
                          Email = 'notify.lead@example.com', Project__c = projectId(), LeadSource = 'Website');
        insert l;
        return l;
    }

    private static Site_Visit__c visit(Id leadId, String status) {
        return new Site_Visit__c(Lead__c = leadId, Project__c = projectId(), Status__c = status,
                                 Scheduled_Date_Time__c = System.now().addDays(2));
    }

    @isTest
    static void rescheduleNotifiesManagerAndCustomer() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        settings(null);
        Lead l = newLead();
        Site_Visit__c v = visit(l.Id, 'Scheduled');
        insert v;
        SiteVisitNotificationService.sent.clear();

        Test.startTest();
        update new Site_Visit__c(Id = v.Id, Scheduled_Date_Time__c = System.now().addDays(3),
                                 Re_scheduled_Date_Time__c = System.now().addDays(3),
                                 Reason_for_Rescheduling__c = 'Customer busy', Status__c = 'Rescheduled');
        Test.stopTest();

        String log = String.join(SiteVisitNotificationService.sent, '|');
        System.assert(log.contains('bell:'), 'Sales Manager bell: ' + log);
        System.assert(log.contains('email:SV_Rescheduled_Manager'), 'Sales Manager email: ' + log);
        System.assert(log.contains('customer:SV_Rescheduled_Customer'), 'customer email: ' + log);
    }

    @isTest
    static void visitCreatedAsRescheduledAlsoNotifies() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        settings(null);
        Lead l = newLead();
        insert visit(l.Id, 'Scheduled');
        SiteVisitNotificationService.sent.clear();
        Test.startTest();
        Site_Visit__c re = visit(l.Id, 'Rescheduled');   // what the reschedule flow does
        re.Re_scheduled_Date_Time__c = re.Scheduled_Date_Time__c;
        re.Reason_for_Rescheduling__c = 'Customer asked for another day';
        insert re;
        Test.stopTest();
        System.assert(String.join(SiteVisitNotificationService.sent, '|').contains('email:SV_Rescheduled_Manager'));
    }

    @isTest
    static void completionNotifiesCoordinator() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        settings(null);
        Lead l = newLead();
        Site_Visit__c v = visit(l.Id, 'Scheduled');
        insert v;
        SiteVisitNotificationService.sent.clear();
        Test.startTest();
        SiteVisitNotificationService.notify(
            new List<Site_Visit__c>{ new Site_Visit__c(Id = v.Id, Status__c = 'Completed') },
            new Map<Id, Site_Visit__c>{ v.Id => new Site_Visit__c(Id = v.Id, Status__c = 'Scheduled') });
        Test.stopTest();
        System.assert(String.join(SiteVisitNotificationService.sent, '|').contains('email:SV_Completed_Coordinator'));
    }

    @isTest
    static void salesManagerCannotScheduleFirstVisitButCanRevisit() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        String myProfile = [SELECT Profile.Name FROM User WHERE Id = :UserInfo.getUserId()].Profile.Name;
        settings(myProfile);   // running user's profile is the blocked one
        Lead l = newLead();
        Database.SaveResult first = Database.insert(visit(l.Id, 'Scheduled'), false);
        System.assert(!first.isSuccess(), 'first visit blocked');
        System.assertEquals(Label.SV_First_Visit_Not_Allowed, first.getErrors()[0].getMessage());

        settings(null);
        insert visit(l.Id, 'Scheduled');                     // co-ordinator schedules the first visit
        settings(myProfile);
        Test.startTest();
        Database.SaveResult revisit = Database.insert(visit(l.Id, 'Scheduled'), false);
        Test.stopTest();
        System.assert(revisit.isSuccess(), 'Sales Manager can create a re-visit');
    }

    @isTest
    static void switchedOffDoesNothing() {
        SiteVisitNotificationService.settingOverride = new Site_Visit_Setting__mdt(Active__c = false);
        SiteVisitNotificationService.notify(new List<Site_Visit__c>(), null);
        SiteVisitNotificationService.guardFirstVisit(new List<Site_Visit__c>());
        System.assertEquals(0, SiteVisitNotificationService.sent.size());
        SiteVisitNotificationService.settingOverride = null;
        System.assertNotEquals(null, SiteVisitNotificationService.setting());
    }
}