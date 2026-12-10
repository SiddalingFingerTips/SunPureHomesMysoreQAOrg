/**
 * FollowUpReportService (BRD 5.7 Reports Required - Home > Follow Up tab)
 * -----------------------------------------------------------------------
 * Tele-calling report cards for the logged-in user, with sharing. Users see their own
 * leads / calls / follow-ups (Owner = me); users who can view all data see everyone's,
 * grouped by owner. Period = the Follow Up tab's period (OVERDUE counts as THIS_WEEK);
 * "now" cards are a current snapshot. Each card links to its report (folder Lead Reports).
 */
public with sharing class FollowUpReportService {

    public class Row {
        @AuraEnabled public String label;
        @AuraEnabled public Decimal count;
        @AuraEnabled public String recordId;
        Row(String l, Decimal c) { label = l; count = c; }
    }

    public class Section {
        @AuraEnabled public String key;
        @AuraEnabled public String kind = 'bars';   // bars | daily
        @AuraEnabled public Boolean snapshot = false;
        @AuraEnabled public Decimal total = 0;
        @AuraEnabled public List<Row> rows = new List<Row>();
        @AuraEnabled public String reportId;
        Section(String k) { key = k; }
    }

    public class Result {
        @AuraEnabled public List<Section> sections = new List<Section>();
        @AuraEnabled public Boolean allUsers = false;
    }

    private static final Set<String> PERIODS = new Set<String>{ 'TODAY', 'TOMORROW', 'THIS_WEEK', 'NEXT_WEEK', 'CUSTOM' };
    private static final Integer TOP = 10;
    private static String period;
    private static Map<String, Object> binds = new Map<String, Object>();
    private static String mine;        // ' AND OwnerId = :me' for a normal user
    private static Map<Id, String> names = new Map<Id, String>();

    private static final Map<String, String> REPORT_OF = new Map<String, String>{
        'dailyCalls' => 'Day_Wise_Call_Activity', 'productivity' => 'Coordinator_Wise_Lead_Allocation',
        'qualified' => 'Qualified_Leads', 'interested' => 'Interested_Leads',
        'withoutActivity' => 'Leads_Without_Activity', 'ageing' => 'Lead_Ageing_By_Status', 'lost' => 'Lost_Leads_And_Reasons' };

    @AuraEnabled(cacheable=false)
    public static Result getData(String periodIn, Date fromDate, Date toDate) {
        period = PERIODS.contains(periodIn) ? periodIn : 'THIS_WEEK';
        if (period == 'CUSTOM' && (fromDate == null || toDate == null)) period = 'THIS_WEEK';
        if (period == 'CUSTOM') {
            Date f = fromDate <= toDate ? fromDate : toDate;
            Date t = fromDate <= toDate ? toDate : fromDate;
            binds.put('fromDt', Datetime.newInstance(f, Time.newInstance(0, 0, 0, 0)));
            binds.put('toDt', Datetime.newInstance(t.addDays(1), Time.newInstance(0, 0, 0, 0)));
        }
        Result r = new Result();
        r.allUsers = [SELECT PermissionsViewAllData FROM Profile WHERE Id = :UserInfo.getProfileId()].PermissionsViewAllData == true;
        mine = r.allUsers ? '' : ' AND OwnerId = :me';
        binds.put('me', UserInfo.getUserId());
        binds.put('nowDt', System.now());
        binds.put('closed', LeadSlaService.closedStatuses());
        binds.put('fuOpen', new List<String>(LeadSlaService.csv(LeadSlaService.setting().Follow_Up_Open_Statuses__c)));
        binds.put('idle', LeadSlaService.inactivityStatuses());
        binds.put('qualifiedStatus', new List<String>(convertedStatuses()));
        binds.put('interestedStatus', Label.FUR_Interested_Status);
        List<String> lostStatuses = new List<String>();
        for (String s : Label.Lead_Inactive_Statuses.split(',')) if (String.isNotBlank(s)) lostStatuses.add(s.trim());
        binds.put('lostStatuses', lostStatuses);

        r.sections.add(dailyCalls());
        r.sections.add(productivity());
        r.sections.add(qualified());
        r.sections.add(byOwner('interested', 'SELECT OwnerId o, COUNT(Id) n FROM Lead WHERE IsConverted = false AND Status = :interestedStatus' + mine + ' GROUP BY OwnerId', true));
        r.sections.add(byOwner('pending', 'SELECT OwnerId o, COUNT(Id) n FROM Follow_Up__c WHERE Status__c IN :fuOpen AND Scheduled_Date__c >= :nowDt' + mine + ' GROUP BY OwnerId', true));
        r.sections.add(byOwner('overdue', 'SELECT OwnerId o, COUNT(Id) n FROM Follow_Up__c WHERE Status__c IN :fuOpen AND Scheduled_Date__c < :nowDt' + mine + ' GROUP BY OwnerId', true));
        String idleCond = LeadSlaService.inactivityStatuses().isEmpty() ? '' : ' AND Status IN :idle';
        r.sections.add(byOwner('withoutActivity', 'SELECT OwnerId o, COUNT(Id) n FROM Lead WHERE IsConverted = false AND Status NOT IN :closed AND Inactive__c = true' + idleCond + mine + ' GROUP BY OwnerId', true));
        r.sections.add(ageing());
        r.sections.add(lost());

        Map<String, Id> reports = new Map<String, Id>();
        for (Report rp : [SELECT Id, DeveloperName FROM Report WHERE FolderName = 'Lead Reports']) reports.put(rp.DeveloperName, rp.Id);
        for (Section s : r.sections) s.reportId = reports.get(REPORT_OF.get(s.key));
        return r;
    }

    // ------------------------------------------------------------------ cards

    private static Section dailyCalls() {
        Section s = new Section('dailyCalls');
        s.kind = 'daily';
        Map<Date, Decimal> n = new Map<Date, Decimal>();
        for (AggregateResult a : query('SELECT DAY_ONLY(convertTimezone(Start_Time__c)) d, COUNT(Id) n FROM Call_Detail__c WHERE '
                + cond('Start_Time__c') + mine + ' GROUP BY DAY_ONLY(convertTimezone(Start_Time__c))')) add(n, (Date) a.get('d'), (Integer) a.get('n'));
        for (AggregateResult a : query('SELECT DAY_ONLY(convertTimezone(Logged_At__c)) d, COUNT(Id) n FROM Activity_Log__c WHERE Type__c = \'Call\' AND '
                + cond('Logged_At__c') + mine + ' GROUP BY DAY_ONLY(convertTimezone(Logged_At__c))')) add(n, (Date) a.get('d'), (Integer) a.get('n'));
        List<Date> days = new List<Date>(n.keySet());
        days.sort();
        for (Date d : days) s.rows.add(new Row(d.format(), n.get(d)));
        return totalOf(s);
    }

    /** Calls per owner in the period; label adds leads assigned and leads interested. */
    private static Section productivity() {
        Section s = new Section('productivity');
        Map<Id, Decimal> calls = new Map<Id, Decimal>();
        for (AggregateResult a : query('SELECT OwnerId o, COUNT(Id) n FROM Call_Detail__c WHERE ' + cond('Start_Time__c') + mine + ' GROUP BY OwnerId')) addId(calls, (Id) a.get('o'), (Integer) a.get('n'));
        for (AggregateResult a : query('SELECT OwnerId o, COUNT(Id) n FROM Activity_Log__c WHERE Type__c = \'Call\' AND ' + cond('Logged_At__c') + mine + ' GROUP BY OwnerId')) addId(calls, (Id) a.get('o'), (Integer) a.get('n'));
        Map<Id, Integer> assigned = new Map<Id, Integer>(), interested = new Map<Id, Integer>();
        for (AggregateResult a : query('SELECT OwnerId o, COUNT(Id) n FROM Lead WHERE ' + cond('Assigned_Date_Time__c') + mine + ' GROUP BY OwnerId')) {
            assigned.put((Id) a.get('o'), (Integer) a.get('n'));
            if (!calls.containsKey((Id) a.get('o'))) calls.put((Id) a.get('o'), 0);
        }
        for (AggregateResult a : query('SELECT OwnerId o, COUNT(Id) n FROM Lead WHERE Status = :interestedStatus AND ' + cond('LastModifiedDate') + mine + ' GROUP BY OwnerId')) {
            interested.put((Id) a.get('o'), (Integer) a.get('n'));
        }
        loadNames(calls.keySet());
        for (Id o : calls.keySet()) {
            if (o == null || o.getSObjectType() != User.SObjectType) continue;
            s.rows.add(new Row(String.format(Label.FUR_Productivity_Row, new List<Object>{ names.get(o),
                assigned.containsKey(o) ? assigned.get(o) : 0, interested.containsKey(o) ? interested.get(o) : 0 }), calls.get(o)));
        }
        sortRows(s.rows);
        return totalOf(s);
    }

    /** Leads that moved to the qualified status in the period (Lead history). */
    private static Section qualified() {
        Section s = new Section('qualified');
        Map<Id, Decimal> byOwner = new Map<Id, Decimal>();
        Set<Id> seen = new Set<Id>();
        Set<String> qualifiedSet = new Set<String>((List<String>) binds.get('qualifiedStatus'));
        for (LeadHistory h : (List<LeadHistory>) Database.queryWithBinds('SELECT LeadId, Lead.OwnerId, NewValue FROM LeadHistory WHERE Field = \'Status\' AND '
                + cond('CreatedDate') + ' AND LeadId IN (SELECT Id FROM Lead WHERE Id != null' + mine + ') ORDER BY CreatedDate DESC LIMIT 5000',
                binds, AccessLevel.SYSTEM_MODE)) {
            if (!qualifiedSet.contains(String.valueOf(h.NewValue)) || seen.contains(h.LeadId)) continue;
            seen.add(h.LeadId);
            addId(byOwner, h.Lead.OwnerId, 1);
        }
        return ownerRows(s, byOwner);
    }

    private static Section ageing() {
        Section s = new Section('ageing');
        s.snapshot = true;
        Map<String, Decimal> n = new Map<String, Decimal>();
        for (Lead l : (List<Lead>) Database.queryWithBinds('SELECT Lead_Age_Bucket__c FROM Lead WHERE IsConverted = false AND Status NOT IN :closed'
                + mine + ' LIMIT 50000', binds, AccessLevel.SYSTEM_MODE)) {
            String b = l.Lead_Age_Bucket__c == null ? '' : l.Lead_Age_Bucket__c;
            n.put(b, (n.containsKey(b) ? n.get(b) : 0) + 1);
        }
        List<String> keys = new List<String>(n.keySet());
        keys.sort();
        for (String k : keys) s.rows.add(new Row(k == '' ? null : k.replaceFirst('^\\d+\\.\\s*', ''), n.get(k)));
        return totalOf(s);
    }

    private static Section lost() {
        Section s = new Section('lost');
        for (AggregateResult a : query('SELECT Lost_Unqualified_Reason__c v, COUNT(Id) n FROM Lead WHERE Status IN :lostStatuses AND '
                + cond('LastModifiedDate') + mine + ' GROUP BY Lost_Unqualified_Reason__c ORDER BY COUNT(Id) DESC LIMIT ' + TOP)) {
            Object v = a.get('v');
            s.rows.add(new Row(v == null ? null : String.valueOf(v), (Integer) a.get('n')));
        }
        return totalOf(s);
    }

    // ------------------------------------------------------------------ helpers

    private static String cond(String field) {
        if (period == 'CUSTOM') return field + ' >= :fromDt AND ' + field + ' < :toDt';
        return field + ' = ' + period;
    }

    private static List<AggregateResult> query(String soql) {
        return (List<AggregateResult>) Database.queryWithBinds(soql, binds, AccessLevel.SYSTEM_MODE);
    }

    private static Section byOwner(String key, String soql, Boolean snapshot) {
        Section s = new Section(key);
        s.snapshot = snapshot;
        Map<Id, Decimal> n = new Map<Id, Decimal>();
        for (AggregateResult a : query(soql)) addId(n, (Id) a.get('o'), (Integer) a.get('n'));
        return ownerRows(s, n);
    }

    private static Section ownerRows(Section s, Map<Id, Decimal> n) {
        loadNames(n.keySet());
        for (Id o : n.keySet()) s.rows.add(new Row(names.get(o), n.get(o)));
        sortRows(s.rows);
        while (s.rows.size() > TOP) s.rows.remove(s.rows.size() - 1);
        Decimal t = 0;
        for (Decimal v : n.values()) t += v;
        s.total = t;
        return s;
    }

    private static Section totalOf(Section s) {
        Decimal t = 0;
        for (Row r : s.rows) t += r.count;
        s.total = t;
        return s;
    }

    private static void add(Map<Date, Decimal> m, Date k, Decimal v) { m.put(k, (m.containsKey(k) ? m.get(k) : 0) + v); }
    private static void addId(Map<Id, Decimal> m, Id k, Decimal v) { m.put(k, (m.containsKey(k) ? m.get(k) : 0) + v); }

    private static void sortRows(List<Row> rows) {
        for (Integer i = 0; i < rows.size(); i++) {
            Integer best = i;
            for (Integer j = i + 1; j < rows.size(); j++) if (rows[j].count > rows[best].count) best = j;
            Row t = rows[i]; rows[i] = rows[best]; rows[best] = t;
        }
    }

    private static void loadNames(Set<Id> ids) {
        Set<Id> users = new Set<Id>(), groups = new Set<Id>();
        for (Id i : ids) {
            if (i == null || names.containsKey(i)) continue;
            if (i.getSObjectType() == User.SObjectType) users.add(i); else groups.add(i);
        }
        if (!users.isEmpty()) for (User u : [SELECT Id, Name FROM User WHERE Id IN :users WITH SYSTEM_MODE]) names.put(u.Id, u.Name);
        if (!groups.isEmpty()) for (Group g : [SELECT Id, Name FROM Group WHERE Id IN :groups WITH SYSTEM_MODE]) names.put(g.Id, g.Name);
    }

    private static Set<String> convertedStatuses() {
        Set<String> out = new Set<String>();
        for (LeadStatus ls : [SELECT ApiName FROM LeadStatus WHERE IsConverted = true]) out.add(ls.ApiName);
        return out;
    }
}