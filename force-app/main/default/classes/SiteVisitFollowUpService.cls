/**
 * SiteVisitFollowUpService (BRD 4.2 #7: Site Visit Completed -> Sales Follow-up Created, immediately)
 * -------------------------------------------------------------------------------------------------
 * When a Site Visit becomes Completed (by QR check-in or by hand), a follow-up is created for the
 * visit owner (Sales Manager) on the visit's Opportunity (else its Lead), due
 * Site Visit Setting.Follow_Up_After_Minutes__c working minutes later (owner's business hours /
 * weekly off). Type and Status from the setting; one follow-up per visit.
 */
public without sharing class SiteVisitFollowUpService {

    public static void onCompleted(List<Site_Visit__c> visits, Map<Id, Site_Visit__c> oldMap) {
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        Integer after = LeadSlaService.minutesOf(s.Follow_Up_After_Minutes__c);
        if (s.Active__c != true || after <= 0 || String.isBlank(s.Completed_Status__c)) return;

        List<Site_Visit__c> done = new List<Site_Visit__c>();
        for (Site_Visit__c v : visits) {
            Site_Visit__c old = oldMap == null ? null : oldMap.get(v.Id);
            if (v.Status__c == s.Completed_Status__c && (old == null || old.Status__c != s.Completed_Status__c)
                    && (v.Opportunity__c != null || v.Lead__c != null)) done.add(v);
        }
        if (done.isEmpty()) return;

        Set<Id> already = new Set<Id>();
        for (Follow_Up__c f : [SELECT Site_Visit__c FROM Follow_Up__c WHERE Site_Visit__c IN :done]) already.add(f.Site_Visit__c);
        Set<Id> ownerIds = new Set<Id>();
        for (Site_Visit__c v : done) if (LeadSlaService.isUser(v.OwnerId)) ownerIds.add(v.OwnerId);
        Map<Id, User> owners = new Map<Id, User>([SELECT Id, Name, Email, ManagerId, Weekly_Off__c, IsActive FROM User WHERE Id IN :ownerIds]);

        Datetime now = System.now();
        List<Follow_Up__c> create = new List<Follow_Up__c>();
        for (Site_Visit__c v : done) {
            if (already.contains(v.Id)) continue;
            User owner = owners.get(v.OwnerId);
            Follow_Up__c f = new Follow_Up__c(
                Site_Visit__c = v.Id,
                Scheduled_Date__c = LeadSlaService.addWorkingMinutes(owner, now, after),
                Subject__c = String.format(Label.SV_Follow_Up_Subject, new List<Object>{ v.Name }).abbreviate(255),
                Remarks__c = Label.SV_Follow_Up_Remarks);
            if (v.Opportunity__c != null) f.Opportunity__c = v.Opportunity__c; else f.Lead__c = v.Lead__c;
            if (owner != null && owner.IsActive) f.OwnerId = owner.Id;
            if (String.isNotBlank(s.Follow_Up_Type__c)) f.Follow_Up_Type__c = s.Follow_Up_Type__c;
            if (String.isNotBlank(s.Follow_Up_Status__c)) f.Status__c = s.Follow_Up_Status__c;
            create.add(f);
        }
        if (create.isEmpty()) return;
        // system mode: a QR check-in runs as the site guest user
        Database.SaveResult[] res = Database.insert(create, false, AccessLevel.SYSTEM_MODE);
        List<String> errors = new List<String>();
        for (Integer i = 0; i < res.size(); i++) if (!res[i].isSuccess()) errors.add(create[i].Site_Visit__c + ': ' + res[i].getErrors()[0].getMessage());
        if (!errors.isEmpty()) {
            Database.insert(new Integration_Log__c(Apex_Class__c = 'SiteVisitFollowUpService', Status_Code__c = 'WARN',
                Error_Message__c = String.join(errors, '\n').abbreviate(32000)), false, AccessLevel.SYSTEM_MODE);
        }
    }
}