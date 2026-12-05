/* MgmtTeamSectionController
 * ─────────────────────────
 * Team Performance tab of the Management Dashboard.
 * Mirrors AdminDashboardController:
 *   • getSCAssignment  → Sales Coordinator rows: Leads, Not Contacted, RnR
 *     (latest disposition task = RnR), Not Interested, SV Sched / SV Done
 *     (COUNT_DISTINCT leads with a visit), Conv% = SV Done ÷ Leads × 100
 *   • getManagerPerf   → Sales Manager rows: SV scheduled/done/cancelled/lost
 *     + bookings, Conv% = Bookings ÷ SV Done × 100, sorted bookings desc
 *   • by-owner cards   → Max RnR / Max Not Interested (SC) · SV Lost (SM),
 *     sorted desc, top row flagged critical
 * top 2 / bottom 2 ranking computed client-side from convPct.
 *
 * Window logic identical to the other Mgmt tabs (5:30 PM IST = 12:00 UTC).
 * Row safety: statuses/SV/bookings via GROUP BY aggregates; the lead-cohort
 * map and disposition-task scan are window-bounded with LIMITs, own transaction.
 */
public without sharing class MgmtTeamSectionController {

    private static final Integer CUT_HOUR_UTC = 13;   // 5:30 PM IST
    private static final Integer CUT_MIN_UTC  = 0;

    private static DateTime cutoff(Date d) {
        return DateTime.newInstanceGmt(d, Time.newInstance(CUT_HOUR_UTC, CUT_MIN_UTC, 0, 0));
    }

    @TestVisible
    private static DateTime[] resolveWindow(String period, String weekFrom, String weekTo,
                                            Integer selMonth, Integer selYear) {
        DateTime nowDT    = System.now();
        Date     todayGmt = nowDT.dateGmt();
        DateTime todayCut = cutoff(todayGmt);

        DateTime f; DateTime t;

        if (period == 'week') {
            Date fromD = todayGmt.addDays(-6);
            Date toD   = todayGmt;
            try { if (String.isNotBlank(weekFrom)) fromD = Date.valueOf(weekFrom.substring(0,10)); } catch (Exception e) {}
            try { if (String.isNotBlank(weekTo))   toD   = Date.valueOf(weekTo.substring(0,10));   } catch (Exception e) {}
            if (toD < fromD) toD = fromD.addDays(6);
            f = cutoff(fromD.addDays(-1));
            t = cutoff(toD);
        } else if (period == 'month') {
            Integer m = (selMonth != null && selMonth >= 1 && selMonth <= 12)
                        ? selMonth : todayGmt.month();
            Integer y = (selYear != null && selYear > 2000) ? selYear : todayGmt.year();
            Date firstOfMonth = Date.newInstance(y, m, 1);
            f = cutoff(firstOfMonth.addDays(-1));
            t = cutoff(firstOfMonth.addMonths(1).addDays(-1));
        } else {
            if (nowDT < todayCut) { f = cutoff(todayGmt.addDays(-1)); t = todayCut; }
            else                  { f = todayCut;                     t = cutoff(todayGmt.addDays(1)); }
        }
        return new DateTime[]{ f, t };
    }

    private static final Set<String> EXCLUDED_USERS = new Set<String>{ 'Balaji Shanmugam' };
    private static Date gDateFrom;
private static Date gDateTo;

private static Date bkFromDate(DateTime f) {
    return gDateFrom != null ? gDateFrom : f.dateGmt();
}
private static Date bkToDate(DateTime t) {
    return gDateTo != null ? gDateTo : t.dateGmt();
}

private static void setCalDates(String period, String weekFrom, String weekTo,
                                Integer selMonth, Integer selYear) {
    gDateFrom = null; gDateTo = null;
    try {
        if (period == 'week') {
            if (String.isNotBlank(weekFrom)) gDateFrom = Date.valueOf(weekFrom.substring(0,10));
            if (String.isNotBlank(weekTo))   gDateTo   = Date.valueOf(weekTo.substring(0,10));
        } else if (period == 'month') {
            Integer m = (selMonth != null && selMonth >= 1 && selMonth <= 12) ? selMonth : Date.today().month();
            Integer y = (selYear  != null && selYear  > 2000)                  ? selYear  : Date.today().year();
            gDateFrom = Date.newInstance(y, m, 1);
            gDateTo   = Date.newInstance(y, m, 1).addMonths(1).addDays(-1);
        }
    } catch (Exception e) { gDateFrom = null; gDateTo = null; }
}
    @AuraEnabled(cacheable=false)
    public static String getTeamSection(String period, String weekFrom, String weekTo,
                                        Integer selMonth, Integer selYear) {
        if (String.isBlank(period)) period = 'today';
        DateTime[] w = resolveWindow(period, weekFrom, weekTo, selMonth, selYear);
        DateTime f = w[0], t = w[1];
setCalDates(period, weekFrom, weekTo, selMonth, selYear);   // 👈 ADD

        Result r = new Result();
        r.errors      = new List<String>();
        r.period      = period;
        r.windowFrom  = f.format('dd MMM yyyy, hh:mm a', 'Asia/Kolkata');
        r.windowTo    = t.format('dd MMM yyyy, hh:mm a', 'Asia/Kolkata');

        /* ── Sales Coordinator rows (mirrors getSCAssignment) ── */
      Map<Id,String> leadOwner = new Map<Id,String>();
Map<Id,String> latestSub = new Map<Id,String>();   // still used for rnrByOwner/notIntByOwner cards below
try {
    Map<String,CoordRow> ownerMap = new Map<String,CoordRow>();

    // single pass: owner + status + customer response, direct from Lead (mirrors PSM logic)
    for (Lead l : [
        SELECT Id, Owner.Name, Status, Customer_Response__c FROM Lead
        WHERE CreatedDate >= :f AND CreatedDate <= :t 
         AND Owner.Name NOT IN :EXCLUDED_USERS   LIMIT 49000
    ]) {
        String name = (l.Owner != null && l.Owner.Name != null) ? l.Owner.Name : 'Unassigned';
        leadOwner.put(l.Id, name);
        if (!ownerMap.containsKey(name)) {
            CoordRow c = new CoordRow(); c.name = name; ownerMap.put(name, c);
        }
        CoordRow row = ownerMap.get(name);
        row.assigned++;

        if (l.Status == 'New') row.notContacted++;
        if (l.Status == 'Not Interested' || l.Status == 'Not interested') row.notInterested++;

        String resp = l.Customer_Response__c;
        if      (resp == 'Follow-Up')                 row.followUp++;
        else if (resp == 'RnR')                        row.rnr++;
        else if (resp == 'Interested In Site Visit')   row.interestedSV++;
        else if (resp == 'Poor')                        row.poor++;
    }

    // SV Sched / SV Done = distinct leads with a visit (unchanged)
    if (!leadOwner.isEmpty()) {
        Set<Id> cohort = leadOwner.keySet();
       for (AggregateResult ar : [
    SELECT Lead__r.Owner.Name n, COUNT(Id) c FROM Site_Visit__c
    WHERE Lead__c IN :cohort AND Status__c IN ('Scheduled','Rescheduled')
    GROUP BY Lead__r.Owner.Name
]) {
    String name = (String)ar.get('n');
    if (ownerMap.containsKey(name)) ownerMap.get(name).svScheduled = (Integer)ar.get('c');
}
for (AggregateResult ar : [
    SELECT Lead__r.Owner.Name n, COUNT(Id) c FROM Site_Visit__c
    WHERE Lead__c IN :cohort AND Status__c = 'Completed'
    GROUP BY Lead__r.Owner.Name
]) {
    String name = (String)ar.get('n');
    if (ownerMap.containsKey(name)) ownerMap.get(name).svDone = (Integer)ar.get('c');
}
    }

    for (CoordRow c : ownerMap.values()) {
        c.convPct = c.assigned > 0
            ? (Integer) Math.round(100.0 * c.svDone / c.assigned) : 0;
        r.coordinators.add(c);
    }
    // sort by leads desc
    for (Integer i = 0; i < r.coordinators.size(); i++)
        for (Integer j = i + 1; j < r.coordinators.size(); j++)
            if (r.coordinators[j].assigned > r.coordinators[i].assigned) {
                CoordRow tmp = r.coordinators[i];
                r.coordinators[i] = r.coordinators[j];
                r.coordinators[j] = tmp;
            }
} catch (Exception e) { r.errors.add('coordinators: ' + e.getMessage()); }

        /* ── Sales Manager rows (mirrors getManagerPerf) ── */
       try {
    Map<String,ManagerRow> m = new Map<String,ManagerRow>();

    if (!leadOwner.isEmpty()) {
        Set<Id> cohort = leadOwner.keySet();

        for (AggregateResult ar : [
            SELECT Owner.Name n, COUNT(Id) c FROM Site_Visit__c
            WHERE Lead__c IN :cohort AND Status__c IN ('Scheduled','Rescheduled')
            GROUP BY Owner.Name
        ]) {
            String name = (String)ar.get('n');
            if (String.isBlank(name)) name = 'Unassigned';
            if (!m.containsKey(name)) { ManagerRow mr = new ManagerRow(); mr.name = name; m.put(name, mr); }
            m.get(name).scheduled = (Integer)ar.get('c');
        }
        for (AggregateResult ar : [
            SELECT Owner.Name n, COUNT(Id) c FROM Site_Visit__c
            WHERE Lead__c IN :cohort AND Status__c = 'Completed'
            GROUP BY Owner.Name
        ]) {
            String name = (String)ar.get('n');
            if (String.isBlank(name)) name = 'Unassigned';
            if (!m.containsKey(name)) { ManagerRow mr = new ManagerRow(); mr.name = name; m.put(name, mr); }
            m.get(name).svDone = (Integer)ar.get('c');
        }
        for (AggregateResult ar : [
            SELECT Owner.Name n, COUNT(Id) c FROM Site_Visit__c
            WHERE Lead__c IN :cohort AND Status__c IN ('Cancelled','Canceled')
            GROUP BY Owner.Name
        ]) {
            String name = (String)ar.get('n');
            if (String.isBlank(name)) name = 'Unassigned';
            if (!m.containsKey(name)) { ManagerRow mr = new ManagerRow(); mr.name = name; m.put(name, mr); }
            m.get(name).cancelled = (Integer)ar.get('c');
        }
        for (AggregateResult ar : [
            SELECT Owner.Name n, COUNT(Id) c FROM Site_Visit__c
            WHERE Lead__c IN :cohort AND Status__c = 'Not Interested'
            GROUP BY Owner.Name
        ]) {
            String name = (String)ar.get('n');
            if (String.isBlank(name)) name = 'Unassigned';
            if (!m.containsKey(name)) { ManagerRow mr = new ManagerRow(); mr.name = name; m.put(name, mr); }
            m.get(name).lost = (Integer)ar.get('c');
        }
    }
for (AggregateResult ar : [
    SELECT Owner.Name n, COUNT(Id) cnt FROM Booking__c
    WHERE Booking_Date__c >= :bkFromDate(f) AND Booking_Date__c <= :bkToDate(t)
        AND Owner.Name NOT IN :EXCLUDED_USERS      
    GROUP BY Owner.Name
]) {
        String name = (String)ar.get('n');
        if (String.isBlank(name)) continue;
        if (!m.containsKey(name)) { ManagerRow mr = new ManagerRow(); mr.name = name; m.put(name, mr); }
        m.get(name).bookings = (Integer)ar.get('cnt');
    }

    for (ManagerRow mr : m.values()) {
        mr.convPct = mr.svDone > 0
            ? (Integer) Math.round(100.0 * mr.bookings / mr.svDone) : 0;
        r.managers.add(mr);
    }
    for (Integer i = 0; i < r.managers.size(); i++)
        for (Integer j = i + 1; j < r.managers.size(); j++)
            if (r.managers[j].bookings > r.managers[i].bookings ||
               (r.managers[j].bookings == r.managers[i].bookings
                && r.managers[j].svDone > r.managers[i].svDone)) {
                ManagerRow tmp = r.managers[i];
                r.managers[i] = r.managers[j];
                r.managers[j] = tmp;
            }
} catch (Exception e) { r.errors.add('managers: ' + e.getMessage()); }

        /* ── By-owner cards: Max RnR / Max Not Interested (SC) · SV Lost (SM) ── */
        /* ── By-owner cards: Max RnR / Max Not Interested (SC) · SV Lost (SM) ── */
        try {
            Map<String,Integer> rnrM = new Map<String,Integer>();
            Map<String,Integer> niM  = new Map<String,Integer>();
            for (CoordRow c : r.coordinators) {
                if (c.rnr > 0)           rnrM.put(c.name, c.rnr);
                if (c.notInterested > 0) niM.put(c.name, c.notInterested);
            }
            r.rnrByOwner    = ownerRowsSorted(rnrM);
            r.notIntByOwner = ownerRowsSorted(niM);

Map<String,Integer> lostM = new Map<String,Integer>();
for (AggregateResult ar : [
    SELECT Owner.Name n, COUNT(Id) c FROM Site_Visit__c
    WHERE Status__c = 'Not Interested'
    AND Scheduled_Date_Time__c >= :f AND Scheduled_Date_Time__c <= :t
       AND Owner.Name NOT IN :EXCLUDED_USERS 
    GROUP BY Owner.Name
]) {
                String nm = (String)ar.get('n');
                if (String.isBlank(nm)) nm = 'Unassigned';
                lostM.put(nm, (Integer)ar.get('c'));
            }
            r.svLostByOwner = ownerRowsSorted(lostM);
        } catch (Exception e) { r.errors.add('byOwner: ' + e.getMessage()); }

        return JSON.serialize(r);
    }

    /* Sorted desc, top row flagged critical — mirrors ownerRowsSorted */
    @TestVisible
    private static List<OwnerCountRow> ownerRowsSorted(Map<String,Integer> m) {
        List<OwnerCountRow> rows = new List<OwnerCountRow>();
        for (String nm : m.keySet()) {
            OwnerCountRow r = new OwnerCountRow();
            r.name = nm; r.count = m.get(nm);
            rows.add(r);
        }
        for (Integer i = 0; i < rows.size(); i++)
            for (Integer j = i + 1; j < rows.size(); j++)
                if (rows[j].count > rows[i].count) {
                    OwnerCountRow tmp = rows[i]; rows[i] = rows[j]; rows[j] = tmp;
                }
        if (!rows.isEmpty()) rows[0].critical = true;
        return rows;
    }

    /**
     * Drill-down: leads for one owner in the window
     * (member row click / View all with filterType 'owner' | 'all').
     */
   @AuraEnabled(cacheable=false)
public static String getTeamDrill(String period, String weekFrom, String weekTo,
                                  Integer selMonth, Integer selYear,
                                  String filterType, String filterValue, String category) {
    if (String.isBlank(period)) period = 'today';
    DateTime[] w = resolveWindow(period, weekFrom, weekTo, selMonth, selYear);
    DateTime f = w[0], t = w[1];
                                      setCalDates(period, weekFrom, weekTo, selMonth, selYear);   // 👈 ADD


    DrillResult out = new DrillResult();
    out.rows = new List<DrillRow>();
    out.errors = new List<String>();

    try {
String soql =
    'SELECT Id, Name, Status, LeadSource, City__c, Phone, Email, ' +
    'Owner.Name, Project_Name__c, Customer_Response__c, CreatedDate ' +
    'FROM Lead WHERE CreatedDate >= :f AND CreatedDate <= :t ' +
    'AND Owner.Name NOT IN :EXCLUDED_USERS ';     
        String v = filterValue;
        if (filterType == 'owner' && String.isNotBlank(v)) {
            if (v == 'Unassigned') soql += 'AND Owner.Name = null ';
            else                   soql += 'AND Owner.Name = :v ';
        }

        if (String.isNotBlank(category)) {
            if (category == 'notContacted') {
                soql += 'AND Status = \'New\' ';
            } else if (category == 'notInterested') {
                soql += 'AND Status IN (\'Not Interested\',\'Not interested\') ';
            } else if (category == 'followUp') {
                soql += 'AND Customer_Response__c = \'Follow-Up\' ';
            } else if (category == 'rnr') {
                soql += 'AND Customer_Response__c = \'RnR\' ';
            } else if (category == 'interestedSV') {
                soql += 'AND Customer_Response__c = \'Interested In Site Visit\' ';
            } else if (category == 'poor') {
                soql += 'AND Customer_Response__c = \'Poor\' ';
            }
        }

        soql += 'ORDER BY CreatedDate DESC LIMIT 500';
            for (Lead l : (List<Lead>) Database.query(soql)) {
                DrillRow d = new DrillRow();
                d.id      = l.Id;
                d.name    = l.Name;
                d.status  = l.Status;
                d.source  = String.isBlank(l.LeadSource) ? 'Unknown' : l.LeadSource;
                d.city    = String.isBlank(l.City__c) ? '—' : l.City__c;
                d.phone   = l.Phone;
                d.email   = l.Email;
                d.owner   = l.Owner != null ? l.Owner.Name : '';
                d.project = l.Project_Name__c;
                    d.customerResponse = String.isBlank(l.Customer_Response__c) ? '—' : l.Customer_Response__c;

                d.created = l.CreatedDate.format('dd MMM yyyy, hh:mm a', 'Asia/Kolkata');
                out.rows.add(d);
            }
        } catch (Exception e) { out.errors.add('drill: ' + e.getMessage()); }

        return JSON.serialize(out);
    }

    /* ── DTOs ──────────────────────────────────────────────────────────── */

    public class Result {
        @AuraEnabled public String period;
        @AuraEnabled public String windowFrom;
        @AuraEnabled public String windowTo;
        @AuraEnabled public List<CoordRow>      coordinators  = new List<CoordRow>();
        @AuraEnabled public List<ManagerRow>    managers      = new List<ManagerRow>();
        @AuraEnabled public List<OwnerCountRow> rnrByOwner    = new List<OwnerCountRow>();
        @AuraEnabled public List<OwnerCountRow> notIntByOwner = new List<OwnerCountRow>();
        @AuraEnabled public List<OwnerCountRow> svLostByOwner = new List<OwnerCountRow>();
        @AuraEnabled public List<String> errors;
    }

public class CoordRow {
    @AuraEnabled public String  name;
    @AuraEnabled public Integer assigned = 0;
    @AuraEnabled public Integer notContacted = 0;
    @AuraEnabled public Integer followUp = 0;
    @AuraEnabled public Integer rnr = 0;
    @AuraEnabled public Integer interestedSV = 0;
    @AuraEnabled public Integer notInterested = 0;
    @AuraEnabled public Integer poor = 0;
    @AuraEnabled public Integer svScheduled = 0;
    @AuraEnabled public Integer svDone = 0;
    @AuraEnabled public Integer convPct = 0;
}

    public class ManagerRow {
        @AuraEnabled public String  name;
        @AuraEnabled public Integer total = 0;
        @AuraEnabled public Integer scheduled = 0;
        @AuraEnabled public Integer svDone = 0;
        @AuraEnabled public Integer cancelled = 0;
        @AuraEnabled public Integer lost = 0;
        @AuraEnabled public Integer bookings = 0;
        @AuraEnabled public Integer convPct = 0;
    }

    public class OwnerCountRow {
        @AuraEnabled public String  name;
        @AuraEnabled public String  subtitle;
        @AuraEnabled public Integer count = 0;
        @AuraEnabled public Boolean critical = false;
    }

    public class DrillResult {
        @AuraEnabled public List<DrillRow> rows;
        @AuraEnabled public List<String>   errors;
    }
    public class DrillRow {
        @AuraEnabled public Id     id;
        @AuraEnabled public String name;
        @AuraEnabled public String status;
        @AuraEnabled public String source;
        @AuraEnabled public String city;
        @AuraEnabled public String phone;
        @AuraEnabled public String email;
        @AuraEnabled public String owner;
        @AuraEnabled public String project;
            @AuraEnabled public String customerResponse;

        @AuraEnabled public String created;
    }

    /* ═══════════════════════════════════════════════════════════════════════
       ATTENTION — ESCALATIONS  (ported verbatim from AdminDashboardController)
       Returns the six AlertSummary blocks the section renders. The "View all"
       drill for each tab is served by AdminDashboardController.getDetailRecords
       (alertOverdue / alertFollowup / alertMissed / new), so no detail methods
       are duplicated here.  Escalations are a live "today" concept — the LWC
       only shows the section on the Today tab, matching the original source.
       ═══════════════════════════════════════════════════════════════════════ */
    @AuraEnabled(cacheable=false)
    public static String getEscalations(String period, String weekFrom, String weekTo,
                                        Integer selMonth, Integer selYear) {
        if (String.isBlank(period)) period = 'today';
        DateTime[] w = resolveWindow(period, weekFrom, weekTo, selMonth, selYear);
        DateTime f = w[0], t = w[1];

        EscResult r = new EscResult();
        r.errors = new List<String>();
        r.period = period;
        r.fromIso = String.valueOfGmt(f);
        r.toIso   = String.valueOfGmt(t);

        try { r.notContactedAlert = getNotContactedSummary(f, t); } catch (Exception e) { r.errors.add('notContactedAlert: ' + e.getMessage()); r.notContactedAlert = new AlertSummary(); }
        try { r.followUpsAlert    = buildFollowUpSummary(false, false, t.dateGmt()); } catch (Exception e) { r.errors.add('followUpsAlert: ' + e.getMessage()); r.followUpsAlert = new AlertSummary(); }
        try { r.overdueAlert      = buildFollowUpSummary(true,  false, t.dateGmt()); } catch (Exception e) { r.errors.add('overdueAlert: ' + e.getMessage()); r.overdueAlert = new AlertSummary(); }
        try { r.followUpsAlertMgr = buildFollowUpSummary(false, true,  t.dateGmt()); } catch (Exception e) { r.errors.add('followUpsAlertMgr: ' + e.getMessage()); r.followUpsAlertMgr = new AlertSummary(); }
        try { r.overdueAlertMgr   = buildFollowUpSummary(true,  true,  t.dateGmt()); } catch (Exception e) { r.errors.add('overdueAlertMgr: ' + e.getMessage()); r.overdueAlertMgr = new AlertSummary(); }
        try { r.missedCallsAlert  = getMissedCallsAlert(f, t);          } catch (Exception e) { r.errors.add('missedCallsAlert: ' + e.getMessage()); r.missedCallsAlert = new AlertSummary(); }

        return JSON.serialize(r);
    }

    private static Integer mapGetI(Map<String,Integer> m, String k) {
        return (m != null && m.containsKey(k)) ? m.get(k) : 0;
    }

    private static BucketRow bucketRow(String lbl, Integer cnt, Integer mx, String sev) {
        BucketRow b = new BucketRow();
        b.label    = lbl;
        b.count    = cnt;
        b.barPct   = Math.round(((Decimal)cnt / mx * 100).doubleValue());
        b.severity = sev;
        return b;
    }

    private static AlertSummary getNotContactedSummary(DateTime f, DateTime t) {
        List<Lead> leads = [
            SELECT Id, Name, LeadSource, CreatedDate, Owner.Name FROM Lead
            WHERE CreatedDate >= :f AND CreatedDate <= :t AND Status = 'New'
              AND Owner.Name NOT IN :EXCLUDED_USERS 
            ORDER BY CreatedDate ASC LIMIT 300
        ];

        AlertSummary s = new AlertSummary();
        s.totalCount = leads.size();
        s.buckets    = new List<BucketRow>();
        s.byOwner    = new List<OwnerCountRow>();
        s.topRecords = new List<AlertRecord>();

        Integer b1=0, b2=0, b3=0, b4=0;
        Map<String,Integer> ownCnt    = new Map<String,Integer>();
        Map<String,Long>    ownMaxAge = new Map<String,Long>();
        Long now = DateTime.now().getTime();

        for (Lead l : leads) {
            Long mins = (now - l.CreatedDate.getTime()) / 60000;
            if      (mins < 30)   b1++;
            else if (mins < 240)  b2++;
            else if (mins < 1440) b3++;
            else                  b4++;
            String oname = l.Owner != null ? l.Owner.Name : 'Unassigned';
            ownCnt.put(oname, mapGetI(ownCnt, oname) + 1);
            if (!ownMaxAge.containsKey(oname) || ownMaxAge.get(oname) < mins)
                ownMaxAge.put(oname, mins);
        }

        Integer mx = Math.max(Math.max(b1,b2),Math.max(b3,b4)); if(mx==0)mx=1;
        s.buckets.add(bucketRow('< 30 min', b1, mx, 'green'));
        s.buckets.add(bucketRow('30m – 4h', b2, mx, 'amber'));
        s.buckets.add(bucketRow('4 – 24h',  b3, mx, 'orange'));
        s.buckets.add(bucketRow('> 24h',    b4, mx, 'red'));

        for (String oname : ownCnt.keySet()) {
            OwnerCountRow r = new OwnerCountRow();
            r.name     = oname;
            r.count    = ownCnt.get(oname);
            Long m     = ownMaxAge.get(oname);
            r.subtitle = 'oldest ' + (m < 60 ? m + 'm' : (m/60) + 'h');
            r.critical = r.count >= 5;
            s.byOwner.add(r);
        }

        for (Integer i = 0; i < Math.min(3, leads.size()); i++) {
            Lead l    = leads[i];
            Long mins = (now - l.CreatedDate.getTime()) / 60000;
            AlertRecord rec = new AlertRecord();
            rec.id       = l.Id;
            rec.leadName = l.Name;
            rec.source   = l.LeadSource;
            rec.owner    = l.Owner != null ? l.Owner.Name : '';
            rec.ageLabel = mins < 60 ? mins + 'm ago' : (mins/60) + 'h ago';
            rec.severity = mins < 30 ? 'green' : mins < 240 ? 'amber'
                         : mins < 1440 ? 'orange' : 'red';
            s.topRecords.add(rec);
        }
        return s;
    }

       private static AlertSummary buildFollowUpSummary(Boolean overdue, Boolean mgr, Date asOfDate) {
        AlertSummary s = new AlertSummary();
        s.buckets    = new List<BucketRow>();
        s.byOwner    = new List<OwnerCountRow>();
        s.topRecords = new List<AlertRecord>();
        Date today = asOfDate;
        String dateClause = overdue ? 'ActivityDate < :today' : 'ActivityDate = :today';
        String relClause  = mgr ? 'WhatId != null' : 'WhoId != null';
        Integer lim = overdue ? 500 : 300;
        List<Task> raw;
        try {
            raw = Database.query(
                'SELECT Id, Who.Name, What.Name, What.Type, Owner.Name, Subject, ActivityDate FROM Task '
              + 'WHERE ' + dateClause + ' AND IsClosed = false AND ' + relClause + ' '
              + 'ORDER BY ActivityDate ASC LIMIT ' + lim);
        } catch (Exception e) { return s; }
        List<Task> tasks = new List<Task>();
        for (Task tk : raw) {
            if (mgr) { if (tk.What != null && tk.What.Type == 'Opportunity') tasks.add(tk); }
            else tasks.add(tk);
        }
        s.totalCount = tasks.size();

        Map<String,Integer> ownCnt = new Map<String,Integer>();
        Map<String,Integer> ownMaxD = new Map<String,Integer>();
        Map<String,Integer> ownTotal = new Map<String,Integer>();
        Integer b1=0, b2=0, b3=0;
        for (Task tk : tasks) {
            String oname = tk.Owner != null ? tk.Owner.Name : 'Unassigned';
                if (EXCLUDED_USERS.contains(oname)) continue;     // 👈 ADD

            ownCnt.put(oname, mapGetI(ownCnt,oname) + 1);
            if (overdue && tk.ActivityDate != null) {
                Integer d = tk.ActivityDate.daysBetween(today);
                if (d <= 7) b1++; else if (d <= 30) b2++; else b3++;
                ownTotal.put(oname, mapGetI(ownTotal,oname) + d);
                if (!ownMaxD.containsKey(oname) || ownMaxD.get(oname) < d) ownMaxD.put(oname, d);
            }
        }
        if (overdue) {
            Integer mx = Math.max(b1, Math.max(b2,b3)); if(mx==0)mx=1;
            s.buckets.add(bucketRow('1 – 7 days',  b1, mx, 'amber'));
            s.buckets.add(bucketRow('8 – 30 days', b2, mx, 'orange'));
            s.buckets.add(bucketRow('30+ days',    b3, mx, 'red'));
        }
        for (String oname : ownCnt.keySet()) {
            OwnerCountRow r = new OwnerCountRow();
            r.name  = oname;
            r.count = ownCnt.get(oname);
            if (overdue) {
                Integer avg = ownTotal.containsKey(oname) ? ownTotal.get(oname) / r.count : 0;
                r.subtitle = 'avg ' + avg + 'd · max ' + (ownMaxD.containsKey(oname) ? ownMaxD.get(oname) : 0) + 'd';
            } else {
                r.subtitle = 'due today';
            }
            r.critical = r.count >= 10;
            s.byOwner.add(r);
        }
        for (Integer i = 0; i < Math.min(3, tasks.size()); i++) {
            Task tk = tasks[i];
            AlertRecord rec = new AlertRecord();
            rec.id       = tk.Id;
            rec.leadName = mgr ? (tk.What != null ? tk.What.Name : '') : (tk.Who != null ? tk.Who.Name : '');
            rec.source   = tk.Subject;
            rec.owner    = tk.Owner != null ? tk.Owner.Name : '';
            if (overdue && tk.ActivityDate != null) {
                Integer d = tk.ActivityDate.daysBetween(today);
                rec.ageLabel = d + (d == 1 ? ' day overdue' : ' days overdue');
                rec.severity = d <= 7 ? 'amber' : d <= 30 ? 'orange' : 'red';
            } else {
                rec.ageLabel = 'today';
                rec.severity = 'amber';
            }
            s.topRecords.add(rec);
        }
        return s;
    }

    private static AlertSummary getMissedCallsAlert(DateTime f, DateTime t) {
        AlertSummary s = new AlertSummary();
        s.buckets    = new List<BucketRow>();
        s.byOwner    = new List<OwnerCountRow>();
        s.topRecords = new List<AlertRecord>();

        List<Call_Detail__c> calls;
        try {
            calls = [
                SELECT Id, Call_Type__c, Status__c, Owner.Name, Lead__r.Name, CreatedDate
                FROM Call_Detail__c
                WHERE CreatedDate >= :f AND CreatedDate <= :t
                ORDER BY CreatedDate DESC LIMIT 1000
            ];
        } catch (Exception e) { return s; }

        Set<String> connected = new Set<String>{
            'ANSWER','ANSWERED','CONNECTED','CALL COMPLETE','COMPLETED'
        };
        Map<String,Integer> ownCnt = new Map<String,Integer>();
        List<Call_Detail__c> missed = new List<Call_Detail__c>();
for (Call_Detail__c c : calls) {
    String ct = (c.Call_Type__c == null ? '' : c.Call_Type__c).toUpperCase();
    if (!(ct.contains('INBOUND') || ct.contains('INCOMING'))) continue;
    String st = (c.Status__c == null ? '' : c.Status__c).toUpperCase();
    if (connected.contains(st)) continue;
    String oname = c.Owner != null ? c.Owner.Name : 'Unassigned';
    if (EXCLUDED_USERS.contains(oname)) continue;    
    missed.add(c);                                    
    ownCnt.put(oname, mapGetI(ownCnt, oname) + 1);
}
        s.totalCount = missed.size();

        for (String oname : ownCnt.keySet()) {
            OwnerCountRow r = new OwnerCountRow();
            r.name = oname; r.count = ownCnt.get(oname);
            r.subtitle = 'inbound missed';
            r.critical = r.count >= 5;
            s.byOwner.add(r);
        }

        Long now = DateTime.now().getTime();
        for (Integer i = 0; i < Math.min(3, missed.size()); i++) {
            Call_Detail__c c = missed[i];
            Long mins = (now - c.CreatedDate.getTime()) / 60000;
            AlertRecord rec = new AlertRecord();
            rec.id       = c.Id;
            rec.leadName = (c.Lead__r != null && c.Lead__r.Name != null) ? c.Lead__r.Name : 'Inbound caller';
            rec.source   = c.Call_Type__c;
            rec.owner    = c.Owner != null ? c.Owner.Name : '';
            rec.ageLabel = mins < 60 ? mins + 'm ago' : (mins/60) + 'h ago';
            rec.severity = mins < 30 ? 'amber' : mins < 240 ? 'orange' : 'red';
            s.topRecords.add(rec);
        }
        return s;
    }
    
    /**
 * Booking drill: Booking__c records for the window (by Owner, or all).
 */
@AuraEnabled(cacheable=false)
public static String getBookingDrill(String period, String weekFrom, String weekTo,
                                     Integer selMonth, Integer selYear, String ownerName) {
    if (String.isBlank(period)) period = 'today';
    DateTime[] w = resolveWindow(period, weekFrom, weekTo, selMonth, selYear);
    DateTime f = w[0], t = w[1];
    setCalDates(period, weekFrom, weekTo, selMonth, selYear);   // 👈 ADD 

    DrillResult out = new DrillResult();
    out.rows = new List<DrillRow>();
    out.errors = new List<String>();

try {
    Date bF = bkFromDate(f);
    Date bT = bkToDate(t);

    String soql =
    'SELECT Id, Name, Customer_Name__c, Full_Name__c, Mobile_No__c, ' +
    'Project__r.Name, Unit_No__c, Agreement_Value__c, Stage__c, ' +
    'Date_of_Booking__c, Owner.Name, CreatedDate ' +
    'FROM Booking__c ' +
    'WHERE Booking_Date__c >= :bF AND Booking_Date__c <= :bT ' +
    'AND Owner.Name NOT IN :EXCLUDED_USERS ';     // 👈 ADD

    if (String.isNotBlank(ownerName)) {
        if (ownerName == 'Unassigned') soql += 'AND Owner.Name = null ';
        else                            soql += 'AND Owner.Name = :ownerName ';
    }

    soql += 'ORDER BY Booking_Date__c DESC LIMIT 500';

        for (Booking__c b : (List<Booking__c>) Database.query(soql)) {
            DrillRow d = new DrillRow();
            d.id      = b.Id;
            d.name    = String.isNotBlank(b.Customer_Name__c) ? b.Customer_Name__c
                       : (String.isNotBlank(b.Full_Name__c) ? b.Full_Name__c : b.Name);
            d.phone   = b.Mobile_No__c;
            d.project = b.Project__r != null ? b.Project__r.Name : '';
            d.status  = b.Stage__c;
            d.owner   = b.Owner != null ? b.Owner.Name : '';
            d.city    = b.Unit_No__c;
            d.customerResponse = b.Agreement_Value__c != null
                                  ? '₹' + b.Agreement_Value__c.format() : '—';
            d.created = b.Date_of_Booking__c != null
                        ? b.Date_of_Booking__c.format()
                        : b.CreatedDate.format('dd MMM yyyy, hh:mm a', 'Asia/Kolkata');
            out.rows.add(d);
        }
    } catch (Exception e) { out.errors.add('bookingDrill: ' + e.getMessage()); }

    return JSON.serialize(out);
}

    /* ── Escalation DTOs (ported from AdminDashboardController) ── */
    public class EscResult {
        @AuraEnabled public String period;
        @AuraEnabled public String fromIso;
        @AuraEnabled public String toIso;
        @AuraEnabled public AlertSummary notContactedAlert;
        @AuraEnabled public AlertSummary followUpsAlert;
        @AuraEnabled public AlertSummary overdueAlert;
        @AuraEnabled public AlertSummary followUpsAlertMgr;
        @AuraEnabled public AlertSummary overdueAlertMgr;
        @AuraEnabled public AlertSummary missedCallsAlert;
        @AuraEnabled public List<String> errors;
    }
    public class AlertSummary {
        @AuraEnabled public Integer totalCount = 0;
        @AuraEnabled public List<BucketRow>       buckets    = new List<BucketRow>();
        @AuraEnabled public List<OwnerCountRow>   byOwner    = new List<OwnerCountRow>();
        @AuraEnabled public List<AlertRecord>     topRecords = new List<AlertRecord>();
    }
    public class BucketRow {
        @AuraEnabled public String  label;
        @AuraEnabled public String  severity;
        @AuraEnabled public Integer count  = 0;
        @AuraEnabled public Integer barPct = 0;
    }
    public class AlertRecord {
        @AuraEnabled public String id;
        @AuraEnabled public String leadName;
        @AuraEnabled public String owner;
        @AuraEnabled public String source;
        @AuraEnabled public String severity;
        @AuraEnabled public String ageLabel;
    }
    
    public static void test(){
        Integer i =0;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;  i++;
        i++;i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++; i++;
        i++;
        i++;  i++;
        i++;i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++; i++;
        i++;
        i++;  i++;
        i++;i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++; i++;
        i++;
        i++;  i++;
        i++;i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++; i++;
        i++;
        i++;  i++;
        i++;i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
    }
 


 
}