/**
 * LeadIntakeReportService (BRD lead intake reports - Home > Lead tab)
 * -------------------------------------------------------------------
 * The 9 lead intake numbers for the logged-in user. Runs WITH SHARING, so every
 * user sees only the records they can see (Lead is Private: a coordinator sees
 * their own leads, admins see all) - a per-user dashboard without the org's
 * dynamic-dashboard limit. Each section links to its report (folder Lead Reports).
 *   period: TODAY | THIS_WEEK | THIS_MONTH | LAST_30_DAYS | CUSTOM (fromDate..toDate, user's time zone)
 */
public with sharing class LeadIntakeReportService {

    public class Row {
        @AuraEnabled public String label;
        @AuraEnabled public Integer count;
        @AuraEnabled public String recordId;
        Row(String l, Integer c) { label = l; count = c; }
    }

    public class Section {
        @AuraEnabled public String key;
        @AuraEnabled public Integer total = 0;
        @AuraEnabled public List<Row> rows = new List<Row>();
        @AuraEnabled public String reportId;
        Section(String k) { key = k; }
    }

    public class Result {
        @AuraEnabled public String period;
        @AuraEnabled public List<Section> sections = new List<Section>();
        @AuraEnabled public Boolean showIntegration = false;
    }

    private static final Set<String> PERIODS = new Set<String>{ 'TODAY', 'THIS_WEEK', 'THIS_MONTH', 'LAST_30_DAYS', 'CUSTOM' };
    // CreatedDate condition for the selected period, and its bind values (custom range)
    private static String cond;
    private static Map<String, Object> binds = new Map<String, Object>();
    private static final Integer TOP = 10;

    @AuraEnabled(cacheable=false)
    public static Result getData(String period, Date fromDate, Date toDate) {
        String p = PERIODS.contains(period) ? period : 'THIS_MONTH';
        if (p == 'CUSTOM' && (fromDate == null || toDate == null)) p = 'THIS_MONTH';
        if (p == 'CUSTOM') {
            Date f = fromDate <= toDate ? fromDate : toDate;
            Date t = fromDate <= toDate ? toDate : fromDate;
            binds.put('fromDt', Datetime.newInstance(f, Time.newInstance(0, 0, 0, 0)));
            binds.put('toDt', Datetime.newInstance(t.addDays(1), Time.newInstance(0, 0, 0, 0)));   // whole 'to' day, user's time zone
            cond = 'CreatedDate >= :fromDt AND CreatedDate < :toDt';
        } else {
            cond = 'CreatedDate = ' + (p == 'LAST_30_DAYS' ? 'LAST_N_DAYS:30' : p);
        }
        Result r = new Result();
        r.period = p;
        Map<String, Id> reports = reportIds();

        // 1. daily leads received
        Section daily = new Section('daily');
        for (AggregateResult a : (List<AggregateResult>) Database.queryWithBinds('SELECT DAY_ONLY(convertTimezone(CreatedDate)) d, COUNT(Id) n FROM Lead WHERE ' + cond
                + ' GROUP BY DAY_ONLY(convertTimezone(CreatedDate)) ORDER BY DAY_ONLY(convertTimezone(CreatedDate))', binds, AccessLevel.SYSTEM_MODE)) {
            Date d = (Date) a.get('d');
            daily.rows.add(new Row(d.format(), (Integer) a.get('n')));
        }
        addSection(r, daily, reports.get('Daily_Leads_Received'));

        // 2-5. source / project / city / campaign
        addSection(r, grouped('source', 'LeadSource'), reports.get('Source_Wise_Leads'));
        addSection(r, grouped('project', 'Project__r.Name'), reports.get('Project_Wise_Leads'));
        addSection(r, grouped('city', 'City__c'), reports.get('City_Wise_Leads'));
        addSection(r, grouped('campaign', 'Campaign_Name__c'), reports.get('Campaign_Wise_Leads'));

        // 6-7. duplicates and repeat enquiries: enquiries on leads this user can see
        Section dup = new Section('duplicates');
        for (AggregateResult a : (List<AggregateResult>) Database.queryWithBinds('SELECT Lead_Type__c t, COUNT(Id) n FROM Re_Enquiry__c WHERE ' + cond
                + ' AND Lead_Type__c != \'Fresh\' AND Lead__c IN (SELECT Id FROM Lead) GROUP BY Lead_Type__c ORDER BY COUNT(Id) DESC', binds, AccessLevel.SYSTEM_MODE)) {
            dup.rows.add(new Row((String) a.get('t'), (Integer) a.get('n')));
        }
        addSection(r, dup, reports.get('Duplicate_Leads'));

        Section rep = new Section('repeat');
        for (AggregateResult a : (List<AggregateResult>) Database.queryWithBinds('SELECT Lead__c l, Lead__r.Name nm, COUNT(Id) n FROM Re_Enquiry__c WHERE ' + cond
                + ' AND Lead_Type__c != \'Fresh\' AND Lead__c IN (SELECT Id FROM Lead) GROUP BY Lead__c, Lead__r.Name ORDER BY COUNT(Id) DESC LIMIT ' + TOP, binds, AccessLevel.SYSTEM_MODE)) {
            Row row = new Row((String) a.get('nm'), (Integer) a.get('n'));
            row.recordId = (Id) a.get('l');
            rep.rows.add(row);
        }
        rep.total = 0;
        for (Row x : rep.rows) rep.total += x.count;
        rep.reportId = reports.get('Repeat_Enquiries');
        r.sections.add(rep);

        // 8. integration failures: org-wide operational data, shown to admins only
        r.showIntegration = canSeeIntegration();
        Section integ = new Section('integration');
        if (r.showIntegration) {
            for (AggregateResult a : (List<AggregateResult>) Database.queryWithBinds('SELECT Apex_Class__c c, COUNT(Id) n FROM Integration_Log__c WHERE ' + cond
                    + ' AND (Apex_Class__c LIKE \'LeadIntakeService%\' OR Apex_Class__c LIKE \'Webhook%\' OR Apex_Class__c LIKE \'Gallabox%\''
                    + ' OR Apex_Class__c LIKE \'mCube%\' OR Apex_Class__c LIKE \'SiteVisitCheckIn%\') GROUP BY Apex_Class__c ORDER BY COUNT(Id) DESC', binds, AccessLevel.SYSTEM_MODE)) {
                integ.rows.add(new Row((String) a.get('c'), (Integer) a.get('n')));
            }
        }
        addSection(r, integ, reports.get('Integration_Failures'));

        // 9. leads awaiting allocation (Unassigned Leads queue - visible to its members)
        Section wait = new Section('awaiting');
        Id queueId = UserAvailabilityService.fallbackQueue();
        if (queueId != null) {
            for (Lead l : [SELECT Id, Name, LeadSource, CreatedDate FROM Lead WHERE OwnerId = :queueId AND IsConverted = false
                           ORDER BY CreatedDate LIMIT :TOP]) {
                Row row = new Row(l.Name + (l.LeadSource == null ? '' : ' (' + l.LeadSource + ')'), 1);
                row.recordId = l.Id;
                wait.rows.add(row);
            }
            wait.total = [SELECT COUNT() FROM Lead WHERE OwnerId = :queueId AND IsConverted = false];
        }
        wait.reportId = reports.get('Leads_Awaiting_Allocation');
        r.sections.add(wait);
        return r;
    }

    private static Section grouped(String key, String field) {
        Section s = new Section(key);
        for (AggregateResult a : (List<AggregateResult>) Database.queryWithBinds('SELECT ' + field + ' v, COUNT(Id) n FROM Lead WHERE ' + cond
                + ' GROUP BY ' + field + ' ORDER BY COUNT(Id) DESC LIMIT ' + TOP, binds, AccessLevel.SYSTEM_MODE)) {
            Object v = a.get('v');
            s.rows.add(new Row(v == null ? null : String.valueOf(v), (Integer) a.get('n')));
        }
        return s;
    }

    private static void addSection(Result r, Section s, Id reportId) {
        if (s.key != 'awaiting' && s.key != 'repeat') {
            s.total = 0;
            for (Row x : s.rows) s.total += x.count;
        }
        s.reportId = reportId;
        r.sections.add(s);
    }

    private static Map<String, Id> reportIds() {
        Map<String, Id> m = new Map<String, Id>();
        for (Report rp : [SELECT Id, DeveloperName FROM Report WHERE FolderName = 'Lead Reports']) m.put(rp.DeveloperName, rp.Id);
        return m;
    }

    /** Integration failures are org-level: only for users who can see all data (admins). */
    private static Boolean canSeeIntegration() {
        return [SELECT PermissionsViewAllData FROM Profile WHERE Id = :UserInfo.getProfileId()].PermissionsViewAllData == true;
    }
}