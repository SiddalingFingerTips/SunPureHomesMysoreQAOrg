@isTest
private class ProjectsInterestedServiceTest {
    @isTest
    static void listsEveryProjectMainFirst() {
        Project__c a = new Project__c(Name = 'PI Main Project');
        Project__c b = new Project__c(Name = 'PI Second Project');
        insert new List<Project__c>{ a, b };
        Lead l = new Lead(LastName = 'PI Lead', Company = 'N/A', Primary_Phone_No__c = '9111100996', Project__c = a.Id, LeadSource = 'Website');
        insert l;
        insert new Re_Enquiry__c(Lead__c = l.Id, Project__c = b.Id);
        Test.startTest();
        ProjectsInterestedService.refreshNow(new Set<Id>{ l.Id });
        Test.stopTest();
        String v = [SELECT Projects_Interested__c FROM Lead WHERE Id = :l.Id].Projects_Interested__c;
        System.assert(v != null && v.startsWith(String.format(Label.Projects_Interested_Main, new List<Object>{ 'PI Main Project' })), v);
        System.assert(v.contains('PI Second Project'), v);
        // the trigger path queues a refresh without errors
        ProjectsInterestedService.fromRecords(new List<SObject>{ l }, null, 'Id', new List<String>{ 'Project__c' });
    }
}