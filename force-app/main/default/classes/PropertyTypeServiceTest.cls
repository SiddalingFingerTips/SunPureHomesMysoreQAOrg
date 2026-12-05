@isTest
private class PropertyTypeServiceTest {

    @isTest
    static void typeComesFromTheProject() {
        // the first active Opportunity value, and a longer Project text that starts with it
        String value = Opportunity.Property_Type__c.getDescribe().getPicklistValues()[0].getValue();
        System.assertEquals(value, PropertyTypeService.match(value + 'ted Development', Opportunity.Property_Type__c));
        System.assertEquals(null, PropertyTypeService.match('', Opportunity.Property_Type__c));
        System.assertEquals(null, PropertyTypeService.match('Unknown kind', Opportunity.Property_Type__c));

        String projectType;
        for (Schema.PicklistEntry e : Project__c.Property_Type__c.getDescribe().getPicklistValues()) {
            if (e.isActive() && PropertyTypeService.match(e.getValue(), Opportunity.Property_Type__c) != null) { projectType = e.getValue(); break; }
        }
        if (projectType == null) return;
        Project__c p = new Project__c(Name = 'Type Project', Property_Type__c = projectType);
        insert p;
        Opportunity o = new Opportunity(Name = 'Type Opp', CloseDate = Date.today().addDays(30), Project__c = p.Id,
                StageName = [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName);
        Test.startTest();
        insert o;
        Test.stopTest();
        System.assertEquals(PropertyTypeService.match(projectType, Opportunity.Property_Type__c),
                [SELECT Property_Type__c FROM Opportunity WHERE Id = :o.Id].Property_Type__c);

        Lead l = new Lead(LastName = 'Type Lead', Company = 'N/A', Project__c = p.Id);
        PropertyTypeService.forLeads(new List<Lead>{ l }, null);
        System.assertEquals(PropertyTypeService.match(projectType, Lead.Interested_In__c), l.Interested_In__c);
    }
}