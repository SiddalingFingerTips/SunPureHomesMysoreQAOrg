/**
 * MgmtSourceMatrixController
 * ──────────────────────────
 * Source-Wise Performance — Project wise (split from AdminDashboardController).
 * Mirrors AdminDashboardController.getProjectSourceMatrix / _psm* helpers exactly:
 *   • Walk-in / Calls fan out by Lead_Sub_Source__c → "SubSource (Source)"
 *   • 4 passes — leads, latest-task disposition, site visits, sales
 *   • per-project rows + running grand totals, projects sorted by lead volume
 * Window logic identical to the other Mgmt tabs (5:30 PM IST = 12:00 UTC).
 */
public without sharing class MgmtSourceMatrixController {

    private static final Integer CUT_HOUR_UTC = 13;   // 5:30 PM IST
    private static final Integer CUT_MIN_UTC  = 0;
private static final Set<String> EXCLUDED_USERS = new Set<String>{ 'Balaji Shanmugam' };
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
        } else {                                // 'today'
            if (nowDT < todayCut) { f = cutoff(todayGmt.addDays(-1)); t = todayCut; }
            else                  { f = todayCut;                     t = cutoff(todayGmt.addDays(1)); }
        }
        return new DateTime[]{ f, t };
    }

// 00:00 IST for a given calendar date (IST = UTC + 5:30)
private static DateTime istMidnight(Date d) {
    return DateTime.newInstanceGmt(d.addDays(-1), Time.newInstance(18, 30, 0, 0));
}

    private static Integer pct(Integer num, Integer den) {
        if (den == null || den == 0 || num == null) return 0;
        return Math.round(Decimal.valueOf(num) / den * 100);
    }

    @AuraEnabled(cacheable=false)
    public static String getSourceMatrix(String period, String weekFrom, String weekTo,
                                         Integer selMonth, Integer selYear) {
        if (String.isBlank(period)) period = 'today';
        DateTime[] w = resolveWindow(period, weekFrom, weekTo, selMonth, selYear);
        DateTime f = w[0], t = w[1];

        Result r = new Result();
        r.errors     = new List<String>();
        r.period     = period;
        r.windowFrom = f.format('dd MMM yyyy, hh:mm a', 'Asia/Kolkata');
        r.windowTo   = t.format('dd MMM yyyy, hh:mm a', 'Asia/Kolkata');

        try {
            buildMatrix(r, f, t);
        } catch (Exception e) {
            r.errors.add('projectSourceMatrix: ' + e.getMessage());
        }
        return JSON.serialize(r);
    }

    /* ═══════════════════════════════════════════════════════════════════════
       Matrix build — mirrors AdminDashboardController.getProjectSourceMatrix
       ═══════════════════════════════════════════════════════════════════════ */
    private static void buildMatrix(Result out, DateTime f, DateTime t) {

        Map<Id,Id>             leadProj = new Map<Id,Id>();
        Map<Id,String>         leadSrc  = new Map<Id,String>();
        Set<Id>                projIds  = new Set<Id>();
        Set<String>            srcSet   = new Set<String>();
        Map<String,MatrixCell> cell     = new Map<String,MatrixCell>();   // pid||source -> cell

        // 1. Leads created in the window that carry a project.
        //    Walkin / Calls fan out by Lead_Sub_Source__c → "SubSource (Source)";
        //    blank sub-source → "Others (Source)". Other sources stay as-is.
        Set<String> fanOut = new Set<String>{ 'walkin', 'calls' };
        for (Lead l : [
            SELECT Id, Project__c, LeadSource, Lead_Sub_Source__c, Customer_Response__c, Status FROM Lead
WHERE CreatedDate >= :f AND CreatedDate <= :t
                AND Owner.Name NOT IN :EXCLUDED_USERS    

            LIMIT 50000
        ]) {
            String ls  = String.isBlank(l.LeadSource) ? 'Unknown' : l.LeadSource;
            String src = ls;
            if (fanOut.contains(ls.toLowerCase())) {
                String sub = String.isBlank(l.Lead_Sub_Source__c) ? 'Others' : l.Lead_Sub_Source__c;
                src = sub + ' (' + ls + ')';
            }
            leadProj.put(l.Id, l.Project__c);
            leadSrc.put(l.Id, src);
            srcSet.add(src);
   String pidKey;
            if (l.Project__c != null) {
                projIds.add(l.Project__c);
                pidKey = l.Project__c;
            } else {
                pidKey = 'NO_PROJECT';
            }
            MatrixCell a = psmCell(cell, pidKey, src);
            a.leads++;

                      String resp = l.Customer_Response__c;
            if      (resp == 'Follow-Up')      a.followUp++;
            else if (resp == 'RnR')            a.rnr++;
            else if (resp == 'Interested In Site Visit')  a.interestedSV++;

            else if (resp == 'Poor')           a.poor++;

            if (l.Status == 'Not Interested' || l.Status == 'Not interested') a.notInterested++;
        }
        if (leadProj.isEmpty()) return;   // genuinely no project-tagged leads in window

        // 2. Latest call-task disposition per lead
      /*  try {
            Map<Id,String> latestSub = new Map<Id,String>();
            for (Task tk : [
                SELECT WhoId, Sub_Status__c FROM Task
                WHERE WhoId IN :leadProj.keySet() AND WhoId != null
                ORDER BY CreatedDate DESC, Id DESC
                LIMIT 50000
            ]) {
                if (!latestSub.containsKey(tk.WhoId)) latestSub.put(tk.WhoId, tk.Sub_Status__c);
            }
            for (Id lid : latestSub.keySet()) {
                MatrixCell a = psmCell(cell, leadProj.get(lid), leadSrc.get(lid));
                String sub = latestSub.get(lid);
                if      (sub == 'Follow-Up')      a.followUp++;
                else if (sub == 'RnR')            a.rnr++;
                else if (sub == 'Not Interested') a.notInterested++;
                else if (sub == 'Poor')           a.poor++;
            }
        } catch (Exception e) { /* tasks unavailable — leave dispo counts at 0 }*/ 

        // 3. Site visits for those leads (scheduled / completed inside the window)
              // 3. Site visits for those leads (Status only — mirrors MgmtLeadSectionController's logic)
        try {
            for (Site_Visit__c sv : [
                SELECT Lead__c, Status__c
                FROM Site_Visit__c WHERE Lead__c IN :leadProj.keySet() LIMIT 50000
            ]) {
                if (sv.Lead__c == null || !leadProj.containsKey(sv.Lead__c)) continue;
                Id pidRaw = leadProj.get(sv.Lead__c);
                String pidKey2 = (pidRaw != null) ? pidRaw : 'NO_PROJECT';
                MatrixCell a = psmCell(cell, pidKey2, leadSrc.get(sv.Lead__c));
                if (sv.Status__c == 'Scheduled' || sv.Status__c == 'Rescheduled') a.svScheduled++;
                if (sv.Status__c == 'Completed') a.svDone++;
            }
        } catch (Exception e) { /* SV unavailable — leave SV counts at 0 */ }

        // 4. Sales (bookings) via Opportunity → Lead
        try {
            for (Booking__c b : [
                SELECT Opportunity__r.Lead__c FROM Booking__c
                WHERE Opportunity__r.Lead__c IN :leadProj.keySet() LIMIT 50000
            ]) {
                Id lid = b.Opportunity__r != null ? b.Opportunity__r.Lead__c : null;
                if (lid == null || !leadProj.containsKey(lid)) continue;
Id pidRaw2 = leadProj.get(lid);
String pidKey3 = (pidRaw2 != null) ? pidRaw2 : 'NO_PROJECT';
psmCell(cell, pidKey3, leadSrc.get(lid)).sale++;            }
        } catch (Exception e) { /* booking relationship unavailable — leave sale at 0 */ }

        // 5. Project names + stable source ordering
        Map<Id,String> projName = new Map<Id,String>();
        try {
            for (Project__c p : [SELECT Id, Name FROM Project__c WHERE Id IN :projIds])
                projName.put(p.Id, p.Name);
        } catch (Exception e) {}
        List<String> sources = new List<String>(srcSet);
        sources.sort();
        out.sources = sources;

        // 6. Per-project rows + running grand totals
        Map<String,MatrixCell> grandSrc = new Map<String,MatrixCell>();
        for (String s : sources) { MatrixCell c = new MatrixCell(); c.source = s; grandSrc.put(s, c); }
        MatrixCell grandTot = new MatrixCell(); grandTot.source = 'Total';

        for (Id pid : projIds) {
            ProjectMatrixRow pr = new ProjectMatrixRow();
            pr.projectName = projName.containsKey(pid) ? projName.get(pid) : String.valueOf(pid);
            pr.sources = new List<MatrixCell>();
            MatrixCell ptot = new MatrixCell(); ptot.source = 'Total';
            for (String src : sources) {
                MatrixCell a = cell.containsKey(pid + '||' + src) ? cell.get(pid + '||' + src) : new MatrixCell();
                if (a.source == null) a.source = src;
                psmFinal(a);
                pr.sources.add(a);
                psmAdd(ptot, a);
                psmAdd(grandSrc.get(src), a);
            }
            psmFinal(ptot);
            pr.total = ptot;
            psmAdd(grandTot, ptot);
            out.projects.add(pr);
        }
        
        Boolean hasNoProj = false;
        for (String src : sources) if (cell.containsKey('NO_PROJECT||' + src)) hasNoProj = true;

        if (hasNoProj) {
            MatrixCell nptot = new MatrixCell(); nptot.source = 'Total';
            List<MatrixCell> npSources = new List<MatrixCell>();
            for (String src : sources) {
                MatrixCell a = cell.containsKey('NO_PROJECT||' + src) ? cell.get('NO_PROJECT||' + src) : new MatrixCell();
                if (a.source == null) a.source = src;
                psmFinal(a);
                npSources.add(a);
                psmAdd(nptot, a);
                psmAdd(grandSrc.get(src), a);
            }
            psmFinal(nptot);
            psmAdd(grandTot, nptot);

            // merge into an existing project row literally named "No Project" (a real
            // Project__c record with that name) if one exists — else add its own row
            ProjectMatrixRow target = null;
            for (ProjectMatrixRow existing : out.projects) {
                if (existing.projectName != null
                    && existing.projectName.trim().equalsIgnoreCase('No Project')) {
                    target = existing;
                    break;
                }
            }
            if (target != null) {
                for (Integer si = 0; si < sources.size(); si++) {
                    psmAdd(target.sources[si], npSources[si]);
                    psmFinal(target.sources[si]);
                }
                psmAdd(target.total, nptot);
                psmFinal(target.total);
            } else {
                ProjectMatrixRow noProjRow = new ProjectMatrixRow();
                noProjRow.projectName = 'No Project';
                noProjRow.sources = npSources;
                noProjRow.total = nptot;
                out.projects.add(noProjRow);
            }
        }

        // sort projects by lead volume (desc)
        List<ProjectMatrixRow> rs = out.projects;
        for (Integer i = 0; i < rs.size(); i++)
            for (Integer j = i + 1; j < rs.size(); j++)
                if (rs[j].total.leads > rs[i].total.leads) { ProjectMatrixRow tmp = rs[i]; rs[i] = rs[j]; rs[j] = tmp; }

        // 7. Grand row
        ProjectMatrixRow grandRow = new ProjectMatrixRow();
        grandRow.projectName = 'All Projects';
        grandRow.sources = new List<MatrixCell>();
        for (String s : sources) { MatrixCell c = grandSrc.get(s); psmFinal(c); grandRow.sources.add(c); }
        psmFinal(grandTot);
        grandRow.total = grandTot;
        out.grand = grandRow;
    }

    private static MatrixCell psmCell(Map<String,MatrixCell> m, String pid, String src) {
        String k = pid + '||' + src;
        if (!m.containsKey(k)) { MatrixCell c = new MatrixCell(); c.source = src; m.put(k, c); }
        return m.get(k);
    }
    private static void psmAdd(MatrixCell d, MatrixCell s) {
        d.leads += s.leads; d.followUp += s.followUp; d.rnr += s.rnr;
            d.interestedSV += s.interestedSV;

        d.svScheduled += s.svScheduled; d.svDone += s.svDone;
        d.notInterested += s.notInterested; d.poor += s.poor; d.sale += s.sale;
    }
  private static void psmFinal(MatrixCell c) {
        c.leadToSvPct      = pct(c.svDone, c.leads);
        c.svToSalePct      = pct(c.sale,   c.svDone);
        c.leadToBookingPct = pct(c.sale,   c.leads);
    }

    /* ── DTOs ──────────────────────────────────────────────────────────── */

    public class Result {
        @AuraEnabled public String  period;
        @AuraEnabled public String  windowFrom;
        @AuraEnabled public String  windowTo;
        @AuraEnabled public List<String>           sources  = new List<String>();
        @AuraEnabled public List<ProjectMatrixRow> projects = new List<ProjectMatrixRow>();
        @AuraEnabled public ProjectMatrixRow       grand;
        @AuraEnabled public List<String> errors;
    }

   public class MatrixCell {
    @AuraEnabled public String  source;
    @AuraEnabled public Integer leads = 0, followUp = 0, rnr = 0, interestedSV = 0, svScheduled = 0,
                                svDone = 0, notInterested = 0, poor = 0, sale = 0,
                                leadToSvPct = 0, svToSalePct = 0, leadToBookingPct = 0;
}
    public class ProjectMatrixRow {
        @AuraEnabled public String           projectName;
        @AuraEnabled public List<MatrixCell> sources;
        @AuraEnabled public MatrixCell       total;
    }
}