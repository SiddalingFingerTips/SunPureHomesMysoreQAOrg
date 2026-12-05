public with sharing class TeamSVConversionController {
 
    // Rolling "Today" window: yesterday 6:00 PM to today 6:00 PM
    private static final Time DAY_CUTOFF = Time.newInstance(18, 0, 0, 0);
 
    private static DateTime getTodayWindowStart() {
        return DateTime.newInstance(Date.today().addDays(-1), DAY_CUTOFF);
    }
 
    private static DateTime getTodayWindowEnd() {
        return DateTime.newInstance(Date.today(), DAY_CUTOFF);
    }
 
    @AuraEnabled(cacheable=true)
    public static TeamConversionData getTeamConversionData() {
        TeamConversionData result = new TeamConversionData();
 
        Id currentUserId = UserInfo.getUserId();
 
        // CHANGED: scoped to only the coordinators reporting to the current team lead
        List<User> coordinatorUsers = [
            SELECT Id, Name
            FROM User
            WHERE Sales_Co_ordinators__c = true
            AND ManagerId = :currentUserId
        ];
 
        Set<Id> allUserIds = new Set<Id>{ currentUserId };
        for (User u : coordinatorUsers) {
            allUserIds.add(u.Id);
        }
 
        Date todayDate = Date.today();
        Date monthStart = todayDate.toStartOfMonth();
        Date ytdStart = Date.newInstance(todayDate.year(), 1, 1);
 
        DateTime ytdFromDt = DateTime.newInstance(ytdStart, Time.newInstance(0, 0, 0, 0));
        DateTime todayToDt = DateTime.newInstance(todayDate, Time.newInstance(23, 59, 59, 999));
 
        DateTime todayWindowStart = getTodayWindowStart();
        DateTime todayWindowEnd = getTodayWindowEnd();
 
        Map<Id, LeadInfo> leadInfoById = new Map<Id, LeadInfo>();
        for (Lead l : [
            SELECT Id, OwnerId, CreatedDate
            FROM Lead
            WHERE OwnerId IN :allUserIds
            AND CreatedDate >= :ytdFromDt
            AND CreatedDate <= :todayToDt
        ]) {
            LeadInfo info = new LeadInfo();
            info.ownerId = l.OwnerId;
            info.createdDateTime = l.CreatedDate;
            leadInfoById.put(l.Id, info);
        }
 
        // CHANGED: percentage now counts a Lead as "visited" only when it has
        // at least one Site_Visit__c record with Status__c = 'Completed'.
        Set<Id> visitedLeadIds = new Set<Id>();
        if (!leadInfoById.isEmpty()) {
            Set<Id> leadIdSet = leadInfoById.keySet();
            for (Site_Visit__c sv : [
                SELECT Lead__c
                FROM Site_Visit__c
                WHERE Lead__c IN :leadIdSet
                AND Lead__c != null
                AND Status__c = 'Completed'
            ]) {
                visitedLeadIds.add(sv.Lead__c);
            }
        }
 
        Map<Id, KPIData> todayMap = initKpiMap(allUserIds);
        Map<Id, KPIData> monthMap = initKpiMap(allUserIds);
        Map<Id, KPIData> ytdMap = initKpiMap(allUserIds);
 
        for (Id leadId : leadInfoById.keySet()) {
            LeadInfo info = leadInfoById.get(leadId);
            Boolean hasVisit = visitedLeadIds.contains(leadId);
 
            incrementBucket(ytdMap.get(info.ownerId), hasVisit);
 
            if (info.createdDateTime.date() >= monthStart) {
                incrementBucket(monthMap.get(info.ownerId), hasVisit);
            }
 
            if (info.createdDateTime >= todayWindowStart && info.createdDateTime <= todayWindowEnd) {
                incrementBucket(todayMap.get(info.ownerId), hasVisit);
            }
        }
 
        finalizePct(todayMap);
        finalizePct(monthMap);
        finalizePct(ytdMap);
 
        result.teamLead = new TeamMemberData();
        result.teamLead.userId = currentUserId;
        result.teamLead.name = UserInfo.getName();
        result.teamLead.today = todayMap.get(currentUserId);
        result.teamLead.month = monthMap.get(currentUserId);
        result.teamLead.ytd = ytdMap.get(currentUserId);
 
        List<TeamMemberData> coordinatorRows = new List<TeamMemberData>();
        for (User u : coordinatorUsers) {
            TeamMemberData row = new TeamMemberData();
            row.userId = u.Id;
            row.name = u.Name;
            row.today = todayMap.get(u.Id);
            row.month = monthMap.get(u.Id);
            row.ytd = ytdMap.get(u.Id);
            coordinatorRows.add(row);
        }
 
        coordinatorRows.sort(new YtdPctComparator());
        result.coordinators = coordinatorRows;
 
        return result;
    }
 
    private static Map<Id, KPIData> initKpiMap(Set<Id> userIds) {
        Map<Id, KPIData> m = new Map<Id, KPIData>();
        for (Id uId : userIds) {
            m.put(uId, new KPIData());
        }
        return m;
    }
 
    private static void incrementBucket(KPIData data, Boolean hasVisit) {
        data.leads += 1;
        if (hasVisit) {
            data.siteVisits += 1;
        }
    }
 
    private static void finalizePct(Map<Id, KPIData> kpiMap) {
        for (KPIData data : kpiMap.values()) {
            data.conversionPct = data.leads > 0
                ? Math.round((Decimal) data.siteVisits * 100 / data.leads)
                : 0;
        }
    }
 
    private class LeadInfo {
        Id ownerId;
        Datetime createdDateTime;
    }
 
    private class YtdPctComparator implements Comparator<TeamMemberData> {
        public Integer compare(TeamMemberData a, TeamMemberData b) {
            return b.ytd.conversionPct - a.ytd.conversionPct;
        }
    }
 
    public class TeamConversionData {
        @AuraEnabled public TeamMemberData teamLead;
        @AuraEnabled public List<TeamMemberData> coordinators;
    }
 
    public class TeamMemberData {
        @AuraEnabled public Id userId;
        @AuraEnabled public String name;
        @AuraEnabled public KPIData today;
        @AuraEnabled public KPIData month;
        @AuraEnabled public KPIData ytd;
    }
 
    public class KPIData {
        @AuraEnabled public Integer leads = 0;
        @AuraEnabled public Integer siteVisits = 0;
        @AuraEnabled public Integer conversionPct = 0;
    }
 
    @AuraEnabled(cacheable=true)
    public static List<LeadDetailWrapper> getLeadDetails(String period) {
 
        Id currentUserId = UserInfo.getUserId();
 
        // CHANGED: scoped to only the coordinators reporting to the current team lead
        List<User> coordinatorUsers = [
            SELECT Id
            FROM User
            WHERE Sales_Co_ordinators__c = true
            AND ManagerId = :currentUserId
        ];
 
        Set<Id> userIds = new Set<Id>();
        userIds.add(currentUserId);
        for (User u : coordinatorUsers) {
            userIds.add(u.Id);
        }
 
        Date todayDate = Date.today();
        DateTime fromDt;
        DateTime toDt;
 
        if (period == 'today') {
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
            WHERE OwnerId IN :userIds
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
 
    public class LeadDetailWrapper {
        @AuraEnabled public Id leadId;
        @AuraEnabled public String leadName;
        @AuraEnabled public String siteVisitName;
        @AuraEnabled public String scheduledVisit;
        @AuraEnabled public String rescheduledVisit;
        @AuraEnabled public String completedVisit;
    }
}