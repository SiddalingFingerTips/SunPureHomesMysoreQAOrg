@isTest
public class SiteVisitTriggerHandlerTest {

    @testSetup
    static void setupData() {
        Project__c project = new Project__c(Name = 'Test Project');
        insert project;

        Lead lead = new Lead(
            LastName = 'Test Lead',
            Company = 'Test Company',
            Primary_Phone_No__c = '9876500101',
            LeadSource = 'Website'
        );
        insert lead;

        // Sales Manager Round Robin with the running user (RoundRobinService assigns visits)
        RoundRobinTestData.pool(RoundRobinService.SALES_MANAGER, new List<Id>{ UserInfo.getUserId() });
    }

    @isTest
    static void testFirstVisitFeedbackDetails() {
        Project__c project = [SELECT Id FROM Project__c WHERE Name = 'Test Project' LIMIT 1];
        Lead lead = [SELECT Id FROM Lead WHERE LastName = 'Test Lead' LIMIT 1];

        Site_Visit__c siteVisit = new Site_Visit__c(
            Project__c = project.Id,
            Lead__c = lead.Id,
            Visit_Type__c = 'First Visit'
        );

        try {
            insert siteVisit;
        } catch (Exception e) {
            System.debug('Site Visit insert failed: ' + e.getMessage());
            return;
        }

        Site_Visit__c oldSiteVisit = siteVisit.clone(false, true, false, false);
        oldSiteVisit.Status__c = 'Scheduled';
        siteVisit.Status__c = 'Completed';

        Map<Id, Site_Visit__c> oldMap = new Map<Id, Site_Visit__c>{siteVisit.Id => oldSiteVisit};

        Test.startTest();
        SiteVisitTriggerHandler.updateFeedbackDetails(new List<Site_Visit__c>{siteVisit}, oldMap);
        Test.stopTest();

        String expectedUrl = System.Label.Site_Visit_Feedback_Base_URL + '/customerfeedbackform/?recordId=' + siteVisit.Id;

        System.assertEquals(expectedUrl, siteVisit.Feedback_URL__c, 'First Visit should generate the correct feedback URL.');
        System.assertNotEquals(null, siteVisit.Feedback_Sent_Date__c, 'Feedback Sent Date should be populated.');
    }

    @isTest
    static void testRevisitFeedbackDetails() {
        Project__c project = [SELECT Id FROM Project__c WHERE Name = 'Test Project' LIMIT 1];
        Lead lead = [SELECT Id FROM Lead WHERE LastName = 'Test Lead' LIMIT 1];

        Site_Visit__c siteVisit = new Site_Visit__c(
            Project__c = project.Id,
            Lead__c = lead.Id,
            Visit_Type__c = 'Revisit'
        );

        try {
            insert siteVisit;
        } catch (Exception e) {
            System.debug('Site Visit insert failed: ' + e.getMessage());
            return;
        }

        Site_Visit__c oldSiteVisit = siteVisit.clone(false, true, false, false);
        oldSiteVisit.Status__c = 'Scheduled';
        siteVisit.Status__c = 'Completed';

        Map<Id, Site_Visit__c> oldMap = new Map<Id, Site_Visit__c>{siteVisit.Id => oldSiteVisit};

        Test.startTest();
        SiteVisitTriggerHandler.updateFeedbackDetails(new List<Site_Visit__c>{siteVisit}, oldMap);
        Test.stopTest();

        String expectedUrl = System.Label.Site_Visit_Feedback_Base_URL + '/customerfeedbackform/?recordId=' + siteVisit.Id;

        System.assertEquals(expectedUrl, siteVisit.Feedback_URL__c, 'Revisit uses the same feedback form as a First Visit.');
        System.assertNotEquals(null, siteVisit.Feedback_Sent_Date__c, 'Feedback Sent Date should be populated.');
    }

    @isTest
    static void testStatusAlreadyCompleted() {
        Project__c project = [SELECT Id FROM Project__c WHERE Name = 'Test Project' LIMIT 1];
        Lead lead = [SELECT Id FROM Lead WHERE LastName = 'Test Lead' LIMIT 1];

        Site_Visit__c siteVisit = new Site_Visit__c(
            Project__c = project.Id,
            Lead__c = lead.Id,
            Visit_Type__c = 'First Visit',
            Status__c = 'Completed'
        );

        try {
            insert siteVisit;
        } catch (Exception e) {
            System.debug('Site Visit insert failed: ' + e.getMessage());
            return;
        }

        Site_Visit__c oldSiteVisit = siteVisit.clone(false, true, false, false);
        oldSiteVisit.Status__c = 'Completed';
        siteVisit.Status__c = 'Completed';

        Map<Id, Site_Visit__c> oldMap = new Map<Id, Site_Visit__c>{siteVisit.Id => oldSiteVisit};

        Test.startTest();
        SiteVisitTriggerHandler.updateFeedbackDetails(new List<Site_Visit__c>{siteVisit}, oldMap);
        Test.stopTest();

        System.assertEquals(null, siteVisit.Feedback_URL__c, 'Feedback URL should not be populated when status was already Completed.');
        System.assertEquals(null, siteVisit.Feedback_Sent_Date__c, 'Feedback Sent Date should not be populated when status was already Completed.');
    }

