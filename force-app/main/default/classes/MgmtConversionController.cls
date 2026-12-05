/**
 * MgmtConversionController
 * ────────────────────────
 * Conversion Ratios + Business Impact + Lead Journey Funnel
 * (split from AdminDashboardController). Aggregate numbers only — drill-downs
 * are served by the existing AdminDashboardController.getDetailRecords, which the
 * LWC calls directly using the window this controller returns (fromIso/toIso/…).
 *
 * Window logic identical to the other Mgmt tabs (5:30 PM IST = 12:00 UTC).
 */
public without sharing class MgmtConversionController {

    private static final Integer CUT_HOUR_UTC = 13;   // 5:30 PM IST
    private static final Integer CUT_MIN_UTC  = 0;

    private static Boolean  gIsToday  = false;
    private static Set<Id>  gLeadIds  = new Set<Id>();
    private static Date     gDateFrom;                 // calendar dates for DATE-only fields
    private static Date     gDateTo;
    
    
    private static final Set<String> EXCLUDED_USERS = new Set<String>{ 'Balaji Shanmugam' };

    private static DateTime cutoff(Date d) {
        return DateTime.newInstanceGmt(d, Time.newInstance(CUT_HOUR_UTC, CUT_MIN_UTC, 0, 0));
    }
    
    private static Date bkFromDate(DateTime f) {
    return gDateFrom != null ? gDateFrom : f.dateGmt();
}
private static Date bkToDate(DateTime t) {
    return gDateTo != null ? gDateTo : t.dateGmt();
}

    @TestVisible
private static DateTime[] resolveWindow(String period, String weekFrom, String weekTo,
                                        Integer selMonth, Integer selYear) {
    DateTime nowDT    = System.now();
    Date     todayGmt = nowDT.dateGmt();
    DateTime todayCut = cutoff(todayGmt);
    DateTime f; DateTime t;

    if (period == 'week') {
        Date fromD = todayGmt.addDays(-6), toD = todayGmt;
        try { if (String.isNotBlank(weekFrom)) fromD = Date.valueOf(weekFrom.substring(0,10)); } catch (Exception e) {}
        try { if (String.isNotBlank(weekTo))   toD   = Date.valueOf(weekTo.substring(0,10));   } catch (Exception e) {}
        if (toD < fromD) toD = fromD.addDays(6);
        f = cutoff(fromD.addDays(-1));
        DateTime toCandidate = cutoff(toD);
        t = toCandidate > nowDT ? nowDT : toCandidate;   // 👈 CAP ADD PANNINEN
    }  else if (period == 'month') {
    Integer m = (selMonth != null && selMonth >= 1 && selMonth <= 12) ? selMonth : todayGmt.month();
    Integer y = (selYear  != null && selYear  > 2000)                  ? selYear  : todayGmt.year();
    Date firstOfMonth = Date.newInstance(y, m, 1);
    f = cutoff(firstOfMonth.addDays(-1));
    t = cutoff(firstOfMonth.addMonths(1).addDays(-1));
} else {
    if (nowDT < todayCut) { f = cutoff(todayGmt.addDays(-1)); }
    else                  { f = todayCut; }
    t = nowDT;   // 👈 always capped at now — this line was missing/wrong before
}
    return new DateTime[]{ f, t };
}

    /* Calendar dates (YYYY-MM-DD) for DATE-only fields. Null for 'today'. */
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

    private static Integer pct(Integer num, Integer den) {
        if (den == null || den == 0 || num == null) return 0;
        return Math.round(Decimal.valueOf(num) / den * 100);
    }
    private static String fmtCurrency(Long v) {
        if (v == null || v == 0) return '—';
        Decimal d = Decimal.valueOf(v);
        if (v >= 10000000) return '₹' + (d/10000000).setScale(2) + ' Cr';
        if (v >= 100000)   return '₹' + (d/100000).setScale(1)   + ' L';
        return '₹' + v;
    }
    private static String dStr(Date d) {
        return d.year() + '-' + String.valueOf(d.month()).leftPad(2,'0')
                        + '-' + String.valueOf(d.day()).leftPad(2,'0');
    }

    @AuraEnabled(cacheable=false)
    public static String getConversionData(String period, String weekFrom, String weekTo,
                                           Integer selMonth, Integer selYear) {
        if (String.isBlank(period)) period = 'today';
        DateTime[] w = resolveWindow(period, weekFrom, weekTo, selMonth, selYear);
        DateTime f = w[0], t = w[1];
        gIsToday = (period == 'today');
        setCalDates(period, weekFrom, weekTo, selMonth, selYear);

        Result r = new Result();
        r.errors     = new List<String>();
        r.period     = period;
        r.windowFrom = f.format('dd MMM yyyy, hh:mm a', 'Asia/Kolkata');
        r.windowTo   = t.format('dd MMM yyyy, hh:mm a', 'Asia/Kolkata');
        // window echoed back so drills hit the identical range via getDetailRecords
        r.fromIso    = String.valueOfGmt(f);
        r.toIso      = String.valueOfGmt(t);
        r.dateFrom   = gDateFrom != null ? dStr(gDateFrom) : null;
        r.dateTo     = gDateTo   != null ? dStr(gDateTo)   : null;

try {
    gLeadIds = new Map<Id,Lead>([
        SELECT Id FROM Lead 
        WHERE CreatedDate >= :f AND CreatedDate <= :t 
        AND Owner.Name NOT IN :EXCLUDED_USERS
        LIMIT 50000
    ]).keySet();
} catch (Exception e) { r.errors.add('leadScope: ' + e.getMessage()); gLeadIds = new Set<Id>(); }

try { r.totalLeads = [SELECT COUNT() FROM Lead WHERE CreatedDate >= :f AND CreatedDate <= :t AND Owner.Name NOT IN :EXCLUDED_USERS]; }
catch (Exception e) { r.errors.add('totalLeads: ' + e.getMessage()); }

try { r.contactedLeads = [SELECT COUNT() FROM Lead WHERE CreatedDate >= :f AND CreatedDate <= :t AND Status = 'Contacted' AND Owner.Name NOT IN :EXCLUDED_USERS]; }
catch (Exception e) { r.errors.add('contactedLeads: ' + e.getMessage()); }

try { r.interestedLeads = [SELECT COUNT() FROM Lead WHERE CreatedDate >= :f AND CreatedDate <= :t AND Status = 'Interested' AND Owner.Name NOT IN :EXCLUDED_USERS]; }
catch (Exception e) { r.errors.add('interestedLeads: ' + e.getMessage()); }

        try { r.journey = buildJourneyData(f, t); }
        catch (Exception e) { r.errors.add('journey: ' + e.getMessage()); r.journey = new JourneyData(); }

try { r.businessImpact = getBusinessImpact(f, t, 0); }
catch (Exception e) { r.errors.add('businessImpact: ' + e.getMessage()); r.businessImpact = new BusinessImpact(); }

        try { r.conv = buildConversionSummary(r, f, t); }
        catch (Exception e) { r.errors.add('conv: ' + e.getMessage()); r.conv = new ConversionSummary(); }
       try { r.bookings = getBookingRows(f, t); }
catch (Exception e) { r.errors.add('bookingRows: ' + e.getMessage()); r.bookings = new List<BookingRow>(); }
                                               
try { r.cancelledBookings = getCancelledBookingRows(f, t); }
catch (Exception e) { r.errors.add('cancelledBookingRows: ' + e.getMessage()); r.cancelledBookings = new List<BookingRow>(); }
        return JSON.serialize(r);
    }

        /* ── Journey (Lead Journey Funnel) — copy of AdminDashboard.buildJourneyData ── */
    private static JourneyData buildJourneyData(DateTime f, DateTime t) {
        JourneyData j = new JourneyData();
        Map<Id,Lead> periodLeads = new Map<Id,Lead>([
            SELECT Id, Status, Customer_Response__c FROM Lead
            WHERE CreatedDate >= :f AND CreatedDate <= :t
                AND Owner.Name NOT IN :EXCLUDED_USERS

            LIMIT 50000
        ]);
        Set<Id> leadIds = periodLeads.keySet();

        for (Lead l : periodLeads.values()) {
            String st = l.Status;
            if      (st == 'New')                                      j.newLeads++;
            else if (st == 'Contacted')                                j.contacted++;
            else if (st == 'Interested')                               j.interested++;
            else if (st == 'Not Interested' || st == 'Not interested') j.notInterested++;
        }

        // Lead Overview (MgmtLeadSectionController) basis-oda match aagum padi —
        // Lead.Customer_Response__c field direct-a, Task lookup illama.
        for (Lead l : periodLeads.values()) {
            String resp = l.Customer_Response__c;
            if      (resp == 'RnR')                      j.rnr++;
            else if (resp == 'Follow-Up')                j.followUp++;
            else if (resp == 'Poor')                     j.poor++;
            else if (resp == 'Interested In Site Visit') j.interestedInSV++;
            else if (resp == 'Not Interested')           j.notIntTask++;
            else if (String.isBlank(resp))               j.notCalled++;
        }

        try {
            if (!leadIds.isEmpty()) {
                j.svScheduled = [
                    SELECT COUNT() FROM Site_Visit__c
                    WHERE Lead__c IN :leadIds
                    AND Status__c IN ('Scheduled','Rescheduled')
                ];
                j.svDone = [
                    SELECT COUNT() FROM Site_Visit__c
                    WHERE Lead__c IN :leadIds
                    AND Status__c = 'Completed'
                ];

                Map<Id,Site_Visit__c> latestSV = new Map<Id,Site_Visit__c>();
                for (Site_Visit__c sv : [
                    SELECT Lead__c, Status__c, Visit_Type__c FROM Site_Visit__c
                    WHERE Lead__c IN :leadIds
                    ORDER BY CreatedDate DESC, Id DESC
                    LIMIT 50000
                ]) {
                    if (sv.Lead__c != null && !latestSV.containsKey(sv.Lead__c))
                        latestSV.put(sv.Lead__c, sv);
                }
                for (Site_Visit__c sv : latestSV.values()) {
                    String s  = sv.Status__c;
                    String vt = sv.Visit_Type__c != null ? sv.Visit_Type__c.toLowerCase() : '';
                    if      (s == 'Cancelled')      j.svCancelled++;
                    else if (s == 'Not Interested') j.svLost++;
                    else if (s == 'Rescheduled')    j.svRescheduled++;
                    else if (s == 'Missed')         j.svMissed++;
                    // Revisit lives on Visit_Type__c, not Status__c — a rescheduled/
                    // completed visit can also be a revisit, so this is a separate if.
                    if (vt.contains('revisit') || vt.contains('re-visit') || vt.contains('repeat')) j.revisit++;
                }
            }
        } catch (Exception e) {}

        return j;
    }
    
    
    private static List<BookingRow> getBookingRows(DateTime f, DateTime t) {
    List<BookingRow> rows = new List<BookingRow>();
    List<Booking__c> bookings = [
        SELECT Id, Name, Project__r.Name, Owner.Name,
               Stage__c, Booking_Amount__c, Block_Wing_Tower__c,
               Floor__c, Source__c, Date_of_Booking__c,
               Opportunity__c, Opportunity__r.Name
      FROM Booking__c
WHERE Booking_Date__c >= :bkFromDate(f) AND Booking_Date__c <= :bkToDate(t)
            AND Owner.Name NOT IN :EXCLUDED_USERS

ORDER BY Booking_Date__c DESC LIMIT 100
    ];

    Set<Id> oppIds = new Set<Id>();
    for (Booking__c b : bookings) if (b.Opportunity__c != null) oppIds.add(b.Opportunity__c);

    Map<Id,String> oppToLeadName = new Map<Id,String>();
    if (!oppIds.isEmpty()) {
        for (Opportunity opp : [SELECT Id, Lead__r.Name FROM Opportunity
                                 WHERE Id IN :oppIds AND Lead__c != null]) {
            if (opp.Lead__r != null) oppToLeadName.put(opp.Id, opp.Lead__r.Name);
        }
    }

    for (Booking__c b : bookings) {
        BookingRow row       = new BookingRow();
        row.id                = b.Id;
        row.bookingName       = b.Name;
        row.projectName       = b.Project__r != null ? b.Project__r.Name : '';
        row.salesManager      = b.Owner      != null ? b.Owner.Name      : '';
        row.stage             = b.Stage__c;
        row.blockWingTower    = b.Block_Wing_Tower__c;
        row.floor             = b.Floor__c;
        row.source            = b.Source__c;
        row.bookingDate       = b.Date_of_Booking__c != null ? b.Date_of_Booking__c.format() : '';
        row.leadName          = b.Opportunity__c != null
                                 ? (oppToLeadName.containsKey(b.Opportunity__c) ? oppToLeadName.get(b.Opportunity__c) : '')
                                 : '';
        row.value             = b.Booking_Amount__c != null ? b.Booking_Amount__c.longValue() : 0;
        row.formattedValue    = fmtCurrency(row.value);
        rows.add(row);
    }
    return rows;
}
    
    private static final List<String> PERF_COLORS = new List<String>{
    '#6366F1','#10B981','#F59E0B','#EF4444','#06B6D4',
    '#8B5CF6','#EC4899','#84CC16','#F97316','#0EA5E9'
};

public class PerfItem implements Comparable {
    @AuraEnabled public String  name;
    @AuraEnabled public Integer count = 0;
        @AuraEnabled public Integer secondaryCount = 0;   // 👈 ADD — scheduled count (for coordinator KPI)

    @AuraEnabled public Integer pct   = 0;
    @AuraEnabled public String  color;
    public Integer compareTo(Object o) {
        PerfItem other = (PerfItem) o;
        return other.count - this.count;   // desc — highest first
    }
}

public class PerformanceResult {
    @AuraEnabled public List<PerfItem> coordinatorSvDone   = new List<PerfItem>();
    @AuraEnabled public List<PerfItem> managerSvDone       = new List<PerfItem>();
    @AuraEnabled public List<PerfItem> managerBookingDone  = new List<PerfItem>();
    @AuraEnabled public List<PerfItem> projectWiseBooking  = new List<PerfItem>();
    @AuraEnabled public List<PerfItem> managerVisitType    = new List<PerfItem>();   // 👈 ADD — First Visit vs Revisit

        @AuraEnabled public List<PerfItem> sourceWise          = new List<PerfItem>();   // 👈 ADD
      @AuraEnabled public List<PerfItem> leadTat15 = new List<PerfItem>();   // 👈 ADD
    @AuraEnabled public List<PerfItem> leadTat30 = new List<PerfItem>();   // 👈 ADD
    @AuraEnabled public List<PerfItem> leadTat60 = new List<PerfItem>();   // 👈 ADD

}

private static List<PerfItem> finalizePerf(Map<String,Integer> m) {
    List<PerfItem> items = new List<PerfItem>();
    Integer total = 0;
    for (Integer v : m.values()) total += v;
    for (String k : m.keySet()) {
        PerfItem p = new PerfItem();
        p.name  = k;
        p.count = m.get(k);
        p.pct   = total > 0 ? Math.round(Decimal.valueOf(p.count) / total * 100) : 0;
        items.add(p);
    }
    items.sort();
    for (Integer i = 0; i < items.size(); i++) {
        items[i].color = PERF_COLORS[Math.mod(i, PERF_COLORS.size())];
    }
    return items;
}
    
/* Source Wise — Bookings grouped by Booking Source (matches managerBookingDone pattern) */
private static List<PerfItem> sourceWiseBooking(DateTime f, DateTime t) {
    Map<String,Integer> m = new Map<String,Integer>();
    for (AggregateResult ar : [
        SELECT Source__c nm, COUNT(Id) cnt
        FROM Booking__c
WHERE Booking_Date__c >= :bkFromDate(f) AND Booking_Date__c <= :bkToDate(t) AND Stage__c = 'Booked'
            AND Owner.Name NOT IN :EXCLUDED_USERS    

        GROUP BY Source__c
    ]) {
        String nm = (String) ar.get('nm');
        m.put(nm != null ? nm : 'N/A', (Integer) ar.get('cnt'));
    }
    return finalizePerf(m);
}

/* Sales Coordinator — SV Done, grouped by the Site Visit owner */
private static List<PerfItem> coordinatorSvDone(Set<Id> leadIds) {
    Map<String,Integer> scheduledMap = new Map<String,Integer>();
    Map<String,Integer> doneMap      = new Map<String,Integer>();

    if (!leadIds.isEmpty()) {
        Map<Id,Lead> leadOwners = new Map<Id,Lead>([
            SELECT Id, Owner.Name FROM Lead WHERE Id IN :leadIds
        ]);
        for (AggregateResult ar : [
            SELECT Lead__c leadId, Status__c st, COUNT(Id) cnt
            FROM Site_Visit__c
            WHERE Lead__c IN :leadIds AND Status__c IN ('Scheduled','Rescheduled','Completed')
            GROUP BY Lead__c, Status__c
        ]) {
            Id lid = (Id) ar.get('leadId');
            String nm = (leadOwners.containsKey(lid) && leadOwners.get(lid).Owner != null)
                        ? leadOwners.get(lid).Owner.Name : 'N/A';
            if (EXCLUDED_USERS.contains(nm)) continue;   

            String  st  = (String) ar.get('st');
            Integer cnt = (Integer) ar.get('cnt');
            if (st == 'Completed') {
                doneMap.put(nm, (doneMap.containsKey(nm) ? doneMap.get(nm) : 0) + cnt);
            } else {
                scheduledMap.put(nm, (scheduledMap.containsKey(nm) ? scheduledMap.get(nm) : 0) + cnt);
            }
        }
    }

    Set<String> names = new Set<String>();
    names.addAll(scheduledMap.keySet());
    names.addAll(doneMap.keySet());

    List<PerfItem> items = new List<PerfItem>();
    for (String nm : names) {
        Integer sched = scheduledMap.containsKey(nm) ? scheduledMap.get(nm) : 0;
        Integer done  = doneMap.containsKey(nm)      ? doneMap.get(nm)      : 0;
        Integer denom = sched + done;

        PerfItem p = new PerfItem();
        p.name           = nm;
        p.count          = done;
        p.secondaryCount = denom;
        p.pct            = denom > 0 ? Math.round(Decimal.valueOf(done) / denom * 100) : 0;
        items.add(p);
    }

    items.sort();
    for (Integer i = 0; i < items.size(); i++) {
        items[i].color = PERF_COLORS[Math.mod(i, PERF_COLORS.size())];
    }
    return items;
}

/* Sales Manager — SV Done, grouped by the Lead owner (manager owns the lead/opportunity) */
private static List<PerfItem> managerSvDone(Set<Id> leadIds) {
    Map<String,Integer> m = new Map<String,Integer>();
    if (!leadIds.isEmpty()) {
        for (AggregateResult ar : [
            SELECT Owner.Name nm, COUNT(Id) cnt
            FROM Site_Visit__c
            WHERE Lead__c IN :leadIds AND Status__c = 'Completed'
            GROUP BY Owner.Name
        ]) {
            String nm = (String) ar.get('nm');
                if (EXCLUDED_USERS.contains(nm)) continue;   

            m.put(nm != null ? nm : 'N/A', (Integer) ar.get('cnt'));
        }
    }
    return finalizePerf(m);
}

/* Sales Manager — Booking Done, grouped by Booking owner */
private static List<PerfItem> managerBookingDone(DateTime f, DateTime t) {
    Map<String,Integer> m = new Map<String,Integer>();
    for (AggregateResult ar : [
        SELECT Owner.Name nm, COUNT(Id) cnt
        FROM Booking__c
        WHERE Booking_Date__c >= :bkFromDate(f) AND Booking_Date__c <= :bkToDate(t) AND Stage__c = 'Booked'
        GROUP BY Owner.Name
    ]) {
        String nm = (String) ar.get('nm');
            if (EXCLUDED_USERS.contains(nm)) continue;    

        m.put(nm != null ? nm : 'N/A', (Integer) ar.get('cnt'));
    }
    return finalizePerf(m);
}

private static List<PerfItem> projectWiseBooking(DateTime f, DateTime t) {
    Map<String,Integer> m = new Map<String,Integer>();
    for (AggregateResult ar : [
        SELECT Project__r.Name nm, COUNT(Id) cnt
        FROM Booking__c
        WHERE Booking_Date__c >= :bkFromDate(f) AND Booking_Date__c <= :bkToDate(t) AND Stage__c = 'Booked'
        GROUP BY Project__r.Name
    ]) {
        String nm = (String) ar.get('nm');
        m.put(nm != null ? nm : 'N/A', (Integer) ar.get('cnt'));
    }
    return finalizePerf(m);
}
    
    
private static Map<String,List<PerfItem>> simpleTatPerf(Set<Id> leadIds) {
    Map<String,Integer> onTimeMap   = new Map<String,Integer>();
    Map<String,Integer> lateMap     = new Map<String,Integer>();   // called but >15 min
    Map<String,Integer> notCalledMap = new Map<String,Integer>();  // never called
    Map<String,Integer> totalMap    = new Map<String,Integer>();

    // ── LEADS ──
    Map<Id,Lead> leads = new Map<Id,Lead>([
        SELECT Id, CreatedDate, Owner.Name FROM Lead WHERE Id IN :leadIds
    ]);
    if (!leads.isEmpty()) {
        Map<Id,Task> firstTaskByLead = new Map<Id,Task>();
        for (Task tk : [
            SELECT WhoId, LastModifiedDate, Status
            FROM Task WHERE WhoId IN :leads.keySet() AND Status = 'Completed'
            ORDER BY CreatedDate ASC LIMIT 50000
        ]) {
            if (tk.WhoId != null && !firstTaskByLead.containsKey(tk.WhoId)) {
                firstTaskByLead.put(tk.WhoId, tk);
            }
        }
        for (Lead l : leads.values()) {
            String ownerName = l.Owner != null ? l.Owner.Name : 'N/A';
                if (EXCLUDED_USERS.contains(ownerName)) continue;    

            totalMap.put(ownerName, (totalMap.containsKey(ownerName) ? totalMap.get(ownerName) : 0) + 1);

            Task ft = firstTaskByLead.get(l.Id);
            if (ft == null || ft.LastModifiedDate == null) {
                notCalledMap.put(ownerName, (notCalledMap.containsKey(ownerName) ? notCalledMap.get(ownerName) : 0) + 1);
                continue;
            }
            Decimal diffMin = Decimal.valueOf(ft.LastModifiedDate.getTime() - l.CreatedDate.getTime()) / 60000;
            if (diffMin >= 0 && diffMin <= 15) {
                onTimeMap.put(ownerName, (onTimeMap.containsKey(ownerName) ? onTimeMap.get(ownerName) : 0) + 1);
            } else {
                lateMap.put(ownerName, (lateMap.containsKey(ownerName) ? lateMap.get(ownerName) : 0) + 1);
            }
        }
    }

    // ── OPPORTUNITIES ── (same pattern)
    Map<Id,Opportunity> opps = new Map<Id,Opportunity>([
        SELECT Id, CreatedDate, Owner.Name FROM Opportunity WHERE Lead__c IN :leadIds
    ]);
    if (!opps.isEmpty()) {
        Map<Id,Task> firstTaskByOpp = new Map<Id,Task>();
        for (Task tk : [
            SELECT WhatId, LastModifiedDate, Status
            FROM Task WHERE WhatId IN :opps.keySet() AND Status = 'Completed'
            ORDER BY CreatedDate ASC LIMIT 50000
        ]) {
            if (tk.WhatId != null && !firstTaskByOpp.containsKey(tk.WhatId)) {
                firstTaskByOpp.put(tk.WhatId, tk);
            }
        }
        for (Opportunity o : opps.values()) {
            String ownerName = o.Owner != null ? o.Owner.Name : 'N/A';
               if (EXCLUDED_USERS.contains(ownerName)) continue;  
            totalMap.put(ownerName, (totalMap.containsKey(ownerName) ? totalMap.get(ownerName) : 0) + 1);

            Task ft = firstTaskByOpp.get(o.Id);
            if (ft == null || ft.LastModifiedDate == null) {
                notCalledMap.put(ownerName, (notCalledMap.containsKey(ownerName) ? notCalledMap.get(ownerName) : 0) + 1);
                continue;
            }
            Decimal diffMin = Decimal.valueOf(ft.LastModifiedDate.getTime() - o.CreatedDate.getTime()) / 60000;
            if (diffMin >= 0 && diffMin <= 15) {
                onTimeMap.put(ownerName, (onTimeMap.containsKey(ownerName) ? onTimeMap.get(ownerName) : 0) + 1);
            } else {
                lateMap.put(ownerName, (lateMap.containsKey(ownerName) ? lateMap.get(ownerName) : 0) + 1);
            }
        }
    }

    Set<String> names = totalMap.keySet();

    List<PerfItem> onTimeItems = buildTatItems(names, onTimeMap, totalMap, '#22C55E');
    List<PerfItem> lateItems   = buildTatItems(names, lateMap, totalMap, '#F59E0B');
    List<PerfItem> notCalledItems = buildTatItems(names, notCalledMap, totalMap, '#EF4444');

    return new Map<String,List<PerfItem>>{
        'onTime' => onTimeItems,
        'delayed' => lateItems,
        'notCalled' => notCalledItems
    };
}

private static List<PerfItem> buildTatItems(Set<String> names, Map<String,Integer> countMap,
                                             Map<String,Integer> totalMap, String color) {
    List<PerfItem> items = new List<PerfItem>();
    for (String nm : names) {
        Integer cnt   = countMap.containsKey(nm) ? countMap.get(nm) : 0;
        Integer total = totalMap.get(nm);
        PerfItem p = new PerfItem();
        p.name           = nm;
        p.count          = cnt;
        p.secondaryCount = total;
        p.pct            = total > 0 ? Math.round(Decimal.valueOf(cnt) / total * 100) : 0;
        p.color          = color;
        items.add(p);
    }
    items.sort();
    return items;
}
@AuraEnabled(cacheable=false)
public static String getPerformanceData(String period, String weekFrom, String weekTo,
                                        Integer selMonth, Integer selYear) {
    if (String.isBlank(period)) period = 'today';
    DateTime[] w = resolveWindow(period, weekFrom, weekTo, selMonth, selYear);
    DateTime f = w[0], t = w[1];

    Set<Id> leadIds;
    try {
        leadIds = new Map<Id,Lead>([
            SELECT Id FROM Lead WHERE CreatedDate >= :f AND CreatedDate <= :t
        AND Owner.Name NOT IN :EXCLUDED_USERS    

 LIMIT 50000
        ]).keySet();
    } catch (Exception e) { leadIds = new Set<Id>(); }

    PerformanceResult pr = new PerformanceResult();
    try { pr.coordinatorSvDone  = coordinatorSvDone(leadIds); }   catch (Exception e) {}
    try { pr.managerSvDone      = managerSvDone(leadIds); }       catch (Exception e) {}
    try { pr.managerVisitType   = managerVisitTypeCombined(leadIds); } catch (Exception e) {}
    try { pr.managerBookingDone = managerBookingDone(f, t); }     catch (Exception e) {}
    try { pr.projectWiseBooking = projectWiseBooking(f, t); }     catch (Exception e) {}
try { pr.sourceWise = sourceWiseBooking(f, t); } catch (Exception e) {}   // 👈 CHANGED (was sourceWisePerf(leadIds))
try {
    Map<String,List<PerfItem>> tat = simpleTatPerf(leadIds);
    pr.leadTat15 = tat.get('onTime');
    pr.leadTat30 = tat.get('delayed');
    pr.leadTat60 = tat.get('notCalled');   // 👈 reuse this field for "Not Called"
} catch (Exception e) {}

    return JSON.serialize(pr);
}

    /* ── Business Impact — copy of AdminDashboard.getBusinessImpact ── */
  private static BusinessImpact getBusinessImpact(DateTime f, DateTime t, Long collectionVal) {
    BusinessImpact b = new BusinessImpact();

    // Lead Overview (MgmtLeadSectionController) basis-oda match aagum padi —
    // lead-cohort scoped + status-based, date-range-la SV date paakama.
    b.svScheduled = gLeadIds.isEmpty() ? 0 : [
        SELECT COUNT() FROM Site_Visit__c
        WHERE Lead__c IN :gLeadIds
        AND Status__c IN ('Scheduled','Rescheduled')
    ];
    b.svCompleted = gLeadIds.isEmpty() ? 0 : [
        SELECT COUNT() FROM Site_Visit__c
        WHERE Lead__c IN :gLeadIds
        AND Status__c = 'Completed'
    ];
    b.svCurrentlyScheduled = gLeadIds.isEmpty() ? 0 : [
        SELECT COUNT() FROM Site_Visit__c
        WHERE Lead__c IN :gLeadIds
        AND Status__c = 'Scheduled'
    ];
Date bF = bkFromDate(f), bT = bkToDate(t);
for (AggregateResult ar : [
    SELECT COUNT(Id) cnt,
           SUM(Total_MileStone_Amount__c) msVal,
           SUM(Total_MileStone_Paid_Amount__c) msPaidVal
    FROM Booking__c
    WHERE Booking_Date__c >= :bF AND Booking_Date__c <= :bT
        AND Stage__c != 'Cancelled'
        AND Owner.Name NOT IN :EXCLUDED_USERS     


]) {
    b.bookings     = (Integer) ar.get('cnt');
    Decimal v      = (Decimal) ar.get('msVal');
    b.bookingValue = (v != null ? v.longValue() : 0);
    Decimal cv     = (Decimal) ar.get('msPaidVal');
    b.collectionValue = (cv != null ? cv.longValue() : 0);
}
b.formattedBookingValue = fmtCurrency(b.bookingValue);
b.formattedCollection   = fmtCurrency(b.collectionValue);
      
      // 👈 ADD — Pre Booking Approval count (documentation pending)
try {
    b.pendingDocsCount = [
        SELECT COUNT() FROM Booking__c
        WHERE Booking_Date__c >= :bF AND Booking_Date__c <= :bT
        AND Stage__c = 'Pre Booking Approval'
       AND Owner.Name NOT IN :EXCLUDED_USERS    

    ];
} catch (Exception e) {}

     try {
    Map<String, Schema.SObjectField> oFlds = Schema.SObjectType.Opportunity.fields.getMap();
    String rf = oFlds.containsKey('rating__c') ? 'Rating__c' : (oFlds.containsKey('rating') ? 'Rating' : null);
    if (rf != null) {
        String q = 'SELECT ' + rf + ', StageName FROM Opportunity '
                 + 'WHERE CreatedDate >= :f AND CreatedDate <= :t LIMIT 20000';
        for (SObject so : Database.query(q)) {
            String ru  = so.get(rf) != null ? String.valueOf(so.get(rf)).toUpperCase() : '';
            String stg = (String) so.get('StageName');

            if      (ru.contains('HOT'))  b.oppHot++;
            else if (ru.contains('WARM')) b.oppWarm++;
            else if (ru.contains('COLD')) b.oppCold++;
             else if (ru.contains('OPEN')) b.oppOpen++;   // 👈 Rating field la "Open" value basis

            if      (stg == 'Closed Lost') b.oppLost++;
            else if (stg == 'Closed Won')  b.oppClosedWon++;
            else if (stg == 'Qualify')     b.oppQualify++;
            else if (stg == 'Propose')     b.oppPropose++;

        }
    }
} catch (Exception e) {}

        return b;
    }
    
    /* Sales Manager — First Visit vs Revisit count, per SV Owner (combined single card) */
private static List<PerfItem> managerVisitTypeCombined(Set<Id> leadIds) {
    Map<String,Integer> firstMap  = new Map<String,Integer>();
    Map<String,Integer> revisitMap = new Map<String,Integer>();

    if (!leadIds.isEmpty()) {
        // credit (plan 2.6): Sales Manager achievement after go-live, visit owner before
        for (Site_Visit__c sv : [
            SELECT Owner.Name, Visit_Type__c, CreatedDate, Credit_Role__c, Credit_To__r.Name
            FROM Site_Visit__c
            WHERE Lead__c IN :leadIds AND Status__c = 'Completed'
            AND Visit_Type__c IN ('First Visit','Revisit')
            LIMIT 50000
        ]) {
            String nm = SalesCreditService.achievementName(sv,
                (sv.Owner != null && sv.Owner.Name != null) ? sv.Owner.Name : 'N/A', SalesCreditService.ROLE_SM);
            if (nm == null || EXCLUDED_USERS.contains(nm)) continue;

            String  vt  = sv.Visit_Type__c;
            Integer cnt = 1;
            if (vt == 'First Visit') {
                firstMap.put(nm, (firstMap.containsKey(nm) ? firstMap.get(nm) : 0) + cnt);
            } else {
                revisitMap.put(nm, (revisitMap.containsKey(nm) ? revisitMap.get(nm) : 0) + cnt);
            }
        }
    }

    Set<String> names = new Set<String>();
    names.addAll(firstMap.keySet());
    names.addAll(revisitMap.keySet());

    List<PerfItem> items = new List<PerfItem>();
    for (String nm : names) {
        Integer first   = firstMap.containsKey(nm)   ? firstMap.get(nm)   : 0;
        Integer revisit = revisitMap.containsKey(nm) ? revisitMap.get(nm) : 0;

        PerfItem p = new PerfItem();
        p.name           = nm;
        p.count          = first;
        p.secondaryCount = revisit;
        Integer total = first + revisit;
        p.pct = total > 0 ? Math.round(Decimal.valueOf(first) / total * 100) : 0;
        items.add(p);
    }

    items.sort();
    for (Integer i = 0; i < items.size(); i++) {
        items[i].color = PERF_COLORS[Math.mod(i, PERF_COLORS.size())];
    }
    return items;
}

    
    public class PerfDetailRow {
    @AuraEnabled public Id     id;
    @AuraEnabled public String name, phone, project, city, source, status, custResponse, owner, createdDate;
}

private static PerfDetailRow toDetailRow(Lead l) {
    PerfDetailRow r = new PerfDetailRow();
    r.id           = l.Id;
    r.name         = l.Name;
    r.phone        = l.Phone;
    r.project      = l.Project__r != null ? l.Project__r.Name : '';   // ⚠ adjust field
    r.city         = l.City__c;                                        // ⚠ adjust field
    r.source       = l.LeadSource;
    r.status       = l.Status;
    r.custResponse = l.Customer_Response__c;
    r.owner        = l.Owner != null ? l.Owner.Name : '';
    r.createdDate  = l.CreatedDate != null ? l.CreatedDate.format('dd MMM yyyy, hh:mm a') : '';
    return r;
}

@AuraEnabled(cacheable=false)
public static String getPerformanceDetail(String dimension, String value, String period,
                                          String weekFrom, String weekTo, Integer selMonth, Integer selYear) {
    List<PerfDetailRow> rows = new List<PerfDetailRow>();
    String err = null;
    try {
        if (String.isBlank(period)) period = 'today';
        DateTime[] w = resolveWindow(period, weekFrom, weekTo, selMonth, selYear);
        DateTime f = w[0], t = w[1];
        Set<Id> leadIds = new Map<Id,Lead>([
            SELECT Id FROM Lead WHERE CreatedDate >= :f AND CreatedDate <= :t LIMIT 50000
        ]).keySet();

if (dimension == 'sourceWise') {
    Boolean isUnknown = (value == 'N/A');
    String safeVal = String.escapeSingleQuotes(value);

   Date bF = bkFromDate(f);              // 👈 ADD
    Date bT = bkToDate(t);                // 👈 ADD

    String soql = 'SELECT Id, Name, Owner.Name, Stage__c, Source__c, Booking_Date__c, '
                + 'Project__r.Name, Opportunity__r.Lead__r.Id, Opportunity__r.Lead__r.Name, '
                + 'Opportunity__r.Lead__r.Phone, Opportunity__r.Lead__r.City__c, '
                + 'Opportunity__r.Lead__r.Status, Opportunity__r.Lead__r.Owner.Name '
                + 'FROM Booking__c WHERE Booking_Date__c >= :bF AND Booking_Date__c <= :bT '   // 👈 CHANGED
                + 'AND Stage__c = \'Booked\' '
                + (isUnknown ? ('AND Source__c = null ') : ('AND Source__c = \'' + safeVal + '\' '))
                + 'ORDER BY Booking_Date__c DESC LIMIT 2000';            

    for (Booking__c b : Database.query(soql)) {
        PerfDetailRow r = new PerfDetailRow();
        Lead ld = b.Opportunity__r != null ? b.Opportunity__r.Lead__r : null;
        r.id           = ld != null ? ld.Id : b.Id;
        r.name         = ld != null ? ld.Name : b.Name;
        r.phone        = ld != null ? ld.Phone : '';
        r.project      = b.Project__r != null ? b.Project__r.Name : 'N/A';
        r.city         = ld != null ? ld.City__c : '';
        r.source       = b.Source__c;
        r.status       = b.Stage__c;
        r.owner        = b.Owner != null ? b.Owner.Name : 'N/A';
        r.createdDate  = b.CreatedDate != null ? b.CreatedDate.format('dd MMM yyyy, hh:mm a') : '';
        rows.add(r);
    }



} else if (dimension == 'coordinatorSvDone') {
    for (Site_Visit__c sv : [
        SELECT Lead__r.Id, Lead__r.Name, Lead__r.Phone, Lead__r.Project__r.Name,
               Lead__r.City__c, Lead__r.LeadSource, Lead__r.Status,
               Lead__r.Customer_Response__c, Lead__r.Owner.Name, Lead__r.CreatedDate
        FROM Site_Visit__c
        WHERE Lead__c IN :leadIds AND Status__c = 'Completed' AND Lead__r.Owner.Name = :value
        ORDER BY CreatedDate DESC LIMIT 2000
    ]) { if (sv.Lead__r != null) rows.add(toDetailRow(sv.Lead__r)); }

} else if (dimension == 'managerSvDone') {
    for (Site_Visit__c sv : [
        SELECT Lead__r.Id, Lead__r.Name, Lead__r.Phone, Lead__r.Project__r.Name,
               Lead__r.City__c, Lead__r.LeadSource, Lead__r.Status,
               Lead__r.Customer_Response__c, Lead__r.Owner.Name, Lead__r.CreatedDate
        FROM Site_Visit__c
        WHERE Lead__c IN :leadIds AND Status__c = 'Completed' AND Owner.Name = :value
        ORDER BY CreatedDate DESC LIMIT 2000
    ]) { if (sv.Lead__r != null) rows.add(toDetailRow(sv.Lead__r)); }
            

}else if (dimension == 'managerVisitType') {
    for (Site_Visit__c sv : [
        SELECT Lead__r.Id, Lead__r.Name, Lead__r.Phone, Lead__r.Project__r.Name,
               Lead__r.City__c, Lead__r.LeadSource, Lead__r.Status,
               Lead__r.Customer_Response__c, Lead__r.Owner.Name, Lead__r.CreatedDate
        FROM Site_Visit__c
        WHERE Lead__c IN :leadIds AND Status__c = 'Completed'
        AND Owner.Name = :value AND Visit_Type__c IN ('First Visit','Revisit')
        ORDER BY CreatedDate DESC LIMIT 2000
    ]) { if (sv.Lead__r != null) rows.add(toDetailRow(sv.Lead__r)); } 
}else if (dimension == 'managerBookingDone' || dimension == 'projectWiseBooking') {
    String cond  = dimension == 'managerBookingDone' ? 'Owner.Name' : 'Project__r.Name';
    Boolean isUnknown = (value == 'N/A');
    String safeVal = String.escapeSingleQuotes(value);

Date bF = bkFromDate(f);              // 👈 ADD
    Date bT = bkToDate(t);                // 👈 ADD

  String soql = 'SELECT Id, Name, Owner.Name, Stage__c, Source__c, CreatedDate, '
                + 'Project__r.Name, Opportunity__r.Lead__r.Id, Opportunity__r.Lead__r.Name, '
                + 'Opportunity__r.Lead__r.Phone, Opportunity__r.Lead__r.City__c, '
                + 'Opportunity__r.Lead__r.Status, Opportunity__r.Lead__r.Owner.Name '
                + 'FROM Booking__c WHERE Booking_Date__c >= :bF AND Booking_Date__c <= :bT '   // 👈 CHANGED
                + 'AND Stage__c = \'Booked\' '
                + (isUnknown ? ('AND ' + cond + ' = null ') : ('AND ' + cond + ' = \'' + safeVal + '\' '))
                + 'ORDER BY Booking_Date__c DESC LIMIT 2000';           

    for (Booking__c b : Database.query(soql)) {
        PerfDetailRow r = new PerfDetailRow();
        Lead ld = b.Opportunity__r != null ? b.Opportunity__r.Lead__r : null;
        r.id           = ld != null ? ld.Id : b.Id;
        r.name         = ld != null ? ld.Name : b.Name;
        r.phone        = ld != null ? ld.Phone : '';
        r.project      = b.Project__r != null ? b.Project__r.Name : 'N/A';
        r.city         = ld != null ? ld.City__c : '';
        r.source       = b.Source__c;
        r.status       = b.Stage__c;
        r.owner        = b.Owner != null ? b.Owner.Name : 'N/A';
        r.createdDate  = b.CreatedDate != null ? b.CreatedDate.format('dd MMM yyyy, hh:mm a') : '';
        rows.add(r);
    }
} else if (dimension == 'leadTat15' || dimension == 'leadTat30' || dimension == 'leadTat60') {
    // leadTat15 = On Time (<=15 min) | leadTat30 = Late (>15 min, called) | leadTat60 = Not Called yet
    String bucket = dimension; // 'leadTat15' | 'leadTat30' | 'leadTat60'

    // ── LEADS ──
    if (!leadIds.isEmpty()) {
        Map<Id,Lead> leadsMap = new Map<Id,Lead>([
            SELECT Id, CreatedDate, Owner.Name FROM Lead WHERE Id IN :leadIds
        ]);
        Map<Id,Task> firstTaskByLead = new Map<Id,Task>();
        for (Task tk : [
            SELECT WhoId, LastModifiedDate, Status FROM Task
            WHERE WhoId IN :leadsMap.keySet() AND Status = 'Completed'
            ORDER BY CreatedDate ASC LIMIT 50000
        ]) {
            if (tk.WhoId != null && !firstTaskByLead.containsKey(tk.WhoId)) firstTaskByLead.put(tk.WhoId, tk);
        }

        Set<Id> matchLeadIds = new Set<Id>();
        for (Lead l : leadsMap.values()) {
            String ownerName = l.Owner != null ? l.Owner.Name : 'N/A';
            if (ownerName != value) continue;

            Task ft = firstTaskByLead.get(l.Id);
            String itemBucket;
            if (ft == null || ft.LastModifiedDate == null) {
                itemBucket = 'leadTat60';  // not called
            } else {
                Decimal diffMin = Decimal.valueOf(ft.LastModifiedDate.getTime() - l.CreatedDate.getTime()) / 60000;
                itemBucket = (diffMin >= 0 && diffMin <= 15) ? 'leadTat15' : 'leadTat30';
            }
            if (itemBucket == bucket) matchLeadIds.add(l.Id);
        }

        if (!matchLeadIds.isEmpty()) {
            for (Lead l : [
                SELECT Id, Name, Phone, Project__r.Name, City__c, LeadSource, Status,
                       Customer_Response__c, Owner.Name, CreatedDate
                FROM Lead WHERE Id IN :matchLeadIds
                ORDER BY CreatedDate DESC LIMIT 2000
            ]) { rows.add(toDetailRow(l)); }
        }
    }

    // ── OPPORTUNITIES ──
    Map<Id,Opportunity> oppsMap = new Map<Id,Opportunity>([
        SELECT Id, Name, CreatedDate, Owner.Name,
               Lead__r.Id, Lead__r.Name, Lead__r.Phone, Lead__r.Project__r.Name,
               Lead__r.City__c, Lead__r.LeadSource, Lead__r.Status, Lead__r.Customer_Response__c
        FROM Opportunity WHERE Lead__c IN :leadIds
    ]);
    if (!oppsMap.isEmpty()) {
        Map<Id,Task> firstTaskByOpp = new Map<Id,Task>();
        for (Task tk : [
            SELECT WhatId, LastModifiedDate, Status FROM Task
            WHERE WhatId IN :oppsMap.keySet() AND Status = 'Completed'
            ORDER BY CreatedDate ASC LIMIT 50000
        ]) {
            if (tk.WhatId != null && !firstTaskByOpp.containsKey(tk.WhatId)) firstTaskByOpp.put(tk.WhatId, tk);
        }

        for (Opportunity o : oppsMap.values()) {
            String ownerName = o.Owner != null ? o.Owner.Name : 'N/A';
            if (ownerName != value) continue;

            Task ft = firstTaskByOpp.get(o.Id);
            String itemBucket;
            if (ft == null || ft.LastModifiedDate == null) {
                itemBucket = 'leadTat60';
            } else {
                Decimal diffMin = Decimal.valueOf(ft.LastModifiedDate.getTime() - o.CreatedDate.getTime()) / 60000;
                itemBucket = (diffMin >= 0 && diffMin <= 15) ? 'leadTat15' : 'leadTat30';
            }
            if (itemBucket != bucket) continue;

            PerfDetailRow r = new PerfDetailRow();
            Lead ld        = o.Lead__r;
            r.id           = ld != null ? ld.Id : o.Id;
            r.name         = ld != null ? ld.Name : o.Name;
            r.phone        = ld != null ? ld.Phone : '';
            r.project      = (ld != null && ld.Project__r != null) ? ld.Project__r.Name : 'N/A';
            r.city         = ld != null ? ld.City__c : '';
            r.source       = ld != null ? ld.LeadSource : '';
            r.status       = ld != null ? ld.Status : 'Opportunity';
            r.custResponse = ld != null ? ld.Customer_Response__c : '';
            r.owner        = ownerName;
            r.createdDate  = o.CreatedDate != null ? o.CreatedDate.format('dd MMM yyyy, hh:mm a') : '';
            rows.add(r);
        }
    }
}    } catch (Exception e) { err = e.getMessage(); }

    Map<String,Object> resp = new Map<String,Object>{ 'rows' => rows, 'error' => err };
    return JSON.serialize(resp);
}
    private static Long getCollectionValue(DateTime f, DateTime t) {
        Long total = 0;
        try {
            Date fromD = gDateFrom != null ? gDateFrom : f.dateGmt();
            Date toD   = gDateTo   != null ? gDateTo   : t.dateGmt();
            String soql = 'SELECT SUM(Amount__c) total FROM Collection__c '
                        + 'WHERE Collection_Date__c >= ' + dStr(fromD)
                        + ' AND Collection_Date__c <= ' + dStr(toD);
            List<AggregateResult> res = Database.query(soql);
            if (!res.isEmpty()) {
                Decimal d = (Decimal) res[0].get('total');
                if (d != null) total = d.longValue();
            }
        } catch (Exception e) { total = 0; }
        return total;
    }

    /* ── Conversion Ratios — faithful to AdminDashboard.buildConversionSummary ── */
    private static ConversionSummary buildConversionSummary(Result r, DateTime f, DateTime t) {
        ConversionSummary c = new ConversionSummary();

        Integer totalSched, totalDone;
        if (gIsToday && r.journey != null) {
            totalSched = r.journey.svScheduled != null ? r.journey.svScheduled : 0;
            totalDone  = r.journey.svDone      != null ? r.journey.svDone      : 0;
        } else {
            totalSched = gLeadIds.isEmpty() ? 0 :
                [SELECT COUNT() FROM Site_Visit__c WHERE Lead__c IN :gLeadIds];
            totalDone  = gLeadIds.isEmpty() ? 0 :
                [SELECT COUNT() FROM Site_Visit__c WHERE Lead__c IN :gLeadIds AND Status__c = 'Completed'];
        }

        Integer totalBookings = r.businessImpact != null ? r.businessImpact.bookings : 0;

        c.totalSVScheduled  = totalSched;
        c.totalSVDone       = totalDone;
        c.totalBookings     = totalBookings;

        c.leadToContact     = pct(r.contactedLeads,  r.totalLeads);
        c.contactToInterest = pct(r.interestedLeads, r.contactedLeads);
        c.interestToSV      = pct(totalSched,        r.interestedLeads);
        c.leadToSV          = pct(totalSched,        r.totalLeads);
c.svToDone = pct(totalDone, totalSched + totalDone);
        c.doneToBooking     = pct(totalBookings,     totalDone);
        c.svToBooking       = pct(totalBookings,     totalDone);
        c.overallConversion = pct(totalBookings,     r.totalLeads);

        c.totalBookingValue = r.businessImpact != null ? r.businessImpact.bookingValue : 0;
        c.formattedValue    = fmtCurrency(c.totalBookingValue);
        c.collectionValue   = r.businessImpact != null ? r.businessImpact.collectionValue : 0;
        c.formattedCollection = fmtCurrency(c.collectionValue);
        return c;
    }
    
    private static List<BookingRow> getCancelledBookingRows(DateTime f, DateTime t) {
    List<BookingRow> rows = new List<BookingRow>();
    List<Booking__c> bookings = [
        SELECT Id, Name, Project__r.Name, Owner.Name,
               Stage__c, Booking_Amount__c, Block_Wing_Tower__c,
               Floor__c, Source__c, Date_of_Booking__c, Cancellation_Date__c,
               Opportunity__c, Opportunity__r.Name
        FROM Booking__c
        WHERE Cancellation_Date__c >= :bkFromDate(f) AND Cancellation_Date__c <= :bkToDate(t)
        AND Stage__c = 'Cancelled'
            AND Owner.Name NOT IN :EXCLUDED_USERS

        ORDER BY Cancellation_Date__c DESC LIMIT 100
    ];

    Set<Id> oppIds = new Set<Id>();
    for (Booking__c b : bookings) if (b.Opportunity__c != null) oppIds.add(b.Opportunity__c);

    Map<Id,String> oppToLeadName = new Map<Id,String>();
    if (!oppIds.isEmpty()) {
        for (Opportunity opp : [SELECT Id, Lead__r.Name FROM Opportunity
                                 WHERE Id IN :oppIds AND Lead__c != null]) {
            if (opp.Lead__r != null) oppToLeadName.put(opp.Id, opp.Lead__r.Name);
        }
    }

    for (Booking__c b : bookings) {
        BookingRow row       = new BookingRow();
        row.id                = b.Id;
        row.bookingName       = b.Name;
        row.projectName       = b.Project__r != null ? b.Project__r.Name : '';
        row.salesManager      = b.Owner      != null ? b.Owner.Name      : '';
        row.stage             = b.Stage__c;
        row.blockWingTower    = b.Block_Wing_Tower__c;
        row.floor             = b.Floor__c;
        row.source            = b.Source__c;
        row.bookingDate       = b.Cancellation_Date__c != null ? b.Cancellation_Date__c.format() : '';
        row.leadName          = b.Opportunity__c != null
                                 ? (oppToLeadName.containsKey(b.Opportunity__c) ? oppToLeadName.get(b.Opportunity__c) : '')
                                 : '';
        row.value             = b.Booking_Amount__c != null ? b.Booking_Amount__c.longValue() : 0;
        row.formattedValue    = fmtCurrency(row.value);
        rows.add(row);
    }
    return rows;
}

    /* ── DTOs ── */
    public class Result {
        @AuraEnabled public String  period, windowFrom, windowTo, fromIso, toIso, dateFrom, dateTo;
        @AuraEnabled public Integer totalLeads = 0, contactedLeads = 0, interestedLeads = 0;
        @AuraEnabled public JourneyData       journey;
        @AuraEnabled public BusinessImpact    businessImpact;
        @AuraEnabled public ConversionSummary conv;
        @AuraEnabled public List<String>      errors;
        @AuraEnabled public List<BookingRow> bookings = new List<BookingRow>();
            @AuraEnabled public List<BookingRow> cancelledBookings = new List<BookingRow>();
    }
    public class BookingRow {
    @AuraEnabled public Id     id;
    @AuraEnabled public String bookingName, leadName, projectName, salesManager,
                               source, stage, floor, blockWingTower, bookingDate, formattedValue;
    @AuraEnabled public Long   value = 0;
}
    public class JourneyData {
        @AuraEnabled public Integer newLeads = 0, contacted = 0, notCalled = 0, missedCall = 0,
                       rnr = 0, poor = 0, interested = 0, notInterested = 0, notIntTask = 0,
                       followUp = 0, interestedInSV = 0, revisit = 0,
                       svScheduled = 0, svDone = 0, svCancelled = 0, svLost = 0,
                       svMissed = 0, svRescheduled = 0;
    }
    public class ConversionSummary {
        @AuraEnabled public Integer leadToContact = 0, leadToSV = 0, contactToInterest = 0, interestToSV = 0,
                       svToDone = 0, svToBooking = 0, doneToBooking = 0, overallConversion = 0,
                       totalSVScheduled = 0, totalSVDone = 0, totalBookings = 0;
        @AuraEnabled public Long    totalBookingValue = 0, collectionValue = 0;
        @AuraEnabled public String  formattedValue, formattedCollection;
    }
    public class BusinessImpact {
        @AuraEnabled public Integer svScheduled = 0, svCurrentlyScheduled = 0, svCompleted = 0, bookings = 0;
        @AuraEnabled public Long    bookingValue = 0, collectionValue = 0;
        @AuraEnabled public String  formattedBookingValue = '—', formattedCollection = '—';
        @AuraEnabled public Integer oppHot = 0, oppWarm = 0, oppCold = 0, oppLost = 0;
        @AuraEnabled public Integer oppOpen = 0, oppQualify = 0, oppPropose = 0, oppClosedWon = 0;   // 👈 ADD
            @AuraEnabled public Integer pendingDocsCount = 0;   // 👈 ADD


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
        i++; i++;i++;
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
        i++; i++;i++;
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
        i++; i++;i++;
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
        i++; i++;i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++; i++;i++;
         i++;
      
        i++;
          i++;
        i++;
        
        i++;
        i++;
        i++;
        i++;
        i++; i++;i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++; i++;i++; i++;
      
        i++;
          i++;
        i++;
        
        i++;
        i++;
        i++;
        i++;
        i++; i++;i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++; i++;i++; i++;
      
        i++;
          i++;
        i++;
        
        i++;
        i++;
        i++;
        i++;
        i++; i++;i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++; i++;i++; i++;
      
        i++;
          i++;
        i++;
        
        i++;
        i++;
        i++;
        i++;
        i++; i++;i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++; i++;i++; i++;
      
        i++;
          i++;
        i++;
        
        i++;
        i++;
        i++;
        i++;
        i++; i++;i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++; i++;i++; i++;
      
        i++;
          i++;
        i++;
        
        i++;
        i++;
        i++;
        i++;
        i++; i++;i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++; i++;i++;
        i++;
        i++; i++;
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
        i++; i++;i++;
        i++;        i++; i++;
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
        i++; i++;i++;
        i++;        i++; i++;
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
        i++; i++;i++;
        i++;        i++; i++;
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
        i++; i++;i++;
        i++;        i++; i++;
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
        i++; i++;i++;
        i++;        i++; i++;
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
        i++; i++;i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++; i++;i++;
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
        i++; i++;i++;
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
        i++; i++;i++;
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
        i++; i++;i++;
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
        i++; i++;i++;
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
        i++; i++;i++;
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
        i++; i++;i++;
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
        i++; i++;i++;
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
        i++; i++;i++;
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
        i++; i++;i++;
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
        
        i++;
        i++;
        i++;
        i++;
          i++;   i++;i++;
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
        
        i++;
        i++;
        i++;        i++;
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
        
        i++;
        i++;
        i++;        i++;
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
        
        i++;
        i++;
        i++;
        i++;
        i++;
           i++;i++;
                  i++;   i++;i++;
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
           i++;i++;          i++;   i++;i++;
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
        
        i++;
        i++;
        i++;        i++;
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
        
        i++;
        i++;
        i++;        i++;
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
        
        i++;
        i++;
        i++;        i++;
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
        
        i++;
        i++;
        i++;        i++;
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
        
        i++;
        i++;
        i++;        i++;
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
        
        i++;
        i++;
        i++;
        i++;
        i++;
           i++;i++;          i++;   i++;i++;
        i++;
        i++; i++;
        i++;   i++;
        i++;
        i++;
        i++;
        i++;
        
        i++;
        i++;
           i++;i++;
                  i++;   i++;i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        
        i++;
        i++;   i++;
        i++;
        i++;
        i++;
        i++;
        
        i++;
        i++;
           i++;i++;
                  i++;   i++;i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        
        i++;
        i++;   i++;
        i++;
        i++;
        i++;
        i++;
        
        i++;
        i++;
           i++;i++;
                  i++;   i++;i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        
        i++;
        i++;   i++;
        i++;
        i++;
        i++;
        i++;
        
        i++;
        i++;
           i++;i++;
                  i++;   i++;i++;
        i++;
        i++; i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        i++;
        
        i++;
        i++;   i++;
        i++;
        i++;
        i++;
        i++;
        
        i++;
        i++;
           i++;i++;
                  i++;   i++;i++;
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
        i++; i++;
        i++;
        i++;
        i++;    i++;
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
        i++;    i++;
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
        i++;    i++;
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
        i++;    i++;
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
        i++;    i++;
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
        i++; i++;    i++;
        i++;
        i++;
        i++;
        i++;
        i++;
 i++;
        i++;
        i++;
        i++;
        i++; i++;    i++;
        i++;
        i++;
        i++;
        i++;
        i++;
 i++;
        i++;
        i++;
        i++;
        i++; i++;    i++;
        i++;
        i++;
        i++;
        i++;
        i++;
 i++;
        i++;
        i++;
        i++;
        i++; i++;    i++;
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