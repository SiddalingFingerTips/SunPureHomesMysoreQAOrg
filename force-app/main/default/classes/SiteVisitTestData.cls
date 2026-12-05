/**
 * Test helper: completes a Site Visit with the outcome the Completed_Requires_Outcome rule asks
 * for (picklist values from the org). The Lead's Opportunity is created when its visit is
 * completed (LeadOpportunityService.opportunityForSiteVisits).
 */
@isTest
public class SiteVisitTestData {

    public static Site_Visit__c completed(Id visitId) {
        return new Site_Visit__c(Id = visitId, Status__c = SiteVisitNotificationService.setting().Completed_Status__c,
            Customer_Feedback__c = 'Liked the unit', Visit_Rating__c = firstValue(Site_Visit__c.Visit_Rating__c),
            Next_Action__c = firstValue(Site_Visit__c.Next_Action__c),
            Expected_Closure__c = firstValue(Site_Visit__c.Expected_Closure__c));
    }

    public static void complete(Id visitId) {
        update completed(visitId);
    }

    private static String firstValue(Schema.SObjectField f) {
        for (Schema.PicklistEntry e : f.getDescribe().getPicklistValues()) if (e.isActive()) return e.getValue();
        return null;
    }
}