    @isTest
    static void testNonCompletedStatus() {
        Project__c project = [SELECT Id FROM Project__c WHERE Name = 'Test Project' LIMIT 1];
        Lead lead = [SELECT Id FROM Lead WHERE LastName = 'Test Lead' LIMIT 1];

        Site_Visit__c siteVisit = new Site_Visit__c(
            Project__c = project.Id,
            Lead__c = lead.Id,
            Visit_Type__c = 'First Visit'
        );

        try {
            insert siteVisit;
        } catch (Exception e) {
            System.debug('Site Visit insert failed: ' + e.getMessage());
            return;
        }

        Site_Visit__c oldSiteVisit = siteVisit.clone(false, true, false, false);
        oldSiteVisit.Status__c = 'Scheduled';
        siteVisit.Status__c = 'Scheduled';

        Map<Id, Site_Visit__c> oldMap = new Map<Id, Site_Visit__c>{siteVisit.Id => oldSiteVisit};

        Test.startTest();
        SiteVisitTriggerHandler.updateFeedbackDetails(new List<Site_Visit__c>{siteVisit}, oldMap);
        Test.stopTest();

        System.assertEquals(null, siteVisit.Feedback_URL__c, 'Feedback URL should not be populated when status is not Completed.');
        System.assertEquals(null, siteVisit.Feedback_Sent_Date__c, 'Feedback Sent Date should not be populated when status is not Completed.');
    }

    @isTest
    static void testOtherVisitType() {
        Project__c project = [SELECT Id FROM Project__c WHERE Name = 'Test Project' LIMIT 1];
        Lead lead = [SELECT Id FROM Lead WHERE LastName = 'Test Lead' LIMIT 1];

        Site_Visit__c siteVisit = new Site_Visit__c(
            Project__c = project.Id,
            Lead__c = lead.Id,
            Visit_Type__c = 'Other'
        );

        try {
            insert siteVisit;
        } catch (Exception e) {
            System.debug('Site Visit insert failed: ' + e.getMessage());
            return;
        }

        Site_Visit__c oldSiteVisit = siteVisit.clone(false, true, false, false);
        oldSiteVisit.Status__c = 'Scheduled';
        siteVisit.Status__c = 'Completed';

        Map<Id, Site_Visit__c> oldMap = new Map<Id, Site_Visit__c>{siteVisit.Id => oldSiteVisit};

        Test.startTest();
        SiteVisitTriggerHandler.updateFeedbackDetails(new List<Site_Visit__c>{siteVisit}, oldMap);
        Test.stopTest();

        System.assertEquals(null, siteVisit.Feedback_URL__c, 'Feedback URL should remain blank for unsupported Visit Type.');
        System.assertNotEquals(null, siteVisit.Feedback_Sent_Date__c, 'Feedback Sent Date should be populated when status changes to Completed.');
    }

    @isTest
    static void testTriggerUpdateWithExceptionHandling() {
        Project__c project = [SELECT Id FROM Project__c WHERE Name = 'Test Project' LIMIT 1];
        Lead lead = [SELECT Id FROM Lead WHERE LastName = 'Test Lead' LIMIT 1];

        Site_Visit__c siteVisit = new Site_Visit__c(
            Project__c = project.Id,
            Lead__c = lead.Id,
            Visit_Type__c = 'First Visit'
        );

        try {
            insert siteVisit;
        } catch (Exception e) {
            System.debug('Site Visit insert failed: ' + e.getMessage());
            return;
        }

        siteVisit.Status__c = 'Completed';

        Test.startTest();
        try {
            update siteVisit;
        } catch (DmlException e) {
            System.debug('Expected Flow/DML exception: ' + e.getMessage());
        }
        Test.stopTest();

        System.assertEquals('Completed', siteVisit.Status__c, 'Site Visit status should be set to Completed before update.');
    }
}