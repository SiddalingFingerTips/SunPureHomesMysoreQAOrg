trigger ReEnquiryProjectsTrigger on Re_Enquiry__c (after insert, after update) {
    // Lead.Projects_Interested__c lists every project the customer enquired about.
    ProjectsInterestedService.fromRecords(Trigger.new, Trigger.oldMap, 'Lead__c', new List<String>{ 'Project__c', 'Lead__c' });
}