public with sharing class ProjectDailyReportController {
public class ProjectReportWrapper {

    @AuraEnabled public String reportDate { get; set; }
    @AuraEnabled public String projectName { get; set; }
    @AuraEnabled public Integer totalLeads { get; set; }
    @AuraEnabled public Integer rnr { get; set; }
    @AuraEnabled public Integer poor { get; set; }
    @AuraEnabled public Integer followUp { get; set; }
    @AuraEnabled public Integer interestedInSiteVisit { get; set; }
    @AuraEnabled public Integer notCalled { get; set; }
    @AuraEnabled public Integer notInterested { get; set; }
    @AuraEnabled public Integer interested { get; set; }
    @AuraEnabled public Integer siteVisitScheduled { get; set; }
    @AuraEnabled public Integer siteVisitDone { get; set; }
    @AuraEnabled public Integer lost { get; set; }
    @AuraEnabled public Integer closuresToday { get; set; }
    @AuraEnabled public Integer closuresWeek { get; set; }
    @AuraEnabled public Integer closuresMonth { get; set; }
    @AuraEnabled public Decimal targetForMonth { get; set; }
    @AuraEnabled public Boolean isTotal { get; set; }

    // Constructor to set defaults
    public ProjectReportWrapper() {
        totalLeads = 0;
        rnr = 0;
        poor = 0;
        followUp = 0;
        interestedInSiteVisit = 0;
        notCalled = 0;
        notInterested = 0;
        interested = 0;
        siteVisitScheduled = 0;
        siteVisitDone = 0;
        lost = 0;
        closuresToday = 0;
        closuresWeek = 0;
        closuresMonth = 0;
        targetForMonth = 0;
        isTotal = false;
    }
}

    // ==========================================
    // INSTANCE GETTER FOR VISUALFORCE
    // ==========================================

    public List<ProjectReportWrapper> getDailyReportForVF() {
        return ProjectDailyReportController.getDailyReport();
    }

    // ==========================================
    // AURA ENABLED STATIC METHOD
    // ==========================================

    @AuraEnabled(cacheable=true)
    public static List<ProjectReportWrapper> getDailyReport() {

        Time cutoffTime = Time.newInstance(17, 30, 0, 0);

        Datetime nowDT = System.now();

        Datetime today5PM = Datetime.newInstance(
            Date.today(),
            cutoffTime
        );

        Datetime startDateTime;
        Datetime endDateTime;

        if(nowDT >= today5PM) {
            startDateTime = today5PM;
            endDateTime = today5PM.addDays(1);
        } else {
            startDateTime = today5PM.addDays(-1);
            endDateTime = today5PM;
        }

        Map<Id, ProjectReportWrapper> reportMap = new Map<Id, ProjectReportWrapper>();

        // ==========================================
        // LOAD ALL PROJECTS
        // ==========================================

        List<Project__c> allProjects = [
            SELECT Id,
                   Name,
                   Target_for_the_month__c
            FROM Project__c
            ORDER BY Name
        ];

        for(Project__c proj : allProjects) {

            ProjectReportWrapper wrap = new ProjectReportWrapper();

            wrap.projectName = proj.Name;
            wrap.reportDate = String.valueOf(Date.today());
            wrap.targetForMonth =
                proj.Target_for_the_month__c != null
                ? proj.Target_for_the_month__c
                : 0;

            reportMap.put(proj.Id, wrap);
        }

        // ==========================================
        // TODAY LEADS
        // ==========================================

        List<Lead> todayLeads = [
            SELECT Id,
                   Project__c,
                   Status
            FROM Lead
            WHERE CreatedDate >= :startDateTime
            AND CreatedDate < :endDateTime
            AND Project__c != null
        ];

        Set<Id> todayLeadIds = new Set<Id>();

        for(Lead ld : todayLeads) {

            todayLeadIds.add(ld.Id);

            if(reportMap.containsKey(ld.Project__c)) {

                ProjectReportWrapper wrap = reportMap.get(ld.Project__c);

                wrap.totalLeads++;

                if(ld.Status == 'New') {
                    wrap.notCalled++;
                } else if(ld.Status == 'Interested') {
                    wrap.interested++;
                }
            }
        }

        // ==========================================
        // TASK SUB STATUS FOR TODAY LEADS
        // ==========================================

        List<Task> taskList = [
            SELECT Id,
                   Sub_Status__c,
                   WhoId,
                   CreatedDate
            FROM Task
            WHERE WhoId IN :todayLeadIds
            ORDER BY CreatedDate DESC, Id DESC
        ];

        Map<Id, Task> latestTaskPerLead = new Map<Id, Task>();

        for(Task t : taskList) {
            if(!latestTaskPerLead.containsKey(t.WhoId)) {
                latestTaskPerLead.put(t.WhoId, t);
            }
        }

        Map<Id, Lead> leadMap = new Map<Id, Lead>(todayLeads);

        for(Id leadId : latestTaskPerLead.keySet()) {

            Task t = latestTaskPerLead.get(leadId);

            if(leadMap.containsKey(leadId)) {

                Lead ld = leadMap.get(leadId);

                if(reportMap.containsKey(ld.Project__c)) {

                    ProjectReportWrapper wrap = reportMap.get(ld.Project__c);

                    if(t.Sub_Status__c == 'RnR') {
                        wrap.rnr++;
                    } else if(t.Sub_Status__c == 'Poor') {
                        wrap.poor++;
                    } else if(t.Sub_Status__c == 'Follow-Up') {
                        wrap.followUp++;
                    } else if(t.Sub_Status__c == 'Not Interested') {
                        wrap.notInterested++;
                    } else if(t.Sub_Status__c == 'Interested In Site Visit') {
                        wrap.interestedInSiteVisit++;
                    }
                }
            }
        }

        // ==========================================
        // SITE VISITS
        // ==========================================

        List<AggregateResult> svResults = [
            SELECT Project__c projectId,
                   Status__c status,
                   COUNT(Id) total
            FROM Site_Visit__c
            WHERE LastModifiedDate >= :startDateTime
            AND LastModifiedDate < :endDateTime
            AND Project__c != null
            GROUP BY Project__c, Status__c
        ];

        for(AggregateResult ar : svResults) {

            Id projectId = (Id) ar.get('projectId');
            String status = (String) ar.get('status');
            Integer total = (Integer) ar.get('total');

            if(reportMap.containsKey(projectId)) {

                ProjectReportWrapper wrap = reportMap.get(projectId);

                if(status == 'Scheduled') {
                    wrap.siteVisitScheduled = total;
                } else if(status == 'Completed') {
                    wrap.siteVisitDone = total;
                }
            }
        }

        // ==========================================
        // LOST / CLOSURES TODAY
        // ==========================================

        List<AggregateResult> oppResults = [
            SELECT Project__c projectId,
                   StageName,
                   COUNT(Id) total
            FROM Opportunity
            WHERE Closed_Won_Lost_Date__c >= :startDateTime
            AND Closed_Won_Lost_Date__c < :endDateTime
            AND Project__c != null
            GROUP BY Project__c, StageName
        ];

        for(AggregateResult ar : oppResults) {

            Id projectId = (Id) ar.get('projectId');
            String stage = (String) ar.get('StageName');
            Integer total = (Integer) ar.get('total');

            if(reportMap.containsKey(projectId)) {

                ProjectReportWrapper wrap = reportMap.get(projectId);

                if(stage == 'Closed Lost') {
                    wrap.lost = total;
                } else if(stage == 'Closed Won') {
                    wrap.closuresToday = total;
                }
            }
        }

        // ==========================================
        // CLOSURES THIS WEEK
        // ==========================================

        Date startWeek = Date.today().toStartOfWeek();
        Date endWeek = startWeek.addDays(6);

        List<AggregateResult> weekResults = [
            SELECT Project__c projectId,
                   COUNT(Id) total
            FROM Opportunity
            WHERE Closure_in_one_week_date__c >= :startWeek
            AND Closure_in_one_week_date__c <= :endWeek
            AND StageName NOT IN ('Closed Won', 'Closed Lost')
            AND Project__c != null
            GROUP BY Project__c
        ];

        for(AggregateResult ar : weekResults) {

            Id projectId = (Id) ar.get('projectId');
            Integer total = (Integer) ar.get('total');

            if(reportMap.containsKey(projectId)) {
                reportMap.get(projectId).closuresWeek = total;
            }
        }

        // ==========================================
        // CLOSURES THIS MONTH
        // ==========================================

        Date startMonth = Date.today().toStartOfMonth();
        Date endMonth = startMonth.addMonths(1).addDays(-1);

        List<AggregateResult> monthResults = [
            SELECT Project__c projectId,
                   COUNT(Id) total
            FROM Opportunity
            WHERE Closure_Expected_in_a_Month_Date__c >= :startMonth
            AND Closure_Expected_in_a_Month_Date__c <= :endMonth
            AND StageName NOT IN ('Closed Won', 'Closed Lost')
            AND Project__c != null
            GROUP BY Project__c
        ];

        for(AggregateResult ar : monthResults) {

            Id projectId = (Id) ar.get('projectId');
            Integer total = (Integer) ar.get('total');

            if(reportMap.containsKey(projectId)) {
                reportMap.get(projectId).closuresMonth = total;
            }
        }

        // ==========================================
        // FINAL LIST + TOTAL ROW
        // ==========================================

        List<ProjectReportWrapper> finalList = new List<ProjectReportWrapper>();

        ProjectReportWrapper totalRow = new ProjectReportWrapper();
        totalRow.projectName = 'Total';
        totalRow.isTotal = true;
        totalRow.reportDate = '';

        for(ProjectReportWrapper wrap : reportMap.values()) {

            finalList.add(wrap);

            totalRow.totalLeads += wrap.totalLeads;
            totalRow.rnr += wrap.rnr;
            totalRow.poor += wrap.poor;
            totalRow.followUp += wrap.followUp;
            totalRow.interestedInSiteVisit += wrap.interestedInSiteVisit;
            totalRow.notCalled += wrap.notCalled;
            totalRow.notInterested += wrap.notInterested;
            totalRow.interested += wrap.interested;
            totalRow.siteVisitScheduled += wrap.siteVisitScheduled;
            totalRow.siteVisitDone += wrap.siteVisitDone;
            totalRow.lost += wrap.lost;
            totalRow.closuresToday += wrap.closuresToday;
            totalRow.closuresWeek += wrap.closuresWeek;
            totalRow.closuresMonth += wrap.closuresMonth;
            totalRow.targetForMonth +=
                (wrap.targetForMonth != null ? wrap.targetForMonth : 0);
        }

        finalList.add(totalRow);

        return finalList;
    }
}