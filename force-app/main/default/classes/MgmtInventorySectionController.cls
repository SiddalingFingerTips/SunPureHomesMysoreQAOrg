/**
 * MgmtInventorySectionController
 * ──────────────────────────────
 * Bookings Done + Project-wise Summary + Project-wise Inventory tab.
 * Mirrors AdminDashboardController getBookings / getProjectWise / getInventory.
 * Window logic identical to the other Mgmt tabs (5:30 PM IST = 12:00 UTC).
 */
public without sharing class MgmtInventorySectionController {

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

    private static String fmtCurrency(Long v) {
        if (v == null || v == 0) return '—';
        Decimal d = Decimal.valueOf(v);
        if (v >= 10000000) return '₹' + (d/10000000).setScale(2) + ' Cr';
        if (v >= 100000)   return '₹' + (d/100000).setScale(1)   + ' L';
        return '₹' + v;
    }

    @AuraEnabled(cacheable=false)
    public static String getInventorySection(String period, String weekFrom, String weekTo,
                                             Integer selMonth, Integer selYear) {
        if (String.isBlank(period)) period = 'today';
        DateTime[] w = resolveWindow(period, weekFrom, weekTo, selMonth, selYear);
        DateTime f = w[0], t = w[1];

        Result r = new Result();
        r.errors      = new List<String>();
        r.period      = period;
        r.windowFrom  = f.format('dd MMM yyyy, hh:mm a', 'Asia/Kolkata');
        r.windowTo    = t.format('dd MMM yyyy, hh:mm a', 'Asia/Kolkata');

        /* ── Bookings (window-scoped, newest 100) ── */
        try {
            List<Booking__c> bookings = [
                SELECT Id, Name, Project__r.Name, Owner.Name,
                       Stage__c, Booking_Amount__c, Block_Wing_Tower__c,
                       Floor__c, Source__c, Date_of_Booking__c,
                       Opportunity__c, Opportunity__r.Name
                FROM Booking__c
                WHERE CreatedDate >= :f AND CreatedDate <= :t
                    AND Owner.Name NOT IN :EXCLUDED_USERS

                ORDER BY CreatedDate DESC LIMIT 100
            ];

            Set<Id> oppIds = new Set<Id>();
            for (Booking__c b : bookings) {
                if (b.Opportunity__c != null) oppIds.add(b.Opportunity__c);
            }
            Map<Id,String> oppToLeadName = new Map<Id,String>();
            if (!oppIds.isEmpty()) {
                for (Opportunity opp : [
                    SELECT Id, Lead__r.Name FROM Opportunity
                    WHERE Id IN :oppIds AND Lead__c != null
                ]) {
                    if (opp.Lead__r != null) oppToLeadName.put(opp.Id, opp.Lead__r.Name);
                }
            }

            Long totalValue = 0;
            for (Booking__c b : bookings) {
                BookingRow row     = new BookingRow();
                row.id             = b.Id;
                row.bookingName    = b.Name;
                row.projectName    = b.Project__r != null ? b.Project__r.Name : '';
                row.salesManager   = b.Owner      != null ? b.Owner.Name      : '';
                row.stage          = b.Stage__c;
                row.blockWingTower = b.Block_Wing_Tower__c;
                row.floor          = b.Floor__c;
                row.source         = b.Source__c;
                row.bookingDate    = b.Date_of_Booking__c != null
                    ? b.Date_of_Booking__c.format() : '';
                row.leadName       = b.Opportunity__c != null
                                   ? (oppToLeadName.containsKey(b.Opportunity__c)
                                      ? oppToLeadName.get(b.Opportunity__c) : '')
                                   : '';
                row.value          = b.Booking_Amount__c != null ? b.Booking_Amount__c.longValue() : 0;
                row.formattedValue = fmtCurrency(row.value);
                totalValue        += row.value;
                r.bookings.add(row);
            }
            r.totalBookings       = r.bookings.size();
            r.totalValue          = totalValue;
            r.formattedTotalValue = fmtCurrency(totalValue);
        } catch (Exception e) { r.errors.add('bookings: ' + e.getMessage()); }

        /* ── Conversion chips (Lead→Booking, SV→Booking) ── */
        try {
            Integer leadsInWindow = [
                SELECT COUNT() FROM Lead WHERE CreatedDate >= :f AND CreatedDate <= :t
                    AND Owner.Name NOT IN :EXCLUDED_USERS

            ];
            Integer svDone = [
                SELECT COUNT() FROM Site_Visit__c
                WHERE Completed_Date_Time__c >= :f AND Completed_Date_Time__c <= :t
                AND Status__c = 'Completed'
                    AND Owner.Name NOT IN :EXCLUDED_USERS

            ];
            r.leadToBookingPct = (leadsInWindow > 0)
                ? (Integer) Math.round(100.0 * r.totalBookings / leadsInWindow) : 0;
            r.svToBookingPct = (svDone > 0)
                ? (Integer) Math.round(100.0 * r.totalBookings / svDone) : 0;
        } catch (Exception e) { r.errors.add('conv: ' + e.getMessage()); }

        /* ── Project-wise summary (mirrors MgmtSourceMatrixController exactly) ── */
        try {
            Map<String,ProjectRow> pm = new Map<String,ProjectRow>();
            Map<Id,Id> leadProj = new Map<Id,Id>();
            Set<Id> projIds = new Set<Id>();

                  for (Lead l : [
              SELECT Id, Project__c, Customer_Response__c, Status, Owner.Name
    FROM Lead
    WHERE CreatedDate >= :f AND CreatedDate <= :t
    AND Owner.Name NOT IN :EXCLUDED_USERS
    LIMIT 50000
            ]) {
                // leads without a project fall into a synthetic NO_PROJECT bucket
                // (Id can't hold this, so leadProj is keyed by lead Id -> project Id or null)
                Id pidKey = l.Project__c;   // may be null — that's fine, used only as a map key below
                leadProj.put(l.Id, pidKey);
                String pmKey = (pidKey != null) ? String.valueOf(pidKey) : 'NO_PROJECT';
                if (pidKey != null) projIds.add(pidKey);

                if (!pm.containsKey(pmKey)) {
                    ProjectRow p = new ProjectRow();
                    p.projectName = (pidKey != null) ? String.valueOf(pidKey) : 'No Project';
                    pm.put(pmKey, p);
                }
                ProjectRow p = pm.get(pmKey);
                p.leads++;

                String resp = l.Customer_Response__c;
                if      (resp == 'Follow-Up')                    p.followUp++;
                else if (resp == 'RnR')                           p.rnr++;
                else if (resp == 'Interested In Site Visit')      p.interestedSV++;
                else if (resp == 'Poor')                           p.poor++;

                if (l.Status == 'Not Interested' || l.Status == 'Not interested') p.notInterested++;
            }

                       if (!leadProj.isEmpty()) {

                for (Site_Visit__c sv : [
                    SELECT Lead__c, Status__c FROM Site_Visit__c
                    WHERE Lead__c IN :leadProj.keySet() LIMIT 50000
                ]) {
                    if (sv.Lead__c == null || !leadProj.containsKey(sv.Lead__c)) continue;
                    Id pidRaw = leadProj.get(sv.Lead__c);
                    ProjectRow p = pm.get(pidRaw != null ? String.valueOf(pidRaw) : 'NO_PROJECT');
                    if (p == null) continue;
                    if (sv.Status__c == 'Scheduled' || sv.Status__c == 'Rescheduled') p.svScheduled++;
                    if (sv.Status__c == 'Completed') p.svDone++;
                }

                for (Booking__c b : [
                    SELECT Opportunity__r.Lead__c FROM Booking__c
                    WHERE Opportunity__r.Lead__c IN :leadProj.keySet() LIMIT 50000
                ]) {
                    Id lid = b.Opportunity__r != null ? b.Opportunity__r.Lead__c : null;
                    if (lid == null || !leadProj.containsKey(lid)) continue;
                    Id pidRaw2 = leadProj.get(lid);
                    ProjectRow p = pm.get(pidRaw2 != null ? String.valueOf(pidRaw2) : 'NO_PROJECT');
                    if (p != null) p.bookings++;
                }

                if (!projIds.isEmpty()) {
                    for (Project__c pr : [SELECT Id, Name FROM Project__c WHERE Id IN :projIds]) {
                        if (pm.containsKey(String.valueOf(pr.Id))) pm.get(String.valueOf(pr.Id)).projectName = pr.Name;
                    }
                }

                // merge synthetic NO_PROJECT bucket into a real project row literally
                // named "No Project" if one exists, so the count doesn't split into two rows
                if (pm.containsKey('NO_PROJECT')) {
                    ProjectRow synthetic = pm.get('NO_PROJECT');
                    ProjectRow target = null;
                    for (ProjectRow existing : pm.values()) {
                        if (existing != synthetic && existing.projectName != null
                            && existing.projectName.trim().equalsIgnoreCase('No Project')) {
                            target = existing;
                            break;
                        }
                    }
                    if (target != null) {
                        target.leads         += synthetic.leads;
                        target.svScheduled   += synthetic.svScheduled;
                        target.svDone        += synthetic.svDone;
                        target.bookings      += synthetic.bookings;
                        target.rnr           += synthetic.rnr;
                        target.followUp      += synthetic.followUp;
                        target.notInterested += synthetic.notInterested;
                        target.poor          += synthetic.poor;
                        target.interestedSV  += synthetic.interestedSV;
                        pm.remove('NO_PROJECT');
                    }
                }

                for (ProjectRow p : pm.values()) {
                    p.convPct        = p.leads  > 0 ? (Integer) Math.round(100.0 * p.bookings / p.leads)  : 0;
                    p.leadToSvPct    = p.leads  > 0 ? (Integer) Math.round(100.0 * p.svDone   / p.leads)  : 0;
                    p.svToBookingPct = p.svDone > 0 ? (Integer) Math.round(100.0 * p.bookings / p.svDone) : 0;
                    r.projects.add(p);
                }
                for (Integer i = 0; i < r.projects.size(); i++)
                    for (Integer j = i + 1; j < r.projects.size(); j++)
                        if (r.projects[j].leads > r.projects[i].leads) {
                            ProjectRow tmp = r.projects[i];
                            r.projects[i] = r.projects[j];
                            r.projects[j] = tmp;
                        }
            }
        } catch (Exception e) { r.errors.add('projects: ' + e.getMessage()); }

        /* ── Inventory (LIVE, not period filtered) ── */
        try {
            Map<String,Schema.SObjectType> gd = Schema.getGlobalDescribe();
            if (gd.containsKey('Unit__c')) {
                Map<String,Schema.SObjectField> fm = gd.get('Unit__c').getDescribe().fields.getMap();

                List<String> projFields = new List<String>();
                for (String fld : new List<String>{'Project_Lookup__c','Project__c','Project_Name__c'})
                    if (fm.containsKey(fld.toLowerCase())) projFields.add(fld);

                if (!projFields.isEmpty()) {
                    String statF = fm.containsKey('booking_status__c') ? 'Booking_Status__c'
                                 : (fm.containsKey('status__c') ? 'Status__c' : null);

                    String sel = String.join(projFields, ', ');
                    if (statF != null) sel += ', ' + statF;
                    String q = 'SELECT ' + sel + ' FROM Unit__c LIMIT 50000';

                    r.inventory = buildInventory(Database.query(q), projFields, statF);
                }
            }
        } catch (Exception e) { r.errors.add('inventory: ' + e.getMessage()); }

        return JSON.serialize(r);
    }

    @TestVisible
    private static List<InventoryRow> buildInventory(List<SObject> units,
                                                     List<String> projFields, String statF) {
        Map<String,InventoryRow> invMap = new Map<String,InventoryRow>();
        Set<Id> projIds = new Set<Id>();

        for (SObject u : units) {
            String pid = null;
            for (String pf : projFields) {
                Object v = u.get(pf);
                if (v != null && String.isNotBlank(String.valueOf(v))) { pid = String.valueOf(v); break; }
            }
            if (pid == null) continue;
            String st = (statF != null) ? (String)u.get(statF) : null;

            String pname = null;
            if (pid.contains('</a>') || pid.contains('<a ')) {
                Matcher mTxt = Pattern.compile('>([^<]+)</a>').matcher(pid);
                if (mTxt.find()) pname = mTxt.group(1).trim();
                Matcher mId = Pattern.compile('/([a-zA-Z0-9]{15,18})').matcher(pid);
                if      (mId.find())     pid = mId.group(1);
                else if (pname != null)  pid = pname;
            }

            if (pid.length() == 15 || pid.length() == 18) {
                try { projIds.add((Id)pid); } catch (Exception ignore) {}
            }
            if (!invMap.containsKey(pid)) {
                InventoryRow ir = new InventoryRow();
                ir.projectName = (pname != null ? pname : pid);
                invMap.put(pid, ir);
            }
            InventoryRow row = invMap.get(pid);
            row.total += 1;
            String s = st != null ? st.trim().toLowerCase() : '';
            if      (s == 'unsold' || s == 'available' || s == 'open')
                row.available += 1;
            else if (s == 'sold' || s.contains('book'))
                row.booked  += 1;
            else if (s == 'blocked' || s.contains('block') || s == 'not open'
                     || s.contains('hold') || s.contains('reserv'))
                row.blocked += 1;
            else
                row.available += 1;
        }

        if (!projIds.isEmpty()) {
            for (Project__c p : [SELECT Id, Name FROM Project__c WHERE Id IN :projIds]) {
                if (invMap.containsKey(p.Id)) invMap.get(p.Id).projectName = p.Name;
            }
        }

        List<InventoryRow> rows = new List<InventoryRow>();
        for (InventoryRow ir : invMap.values()) {
            ir.availablePct = ir.total > 0
                ? (Integer) Math.round(100.0 * ir.available / ir.total) : 0;
            rows.add(ir);
        }
        return rows;
    }
    
    /* ── Project-wise "View all" drill: leads in the same window, optionally
          filtered to one project. Mirrors AdminDashboardController.leadDetails
          for type='total'. LIMIT 500 + bounded task query keeps it under 50k. ── */
    @AuraEnabled(cacheable=false)
    public static String getProjectLeadDetails(String period, String weekFrom, String weekTo,
                                               Integer selMonth, Integer selYear, String projectId) {
        if (String.isBlank(period)) period = 'today';
        DateTime[] w = resolveWindow(period, weekFrom, weekTo, selMonth, selYear);
        DateTime f = w[0], t = w[1];

        LeadDetailResult res = new LeadDetailResult();
        res.rows = new List<LeadDetailRow>();
        try {
            Id projId = null;
            if (String.isNotBlank(projectId)) {
                try { projId = (Id) projectId; } catch (Exception e) { projId = null; }
            }
String wh = 'CreatedDate >= :f AND CreatedDate <= :t AND Owner.Name NOT IN :EXCLUDED_USERS';
            if (projId != null) wh += ' AND Project__c = :projId';
            String soql = 'SELECT Id, Name, Phone, Email, LeadSource, Status, Owner.Name, '
                        + 'City__c, Project__r.Name, CreatedDate FROM Lead WHERE ' + wh
                        + ' ORDER BY CreatedDate DESC LIMIT 500';

            Map<Id,LeadDetailRow> byId = new Map<Id,LeadDetailRow>();
            for (Lead l : (List<Lead>) Database.query(soql)) {
                LeadDetailRow r = new LeadDetailRow();
                r.id      = l.Id;
                r.name    = l.Name;
                r.phone   = l.Phone;
                r.email   = l.Email;
                r.source  = l.LeadSource;
                r.status  = l.Status;
                r.owner   = l.Owner      != null ? l.Owner.Name      : '';
                r.city    = l.City__c;
                r.project = l.Project__r != null ? l.Project__r.Name : '';
                r.createdDate = l.CreatedDate != null ? l.CreatedDate.format('dd MMM, hh:mm a') : '';
                res.rows.add(r);
                byId.put(l.Id, r);
            }

            // latest call-task disposition per lead (isolated so a row limit here
            // can't blank the modal; bounded so 500 leads + tasks stay under 50k)
            if (!byId.isEmpty()) {
                try {
                    Set<Id> ids = byId.keySet();
                    Map<Id,String> latest = new Map<Id,String>();
                    for (Task tk : [
                        SELECT WhoId, Sub_Status__c FROM Task
                        WHERE WhoId IN :ids AND WhoId != null
                        ORDER BY CreatedDate DESC, Id DESC
                        LIMIT 20000
                    ]) {
                        if (!latest.containsKey(tk.WhoId)) latest.put(tk.WhoId, tk.Sub_Status__c);
                    }
                    for (Id lid : byId.keySet()) {
                        String resp = latest.get(lid);
                        byId.get(lid).custResponse = (resp == null || resp == '') ? 'No call yet' : resp;
                    }
                } catch (Exception e) { /* leave dispositions blank */ }
            }
        } catch (Exception e) {
            res.error = e.getMessage();
        }
        res.count = res.rows.size();
        return JSON.serialize(res);
    }
    
    
@AuraEnabled(cacheable=false)
public static String getBookedUnitsForProject(String projectName) {
    List<BookedUnitRow> rows = new List<BookedUnitRow>();
    String err = null;
    try {
        // Fetch ALL booked units — do NOT filter by project in SOQL,
        // since Project__c is a formula field and SOQL LIKE against it
        // doesn't reliably match the raw HTML text (confirmed via testing).
        List<Unit__c> units = [
            SELECT Id, Name, Project__c, Booking_Status__c,
                   Booked_Opportunity__c, Booked_Opportunity__r.Lead__r.Name
            FROM Unit__c
            WHERE Booking_Status__c = 'Booked'
            LIMIT 2000
        ];

        Set<Id> oppIds = new Set<Id>();
        for (Unit__c u : units) if (u.Booked_Opportunity__c != null) oppIds.add(u.Booked_Opportunity__c);

        Map<Id,String> oppToSource = new Map<Id,String>();
        if (!oppIds.isEmpty()) {
            for (Booking__c b : [
                SELECT Opportunity__c, Source__c FROM Booking__c
                WHERE Opportunity__c IN :oppIds
            ]) {
                if (b.Opportunity__c != null) oppToSource.put(b.Opportunity__c, b.Source__c);
            }
        }

        for (Unit__c u : units) {
            String pname = '';
            if (u.Project__c != null) {
                Matcher mTxt = Pattern.compile('>([^<]+)</a>').matcher(u.Project__c);
                if (mTxt.find()) pname = mTxt.group(1).trim();
            }

            // filter here in Apex, after extracting the plain project name
            if (String.isNotBlank(projectName) && projectName != 'No Project') {
                if (!pname.equalsIgnoreCase(projectName.trim())) continue;
            }

            BookedUnitRow r = new BookedUnitRow();
            r.unitName = u.Name;
            r.projectName = pname;
            r.customerName = (u.Booked_Opportunity__r != null && u.Booked_Opportunity__r.Lead__r != null)
                              ? u.Booked_Opportunity__r.Lead__r.Name : '—';
            r.source = (u.Booked_Opportunity__c != null && oppToSource.containsKey(u.Booked_Opportunity__c))
                              ? oppToSource.get(u.Booked_Opportunity__c) : '—';
            rows.add(r);
        }
    } catch (Exception e) { err = e.getMessage(); }

    Map<String,Object> resp = new Map<String,Object>{ 'rows' => rows, 'error' => err };
    return JSON.serialize(resp);
}
public class BookedUnitRow {
    @AuraEnabled public String unitName, projectName, customerName, source;
}

    /* ── DTOs ──────────────────────────────────────────────────────────── */

    public class Result {
        @AuraEnabled public String  period;
        @AuraEnabled public String  windowFrom;
        @AuraEnabled public String  windowTo;
        @AuraEnabled public Integer totalBookings = 0;
        @AuraEnabled public Long    totalValue = 0;
        @AuraEnabled public String  formattedTotalValue = '—';
        @AuraEnabled public Integer leadToBookingPct = 0;
        @AuraEnabled public Integer svToBookingPct = 0;
        @AuraEnabled public List<BookingRow>   bookings  = new List<BookingRow>();
        @AuraEnabled public List<ProjectRow>   projects  = new List<ProjectRow>();
        @AuraEnabled public List<InventoryRow> inventory = new List<InventoryRow>();
        @AuraEnabled public List<String> errors;
    }

    public class BookingRow {
        @AuraEnabled public Id     id;
        @AuraEnabled public String bookingName;
        @AuraEnabled public String leadName;
        @AuraEnabled public String projectName;
        @AuraEnabled public String salesManager;
        @AuraEnabled public String source;
        @AuraEnabled public String stage;
        @AuraEnabled public String floor;
        @AuraEnabled public String blockWingTower;
        @AuraEnabled public String bookingDate;
        @AuraEnabled public String formattedValue;
        @AuraEnabled public Long   value = 0;
    }

    public class ProjectRow {
        @AuraEnabled public String  projectName;
        @AuraEnabled public Integer leads = 0;
        @AuraEnabled public Integer svScheduled = 0;
        @AuraEnabled public Integer svDone = 0;
        @AuraEnabled public Integer bookings = 0;
        @AuraEnabled public Integer convPct = 0;
        @AuraEnabled public Integer leadToSvPct = 0;
        @AuraEnabled public Integer svToBookingPct = 0;
        @AuraEnabled public Integer rnr = 0;
        @AuraEnabled public Integer followUp = 0;
        @AuraEnabled public Integer notInterested = 0;
        @AuraEnabled public Integer poor = 0;
        @AuraEnabled public Integer interestedSV = 0;
    }

    public class InventoryRow {
        @AuraEnabled public String  projectName;
        @AuraEnabled public Integer total = 0;
        @AuraEnabled public Integer available = 0;
        @AuraEnabled public Integer blocked = 0;
        @AuraEnabled public Integer booked = 0;
        @AuraEnabled public Integer availablePct = 0;
    }
    
    public class LeadDetailResult {
        @AuraEnabled public Integer count = 0;
        @AuraEnabled public String  error;
        @AuraEnabled public List<LeadDetailRow> rows = new List<LeadDetailRow>();
    }

    public class LeadDetailRow {
        @AuraEnabled public String id, name, phone, email, status, source,
                                   owner, project, city, createdDate, custResponse;
    }
  /*  public static void test(){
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
        i++;
    }*/
 

}