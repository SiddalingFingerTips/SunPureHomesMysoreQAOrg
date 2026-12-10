@isTest
private class QuoteTdsServiceTest {

    @isTest
    static void plotBelowFiftyLakhHasNoTds() {
        Unit_Price_Setting__mdt plot = Unit_Price_Setting__mdt.getInstance('Plot');
        if (plot == null || plot.TDS_Threshold__c == null) return;
        Project__c p = new Project__c(Name = 'TDS Project');
        insert p;
        Block__c b = new Block__c(Name = 'Plots', Project__c = p.Id);
        insert b;
        Floor__c f = new Floor__c(Name = 'Ground', Block__c = b.Id);
        insert f;
        Unit__c u = new Unit__c(Name = '1', Floor__c = f.Id, Project_Type__c = plot.Property_Type__c, Area_sqm__c = 100, Basic_Value__c = 1000);
        insert u;
        Opportunity o = new Opportunity(Name = 'TDS Opp', CloseDate = Date.today().addDays(9), Project__c = p.Id,
            StageName = [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName);
        insert o;
        Decimal plotValue = [SELECT Basic_Value_of_Plot__c FROM Unit__c WHERE Id = :u.Id].Basic_Value_of_Plot__c;
        Quote q = new Quote(Name = 'TDS Q', OpportunityId = o.Id, Unit__c = u.Id, Discount_Amount__c = 0);
        insert q;
        Quote saved = [SELECT Below_TDS_Threshold__c, TDS_U_S_194_IA_on_Unit_Sale_1__c FROM Quote WHERE Id = :q.Id];
        Boolean below = plotValue == null || plotValue < plot.TDS_Threshold__c;
        System.assertEquals(below, saved.Below_TDS_Threshold__c);
        if (below) System.assertEquals(0, saved.TDS_U_S_194_IA_on_Unit_Sale_1__c, 'no 1% TDS below the threshold');
    }
}