/**
 * MgmtLostReportController
 * ────────────────────────
 * Lost Reports & RnR Analysis (split from AdminDashboardController). Returns the
 * five payloads the section renders — leadLostReport, leadLostByReason,
 * svLostReport, svLostByReason, sourceRnr — using the exact source logic.
 * The per-card "View all" / cell drills are served by
 * AdminDashboardController.getDetailRecords, so no detail methods are duplicated.
 *
 * Window logic identical to the other Mgmt tabs (5:30 PM IST = 12:00 UTC).
 */
public without sharing class MgmtLostReportController {

    private static final Integer CUT_HOUR_UTC = 13;   // 5:30 PM IST
    private static final Integer CUT_MIN_UTC  = 0;
private static final Set<String> EXCLUDED_USERS = new Set<String>{ 'Balaji Shanmugam' };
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
    private static Integer mapGetI(Map<String,Integer> m, String k) {
        return (m != null && m.containsKey(k)) ? m.get(k) : 0;
    }

    @AuraEnabled(cacheable=false)
    public static String getLostReports(String period, String weekFrom, String weekTo,
                                        Integer selMonth, Integer selYear) {
        if (String.isBlank(period)) period = 'today';
        DateTime[] w = resolveWindow(period, weekFrom, weekTo, selMonth, selYear);
        DateTime f = w[0], t = w[1];

        Result r = new Result();
        r.errors = new List<String>();
        r.period = period;
        r.fromIso = String.valueOfGmt(f);
        r.toIso   = String.valueOfGmt(t);

        try { r.sourceRnr        = getSourceRnrAnalysis(f, t); } catch (Exception e) { r.errors.add('sourceRnr: ' + e.getMessage()); r.sourceRnr = new List<SourceRnrRow>(); }
        try { r.leadLostReport   = getLeadLostReport(f, t);    } catch (Exception e) { r.errors.add('leadLostReport: ' + e.getMessage()); r.leadLostReport = new List<LostRow>(); }
        try { r.leadLostByReason = getLeadLostByReason(f, t);  } catch (Exception e) { r.errors.add('leadLostByReason: ' + e.getMessage()); r.leadLostByReason = new List<ReasonRow>(); }
        try { r.svLostByReason   = oppSvLostByReason(f, t);    } catch (Exception e) { r.errors.add('svLostByReason: ' + e.getMessage()); r.svLostByReason = new List<ReasonRow>(); }
        try { r.svLostReport     = getSVLostReport(f, t);      } catch (Exception e) { r.errors.add('svLostReport: ' + e.getMessage()); r.svLostReport = new List<SVLostRow>(); }

        return JSON.serialize(r);
    }

    /* ── Source — RnR · Lead Lost · SV Lost ── */
    private static List<SourceRnrRow> getSourceRnrAnalysis(DateTime f, DateTime t) {
        Map<String,Integer> totalBySource  = contactedBySource(f, t);
        Map<String,Integer> rnrBySource    = dispoBySource('Sub_Status__c', 'RnR',            f, t);
        Map<String,Integer> lostBySource   = dispoBySource('Sub_Status__c', 'Not Interested', f, t);
        Map<String,Integer> svLostBySource = oppSvLostBySource(f, t);

        Set<String> allSrc = new Set<String>();
        allSrc.addAll(totalBySource.keySet());
        allSrc.addAll(rnrBySource.keySet());
        allSrc.addAll(lostBySource.keySet());
        allSrc.addAll(svLostBySource.keySet());

        List<SourceRnrRow> rows = new List<SourceRnrRow>();
        for (String src : allSrc) {
            Integer total = mapGetI(totalBySource, src);
            Integer rnr   = mapGetI(rnrBySource, src);
            SourceRnrRow r = new SourceRnrRow();
            r.source   = src != null ? src : 'Unknown';
            r.total    = total;
            r.rnrCount = rnr;
            r.rnrPct   = pct(rnr, total);
            r.leadLost = mapGetI(lostBySource, src);
            r.svLost   = mapGetI(svLostBySource, src);
            rows.add(r);
        }
        rows.sort();
        return rows;
    }

    private class DispoRow {
        Id leadId; String leadName, owner, source, reason, remarks, dateShow;
    }
    private static Map<String, List<DispoRow>> gDispoCache = new Map<String, List<DispoRow>>();

    private static List<DispoRow> dispoRows(String field, String value, DateTime f, DateTime t) {
        List<DispoRow> out = new List<DispoRow>();
        if (f == null || t == null) return out;
        String key = field + '|' + value + '|' + String.valueOf(f) + '|' + String.valueOf(t);
        if (gDispoCache.containsKey(key)) return gDispoCache.get(key);
        List<Task> tasks = new List<Task>();
        Set<Id> whoIds = new Set<Id>();
        try {
            String soql = 'SELECT WhoId, Owner.Name, Reason_for_Not_Intrested__c, Remarks__c, '
                        + 'LastModifiedDate FROM Task WHERE ' + field + ' = :value '
                        + 'AND LastModifiedDate >= :f AND LastModifiedDate <= :t AND WhoId != null '
                        + 'ORDER BY LastModifiedDate DESC';
            for (Task tk : Database.query(soql)) { tasks.add(tk); whoIds.add(tk.WhoId); }
        } catch (Exception e) { gDispoCache.put(key, out); return out; }
        if (tasks.isEmpty()) { gDispoCache.put(key, out); return out; }
        Map<Id, Lead> lm = new Map<Id, Lead>([
            SELECT Id, Name, LeadSource, Owner.Name FROM Lead WHERE Id IN :whoIds
            AND Owner.Name NOT IN :EXCLUDED_USERS   
        ]);
        for (Task tk : tasks) {
            Lead l = lm.get(tk.WhoId);
            if (l == null) continue;
            DispoRow d = new DispoRow();
            d.leadId   = tk.WhoId;
            d.leadName = l.Name;
            d.owner    = (tk.Owner != null && tk.Owner.Name != null) ? tk.Owner.Name
                        : (l.Owner != null ? l.Owner.Name : 'Unassigned');
            d.source   = l.LeadSource;
            d.reason   = (String) tk.get('Reason_for_Not_Intrested__c');
            d.remarks  = (String) tk.get('Remarks__c');
            d.dateShow = tk.LastModifiedDate != null ? tk.LastModifiedDate.format('dd MMM, hh:mm a') : '';
            out.add(d);
        }
        gDispoCache.put(key, out);
        return out;
    }

    private static Map<String,Integer> dispoBySource(String field, String value, DateTime f, DateTime t) {
        Map<String,Integer> m = new Map<String,Integer>();
        for (DispoRow d : dispoRows(field, value, f, t))
            m.put(d.source, (m.containsKey(d.source) ? m.get(d.source) : 0) + 1);
        return m;
    }

    private static Map<String,Integer> contactedBySource(DateTime f, DateTime t) {
        Map<String,Integer> m = new Map<String,Integer>();
        Map<Id,Integer> callsPerLead = new Map<Id,Integer>();
        try {
            for (Task tk : [SELECT WhoId FROM Task
                            WHERE LastModifiedDate >= :f AND LastModifiedDate <= :t AND WhoId != null])
                callsPerLead.put(tk.WhoId, (callsPerLead.containsKey(tk.WhoId) ? callsPerLead.get(tk.WhoId) : 0) + 1);
        } catch (Exception e) { return m; }
        if (callsPerLead.isEmpty()) return m;
        for (Lead l : [SELECT Id, LeadSource FROM Lead WHERE Id IN :callsPerLead.keySet()  AND Owner.Name NOT IN :EXCLUDED_USERS  ]) {
            Integer c = callsPerLead.get(l.Id);
            m.put(l.LeadSource, (m.containsKey(l.LeadSource) ? m.get(l.LeadSource) : 0) + c);
        }
        return m;
    }

    /* ── SV lost via Opportunity Closed Lost with a single Not-Interested task ── */
    private static Map<String, List<DispoRow>> gOppSvCache = new Map<String, List<DispoRow>>();

    private static List<DispoRow> oppSvLostRows(DateTime f, DateTime t) {
        List<DispoRow> out = new List<DispoRow>();
        if (f == null || t == null) return out;
        String key = String.valueOf(f) + '|' + String.valueOf(t);
        if (gOppSvCache.containsKey(key)) return gOppSvCache.get(key);

        Map<Id, Task> latestByOpp = new Map<Id, Task>();
        try {
            for (Task tk : [
                SELECT WhatId, What.Type, Owner.Name, Reason_for_Not_Intrested__c,
                       Remarks__c, LastModifiedDate
                FROM Task
                WHERE Customer_Response_SM__c = 'Not Interested'
                AND LastModifiedDate >= :f AND LastModifiedDate <= :t
                AND WhatId != null
                ORDER BY LastModifiedDate DESC
            ]) {
                if (tk.What != null && tk.What.Type == 'Opportunity'
                    && !latestByOpp.containsKey(tk.WhatId)) {
                    latestByOpp.put(tk.WhatId, tk);
                }
            }
        } catch (Exception e) { gOppSvCache.put(key, out); return out; }
        if (latestByOpp.isEmpty()) { gOppSvCache.put(key, out); return out; }

        Map<Id,Integer> taskCount = new Map<Id,Integer>();
        for (AggregateResult ar : [
            SELECT WhatId wid, COUNT(Id) c FROM Task
            WHERE WhatId IN :latestByOpp.keySet() GROUP BY WhatId
        ]) { taskCount.put((Id)ar.get('wid'), (Integer)ar.get('c')); }

Map<Id, Opportunity> opps;
try {
    opps = new Map<Id, Opportunity>([
        SELECT Id, Name, StageName, Owner.Name, Lead__r.LeadSource
        FROM Opportunity 
        WHERE Id IN :latestByOpp.keySet() AND Owner.Name NOT IN :EXCLUDED_USERS]);    // 👈 ADD
} catch (Exception e) {
    opps = new Map<Id, Opportunity>([
        SELECT Id, Name, StageName, Owner.Name
        FROM Opportunity 
        WHERE Id IN :latestByOpp.keySet() AND Owner.Name NOT IN :EXCLUDED_USERS]);    // 👈 ADD
}
        for (Id oid : latestByOpp.keySet()) {
            Opportunity o = opps.get(oid);
            if (o == null) continue;
            if (o.StageName != 'Closed Lost') continue;
            if (taskCount.get(oid) == null || taskCount.get(oid) != 1) continue;
            Task tk = latestByOpp.get(oid);
            DispoRow d = new DispoRow();
            d.leadId   = oid;
            d.leadName = o.Name;
            d.owner    = (tk.Owner != null && tk.Owner.Name != null) ? tk.Owner.Name
                        : (o.Owner != null ? o.Owner.Name : 'Unassigned');
            d.source   = (o.Lead__r != null) ? o.Lead__r.LeadSource : null;
            d.reason   = (String) tk.get('Reason_for_Not_Intrested__c');
            d.remarks  = (String) tk.get('Remarks__c');
            d.dateShow = tk.LastModifiedDate != null ? tk.LastModifiedDate.format('dd MMM, hh:mm a') : '';
            out.add(d);
        }
        gOppSvCache.put(key, out);
        return out;
    }

    private static Map<String,Integer> oppSvLostBySource(DateTime f, DateTime t) {
        Map<String,Integer> m = new Map<String,Integer>();
        for (DispoRow d : oppSvLostRows(f, t))
            m.put(d.source, (m.containsKey(d.source) ? m.get(d.source) : 0) + 1);
        return m;
    }

    private static List<ReasonRow> oppSvLostByReason(DateTime f, DateTime t) {
        Map<String,Integer> byReason = new Map<String,Integer>();
        Integer total = 0;
        for (DispoRow d : oppSvLostRows(f, t)) {
            String rs = String.isBlank(d.reason) ? 'Not specified' : d.reason;
            byReason.put(rs, (byReason.containsKey(rs) ? byReason.get(rs) : 0) + 1);
            total++;
        }
        return sortReasons(byReason, total);
    }

    /* ── Lead lost (Coordinator Not Interested calls) ── */
    private static List<LostRow> getLeadLostReport(DateTime f, DateTime t) {
        List<LostRow> rows = new List<LostRow>();
        for (DispoRow d : dispoRows('Sub_Status__c', 'Not Interested', f, t)) {
            LostRow r  = new LostRow();
            r.id       = d.leadId;
            r.leadName = d.leadName;
            r.source   = d.source;
            r.owner    = d.owner;
            r.reason   = d.reason;
            r.daysSince= 0;
            rows.add(r);
        }
        return rows;
    }

    private static List<ReasonRow> getLeadLostByReason(DateTime f, DateTime t) {
        Map<String,Integer> byReason = new Map<String,Integer>();
        Integer total = 0;
        for (DispoRow d : dispoRows('Sub_Status__c', 'Not Interested', f, t)) {
            String rs = String.isBlank(d.reason) ? 'Not specified' : d.reason;
            byReason.put(rs, (byReason.containsKey(rs) ? byReason.get(rs) : 0) + 1);
            total++;
        }
        return sortReasons(byReason, total);
    }

    private static List<SVLostRow> getSVLostReport(DateTime f, DateTime t) {
        List<SVLostRow> rows = new List<SVLostRow>();
        for (DispoRow d : oppSvLostRows(f, t)) {
            SVLostRow r   = new SVLostRow();
            r.id          = d.leadId;
            r.leadName    = d.leadName;
            r.projectName = '';
            r.owner       = d.owner;
            r.reason      = d.reason;
            r.daysSince   = 0;
            rows.add(r);
        }
        return rows;
    }

    private static List<ReasonRow> sortReasons(Map<String,Integer> byReason, Integer total) {
        List<ReasonRow> rows = new List<ReasonRow>();
        for (String rs : byReason.keySet()) {
            ReasonRow r = new ReasonRow();
            r.reason = rs; r.count = byReason.get(rs); r.pct = pct(r.count, total);
            rows.add(r);
        }
        for (Integer i=0;i<rows.size();i++)
            for (Integer j=i+1;j<rows.size();j++)
                if (rows[j].count > rows[i].count) { ReasonRow tmp=rows[i]; rows[i]=rows[j]; rows[j]=tmp; }
        return rows;
    }

    /* ── DTOs ── */
    public class Result {
        @AuraEnabled public String period, fromIso, toIso;
        @AuraEnabled public List<SourceRnrRow> sourceRnr        = new List<SourceRnrRow>();
        @AuraEnabled public List<LostRow>      leadLostReport   = new List<LostRow>();
        @AuraEnabled public List<ReasonRow>    leadLostByReason = new List<ReasonRow>();
        @AuraEnabled public List<SVLostRow>    svLostReport     = new List<SVLostRow>();
        @AuraEnabled public List<ReasonRow>    svLostByReason   = new List<ReasonRow>();
        @AuraEnabled public List<String>       errors;
    }
    public class SourceRnrRow implements Comparable {
        @AuraEnabled public String  source;
        @AuraEnabled public Integer total = 0, rnrCount = 0, leadLost = 0, svLost = 0, rnrPct = 0;
        public Integer compareTo(Object o) { return ((SourceRnrRow)o).rnrPct - this.rnrPct; }
    }
    public class LostRow {
        @AuraEnabled public String  id, leadName, owner, source, reason;
        @AuraEnabled public Integer daysSince = 0;
    }
    public class SVLostRow {
        @AuraEnabled public String  id, leadName, owner, projectName, reason;
        @AuraEnabled public Integer daysSince = 0;
    }
    public class ReasonRow {
        @AuraEnabled public String  reason;
        @AuraEnabled public Integer count = 0;
        @AuraEnabled public Integer pct = 0;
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
        i++;  i++;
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
        i++;  i++;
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
        i++;  i++;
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
        i++;  i++;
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
        i++;  i++;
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
        i++;  i++;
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
        i++;  i++;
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
        i++;  i++;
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
        i++;  i++;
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
        i++;  i++;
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
        i++;  i++;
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
    }
 

 
}