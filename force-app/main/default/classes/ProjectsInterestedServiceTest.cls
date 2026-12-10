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

    @isTest
    static void addsProjectsNamedByTheLatestEnquiry() {
        Project__c a = new Project__c(Name = 'PI Main Project');
        Project__c b = new Project__c(Name = 'PI Requested Project');
        Project__c c = new Project__c(Name = 'PI Third Tower');
        insert new List<Project__c>{ a, b, c };
        // exact name in another case, a partial name, an unknown name and the main project again
        Lead l = new Lead(LastName = 'PI Requested Lead', Company = 'N/A', Primary_Phone_No__c = '9111100995', Project__c = a.Id,
                          LeadSource = 'Website', Projects_Requested__c = 'pi requested project, Third Tower; Unknown Towers, PI Main Project');
        insert l;
        Test.startTest();
        ProjectsInterestedService.refreshNow(new Set<Id>{ l.Id });
        Test.stopTest();
        String v = [SELECT Projects_Interested__c FROM Lead WHERE Id = :l.Id].Projects_Interested__c;
        System.assert(v.startsWith(String.format(Label.Projects_Interested_Main, new List<Object>{ 'PI Main Project' })), v);
        System.assert(v.contains('PI Requested Project'), v);
        System.assert(v.contains('PI Third Tower'), v);
        System.assert(v.contains('Unknown Towers'), v);
        System.assertEquals(1, v.countMatches('PI Main Project'), v);

        // the latest enquiry names other projects: the list follows it
        update new Lead(Id = l.Id, Projects_Requested__c = 'PI Third Tower');
        ProjectsInterestedService.refreshNow(new Set<Id>{ l.Id });
        v = [SELECT Projects_Interested__c FROM Lead WHERE Id = :l.Id].Projects_Interested__c;
        System.assert(v.contains('PI Third Tower') && !v.contains('PI Requested Project') && !v.contains('Unknown Towers'), v);

        // a short or ambiguous name is not guessed
        System.assertEquals(null, ProjectsInterestedService.match('PI', new List<Project__c>{ a, b, c }));
        System.assertEquals(null, ProjectsInterestedService.match('PI ', new List<Project__c>{ a, b, c }));
        System.assertEquals(null, ProjectsInterestedService.match('Project', new List<Project__c>{ a, b, c }));
    }
}