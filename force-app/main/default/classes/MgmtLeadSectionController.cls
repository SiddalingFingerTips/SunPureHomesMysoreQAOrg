/**
 * MgmtLeadSectionController
 * ─────────────────────────
 * Leads tab of the Management Dashboard app.
 * Lead aggregates + lead-cohort engagement tiles (SV / call dispositions).
 *
 * Window logic (server-side). Business-day cutoff = 5:30 PM IST = 12:00 UTC.
 *   today : previous cutoff → next cutoff
 *   week  : (weekFrom − 1 day) 5:30 PM → weekTo 5:30 PM   [mirrors original _range()]
 *   month : last day of prev(selMonth) 5:30 PM → last day of selMonth 5:30 PM
 *
 * Row-limit safety:
 *   • Lead splits are GROUP BY aggregates (rows = #groups).
 *   • Engagement: one Id-only cohort query, COUNT() SV queries, and a Task query
 *     pre-filtered to Sub_Status__c IN ('RnR','Follow-Up','Poor') so only
 *     disposition tasks are read — not full call history.
 */
public without sharing class MgmtLeadSectionController {

    private static final Integer CUT_HOUR_UTC = 13;   // 5:30 PM IST
    private static final Integer CUT_MIN_UTC  = 0;

    private static DateTime cutoff(Date d) {
        return DateTime.newInstanceGmt(d, Time.newInstance(CUT_HOUR_UTC, CUT_MIN_UTC, 0, 0));
    }

    private static final Set<String> EXCLUDED_USERS = new Set<String>{ 'Balaji Shanmugam' };
    @TestVisible
    private static DateTime[] resolveWindow(String period, String weekFrom, String weekTo,
                                            Integer selMonth, Integer selYear) {
        DateTime nowDT    = System.now();
        Date     todayGmt = nowDT.dateGmt();
        DateTime todayCut = cutoff(todayGmt);

        DateTime f; DateTime t;

        if (period == 'week') {
            // Defaults: current business week (today back 6 days)
            Date fromD = todayGmt.addDays(-6);
            Date toD   = todayGmt;
            try { if (String.isNotBlank(weekFrom)) fromD = Date.valueOf(weekFrom.substring(0,10)); } catch (Exception e) {}
            try { if (String.isNotBlank(weekTo))   toD   = Date.valueOf(weekTo.substring(0,10));   } catch (Exception e) {}
            if (toD < fromD) toD = fromD.addDays(6);
            f = cutoff(fromD.addDays(-1));      // day before From, 5:30 PM  (original pattern)
            t = cutoff(toD);                    // To date, 5:30 PM

        } else if (period == 'month') {
            Integer m = (selMonth != null && selMonth >= 1 && selMonth <= 12)
                        ? selMonth : todayGmt.month();
            Integer y = (selYear != null && selYear > 2000) ? selYear : todayGmt.year();
            Date firstOfMonth = Date.newInstance(y, m, 1);
            f = cutoff(firstOfMonth.addDays(-1));
            t = cutoff(firstOfMonth.addMonths(1).addDays(-1));

        } else {                                // 'today' (default)
            if (nowDT < todayCut) { f = cutoff(todayGmt.addDays(-1)); t = todayCut; }
            else                  { f = todayCut;                     t = cutoff(todayGmt.addDays(1)); }
        }
        return new DateTime[]{ f, t };
    }

    @AuraEnabled(cacheable=false)
    public static String getLeadSection(String period, String weekFrom, String weekTo,
                                        Integer selMonth, Integer selYear) {
        if (String.isBlank(period)) period = 'today';
        DateTime[] w = resolveWindow(period, weekFrom, weekTo, selMonth, selYear);
        DateTime f = w[0], t = w[1];

        Result r = new Result();
        r.errors      = new List<String>();
        r.period      = period;
        r.windowFrom  = f.format('dd MMM yyyy, hh:mm a', 'Asia/Kolkata');
        r.windowTo    = t.format('dd MMM yyyy, hh:mm a', 'Asia/Kolkata');

        /* 1. Status split — feeds tiles AND chart */
        try {
            for (AggregateResult ar : [
                SELECT Status s, COUNT(Id) c FROM Lead
                WHERE CreatedDate >= :f AND CreatedDate <= :t
                    AND Owner.Name NOT IN :EXCLUDED_USERS

                GROUP BY Status
            ]) {
                String  st  = (String)  ar.get('s');
                Integer cnt = (Integer) ar.get('c');
                r.totalLeads += cnt;

                SplitRow row = new SplitRow();
                row.label = String.isBlank(st) ? 'Blank' : st;
                row.count = cnt;
                r.statusSplit.add(row);

                if      (st == 'New')                                      r.newLeads      += cnt;
                else if (st == 'Contacted')                                r.contacted     += cnt;
                else if (st == 'Interested')                               r.interested    += cnt;
                else if (st == 'Not Interested' || st == 'Not interested') r.notInterested += cnt;
            }
        } catch (Exception e) { r.errors.add('statusSplit: ' + e.getMessage()); }

        /* 2. Source split */
        try {
            for (AggregateResult ar : [
                SELECT LeadSource s, COUNT(Id) c FROM Lead
                WHERE CreatedDate >= :f AND CreatedDate <= :t
                    AND Owner.Name NOT IN :EXCLUDED_USERS

                GROUP BY LeadSource ORDER BY COUNT(Id) DESC LIMIT 15
            ]) {
                SplitRow row = new SplitRow();
                String src = (String) ar.get('s');
                row.label = String.isBlank(src) ? 'Unknown' : src;
                row.count = (Integer) ar.get('c');
                r.sourceSplit.add(row);
            }
        } catch (Exception e) { r.errors.add('sourceSplit: ' + e.getMessage()); }

        /* 3. City split */
        try {
            for (AggregateResult ar : [
                SELECT City__c s, COUNT(Id) c FROM Lead
                WHERE CreatedDate >= :f AND CreatedDate <= :t
                    AND Owner.Name NOT IN :EXCLUDED_USERS

                GROUP BY City__c ORDER BY COUNT(Id) DESC LIMIT 10
            ]) {
                SplitRow row = new SplitRow();
                String cty = (String) ar.get('s');
                row.label = String.isBlank(cty) ? 'Unknown' : cty;
                row.count = (Integer) ar.get('c');
                r.citySplit.add(row);
            }
        } catch (Exception e) { r.errors.add('citySplit: ' + e.getMessage()); }
                  /* 3b. Rating split */
try {
    List<SplitRow> ratingRows = new List<SplitRow>();
    for (AggregateResult ar : [
        SELECT Rating s, COUNT(Id) c FROM Lead
        WHERE CreatedDate >= :f AND CreatedDate <= :t
            AND Owner.Name NOT IN :EXCLUDED_USERS

        GROUP BY Rating ORDER BY COUNT(Id) DESC
    ]) {
        SplitRow row = new SplitRow();
        String rt = (String) ar.get('s');
        row.label = String.isBlank(rt) ? 'N/A' : rt;
        row.count = (Integer) ar.get('c');
        ratingRows.add(row);
    }

    // N/A-a last-ku push pannu
    SplitRow naRow = null;
    List<SplitRow> orderedRating = new List<SplitRow>();
    for (SplitRow row : ratingRows) {
        if (row.label == 'N/A') { naRow = row; }
        else { orderedRating.add(row); }
    }
    if (naRow != null) orderedRating.add(naRow);

    r.ratingSplit = orderedRating;
} catch (Exception e) { r.errors.add('ratingSplit: ' + e.getMessage()); }

        /* 4. Engagement row — lead-cohort scoped */
        try {
            Set<Id> leadIds = new Map<Id,Lead>([
                SELECT Id FROM Lead
                WHERE CreatedDate >= :f AND CreatedDate <= :t
                    AND Owner.Name NOT IN :EXCLUDED_USERS
LIMIT 49000
            ]).keySet();

            if (!leadIds.isEmpty()) {
                // SV Scheduled = still-open visits: Scheduled + Rescheduled
                r.svScheduled = [
                    SELECT COUNT() FROM Site_Visit__c
                    WHERE Lead__c IN :leadIds
                    AND Status__c IN ('Scheduled','Rescheduled')
                ];
                // SV Done = Completed
                r.svDone = [
                    SELECT COUNT() FROM Site_Visit__c
                    WHERE Lead__c IN :leadIds AND Status__c = 'Completed'
                ];

                 // RNR / Follow-Up / Poor — from Lead.Customer_Response__c directly
                for (Lead ld : [
                    SELECT Id, Customer_Response__c FROM Lead
                    WHERE Id IN :leadIds
                ]) {
                    String resp = ld.Customer_Response__c;
                    if      (resp == 'RnR')       r.rnr++;
                    else if (resp == 'Follow-Up') r.followUp++;
                    else if (resp == 'Poor')      r.poor++;
                }
            }
        } catch (Exception e) { r.errors.add('engagement: ' + e.getMessage()); }

        for (SplitRow s : r.statusSplit) s.pct = pct(s.count, r.totalLeads);
        for (SplitRow s : r.sourceSplit) s.pct = pct(s.count, r.totalLeads);
        for (SplitRow s : r.citySplit)   s.pct = pct(s.count, r.totalLeads);
        for (SplitRow s : r.ratingSplit) s.pct = pct(s.count, r.totalLeads);   // ★ ADD

        return JSON.serialize(r);
    }

    private static Integer pct(Integer part, Integer whole) {
        if (whole == null || whole == 0 || part == null) return 0;
        return (Integer) Math.round(part * 100.0 / whole);
    }

    public class Result {
        @AuraEnabled public String  period;
        @AuraEnabled public String  windowFrom;
        @AuraEnabled public String  windowTo;
        @AuraEnabled public Integer totalLeads    = 0;
        @AuraEnabled public Integer newLeads      = 0;
        @AuraEnabled public Integer contacted     = 0;
        @AuraEnabled public Integer interested    = 0;
        @AuraEnabled public Integer notInterested = 0;
        @AuraEnabled public Integer svScheduled   = 0;
        @AuraEnabled public Integer svDone        = 0;
        @AuraEnabled public Integer rnr           = 0;
        @AuraEnabled public Integer followUp      = 0;
        @AuraEnabled public Integer poor          = 0;
        @AuraEnabled public List<SplitRow> statusSplit = new List<SplitRow>();
        @AuraEnabled public List<SplitRow> sourceSplit = new List<SplitRow>();
        @AuraEnabled public List<SplitRow> citySplit   = new List<SplitRow>();
        @AuraEnabled public List<SplitRow> ratingSplit = new List<SplitRow>();   // ★ ADD
        @AuraEnabled public List<String>   errors;
    }

    public class SplitRow {
        @AuraEnabled public String  label;
        @AuraEnabled public Integer count = 0;
        @AuraEnabled public Integer pct   = 0;
    }
    
    /**
     * Drill-down: underlying Lead rows for the window (5:30 PM IST business window).
     * filterType: 'all' | 'status' (filterValue = Lead Status)
     *           | 'source' (filterValue = LeadSource, 'Unknown' → blank)
     *           | 'city'   (filterValue = City__c,   'Unknown' → blank)
     */
    @AuraEnabled(cacheable=false)
    public static String getLeadDrill(String period, String weekFrom, String weekTo,
                                      Integer selMonth, Integer selYear,
                                      String filterType, String filterValue) {
        if (String.isBlank(period)) period = 'today';
        DateTime[] w = resolveWindow(period, weekFrom, weekTo, selMonth, selYear);
        DateTime f = w[0], t = w[1];

        DrillResult out = new DrillResult();
        out.rows = new List<DrillRow>();
        out.errors = new List<String>();

        try {
            String soql =
                'SELECT Id, Name, Status, LeadSource, Lead_Sub_Source__c, City__c, ' +
                 'Customer_Response__c, ' + 
                'Phone, Email, Owner.Name, Project_Name__c, CreatedDate ' +
                'FROM Lead WHERE CreatedDate >= :f AND CreatedDate <= :t ' +
                'AND Owner.Name NOT IN :EXCLUDED_USERS '; 

            String v = filterValue;
            Boolean unknown = (v == 'Unknown' || v == 'Blank' || v == 'N/A');

            if (filterType == 'status' && String.isNotBlank(v)) {
                if (v == 'Not Interested') {
                    soql += 'AND Status IN (\'Not Interested\',\'Not interested\') ';
                } else if (unknown) {
                    soql += 'AND Status = null ';
                } else {
                    soql += 'AND Status = :v ';
                }
            } else if (filterType == 'source' && String.isNotBlank(v)) {
                soql += unknown ? 'AND LeadSource = null ' : 'AND LeadSource = :v ';
            } else if (filterType == 'city' && String.isNotBlank(v)) {
                soql += unknown ? 'AND City__c = null ' : 'AND City__c = :v ';
            }else if (filterType == 'rating' && String.isNotBlank(v)) {          // ★ ADD
    soql += unknown ? 'AND Rating = null ' : 'AND Rating = :v ';       // ★ ADD
}

            soql += 'ORDER BY CreatedDate DESC LIMIT 500';

            for (Lead l : (List<Lead>) Database.query(soql)) {
                DrillRow r = new DrillRow();
                r.id      = l.Id;
                r.name    = l.Name;
                r.status  = l.Status;
                r.source  = String.isBlank(l.LeadSource) ? 'Unknown' : l.LeadSource;
                r.city    = String.isBlank(l.City__c) ? '—' : l.City__c;
                r.phone   = l.Phone;
                r.email   = l.Email;
                r.owner   = l.Owner != null ? l.Owner.Name : '';
                r.project = l.Project_Name__c;
                                r.customerResponse = String.isBlank(l.Customer_Response__c) ? '—' : l.Customer_Response__c;  // ★ ADD THIS

                r.created = l.CreatedDate.format('dd MMM yyyy, hh:mm a', 'Asia/Kolkata');
                out.rows.add(r);
            }
        } catch (Exception e) { out.errors.add('drill: ' + e.getMessage()); }

        return JSON.serialize(out);
    }


        /**
     * Engagement drill: SV Scheduled/Done + RNR/Follow-Up/Poor.
     * filterType: 'svScheduled' | 'svDone' | 'rnr' | 'followUp' | 'poor'
     */
    @AuraEnabled(cacheable=false)
    public static String getEngagementDrill(String period, String weekFrom, String weekTo,
                                             Integer selMonth, Integer selYear, String filterType) {
        if (String.isBlank(period)) period = 'today';
        DateTime[] w = resolveWindow(period, weekFrom, weekTo, selMonth, selYear);
        DateTime f = w[0], t = w[1];

        DrillResult out = new DrillResult();
        out.rows = new List<DrillRow>();
        out.errors = new List<String>();

        try {
            Set<Id> leadIds = new Map<Id,Lead>([
                SELECT Id FROM Lead
                WHERE CreatedDate >= :f AND CreatedDate <= :t 
                    AND Owner.Name NOT IN :EXCLUDED_USERS
LIMIT 49000
            ]).keySet();

            Set<Id> matchIds = new Set<Id>();

            if (!leadIds.isEmpty()) {
                if (filterType == 'svScheduled' || filterType == 'svDone') {
                    List<String> statuses = (filterType == 'svScheduled')
                        ? new List<String>{ 'Scheduled', 'Rescheduled' }
                        : new List<String>{ 'Completed' };

                    for (Site_Visit__c sv : [
                        SELECT Lead__c FROM Site_Visit__c
                        WHERE Lead__c IN :leadIds AND Status__c IN :statuses
                    ]) {
                        if (sv.Lead__c != null) matchIds.add(sv.Lead__c);
                    }

                }    else if (filterType == 'rnr' || filterType == 'followUp' || filterType == 'poor') {
                    String targetResp = (filterType == 'rnr')      ? 'RnR'
                                       : (filterType == 'followUp') ? 'Follow-Up' : 'Poor';

                    for (Lead ld : [
                        SELECT Id, Customer_Response__c FROM Lead
                        WHERE Id IN :leadIds AND Customer_Response__c = :targetResp
                    ]) {
                        matchIds.add(ld.Id);
                    }
                }            }

            if (!matchIds.isEmpty()) {
                for (Lead l : [
                    SELECT Id, Name, Status, LeadSource, City__c, Phone, Email,
                                               Customer_Response__c,                              // ★ ADD

                           Owner.Name, Project_Name__c, CreatedDate
                    FROM Lead WHERE Id IN :matchIds
                    ORDER BY CreatedDate DESC LIMIT 500
                ]) {
                    DrillRow r = new DrillRow();
                    r.id      = l.Id;
                    r.name    = l.Name;
                    r.status  = l.Status;
                    r.source  = String.isBlank(l.LeadSource) ? 'Unknown' : l.LeadSource;
                    r.city    = String.isBlank(l.City__c) ? '—' : l.City__c;
                    r.phone   = l.Phone;
                    r.email   = l.Email;
                    r.owner   = l.Owner != null ? l.Owner.Name : '';
                    r.project = l.Project_Name__c;
                                        r.customerResponse = String.isBlank(l.Customer_Response__c) ? '—' : l.Customer_Response__c;  // ★ ADD

                    r.created = l.CreatedDate.format('dd MMM yyyy, hh:mm a', 'Asia/Kolkata');
                    out.rows.add(r);
                }
            }
        } catch (Exception e) { out.errors.add('engagementDrill: ' + e.getMessage()); }

        return JSON.serialize(out);
    }


        /**
     * SV drill: returns Site_Visit__c records with visit-specific details.
     * filterType: 'svScheduled' | 'svDone'
     */
 @AuraEnabled(cacheable=false)
public static String getSiteVisitDrill(String period, String weekFrom, String weekTo,
                                        Integer selMonth, Integer selYear, String filterType,
                                        String ownerName, String ownerScope) {
    if (String.isBlank(period)) period = 'today';
    DateTime[] w = resolveWindow(period, weekFrom, weekTo, selMonth, selYear);
    DateTime f = w[0], t = w[1];

    DrillResult out = new DrillResult();
    out.rows = new List<DrillRow>();
    out.errors = new List<String>();

    try {
        Set<Id> leadIds = new Map<Id,Lead>([
            SELECT Id FROM Lead
            WHERE CreatedDate >= :f AND CreatedDate <= :t
                AND Owner.Name NOT IN :EXCLUDED_USERS
LIMIT 49000
        ]).keySet();

        if (!leadIds.isEmpty()) {
            List<String> statuses;
            if      (filterType == 'svScheduled') statuses = new List<String>{ 'Scheduled', 'Rescheduled' };
            else if (filterType == 'svDone')       statuses = new List<String>{ 'Completed' };
            else if (filterType == 'cancelled')    statuses = new List<String>{ 'Cancelled', 'Canceled' };
            else if (filterType == 'lost')         statuses = new List<String>{ 'Not Interested' };
            else                                    statuses = new List<String>{ 'Completed' };

          
String soql =
    'SELECT Id, Name, Status__c, Visit_Type__c, Visit_Number__c, ' +
    'Scheduled_Date_Time__c, Re_scheduled_Date_Time__c, Completed_Date_Time__c, ' +
    'Phone__c, Email__c, Site_Visit_Remarks__c, ' +
    'Lead__c, Lead__r.Name, Lead__r.City__c, Lead__r.Customer_Response__c, ' +
    'Project__c, Project__r.Name, ' +
    'Owner.Name, CreatedDate ' +
    'FROM Site_Visit__c ' +
    'WHERE Lead__c IN :leadIds ';

if (filterType == 'open') {
    soql += 'AND (Status__c = null OR Status__c NOT IN (\'Completed\',\'Cancelled\',\'Canceled\',\'Not Interested\')) ';
} else {
    soql += 'AND Status__c IN :statuses ';
}

if (String.isNotBlank(ownerName)) {
    Boolean useLeadOwner = (ownerScope == 'lead');   // coordinator = Lead's owner, manager = SV's own owner
    if (ownerName == 'Unassigned') {
        soql += useLeadOwner ? 'AND Lead__r.Owner.Name = null ' : 'AND Owner.Name = null ';
    } else {
        soql += useLeadOwner ? 'AND Lead__r.Owner.Name = :ownerName ' : 'AND Owner.Name = :ownerName ';
    }
}
            soql += 'ORDER BY Scheduled_Date_Time__c DESC NULLS LAST LIMIT 500';

            for (Site_Visit__c sv : (List<Site_Visit__c>) Database.query(soql)) {
                    DrillRow r = new DrillRow();
                    r.id      = sv.Lead__c;       
                                        r.svId    = sv.Id;          // ★ ADD THIS LINE
                                 // lead record link
                    r.name    = sv.Lead__r != null ? sv.Lead__r.Name : '';
                    r.phone   = sv.Phone__c;                                       // SV's own phone
                    r.project = sv.Project__r != null ? sv.Project__r.Name : '';
                    r.city    = sv.Lead__r != null && String.isNotBlank(sv.Lead__r.City__c)
                                ? sv.Lead__r.City__c : '—';
                    r.source  = sv.Visit_Type__c;                                  // Visit Type shown here
                    r.status  = sv.Status__c;
                    r.owner   = sv.Owner != null ? sv.Owner.Name : '';
                 r.customerResponse = (sv.Lead__r != null && String.isNotBlank(sv.Lead__r.Customer_Response__c))
                                          ? sv.Lead__r.Customer_Response__c : '—';

                    // relevant date depends on status
                    DateTime relevantDt = (filterType == 'svDone')
                        ? sv.Completed_Date_Time__c
                        : (sv.Status__c == 'Rescheduled' && sv.Re_scheduled_Date_Time__c != null
                           ? sv.Re_scheduled_Date_Time__c : sv.Scheduled_Date_Time__c);

                    r.created = relevantDt != null
                                ? relevantDt.format('dd MMM yyyy, hh:mm a', 'Asia/Kolkata')
                                : '';
                    out.rows.add(r);
                }
            }
        } catch (Exception e) { out.errors.add('siteVisitDrill: ' + e.getMessage()); }

        return JSON.serialize(out);
    }

    public class DrillResult {
        @AuraEnabled public List<DrillRow> rows;
        @AuraEnabled public List<String>   errors;
    }
    public class DrillRow {
        @AuraEnabled public Id     id;
                @AuraEnabled public Id     svId;        // NEW — Site_Visit__c record id

        @AuraEnabled public String name;
        @AuraEnabled public String status;
        @AuraEnabled public String source;
        @AuraEnabled public String city;
        @AuraEnabled public String phone;
        @AuraEnabled public String email;
        @AuraEnabled public String owner;
        @AuraEnabled public String project;
                @AuraEnabled public String customerResponse;   // ★ ADD THIS

        @AuraEnabled public String created;
    }
}