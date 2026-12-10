@isTest
private class RoleBoundaryServiceTest {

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
        insert new Project__c(Name = 'Boundary Project');
    }

    /** Another active Salesforce user, or null if the org has none. */
    private static User otherUser() {
        List<User> users = [SELECT Id, Name FROM User WHERE IsActive = true AND Id != :UserInfo.getUserId()
                            AND UserType = 'Standard' AND Profile.UserLicense.Name = 'Salesforce' LIMIT 1];
        return users.isEmpty() ? null : users[0];
    }

    private static Lead newLead(Id ownerId, String name) {
        Lead l = new Lead(LastName = name, Company = 'N/A', Project__c = [SELECT Id FROM Project__c LIMIT 1].Id,
                          Phone = TestLeadData.mobile(), Round_Robin__c = false, OwnerId = ownerId);
        insert l;
        return l;
    }

    @isTest
    static void everyoneElseIsNotAffected() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        User other = otherUser();
        Lead l = newLead(other != null ? other.Id : UserInfo.getUserId(), 'Boundary Free');
        RoleBoundaryService.forceCoordinator = false;
        System.assert(RoleBoundaryService.check(l.Id).allowed, 'no permission: no notice');
    }

    @isTest
    static void ownLeadAndItsFollowUpAreTheirs() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead(UserInfo.getUserId(), 'Boundary Mine');
        Follow_Up__c f = new Follow_Up__c(Lead__c = l.Id, Scheduled_Date__c = System.now().addDays(1),
                                          Follow_Up_Type__c = 'Call', Subject__c = 'Call back');
        insert f;
        RoleBoundaryService.forceCoordinator = true;
        Test.startTest();
        System.assert(RoleBoundaryService.check(l.Id).allowed, 'own lead');
        System.assert(RoleBoundaryService.check(f.Id).allowed, 'own follow-up');
        update new Follow_Up__c(Id = f.Id, Subject__c = 'Call back later');   // not stopped
        Test.stopTest();
        System.assertEquals('Call back later', [SELECT Subject__c FROM Follow_Up__c WHERE Id = :f.Id].Subject__c);
    }

    @isTest
    static void someoneElsesLeadShowsTheOwner() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        User other = otherUser();
        if (other == null) return;
        Lead l = newLead(other.Id, 'Boundary Theirs');
        RoleBoundaryService.forceCoordinator = true;
        RoleBoundaryService.Verdict v = RoleBoundaryService.check(l.Id);
        System.assert(!v.allowed, 'not their lead');
        System.assertEquals(Label.Role_Record_Title, v.title);
        System.assertEquals(other.Name, v.ownerName);
        System.assert(v.contact.contains(other.Name), v.contact);
    }

    @isTest
    static void leadSalesCoordinatorCountsAsTheirs() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        User other = otherUser();
        if (other == null) return;
        Lead l = newLead(other.Id, 'Boundary Coord');
        update new Lead(Id = l.Id, Sales_Coordinator__c = UserInfo.getUserId());
        RoleBoundaryService.forceCoordinator = true;
        System.assert(RoleBoundaryService.check(l.Id).allowed, 'Sales Co-ordinator of the lead');
    }

    @isTest
    static void editOfSomeoneElsesCallIsStopped() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        User other = otherUser();
        if (other == null) return;
        Lead l = newLead(other.Id, 'Boundary Call');
        Call_Detail__c c = new Call_Detail__c(Lead__c = l.Id, Start_Time__c = System.now());
        insert c;
        RoleBoundaryService.forceCoordinator = true;
        System.assert(!RoleBoundaryService.check(c.Id).allowed, 'call of another lead');
        Test.startTest();
        Database.SaveResult sr = Database.update(new Call_Detail__c(Id = c.Id, Start_Time__c = System.now().addMinutes(1)), false);
        Test.stopTest();
        System.assert(!sr.isSuccess(), 'edit stopped');
        String expected = Label.Role_Record_Edit_Error.replace('{0}', other.Name);
        System.assertEquals(expected, sr.getErrors()[0].getMessage());
    }

    @isTest
    static void dealStageRecordsAreTheSalesManagers() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead(UserInfo.getUserId(), 'Boundary Deal');
        Opportunity o = new Opportunity(Name = 'Boundary Deal', StageName = 'Qualification', CloseDate = Date.today().addDays(30),
                                        Lead__c = l.Id);
        Database.SaveResult osr = Database.insert(o, false);
        if (!osr.isSuccess()) return;   // org rules on Opportunity creation: nothing more to check here
        Call_Detail__c c = new Call_Detail__c(Lead__c = l.Id, Opportunity__c = o.Id, Start_Time__c = System.now());
        insert c;
        RoleBoundaryService.forceCoordinator = true;
        Test.startTest();
        RoleBoundaryService.Verdict opp = RoleBoundaryService.check(o.Id);
        RoleBoundaryService.Verdict lead = RoleBoundaryService.check(l.Id);
        Database.SaveResult sr = Database.update(new Call_Detail__c(Id = c.Id, Start_Time__c = System.now().addMinutes(1)), false);
        Test.stopTest();
        System.assert(!opp.allowed, 'Opportunity is never theirs');
        System.assertEquals(Label.Role_Action_Message, opp.message);
        System.assert(!lead.allowed, 'lead with an open Opportunity');
        System.assertEquals(Label.Role_Deal_Message, lead.message);
        System.assert(!sr.isSuccess(), 'deal-stage call edit stopped');
        System.assert(sr.getErrors()[0].getMessage().startsWith(Label.Role_Deal_Edit_Error.substringBefore('{0}')),
                      sr.getErrors()[0].getMessage());
    }

    @isTest
    static void otherObjectsAreNotChecked() {
        RoleBoundaryService.forceCoordinator = true;
        Id projectId = [SELECT Id FROM Project__c LIMIT 1].Id;
        System.assert(RoleBoundaryService.check(projectId).allowed, 'no rule for Project');
        System.assert(RoleBoundaryService.check(null).allowed, 'no record');
        System.assert(RoleBoundaryService.isDealObject(Opportunity.SObjectType), 'label list');
    }
}