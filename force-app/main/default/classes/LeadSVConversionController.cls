public without sharing class LeadSVConversionController {

    // Rolling "Today" window: yesterday 6:00 PM to today 6:00 PM
    private static final Time DAY_CUTOFF = Time.newInstance(18, 0, 0, 0);

    private static DateTime getTodayWindowStart() {
        return DateTime.newInstance(Date.today().addDays(-1), DAY_CUTOFF);
    }

    private static DateTime getTodayWindowEnd() {
        return DateTime.newInstance(Date.today(), DAY_CUTOFF);
    }

    @AuraEnabled(cacheable=true)
    public static LeadSVConversionData getConversionData() {

        LeadSVConversionData result = new LeadSVConversionData();

        result.today = getConversionForWindow(
            getTodayWindowStart(),
            getTodayWindowEnd()
        );

        result.month = getConversion(
            Date.today().toStartOfMonth(),
            Date.today()
        );

        result.ytd = getConversion(
            Date.newInstance(Date.today().year(), 1, 1),
            Date.today()
        );

        return result;
    }

    // Calendar-day based (used for Month and YTD)
    private static KPIData getConversion(Date startDate, Date endDate) {

        DateTime fromDt = DateTime.newInstance(
            startDate,
            Time.newInstance(0, 0, 0, 0)
        );

        DateTime toDt = DateTime.newInstance(
            endDate,
            Time.newInstance(23, 59, 59, 999)
        );

        return getConversionForWindow(fromDt, toDt);
    }

    // Shared logic - works off exact DateTime bounds (used for rolling "Today" too)
    private static KPIData getConversionForWindow(DateTime fromDt, DateTime toDt) {

        KPIData data = new KPIData();

        Set<Id> leadIds = new Set<Id>();

        for (Lead l : [
            SELECT Id
            FROM Lead
            WHERE CreatedDate >= :fromDt
            AND CreatedDate <= :toDt
            AND OwnerId = :UserInfo.getUserId()
        ]) {
            leadIds.add(l.Id);
        }

        data.leads = leadIds.size();

        if (!leadIds.isEmpty()) {

            // CHANGED: only count a Lead as "visited" when it has at least one
            // Site_Visit__c record with Status__c = 'Completed'.
            Set<Id> visitedLeadIds = new Set<Id>();

            for (Site_Visit__c sv : [
                SELECT Lead__c
                FROM Site_Visit__c
                WHERE Lead__c IN :leadIds
                AND Lead__c != null
                AND Status__c = 'Completed'
            ]) {
                visitedLeadIds.add(sv.Lead__c);
            }

            data.siteVisits = visitedLeadIds.size();

        } else {
            data.siteVisits = 0;
        }

        data.conversionPct =
            data.leads > 0
            ? Math.round((Decimal) data.siteVisits * 100 / data.leads)
            : 0;

        return data;
    }

    @AuraEnabled(cacheable=true)
    public static List<LeadDetailWrapper> getLeadDetails(String period) {

        Date todayDate = Date.today();
        DateTime fromDt;
        DateTime toDt;

        if (period == 'today') {
            // Rolling window: yesterday 6:00 PM to today 6:00 PM
            fromDt = getTodayWindowStart();
            toDt = getTodayWindowEnd();
        } else if (period == 'month') {
            Date startDate = todayDate.toStartOfMonth();
            fromDt = DateTime.newInstance(startDate, Time.newInstance(0, 0, 0, 0));
            toDt = DateTime.newInstance(todayDate, Time.newInstance(23, 59, 59, 999));
        } else {
            Date startDate = Date.newInstance(todayDate.year(), 1, 1);
            fromDt = DateTime.newInstance(startDate, Time.newInstance(0, 0, 0, 0));
            toDt = DateTime.newInstance(todayDate, Time.newInstance(23, 59, 59, 999));
        }

        List<Lead> leads = [
            SELECT Id, Name
            FROM Lead
            WHERE OwnerId = :UserInfo.getUserId()
            AND CreatedDate >= :fromDt
            AND CreatedDate <= :toDt
            ORDER BY CreatedDate DESC
        ];

        Set<Id> leadIds = new Set<Id>();
        for (Lead l : leads) {
            leadIds.add(l.Id);
        }

        Map<Id, List<Site_Visit__c>> visitsByLeadId = new Map<Id, List<Site_Visit__c>>();
        if (!leadIds.isEmpty()) {
            for (Site_Visit__c sv : [
                SELECT Id, Name, Status__c, Lead__c
                FROM Site_Visit__c
                WHERE Lead__c IN :leadIds
                ORDER BY CreatedDate ASC
            ]) {
                if (!visitsByLeadId.containsKey(sv.Lead__c)) {
                    visitsByLeadId.put(sv.Lead__c, new List<Site_Visit__c>());
                }
                visitsByLeadId.get(sv.Lead__c).add(sv);
            }
        }

        List<LeadDetailWrapper> result = new List<LeadDetailWrapper>();
        for (Lead l : leads) {
            LeadDetailWrapper row = new LeadDetailWrapper();
            row.leadId = l.Id;
            row.leadName = l.Name;
            row.siteVisitName = '';
            row.scheduledVisit = '';
            row.rescheduledVisit = '';
            row.completedVisit = '';

            List<Site_Visit__c> visits = visitsByLeadId.get(l.Id);
            if (visits != null) {
                List<String> allVisitNames = new List<String>();
                List<String> scheduledNames = new List<String>();
                List<String> rescheduledNames = new List<String>();
                List<String> completedNames = new List<String>();

                for (Site_Visit__c sv : visits) {
                    allVisitNames.add(sv.Name);

                    if (sv.Status__c == 'Scheduled') {
                        scheduledNames.add(sv.Name);
                    } else if (sv.Status__c == 'Rescheduled') {
                        rescheduledNames.add(sv.Name);
                    } else if (sv.Status__c == 'Completed') {
                        completedNames.add(sv.Name);
                    }
                }

                row.siteVisitName = String.join(allVisitNames, ', ');
                row.scheduledVisit = String.join(scheduledNames, ', ');
                row.rescheduledVisit = String.join(rescheduledNames, ', ');
                row.completedVisit = String.join(completedNames, ', ');
            }

            result.add(row);
        }

        return result;
    }

    public class LeadSVConversionData {
        @AuraEnabled public KPIData today;
        @AuraEnabled public KPIData month;
        @AuraEnabled public KPIData ytd;
    }

    public class KPIData {
        @AuraEnabled public Integer leads;
        @AuraEnabled public Integer siteVisits;
        @AuraEnabled public Integer conversionPct;
    }

    public class LeadDetailWrapper {
        @AuraEnabled public Id leadId;
        @AuraEnabled public String leadName;
        @AuraEnabled public String siteVisitName;
        @AuraEnabled public String scheduledVisit;
        @AuraEnabled public String rescheduledVisit;
        @AuraEnabled public String completedVisit;
    }
}