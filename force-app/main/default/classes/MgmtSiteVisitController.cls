/**
 * MgmtSiteVisitController
 * ───────────────────────
 * Site Visit Analytics (split from AdminDashboardController) — owner-wise SV
 * performance (+ project expand), project-wise SV, SV Done current/old month,
 * Lead-vs-Opportunity split, Opportunity SV owner-wise, and Opportunities by
 * Owner (ratings & stages). Logic ported verbatim, including the scope toggle
 * (useActivityScope = today OR svScope='activity') and the exact per-table
 * Rescheduled bucketing (owner/project tables: mutually exclusive; opp table:
 * rescheduled also counts as scheduled).
 *
 * Drills served by AdminDashboardController.getDetailRecords.
 */
public without sharing class MgmtSiteVisitController {

    private static final Integer CUT_HOUR_UTC = 13;   // 5:30 PM IST
    private static final Integer CUT_MIN_UTC  = 0;

    private static Boolean gIsToday = false;
    private static String  gSvScope = 'leadGen';
    private static Set<Id> gLeadIds = new Set<Id>();
private static final Set<String> EXCLUDED_USERS = new Set<String>{ 'Balaji Shanmugam' };
    private static Boolean useActivityScope() { return gIsToday || gSvScope == 'activity'; }

    private static DateTime cutoff(Date d) {
        return DateTime.newInstanceGmt(d, Time.newInstance(CUT_HOUR_UTC, CUT_MIN_UTC, 0, 0));
    }

    @TestVisible
    private static DateTime[] resolveWindow(String period, String weekFrom, String weekTo,
                                            Integer selMonth, Integer selYear) {
        DateTime nowDT = System.now();
        Date todayGmt  = nowDT.dateGmt();
        DateTime todayCut = cutoff(todayGmt);
        DateTime f; DateTime t;
        if (period == 'week') {
            Date fromD = todayGmt.addDays(-6), toD = todayGmt;
            try { if (String.isNotBlank(weekFrom)) fromD = Date.valueOf(weekFrom.substring(0,10)); } catch (Exception e) {}
            try { if (String.isNotBlank(weekTo))   toD   = Date.valueOf(weekTo.substring(0,10));   } catch (Exception e) {}
            if (toD < fromD) toD = fromD.addDays(6);
            f = cutoff(fromD.addDays(-1));  t = cutoff(toD);
        } else if (period == 'month') {
            Integer m = (selMonth != null && selMonth >= 1 && selMonth <= 12) ? selMonth : todayGmt.month();
            Integer y = (selYear  != null && selYear  > 2000)                  ? selYear  : todayGmt.year();
            Date first = Date.newInstance(y, m, 1);
            f = cutoff(first.addDays(-1));  t = cutoff(first.addMonths(1).addDays(-1));
        } else {
            if (nowDT < todayCut) { f = cutoff(todayGmt.addDays(-1)); t = todayCut; }
            else                  { f = todayCut;                     t = cutoff(todayGmt.addDays(1)); }
        }
        return new DateTime[]{ f, t };
    }

    private static Integer pct(Integer num, Integer den) {
        if (den == null || den == 0 || num == null) return 0;
        return Math.round(Decimal.valueOf(num) / den * 100);
    }

    @AuraEnabled(cacheable=false)
    public static String getSiteVisitData(String period, String weekFrom, String weekTo,
                                          Integer selMonth, Integer selYear, String svScope) {
        if (String.isBlank(period)) period = 'today';
        gSvScope = String.isBlank(svScope) ? 'leadGen' : svScope;
        gIsToday = (period == 'today');
        DateTime[] w = resolveWindow(period, weekFrom, weekTo, selMonth, selYear);
        DateTime f = w[0], t = w[1];

        Result r = new Result();
        r.errors = new List<String>();
        r.period = period;
        r.fromIso = String.valueOfGmt(f);
        r.toIso   = String.valueOfGmt(t);

        try {
            gLeadIds = new Map<Id,Lead>([
                SELECT Id FROM Lead WHERE CreatedDate >= :f AND CreatedDate <= :t
 AND Owner.Name NOT IN :EXCLUDED_USERS LIMIT 50000
            ]).keySet();
        } catch (Exception e) { r.errors.add('leadScope: ' + e.getMessage()); gLeadIds = new Set<Id>(); }

        try { r.svByOwner        = getSVByOwner(f, t);          } catch (Exception e) { r.errors.add('svByOwner: ' + e.getMessage()); r.svByOwner = new List<SVPerfRow>(); }
        try { r.svByOwnerProject = getSVByOwnerProject(f, t);   } catch (Exception e) { r.errors.add('svByOwnerProject: ' + e.getMessage()); r.svByOwnerProject = new List<SVOwnerProjRow>(); }
        try { r.svDoneThisMonth  = getSVDoneCurrentMonth(f, t); } catch (Exception e) { r.errors.add('svDoneThisMonth: ' + e.getMessage()); r.svDoneThisMonth = new List<SVDoneRow>(); }
        try { r.svDoneOldMonth   = getSVDoneOldMonth(f, t);     } catch (Exception e) { r.errors.add('svDoneOldMonth: ' + e.getMessage()); r.svDoneOldMonth = new List<SVDoneRow>(); }
        try { r.svSplit          = getSVSplitSummary(f, t);     } catch (Exception e) { r.errors.add('svSplit: ' + e.getMessage()); r.svSplit = new SVSplitSummary(); }
        try { r.oppSVByOwner     = getOppSVByOwner(f, t);       } catch (Exception e) { r.errors.add('oppSVByOwner: ' + e.getMessage()); r.oppSVByOwner = new List<SVTypeRow>(); }
        try { r.oppByOwner       = getOppByOwner(f, t);         } catch (Exception e) { r.errors.add('oppByOwner: ' + e.getMessage()); r.oppByOwner = new List<OppOwnerRow>(); }

        return JSON.serialize(r);
    }

    /* ── Owner-wise SV performance (exact else-if bucketing: mutually exclusive) ── */
    private static List<SVPerfRow> getSVByOwner(DateTime f, DateTime t) {
        Map<String,SVPerfRow> m = new Map<String,SVPerfRow>();
        List<AggregateResult> ars;
        if (useActivityScope()) {
            ars = [ SELECT Owner.Name n, Status__c st, COUNT(Id) cnt FROM Site_Visit__c
                    WHERE Scheduled_Date_Time__c >= :f AND Scheduled_Date_Time__c <= :t
                    GROUP BY Owner.Name, Status__c ];
        } else {
            ars = [ SELECT Owner.Name n, Status__c st, COUNT(Id) cnt FROM Site_Visit__c
                    WHERE Lead__c IN :gLeadIds GROUP BY Owner.Name, Status__c ];
        }
        for (AggregateResult ar : ars) {
            String name = (String)ar.get('n'); if (name == null) name = 'Unassigned';
              if (EXCLUDED_USERS.contains(name)) continue;  
            String st   = (String)ar.get('st');
            Integer cnt = (Integer)ar.get('cnt');
            if (!m.containsKey(name)) { SVPerfRow r = new SVPerfRow(); r.name = name; m.put(name, r); }
            SVPerfRow r = m.get(name);
            r.total += cnt;
            String s = (st == null) ? '' : st.trim().toLowerCase();
            if      (s == 'completed')                     r.done        += cnt;
            else if (s == 'rescheduled')                   r.rescheduled += cnt;
            else if (s == 'cancelled' || s == 'canceled')  r.cancelled   += cnt;
            else if (s == 'not interested' || s == 'lost') r.lost        += cnt;
            else if (s == 'scheduled')                     r.scheduled   += cnt;
        }
        List<SVPerfRow> rows = new List<SVPerfRow>();
        for (SVPerfRow r : m.values()) { r.convPct = pct(r.done, r.total); rows.add(r); }
        return rows;
    }

    private static List<SVOwnerProjRow> getSVByOwnerProject(DateTime f, DateTime t) {
        Map<String,SVOwnerProjRow> m = new Map<String,SVOwnerProjRow>();
        List<AggregateResult> ars;
        if (useActivityScope()) {
            ars = [ SELECT Owner.Name o, Project__r.Name p, Status__c st, COUNT(Id) cnt FROM Site_Visit__c
                    WHERE Scheduled_Date_Time__c >= :f AND Scheduled_Date_Time__c <= :t
                    GROUP BY Owner.Name, Project__r.Name, Status__c ];
        } else {
            ars = [ SELECT Owner.Name o, Project__r.Name p, Status__c st, COUNT(Id) cnt FROM Site_Visit__c
                    WHERE Lead__c IN :gLeadIds GROUP BY Owner.Name, Project__r.Name, Status__c ];
        }
        for (AggregateResult ar : ars) {
            String owner = (String)ar.get('o'); if (owner == null) owner = 'Unassigned';
                if (EXCLUDED_USERS.contains(owner)) continue;     // 👈 ADD

            String proj  = (String)ar.get('p'); if (proj  == null) proj  = 'No project';
            String st    = (String)ar.get('st');
            Integer cnt  = (Integer)ar.get('cnt');
            String key = owner + '||' + proj;
            if (!m.containsKey(key)) { SVOwnerProjRow r = new SVOwnerProjRow(); r.owner = owner; r.project = proj; m.put(key, r); }
            SVOwnerProjRow r = m.get(key);
            r.total += cnt;
            String s = (st == null) ? '' : st.trim().toLowerCase();
            if      (s == 'completed')                     r.done        += cnt;
            else if (s == 'scheduled')                     r.scheduled   += cnt;
            else if (s == 'rescheduled')                   r.rescheduled += cnt;
            else if (s == 'cancelled' || s == 'canceled')  r.cancelled   += cnt;
            else if (s == 'not interested' || s == 'lost') r.lost        += cnt;
        }
        List<SVOwnerProjRow> rows = new List<SVOwnerProjRow>();
        for (SVOwnerProjRow r : m.values()) { r.convPct = pct(r.done, r.total); rows.add(r); }
        return rows;
    }

    /* ── SV Done current vs old month (scope-aware) ── */
    private static List<SVDoneRow> svDoneTodayByMonth(DateTime f, DateTime t, Boolean wantCurrentMonth) {
        Date monthStart = Date.today().toStartOfMonth();
        Map<String,Integer> byOwner = new Map<String,Integer>();
        try {
            for (Site_Visit__c sv : [
                SELECT Owner.Name, Lead__r.CreatedDate, Opportunity__r.Lead__r.CreatedDate,
                       CreatedDate, Credit_Role__c, Credit_To__r.Name
                FROM Site_Visit__c
                WHERE Status__c = 'Completed'
                AND Completed_Date_Time__c >= :f AND Completed_Date_Time__c <= :t
            ]) {
                DateTime created = (sv.Lead__r != null) ? sv.Lead__r.CreatedDate : null;
                if (created == null && sv.Opportunity__r != null && sv.Opportunity__r.Lead__r != null)
                    created = sv.Opportunity__r.Lead__r.CreatedDate;
                Boolean isCurrent = (created != null) && (created >= monthStart);
                if (isCurrent != wantCurrentMonth) continue;
                String name = SalesCreditService.achievementName(sv,
                    (sv.Owner != null && sv.Owner.Name != null) ? sv.Owner.Name : 'Unassigned', SalesCreditService.ROLE_SM);
                if (name == null || EXCLUDED_USERS.contains(name)) continue;
                byOwner.put(name, (byOwner.containsKey(name) ? byOwner.get(name) : 0) + 1);
            }
        } catch (Exception e) {}
        List<SVDoneRow> rows = new List<SVDoneRow>();
        for (String k : byOwner.keySet()) { SVDoneRow r = new SVDoneRow(); r.name = k; r.done = byOwner.get(k); rows.add(r); }
        sortDoneDesc(rows);
        return rows;
    }

    private static List<SVDoneRow> getSVDoneCurrentMonth(DateTime f, DateTime t) {
        if (useActivityScope()) return svDoneTodayByMonth(f, t, true);
        DateTime monthStart = DateTime.newInstance(Date.today().toStartOfMonth(), Time.newInstance(0,0,0,0));
        Set<Id> curIds = new Set<Id>();
        for (Lead l : [SELECT Id FROM Lead WHERE CreatedDate >= :monthStart LIMIT 5000]) curIds.add(l.Id);
        List<SVDoneRow> rows = new List<SVDoneRow>();
        if (!curIds.isEmpty()) {
            Map<String,Integer> byName = new Map<String,Integer>();
            for (Site_Visit__c sv : [
                SELECT Owner.Name, CreatedDate, Credit_Role__c, Credit_To__r.Name FROM Site_Visit__c
                WHERE Lead__c IN :gLeadIds AND Status__c = 'Completed' AND Lead__c IN :curIds
                LIMIT 50000
            ]) {
                // credit (plan 2.6): Sales Manager achievement after go-live, owner before
                String nm = SalesCreditService.achievementName(sv, sv.Owner != null ? sv.Owner.Name : null, SalesCreditService.ROLE_SM);
                if (nm == null || EXCLUDED_USERS.contains(nm)) continue;
                byName.put(nm, (byName.containsKey(nm) ? byName.get(nm) : 0) + 1);
            }
            for (String nm : byName.keySet()) { SVDoneRow r = new SVDoneRow(); r.name = nm; r.done = byName.get(nm); rows.add(r); }
            sortDoneDesc(rows);
        }
        return rows;
    }

    private static List<SVDoneRow> getSVDoneOldMonth(DateTime f, DateTime t) {
        if (useActivityScope()) return svDoneTodayByMonth(f, t, false);
        DateTime monthStart = DateTime.newInstance(Date.today().toStartOfMonth(), Time.newInstance(0,0,0,0));
        Set<Id> oldIds = new Set<Id>();
        for (Lead l : [SELECT Id FROM Lead WHERE CreatedDate < :monthStart LIMIT 5000]) oldIds.add(l.Id);
        List<SVDoneRow> rows = new List<SVDoneRow>();
        if (!oldIds.isEmpty()) {
            Map<String,Integer> byName = new Map<String,Integer>();
            for (Site_Visit__c sv : [
                SELECT Owner.Name, CreatedDate, Credit_Role__c, Credit_To__r.Name FROM Site_Visit__c
                WHERE Lead__c IN :gLeadIds AND Status__c = 'Completed' AND Lead__c IN :oldIds
                LIMIT 50000
            ]) {
                // credit (plan 2.6): Sales Manager achievement after go-live, owner before
                String nm = SalesCreditService.achievementName(sv, sv.Owner != null ? sv.Owner.Name : null, SalesCreditService.ROLE_SM);
                if (nm == null || EXCLUDED_USERS.contains(nm)) continue;
                byName.put(nm, (byName.containsKey(nm) ? byName.get(nm) : 0) + 1);
            }
            for (String nm : byName.keySet()) { SVDoneRow r = new SVDoneRow(); r.name = nm; r.done = byName.get(nm); rows.add(r); }
            sortDoneDesc(rows);
        }
        return rows;
    }

    private static void sortDoneDesc(List<SVDoneRow> rows) {
        for (Integer i=0;i<rows.size();i++)
            for (Integer j=i+1;j<rows.size();j++)
                if (rows[j].done > rows[i].done) { SVDoneRow tmp=rows[i]; rows[i]=rows[j]; rows[j]=tmp; }
    }

    /* ── Lead-vs-Opportunity split (First/Revisit from Visit_Type__c) ── */
    private static SVSplitSummary getSVSplitSummary(DateTime f, DateTime t) {
        SVSplitSummary s = new SVSplitSummary();
        try {
            for (Site_Visit__c sv : [
                SELECT Lead__c, Opportunity__c, Status__c, Visit_Type__c,
                       Scheduled_Date_Time__c, Completed_Date_Time__c
                FROM Site_Visit__c
                WHERE (Scheduled_Date_Time__c >= :f AND Scheduled_Date_Time__c <= :t)
                   OR (Completed_Date_Time__c >= :f AND Completed_Date_Time__c <= :t)
                LIMIT 50000
            ]) {
                Boolean sched = sv.Scheduled_Date_Time__c != null
                    && sv.Scheduled_Date_Time__c >= f && sv.Scheduled_Date_Time__c <= t;
                Boolean comp  = sv.Completed_Date_Time__c != null
                    && sv.Completed_Date_Time__c >= f && sv.Completed_Date_Time__c <= t
                    && sv.Status__c == 'Completed';
                String vt = sv.Visit_Type__c != null ? sv.Visit_Type__c.toLowerCase() : '';
                Boolean isFirst   = vt.contains('first');
                Boolean isRevisit = vt.contains('revisit') || vt.contains('re-visit') || vt.contains('repeat');
                if (sv.Opportunity__c != null) {
                    if (sched) s.oppScheduled++;
                    if (comp)  s.oppDone++;
                    if (isFirst)   s.oppFirst++;
                    if (isRevisit) s.oppRevisit++;
                    s.oppTotal++;
                } else if (sv.Lead__c != null) {
                    if (sched) s.leadScheduled++;
                    if (comp)  s.leadDone++;
                    if (isFirst)   s.leadFirst++;
                    if (isRevisit) s.leadRevisit++;
                    s.leadTotal++;
                }
            }
        } catch (Exception e) {}
        return s;
    }

    /* ── Opportunity SV owner-wise (overlapping if: rescheduled ALSO scheduled) ── */
    private static List<SVTypeRow> getOppSVByOwner(DateTime f, DateTime t) {
        Map<String,SVTypeRow> m = new Map<String,SVTypeRow>();
        try {
            for (Site_Visit__c sv : [
                SELECT Owner.Name, Status__c, Visit_Type__c, Scheduled_Date_Time__c, Completed_Date_Time__c
                FROM Site_Visit__c
                WHERE Opportunity__c != null
                AND ((Scheduled_Date_Time__c >= :f AND Scheduled_Date_Time__c <= :t)
                  OR (Completed_Date_Time__c >= :f AND Completed_Date_Time__c <= :t))
                LIMIT 50000
            ]) {
                String name = (sv.Owner != null && sv.Owner.Name != null) ? sv.Owner.Name : 'Unassigned';
                 if (EXCLUDED_USERS.contains(name)) continue; 
                if (!m.containsKey(name)) { SVTypeRow r = new SVTypeRow(); r.name = name; m.put(name, r); }
                SVTypeRow r = m.get(name);
                if (sv.Scheduled_Date_Time__c != null
                    && sv.Scheduled_Date_Time__c >= f && sv.Scheduled_Date_Time__c <= t) r.scheduled++;
                if (sv.Completed_Date_Time__c != null
                    && sv.Completed_Date_Time__c >= f && sv.Completed_Date_Time__c <= t
                    && sv.Status__c == 'Completed') r.done++;
                String st = sv.Status__c != null ? sv.Status__c.trim().toLowerCase() : '';
                Boolean schedInWin = sv.Scheduled_Date_Time__c != null
                    && sv.Scheduled_Date_Time__c >= f && sv.Scheduled_Date_Time__c <= t;
                if (schedInWin && st == 'rescheduled')                      r.rescheduled++;
                if (schedInWin && (st == 'lost' || st == 'not interested')) r.lost++;
                String vt = sv.Visit_Type__c != null ? sv.Visit_Type__c.toLowerCase() : '';
                if (vt.contains('first')) r.first++;
                else if (vt.contains('revisit') || vt.contains('re-visit') || vt.contains('repeat')) r.revisit++;
                r.total++;
            }
        } catch (Exception e) {}
        List<SVTypeRow> rows = m.values();
for (SVTypeRow r : rows) r.convPct = pct(r.done, r.total);
        for (Integer i=0;i<rows.size();i++)
            for (Integer j=i+1;j<rows.size();j++)
                if (rows[j].done > rows[i].done) { SVTypeRow tmp=rows[i]; rows[i]=rows[j]; rows[j]=tmp; }
        return rows;
    }

    /* ── Opportunities by owner — ratings + stages (created in period) ── */
    private static List<OppOwnerRow> getOppByOwner(DateTime f, DateTime t) {
        Map<String,OppOwnerRow>          m  = new Map<String,OppOwnerRow>();
        Map<String,Map<String,Integer>>  sg = new Map<String,Map<String,Integer>>();

        Map<String, Schema.SObjectField> oFlds = Schema.SObjectType.Opportunity.fields.getMap();
        String rf = oFlds.containsKey('rating__c') ? 'Rating__c' : (oFlds.containsKey('rating') ? 'Rating' : null);
        String ratingSel = rf != null ? (', ' + rf) : '';
        String q = 'SELECT Owner.Name, StageName' + ratingSel
                 + ' FROM Opportunity WHERE CreatedDate >= :f AND CreatedDate <= :t LIMIT 20000';

        for (SObject so : Database.query(q)) {
            SObject ow = so.getSObject('Owner');
            String name = (ow != null && ow.get('Name') != null) ? (String) ow.get('Name') : 'Unassigned';
                if (EXCLUDED_USERS.contains(name)) continue;     // 👈 ADD

            if (!m.containsKey(name)) { OppOwnerRow r = new OppOwnerRow(); r.name = name; m.put(name, r); sg.put(name, new Map<String,Integer>()); }
            OppOwnerRow r = m.get(name);
                r.total++;   // ← IDHA ADD PANNU, IDHU THAAN MISSING

            // Rating-based — 5 buckets, sum always = total
String ru = (rf != null && so.get(rf) != null) ? String.valueOf(so.get(rf)).toUpperCase() : '';
if      (ru.contains('HOT'))  r.hot++;
else if (ru.contains('WARM')) r.warm++;
else if (ru.contains('COLD')) r.cold++;
else if (ru.contains('LOST')) r.ratingLost++;
else                          r.ratingOpen++;   // covers "Open" + blank rating

// Stage chips (unchanged) — for the "By Stage" column
String stg = (String) so.get('StageName');
String key = String.isBlank(stg) ? '(no stage)' : stg;
Map<String,Integer> sm = sg.get(name);
sm.put(key, (sm.containsKey(key) ? sm.get(key) : 0) + 1);

// Won — StageName based, separate info column only
String sl = key.toLowerCase();
if (sl.contains('won')) r.won++;
        }
        List<OppOwnerRow> rows = new List<OppOwnerRow>();
        for (OppOwnerRow r : m.values()) {
            r.stages = new List<StageCount>();
            Map<String,Integer> sm = sg.get(r.name);
            for (String k : sm.keySet()) { StageCount sc = new StageCount(); sc.label = k; sc.count = sm.get(k); r.stages.add(sc); }
            rows.add(r);
        }
        for (Integer i=0;i<rows.size();i++)
            for (Integer j=i+1;j<rows.size();j++)
                if (rows[j].total > rows[i].total) { OppOwnerRow tmp=rows[i]; rows[i]=rows[j]; rows[j]=tmp; }
        return rows;
    }

    /* ── DTOs ── */
    public class Result {
        @AuraEnabled public String period, fromIso, toIso;
        @AuraEnabled public List<SVPerfRow>      svByOwner        = new List<SVPerfRow>();
        @AuraEnabled public List<SVOwnerProjRow> svByOwnerProject = new List<SVOwnerProjRow>();
        @AuraEnabled public List<SVDoneRow>      svDoneThisMonth  = new List<SVDoneRow>();
        @AuraEnabled public List<SVDoneRow>      svDoneOldMonth   = new List<SVDoneRow>();
        @AuraEnabled public SVSplitSummary       svSplit;
        @AuraEnabled public List<SVTypeRow>      oppSVByOwner     = new List<SVTypeRow>();
        @AuraEnabled public List<OppOwnerRow>    oppByOwner       = new List<OppOwnerRow>();
        @AuraEnabled public List<String>         errors;
    }
    public class SVPerfRow {
        @AuraEnabled public String  name;
        @AuraEnabled public Integer scheduled = 0, done = 0, cancelled = 0, rescheduled = 0, lost = 0, total = 0, convPct = 0;
    }
    public class SVOwnerProjRow {
        @AuraEnabled public String  owner, project;
        @AuraEnabled public Integer scheduled = 0, done = 0, cancelled = 0, rescheduled = 0, lost = 0, total = 0, convPct = 0;
    }
    public class SVDoneRow { @AuraEnabled public String name; @AuraEnabled public Integer done = 0, scheduled = 0; }
    public class SVTypeRow {
        @AuraEnabled public String  name;
        @AuraEnabled public Integer scheduled = 0, done = 0, first = 0, revisit = 0, rescheduled = 0, lost = 0, total = 0, convPct = 0;
    }
    public class SVSplitSummary {
        @AuraEnabled public Integer oppScheduled = 0, oppDone = 0, oppFirst = 0, oppRevisit = 0, oppTotal = 0,
                       leadScheduled = 0, leadDone = 0, leadFirst = 0, leadRevisit = 0, leadTotal = 0;
    }
public class OppOwnerRow {
    @AuraEnabled public String  name;
    @AuraEnabled public Integer total = 0, hot = 0, warm = 0, cold = 0, ratingOpen = 0, ratingLost = 0, won = 0;
    @AuraEnabled public List<StageCount> stages;
}
    public class StageCount { @AuraEnabled public String label; @AuraEnabled public Integer count = 0; }
}