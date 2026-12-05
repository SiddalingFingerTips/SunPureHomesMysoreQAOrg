public with sharing class LeadSourceDailyReportController {

    public class SourceReportWrapper {
        @AuraEnabled public String leadSource { get; set; }
        @AuraEnabled public Integer leads { get; set; }
        @AuraEnabled public Integer notCalled { get; set; }
        @AuraEnabled public Integer rnr { get; set; }
        @AuraEnabled public Integer poor { get; set; }
        @AuraEnabled public Integer notInterested { get; set; }
        @AuraEnabled public Integer followUp { get; set; }
        @AuraEnabled public Integer siteVisitScheduled { get; set; }
        @AuraEnabled public Integer siteVisitDone { get; set; }
        @AuraEnabled public Boolean isTotal { get; set; }

        public SourceReportWrapper() {
            leads = 0;
            notCalled = 0;
            rnr = 0;
            poor = 0;
            notInterested = 0;
            followUp = 0;
            siteVisitScheduled = 0;
            siteVisitDone = 0;
            isTotal = false;
        }
    }

    public List<SourceReportWrapper> getReportForVF() {
        return LeadSourceDailyReportController.getReport();
    }

    @AuraEnabled(cacheable=true)
    public static List<SourceReportWrapper> getReport() {

        // ==========================================
        // 5:30 PM TO 5:30 PM WINDOW
        // ==========================================

        Time cutoffTime = Time.newInstance(17, 30, 0, 0);
        Datetime nowDT = System.now();
        Datetime today530PM = Datetime.newInstance(Date.today(), cutoffTime);

        Datetime startDateTime;
        Datetime endDateTime;

        if (nowDT >= today530PM) {
            startDateTime = today530PM;
            endDateTime = today530PM.addDays(1);
        } else {
            startDateTime = today530PM.addDays(-1);
            endDateTime = today530PM;
        }

        Map<String, SourceReportWrapper> reportMap = new Map<String, SourceReportWrapper>();

        // ==========================================
        // LOAD ALL SOURCES FIRST
        // ==========================================

        for (AggregateResult ar : [
            SELECT LeadSource source
            FROM Lead
            WHERE LeadSource != null
            GROUP BY LeadSource
        ]) {
            String source = String.valueOf(ar.get('source'));
            SourceReportWrapper wrap = new SourceReportWrapper();
            wrap.leadSource = source;
            reportMap.put(source, wrap);
        }

        if (!reportMap.containsKey('Blank')) {
            SourceReportWrapper wrap = new SourceReportWrapper();
            wrap.leadSource = 'Blank';
            reportMap.put('Blank', wrap);
        }

        // ==========================================
        // LEADS CREATED IN WINDOW
        // ==========================================

        Set<Id> leadIdsInWindow = new Set<Id>();

        for (AggregateResult ar : [
            SELECT LeadSource source, COUNT(Id) total
            FROM Lead
            WHERE CreatedDate >= :startDateTime
            AND CreatedDate < :endDateTime
            GROUP BY LeadSource
        ]) {
            String source = String.valueOf(ar.get('source'));
            if (String.isBlank(source)) source = 'Blank';
            if (reportMap.containsKey(source)) {
                reportMap.get(source).leads = (Integer) ar.get('total');
            }
        }

        // Collect lead IDs in window for task + site visit scoping
        for (Lead l : [
            SELECT Id
            FROM Lead
            WHERE CreatedDate >= :startDateTime
            AND CreatedDate < :endDateTime
        ]) {
            leadIdsInWindow.add(l.Id);
        }

        // ==========================================
        // NOT CALLED — leads in window with Status = 'New'
        // ==========================================

        for (AggregateResult ar : [
            SELECT LeadSource source, COUNT(Id) total
            FROM Lead
            WHERE CreatedDate >= :startDateTime
            AND CreatedDate < :endDateTime
            AND Status = 'New'
            GROUP BY LeadSource
        ]) {
            String source = String.valueOf(ar.get('source'));
            if (String.isBlank(source)) source = 'Blank';
            if (!reportMap.containsKey(source)) {
                SourceReportWrapper wrap = new SourceReportWrapper();
                wrap.leadSource = source;
                reportMap.put(source, wrap);
            }
            reportMap.get(source).notCalled = (Integer) ar.get('total');
        }

        // ==========================================
        // TASKS — created in window, for leads in window
        // most recent task per lead only
        // ==========================================

        List<Task> tasks = [
            SELECT Id, WhoId, Sub_Status__c, CreatedDate
            FROM Task
            WHERE WhoId IN :leadIdsInWindow
            AND CreatedDate >= :startDateTime
            AND CreatedDate < :endDateTime
            AND WhoId != null
            ORDER BY CreatedDate DESC
        ];

        Map<Id, Task> latestTaskPerLead = new Map<Id, Task>();
        for (Task t : tasks) {
            if (String.valueOf(t.WhoId).startsWith('00Q')) {
                if (!latestTaskPerLead.containsKey(t.WhoId)) {
                    latestTaskPerLead.put(t.WhoId, t);
                }
            }
        }

        Map<Id, Lead> leadMap = new Map<Id, Lead>([
            SELECT Id, LeadSource
            FROM Lead
            WHERE Id IN :latestTaskPerLead.keySet()
        ]);

        for (Id leadId : latestTaskPerLead.keySet()) {
            Task t = latestTaskPerLead.get(leadId);
            Lead ld = leadMap.get(leadId);
            if (ld == null) continue;

            String source = String.isBlank(ld.LeadSource) ? 'Blank' : ld.LeadSource;

            if (!reportMap.containsKey(source)) {
                SourceReportWrapper wrap = new SourceReportWrapper();
                wrap.leadSource = source;
                reportMap.put(source, wrap);
            }

            SourceReportWrapper wrap = reportMap.get(source);

            if (t.Sub_Status__c == 'RnR')                wrap.rnr++;
            else if (t.Sub_Status__c == 'Poor')           wrap.poor++;
            else if (t.Sub_Status__c == 'Follow-Up')      wrap.followUp++;
            else if (t.Sub_Status__c == 'Not Interested') wrap.notInterested++;
        }

        // ==========================================
        // SITE VISITS — last modified in window, for leads in window
        // ==========================================

        List<Site_Visit__c> svList = [
            SELECT Id, Status__c, Lead__r.LeadSource
            FROM Site_Visit__c
            WHERE Lead__c IN :leadIdsInWindow
            AND LastModifiedDate >= :startDateTime
            AND LastModifiedDate < :endDateTime
            AND Lead__c != null
        ];

        for (Site_Visit__c sv : svList) {
            String source = String.isBlank(sv.Lead__r.LeadSource) ? 'Blank' : sv.Lead__r.LeadSource;

            if (!reportMap.containsKey(source)) {
                SourceReportWrapper wrap = new SourceReportWrapper();
                wrap.leadSource = source;
                reportMap.put(source, wrap);
            }

            SourceReportWrapper wrap = reportMap.get(source);
            if (sv.Status__c == 'Scheduled')  wrap.siteVisitScheduled++;
            else if (sv.Status__c == 'Completed') wrap.siteVisitDone++;
        }

        // ==========================================
        // TOTAL ROW
        // ==========================================

        List<SourceReportWrapper> finalList = new List<SourceReportWrapper>();
        SourceReportWrapper total = new SourceReportWrapper();
        total.leadSource = 'Total';
        total.isTotal = true;

        List<String> sourceNames = new List<String>(reportMap.keySet());
        sourceNames.sort();

        for (String source : sourceNames) {
            SourceReportWrapper wrap = reportMap.get(source);
            finalList.add(wrap);
            total.leads             += wrap.leads;
            total.notCalled         += wrap.notCalled;
            total.rnr               += wrap.rnr;
            total.poor              += wrap.poor;
            total.notInterested     += wrap.notInterested;
            total.followUp          += wrap.followUp;
            total.siteVisitScheduled += wrap.siteVisitScheduled;
            total.siteVisitDone     += wrap.siteVisitDone;
        }

        finalList.add(total);
        return finalList;
    }
}