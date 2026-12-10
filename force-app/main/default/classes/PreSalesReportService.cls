/**
 * PreSalesReportService (BRD 4.3 Reports Required - Home > Lead tab)
 * --------------------------------------------------------------------
 * Pre-sales, site visit and SLA numbers for the logged-in user. Runs WITH SHARING:
 * each user sees only the records they can see (their own leads / visits; admins all),
 * the same as running the reports in their own login. Each card links to its report
 * (folder Lead Reports).
 *   period: TODAY | THIS_WEEK | THIS_MONTH | LAST_30_DAYS | CUSTOM (fromDate..toDate)
 * Cards marked "now" are a current snapshot (open leads today), not filtered by period.
 * Statuses and timings come from Lead SLA Setting / Site Visit Setting / Custom Labels.
 */
public with sharing class PreSalesReportService {

    public class Row {
        @AuraEnabled public String label;
        @AuraEnabled public Decimal count;
        @AuraEnabled public String recordId;
        @AuraEnabled public String unit;      // KPI tiles: '' | min | %
        Id ownerId;
        Row(String l, Decimal c) { label = l; count = c; }
    }

    public class Section {
        @AuraEnabled public String key;
        @AuraEnabled public String grp;            // presales | visits | sla
        @AuraEnabled public String kind = 'bars';  // bars | daily | kpi
        @AuraEnabled public String unit = '';      // '' | min | %
        @AuraEnabled public Boolean snapshot = false;
        @AuraEnabled public Decimal total = 0;
        @AuraEnabled public List<Row> rows = new List<Row>();
        @AuraEnabled public String reportId;
        Section(String k, String g) { key = k; grp = g; }
    }

    public class Result {
        @AuraEnabled public String period;
        @AuraEnabled public List<Section> sections = new List<Section>();
    }

    private static final Set<String> PERIODS = new Set<String>{ 'TODAY', 'THIS_WEEK', 'THIS_MONTH', 'LAST_30_DAYS', 'CUSTOM' };
    private static final Integer TOP = 10;
    private static String period;
    private static Map<String, Object> binds = new Map<String, Object>();
    private static Map<Id, String> ownerNames = new Map<Id, String>();
    // inactivity cards: only statuses watched for inactivity (Lead SLA Setting.Inactivity_Statuses__c)
    private static String idleCond = '';

    @AuraEnabled(cacheable=false)
    public static Result getData(String periodIn, Date fromDate, Date toDate) {
        period = PERIODS.contains(periodIn) ? periodIn : 'THIS_MONTH';
        if (period == 'CUSTOM' && (fromDate == null || toDate == null)) period = 'THIS_MONTH';
        if (period == 'CUSTOM') {
            Date f = fromDate <= toDate ? fromDate : toDate;
            Date t = fromDate <= toDate ? toDate : fromDate;
            binds.put('fromDt', Datetime.newInstance(f, Time.newInstance(0, 0, 0, 0)));
            binds.put('toDt', Datetime.newInstance(t.addDays(1), Time.newInstance(0, 0, 0, 0)));
            binds.put('fromD', f);
            binds.put('toD', t);
        }
        binds.put('closed', LeadSlaService.closedStatuses());
        binds.put('nowDt', System.now());
        Set<String> idle = LeadSlaService.inactivityStatuses();
        binds.put('idleStatuses', idle);
        idleCond = idle.isEmpty() ? '' : ' AND Status IN :idleStatuses';

        Result r = new Result();
        r.period = period;
        Map<String, Id> reports = reportIds();
        List<Section> all = new List<Section>();
        all.addAll(preSales());
        all.addAll(siteVisits());
        all.addAll(sla());
        for (Section s : all) s.reportId = reports.get(REPORT_OF.get(s.key));
        r.sections = all;
        return r;
    }

    /** Card -> report developer name (folder Lead Reports). */
    private static final Map<String, String> REPORT_OF = new Map<String, String>{
        'allocation' => 'Coordinator_Wise_Lead_Allocation', 'awaitingFirst' => 'Leads_Awaiting_First_Contact',
        'avgResponse' => 'Average_First_Response_Time', 'withinSla' => 'Leads_Contacted_Within_SLA',
        'exceedingSla' => 'Leads_Exceeding_SLA', 'reassignment' => 'Lead_Reassignment_History',
        'unattended' => 'Unattended_Leads', 'statusBreakup' => 'Lead_Status_Break_Up',
        'activitiesMissed' => 'Activities_Missed', 'dayCalls' => 'Day_Wise_Call_Activity',
        'customerResponse' => 'Customer_Response_And_Lead_Status', 'rating' => 'Lead_Rating',
        'withoutActivity' => 'Leads_Without_Activity', 'ageing' => 'Lead_Ageing_By_Status',
        'lost' => 'Lost_Leads_And_Reasons',
        'svScheduled' => 'Site_Visits_Scheduled', 'svCompleted' => 'Site_Visits_Completed',
        'svCancelled' => 'Site_Visits_Cancelled', 'svRescheduled' => 'Site_Visits_Rescheduled',
        'slaExec' => 'First_Call_SLA_Compliance', 'slaSource' => 'First_Call_SLA_Compliance',
        'unattendedAlerts' => 'Unattended_Lead_Alert_Monitoring', 'inactive2' => 'Lead_Inactivity_Over_2_Days',
        'breachEsc' => 'SLA_Breach_And_Escalation', 'slaSummary' => 'First_Call_SLA_Compliance'
    };

    // =====================================================================  Pre-sales

    private static List<Section> preSales() {
        List<Section> out = new List<Section>();
        String open = 'IsConverted = false AND Status NOT IN :closed AND Assigned_Date_Time__c != null';

        out.add(byOwner('allocation', 'presales', 'SELECT OwnerId o, COUNT(Id) n FROM Lead WHERE ' + cond('CreatedDate') + ' GROUP BY OwnerId', false));
        out.add(byOwner('awaitingFirst', 'presales', 'SELECT OwnerId o, COUNT(Id) n FROM Lead WHERE ' + open
            + ' AND First_Call_Date_Time__c = null GROUP BY OwnerId', true));

        Section avg = byOwner('avgResponse', 'presales', 'SELECT OwnerId o, AVG(First_Response_Time_Mins__c) n FROM Lead WHERE '
            + cond('First_Call_Date_Time__c') + ' AND First_Response_Time_Mins__c != null GROUP BY OwnerId', false);
        avg.unit = 'min';
        avg.total = 0;
        for (AggregateResult a : query('SELECT AVG(First_Response_Time_Mins__c) n FROM Lead WHERE ' + cond('First_Call_Date_Time__c')
                + ' AND First_Response_Time_Mins__c != null')) avg.total = round(a.get('n'));
        out.add(avg);

        out.add(byOwner('withinSla', 'presales', 'SELECT OwnerId o, COUNT(Id) n FROM Lead WHERE ' + cond('First_Call_Date_Time__c')
            + ' AND Assigned_Date_Time__c != null AND SLA_Breached__c = false GROUP BY OwnerId', false));
        out.add(byOwner('exceedingSla', 'presales', 'SELECT OwnerId o, COUNT(Id) n FROM Lead WHERE ' + cond('Assigned_Date_Time__c')
            + ' AND SLA_Breached__c = true GROUP BY OwnerId', false));
        out.add(reassignments());
        out.add(byOwner('unattended', 'presales', 'SELECT OwnerId o, COUNT(Id) n FROM Lead WHERE ' + open
            + ' AND First_Call_Date_Time__c = null AND SLA_Breached__c = true GROUP BY OwnerId', true));   // same rule as report Unattended_Leads
        out.add(byValue('statusBreakup', 'presales', 'SELECT Status v, COUNT(Id) n FROM Lead WHERE ' + cond('CreatedDate')
            + ' GROUP BY Status ORDER BY COUNT(Id) DESC'));
        out.add(activitiesMissed());
        out.add(dayCalls());

        Section resp = new Section('customerResponse', 'presales');
        for (AggregateResult a : query('SELECT Customer_Response__c r, Status s, COUNT(Id) n FROM Lead WHERE ' + cond('CreatedDate')
                + ' AND Customer_Response__c != null GROUP BY Customer_Response__c, Status ORDER BY COUNT(Id) DESC LIMIT ' + TOP)) {
            resp.rows.add(new Row(a.get('r') + ' Â· ' + a.get('s'), (Integer) a.get('n')));
        }
        out.add(totalOf(resp));

        out.add(byValue('rating', 'presales', 'SELECT Rating v, COUNT(Id) n FROM Lead WHERE ' + cond('CreatedDate')
            + ' GROUP BY Rating ORDER BY COUNT(Id) DESC'));
        out.add(byOwner('withoutActivity', 'presales', 'SELECT OwnerId o, COUNT(Id) n FROM Lead WHERE ' + open
            + ' AND Inactive__c = true' + idleCond + ' GROUP BY OwnerId', true));
        out.add(ageing());

        Section lost = byValue('lost', 'presales', 'SELECT Lost_Unqualified_Reason__c v, COUNT(Id) n FROM Lead WHERE '
            + cond('LastModifiedDate') + ' AND Status IN :lostStatuses GROUP BY Lost_Unqualified_Reason__c ORDER BY COUNT(Id) DESC', lostBinds());
        out.add(lost);
        return out;
    }

    private static Map<String, Object> lostBinds() {
        List<String> s = new List<String>();
        for (String p : Label.Lead_Inactive_Statuses.split(',')) if (String.isNotBlank(p)) s.add(p.trim());
        binds.put('lostStatuses', s);
        return binds;
    }

    /** Owner changes (Lead field history), most reassigned leads first. */
    private static Section reassignments() {
        Section s = new Section('reassignment', 'presales');
        Map<Id, Integer> byLead = new Map<Id, Integer>();
        Map<Id, String> names = new Map<Id, String>();
        Integer changes = 0;
        for (LeadHistory h : (List<LeadHistory>) Database.queryWithBinds('SELECT LeadId, Lead.Name, NewValue FROM LeadHistory WHERE Field = \'Owner\' AND DataType = \'Text\' AND '
                + cond('CreatedDate') + ' AND LeadId IN (SELECT Id FROM Lead) ORDER BY CreatedDate DESC LIMIT 5000', binds, AccessLevel.SYSTEM_MODE)) {
            changes++;
            byLead.put(h.LeadId, (byLead.containsKey(h.LeadId) ? byLead.get(h.LeadId) : 0) + 1);
            names.put(h.LeadId, h.Lead.Name);
        }
        List<Id> ids = new List<Id>(byLead.keySet());
        for (Integer i = 0; i < ids.size() && s.rows.size() < TOP; i++) {
            Integer best = i;
            for (Integer j = i + 1; j < ids.size(); j++) if (byLead.get(ids[j]) > byLead.get(ids[best])) best = j;
            Id tmp = ids[i]; ids[i] = ids[best]; ids[best] = tmp;
            Row row = new Row(names.get(ids[i]), byLead.get(ids[i]));
            row.recordId = ids[i];
            s.rows.add(row);
        }
        s.total = changes;
        return s;
    }

    /** Open follow-ups whose date has passed (before today), by owner - same rule as report Activities_Missed. */
    private static Section activitiesMissed() {
        Section s = new Section('activitiesMissed', 'presales');
        Map<Id, Decimal> n = new Map<Id, Decimal>();
        binds.put('fuOpen', new List<String>(LeadSlaService.csv(LeadSlaService.setting().Follow_Up_Open_Statuses__c)));
        for (AggregateResult a : query('SELECT OwnerId o, COUNT(Id) n FROM Follow_Up__c WHERE Status__c IN :fuOpen AND Scheduled_Date__c < TODAY AND '
                + cond('Scheduled_Date__c') + ' GROUP BY OwnerId')) add(n, (Id) a.get('o'), (Integer) a.get('n'));
        return ownerRows(s, n);
    }

    /** Calls per day: logged Call activities (every Call / Update logs one Activity Log) - same rule as report Day_Wise_Call_Activity. */
    private static Section dayCalls() {
        Section s = new Section('dayCalls', 'presales');
        s.kind = 'daily';
        Map<Date, Decimal> n = new Map<Date, Decimal>();
        for (AggregateResult a : query('SELECT DAY_ONLY(convertTimezone(Logged_At__c)) d, COUNT(Id) n FROM Activity_Log__c WHERE Type__c = \'Call\' AND '
                + cond('Logged_At__c') + ' GROUP BY DAY_ONLY(convertTimezone(Logged_At__c))')) {
            Date d = (Date) a.get('d');
            n.put(d, (n.containsKey(d) ? n.get(d) : 0) + (Integer) a.get('n'));
        }
        List<Date> days = new List<Date>(n.keySet());
        days.sort();
        for (Date d : days) s.rows.add(new Row(d.format(), n.get(d)));
        return totalOf(s);
    }

    /** Open leads by age bucket (Lead_Age_Bucket__c, from Lead SLA Setting) and status. */
    private static Section ageing() {
        Section s = new Section('ageing', 'presales');
        s.snapshot = true;
        Map<String, Decimal> n = new Map<String, Decimal>();
        for (Lead l : (List<Lead>) Database.queryWithBinds('SELECT Lead_Age_Bucket__c FROM Lead WHERE IsConverted = false AND Status NOT IN :closed LIMIT 50000',
                binds, AccessLevel.SYSTEM_MODE)) {
            String b = l.Lead_Age_Bucket__c;
            n.put(b, (n.containsKey(b) ? n.get(b) : 0) + 1);
        }
        List<String> keys = new List<String>();
        for (String k : n.keySet()) keys.add(k == null ? '' : k);
        keys.sort();
        for (String k : keys) s.rows.add(new Row(k == '' ? null : k.replaceFirst('^\\d+\\.\\s*', ''), n.get(k == '' ? null : k)));
        return totalOf(s);
    }

    // =====================================================================  Site visits

    private static List<Section> siteVisits() {
        List<Section> out = new List<Section>();
        Site_Visit_Setting__mdt v = SiteVisitNotificationService.setting();
        binds.put('svOpen', new List<String>(LeadSlaService.csv(v?.Open_Visit_Statuses__c)));
        binds.put('svDone', v?.Completed_Status__c);
        binds.put('svCancel', Label.PSR_Visit_Cancelled_Status);
        binds.put('svResched', v?.Rescheduled_Status__c);

        out.add(byOwner('svScheduled', 'visits', 'SELECT OwnerId o, COUNT(Id) n FROM Site_Visit__c WHERE Status__c IN :svOpen AND '
            + cond('Scheduled_Date_Time__c') + ' GROUP BY OwnerId', false));
        out.add(byOwner('svCompleted', 'visits', 'SELECT OwnerId o, COUNT(Id) n FROM Site_Visit__c WHERE Status__c = :svDone AND '
            + cond('Completed_Date_Time__c') + ' GROUP BY OwnerId', false));
        out.add(byValue('svCancelled', 'visits', 'SELECT Cancellation_Reason__c v, COUNT(Id) n FROM Site_Visit__c WHERE Status__c = :svCancel AND '
            + dateCond('Cancelled_Date__c') + ' GROUP BY Cancellation_Reason__c ORDER BY COUNT(Id) DESC'));

        Section re = new Section('svRescheduled', 'visits');
        for (Site_Visit__c sv : (List<Site_Visit__c>) Database.queryWithBinds('SELECT Id, Name, Customer_Name__c, Reason_for_Rescheduling__c FROM Site_Visit__c WHERE '
                + cond('Re_scheduled_Date_Time__c') + ' ORDER BY Re_scheduled_Date_Time__c DESC LIMIT ' + TOP, binds, AccessLevel.SYSTEM_MODE)) {
            String who = String.isNotBlank(sv.Customer_Name__c) ? sv.Customer_Name__c : sv.Name;
            Row row = new Row(who + (String.isBlank(sv.Reason_for_Rescheduling__c) ? '' : ': ' + sv.Reason_for_Rescheduling__c.abbreviate(80)), 1);
            row.recordId = sv.Id;
            re.rows.add(row);
        }
        for (AggregateResult a : query('SELECT COUNT(Id) n FROM Site_Visit__c WHERE ' + cond('Re_scheduled_Date_Time__c'))) re.total = (Integer) a.get('n');
        out.add(re);
        return out;
    }

    // =====================================================================  SLA

    private static List<Section> sla() {
        List<Section> out = new List<Section>();
        String decided = cond('Assigned_Date_Time__c') + ' AND (First_Call_Date_Time__c != null OR SLA_Breached__c = true)';

        Section exec = compliance('slaExec', 'SELECT OwnerId k, SLA_Breached__c b, COUNT(Id) n FROM Lead WHERE ' + decided + ' GROUP BY OwnerId, SLA_Breached__c', true);
        Section src = compliance('slaSource', 'SELECT LeadSource k, SLA_Breached__c b, COUNT(Id) n FROM Lead WHERE ' + decided + ' GROUP BY LeadSource, SLA_Breached__c', false);
        out.add(exec);
        out.add(src);

        Section alerts = new Section('unattendedAlerts', 'sla');
        alerts.snapshot = true;
        String unattended = 'IsConverted = false AND Status NOT IN :closed AND Assigned_Date_Time__c != null AND First_Call_Date_Time__c = null AND SLA_Reminder_Count__c > 0';
        for (Lead l : (List<Lead>) Database.queryWithBinds('SELECT Id, Name, SLA_Reminder_Count__c, SLA_Escalated__c FROM Lead WHERE ' + unattended
                + ' ORDER BY SLA_Reminder_Count__c DESC LIMIT ' + TOP, binds, AccessLevel.SYSTEM_MODE)) {
            Row row = new Row(l.Name + (l.SLA_Escalated__c ? ' âš‘' : ''), l.SLA_Reminder_Count__c);
            row.recordId = l.Id;
            alerts.rows.add(row);
        }
        for (AggregateResult a : query('SELECT COUNT(Id) n FROM Lead WHERE ' + unattended)) alerts.total = (Integer) a.get('n');
        out.add(alerts);

        out.add(byOwner('inactive2', 'sla', 'SELECT OwnerId o, COUNT(Id) n FROM Lead WHERE IsConverted = false AND Status NOT IN :closed'
            + ' AND Inactivity_Notified__c = true' + idleCond + ' GROUP BY OwnerId', true));

        Section esc = new Section('breachEsc', 'sla');
        Map<Id, Decimal> breached = new Map<Id, Decimal>();
        Map<Id, Integer> escalated = new Map<Id, Integer>();
        for (AggregateResult a : query('SELECT OwnerId o, SLA_Escalated__c e, COUNT(Id) n FROM Lead WHERE ' + cond('Assigned_Date_Time__c')
                + ' AND SLA_Breached__c = true GROUP BY OwnerId, SLA_Escalated__c')) {
            Id o = (Id) a.get('o');
            add(breached, o, (Integer) a.get('n'));
            if ((Boolean) a.get('e')) escalated.put(o, (escalated.containsKey(o) ? escalated.get(o) : 0) + (Integer) a.get('n'));
        }
        ownerRows(esc, breached);
        for (Row row : esc.rows) {
            Integer e = escalated.get(row.ownerId);
            row.label += ' (' + String.format(Label.PSR_Escalated, new List<Object>{ e == null ? 0 : e }) + ')';
        }
        out.add(esc);

        // weekly / monthly summary (KPI tiles)
        Section sum = new Section('slaSummary', 'sla');
        sum.kind = 'kpi';
        sum.rows.add(new Row(Label.PSR_KPI_Compliance, exec.total));
        sum.rows.get(0).unit = '%';
        Decimal avg = 0;
        for (AggregateResult a : query('SELECT AVG(First_Response_Time_Mins__c) n FROM Lead WHERE ' + cond('First_Call_Date_Time__c')
                + ' AND First_Response_Time_Mins__c != null')) avg = round(a.get('n'));
        Row avgRow = new Row(Label.PSR_KPI_Avg_Response, avg);
        avgRow.unit = 'min';
        sum.rows.add(avgRow);
        sum.rows.add(new Row(Label.PSR_KPI_Breached, esc.total));
        Decimal escTotal = 0;
        for (Integer e : escalated.values()) escTotal += e;
        sum.rows.add(new Row(Label.PSR_KPI_Escalated, escTotal));
        sum.rows.add(new Row(Label.PSR_KPI_Unattended, alertsCount(unattended.replace(' AND SLA_Reminder_Count__c > 0', ''))));
        sum.rows.add(new Row(Label.PSR_KPI_Inactive, countOf('SELECT COUNT(Id) n FROM Lead WHERE IsConverted = false AND Status NOT IN :closed AND Inactive__c = true' + idleCond)));
        out.add(sum);
        return out;
    }

    private static Decimal alertsCount(String filter) {
        return countOf('SELECT COUNT(Id) n FROM Lead WHERE ' + filter);
    }

    private static Decimal countOf(String soql) {
        for (AggregateResult a : query(soql)) return (Integer) a.get('n');
        return 0;
    }

    /** % of leads whose first call met the SLA, per owner or per source; total = overall %. */
    private static Section compliance(String key, String soql, Boolean owners) {
        Section s = new Section(key, 'sla');
        s.unit = '%';
        Map<String, Integer[]> m = new Map<String, Integer[]>();   // key -> [met, breached]
        Map<String, Id> idOf = new Map<String, Id>();
        for (AggregateResult a : query(soql)) {
            Object k = a.get('k');
            String kk = k == null ? '' : String.valueOf(k);
            if (!m.containsKey(kk)) m.put(kk, new Integer[]{ 0, 0 });
            m.get(kk)[(Boolean) a.get('b') ? 1 : 0] += (Integer) a.get('n');
            if (owners && k != null) idOf.put(kk, (Id) k);
        }
        if (owners) names(new Set<Id>(idOf.values()));
        Integer met = 0, decidedAll = 0;
        for (String k : m.keySet()) {
            Integer[] v = m.get(k);
            met += v[0];
            decidedAll += v[0] + v[1];
            String label = owners ? ownerNames.get(idOf.get(k)) : (k == '' ? null : k);
            s.rows.add(new Row((label == null ? '' : label) + ' (' + v[0] + '/' + (v[0] + v[1]) + ')',
                               (v[0] + v[1]) == 0 ? 0 : Math.round(100.0 * v[0] / (v[0] + v[1]))));
        }
        sortRows(s.rows);
        while (s.rows.size() > TOP) s.rows.remove(s.rows.size() - 1);
        s.total = decidedAll == 0 ? 0 : Math.round(100.0 * met / decidedAll);
        return s;
    }

    // =====================================================================  helpers

    private static List<AggregateResult> query(String soql) {
        return (List<AggregateResult>) Database.queryWithBinds(soql, binds, AccessLevel.SYSTEM_MODE);
    }

    /** Datetime field in the selected period (user's time zone). */
    private static String cond(String field) {
        if (period == 'CUSTOM') return field + ' >= :fromDt AND ' + field + ' < :toDt';
        return field + ' = ' + (period == 'LAST_30_DAYS' ? 'LAST_N_DAYS:30' : period);
    }

    /** Date field in the selected period. */
    private static String dateCond(String field) {
        if (period == 'CUSTOM') return field + ' >= :fromD AND ' + field + ' <= :toD';
        return field + ' = ' + (period == 'LAST_30_DAYS' ? 'LAST_N_DAYS:30' : period);
    }

    private static Section byOwner(String key, String grp, String soql, Boolean snapshot) {
        Section s = new Section(key, grp);
        s.snapshot = snapshot;
        Map<Id, Decimal> n = new Map<Id, Decimal>();
        for (AggregateResult a : query(soql)) add(n, (Id) a.get('o'), a.get('n') == null ? 0 : round(a.get('n')));
        return ownerRows(s, n);
    }

    private static Section ownerRows(Section s, Map<Id, Decimal> n) {
        names(n.keySet());
        for (Id o : n.keySet()) {
            Row row = new Row(ownerNames.get(o), n.get(o));
            row.ownerId = o;
            s.rows.add(row);
        }
        sortRows(s.rows);
        while (s.rows.size() > TOP) s.rows.remove(s.rows.size() - 1);
        Decimal t = 0;
        for (Decimal v : n.values()) t += v;
        s.total = t;
        return s;
    }

    private static Section byValue(String key, String grp, String soql) {
        return byValue(key, grp, soql, binds);
    }

    private static Section byValue(String key, String grp, String soql, Map<String, Object> b) {
        Section s = new Section(key, grp);
        for (AggregateResult a : (List<AggregateResult>) Database.queryWithBinds(soql, b, AccessLevel.SYSTEM_MODE)) {
            Object v = a.get('v');
            s.rows.add(new Row(v == null ? null : String.valueOf(v), (Integer) a.get('n')));
        }
        return totalOf(s);
    }

    private static Section totalOf(Section s) {
        Decimal t = 0;
        for (Row r : s.rows) t += r.count;
        s.total = t;
        return s;
    }

    private static void add(Map<Id, Decimal> m, Id k, Decimal v) {
        m.put(k, (m.containsKey(k) ? m.get(k) : 0) + v);
    }

    private static Decimal round(Object v) {
        return v == null ? 0 : ((Decimal) v).setScale(0, RoundingMode.HALF_UP);
    }

    private static void sortRows(List<Row> rows) {
        for (Integer i = 0; i < rows.size(); i++) {
            Integer best = i;
            for (Integer j = i + 1; j < rows.size(); j++) if (rows[j].count > rows[best].count) best = j;
            Row t = rows[i]; rows[i] = rows[best]; rows[best] = t;
        }
    }

    /** Owner names: users and queues. */
    private static void names(Set<Id> ids) {
        Set<Id> users = new Set<Id>(), groups = new Set<Id>();
        for (Id i : ids) {
            if (i == null || ownerNames.containsKey(i)) continue;
            if (i.getSObjectType() == User.SObjectType) users.add(i); else groups.add(i);
        }
        if (!users.isEmpty()) for (User u : [SELECT Id, Name FROM User WHERE Id IN :users WITH SYSTEM_MODE]) ownerNames.put(u.Id, u.Name);
        if (!groups.isEmpty()) for (Group g : [SELECT Id, Name FROM Group WHERE Id IN :groups WITH SYSTEM_MODE]) ownerNames.put(g.Id, g.Name);
    }


    private static Map<String, Id> reportIds() {
        Map<String, Id> m = new Map<String, Id>();
        for (Report rp : [SELECT Id, DeveloperName FROM Report WHERE FolderName = 'Lead Reports']) m.put(rp.DeveloperName, rp.Id);
        return m;
    }
}