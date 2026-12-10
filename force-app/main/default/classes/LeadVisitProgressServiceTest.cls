@isTest
private class LeadVisitProgressServiceTest {

    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse(); res.setStatusCode(200); res.setBody('{}'); return res;
        }
    }

    @testSetup
    static void setup() {
        List<User> coordinators = RoundRobinTestData.users(1, 'LvpCoord');
        List<User> managers = RoundRobinTestData.users(1, 'LvpMgr');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id });
        RoundRobinTestData.pool(RoundRobinService.SALES_MANAGER, new List<Id>{ managers[0].Id });
        insert new Project__c(Name = 'Progress Project');
    }

    private static String firstValue(Schema.SObjectField f) {
        for (Schema.PicklistEntry e : f.getDescribe().getPicklistValues()) if (e.isActive()) return e.getValue();
        return null;
    }

    @isTest
    static void statusNeverGoesBackBelowTheBestVisit() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        if (s.Active__c != true || String.isBlank(s.Completed_Status__c)) return;
        Lead l = new Lead(LastName = 'Progress Lead', Company = 'N/A', Primary_Phone_No__c = '9111100997',
                          Project__c = [SELECT Id FROM Project__c LIMIT 1].Id, LeadSource = 'Website');
        insert l;
        Site_Visit__c v = new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(1));
        insert v;
        Test.startTest();
        // a visit still open: Interested is lifted to Site Visit Scheduled
        Lead u1 = new Lead(Id = l.Id, Status = Label.Lead_Status_Interested);
        LeadVisitProgressService.keepBestProgress(new List<Lead>{ u1 }, new Map<Id, Lead>{ l.Id => new Lead(Id = l.Id, Status = Label.Lead_Status_Visit_Scheduled + 'x') });
        System.assertEquals(Label.Lead_Status_Visit_Scheduled, u1.Status);
        // the visit completed: Scheduled / Interested are lifted to Site Visit Completed
        update new Site_Visit__c(Id = v.Id, Status__c = s.Completed_Status__c, Customer_Feedback__c = 'Liked it',
            Visit_Rating__c = firstValue(Site_Visit__c.Visit_Rating__c), Next_Action__c = firstValue(Site_Visit__c.Next_Action__c),
            Expected_Closure__c = firstValue(Site_Visit__c.Expected_Closure__c));
        Test.stopTest();
        for (String st : new List<String>{ Label.Lead_Status_Visit_Scheduled, Label.Lead_Status_Interested }) {
            Lead u = new Lead(Id = l.Id, Status = st);
            LeadVisitProgressService.keepBestProgress(new List<Lead>{ u }, new Map<Id, Lead>{ l.Id => new Lead(Id = l.Id, Status = Label.Lead_Status_Visit_Completed) });
            System.assertEquals(Label.Lead_Status_Visit_Completed, u.Status, 'never back from ' + st);
        }
        // re-schedule in progress, no visit at all: Interested keeps the old status
        Lead fresh = new Lead(LastName = 'No Visit', Company = 'N/A', Primary_Phone_No__c = '9111100998',
                              Project__c = [SELECT Id FROM Project__c LIMIT 1].Id, LeadSource = 'Website');
        insert fresh;
        LeadVisitProgressService.rescheduling = true;
        Lead u3 = new Lead(Id = fresh.Id, Status = Label.Lead_Status_Interested);
        LeadVisitProgressService.keepBestProgress(new List<Lead>{ u3 }, new Map<Id, Lead>{ fresh.Id => new Lead(Id = fresh.Id, Status = Label.Lead_Status_Visit_Scheduled) });
        System.assertEquals(Label.Lead_Status_Visit_Scheduled, u3.Status);
    }

    @isTest
    static void reopenedBookedLeadWaitsForANewVisit() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        if (s.Active__c != true || String.isBlank(s.Completed_Status__c) || String.isBlank(s.Open_Visit_Statuses__c)) return;
        Lead l = new Lead(LastName = 'Reopened Lead', Company = 'N/A', Primary_Phone_No__c = '9111100996',
                          Project__c = [SELECT Id FROM Project__c LIMIT 1].Id, LeadSource = 'Website');
        insert l;
        Site_Visit__c older = new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(1));
        insert older;
        SiteVisitTestData.complete(older.Id);
        // reopened from Booked (LeadEnquiryService): New, waiting for a new site visit
        update new Lead(Id = l.Id, Status = LeadEnquiryService.STATUS_NEW, Reopened_From_Booking_On__c = System.now());

        Test.startTest();
        // only the older completed visit, nothing open: Site Visit Completed is blocked
        Database.SaveResult blocked = Database.update(new Lead(Id = l.Id, Status = Label.Lead_Status_Visit_Completed), false);
        System.assert(!blocked.isSuccess(), 'a new site visit is needed first');
        System.assert(blocked.getErrors()[0].getMessage().contains(Label.Lead_New_Visit_Required));
        // the new visit is scheduled: held at Site Visit Scheduled (the older visit does not lift it)
        insert new Site_Visit__c(Lead__c = l.Id, Scheduled_Date_Time__c = System.now().addDays(2));
        update new Lead(Id = l.Id, Status = Label.Lead_Status_Visit_Completed);
        Test.stopTest();
        System.assertEquals(Label.Lead_Status_Visit_Scheduled, [SELECT Status FROM Lead WHERE Id = :l.Id].Status);
    }
}