/**
 * MgmtCallSectionController
 * ─────────────────────────
 * Call Details tab of the Management Dashboard app.
 * Mirrors AdminDashboardController.getCallDetailsByAgent / getCallRoleSplit:
 *   • Call_Type__c decides direction (contains "INBOUND"/"INCOMING" → Inbound, else Outbound)
 *   • Status__c decides outcome (ANSWER/ANSWERED/CONNECTED/CALL COMPLETE/COMPLETED → Connected)
 *   • Owners on 'Sunpure Profile' → Sales Coordinators; 'Sales Manager Sunpure Profile' → Sales Managers
 *   • highest RnR indicator = single agent with most RnR call tasks in the window
 *
 * Window logic identical to MgmtLeadSectionController (5:30 PM IST = 12:00 UTC):
 *   today : previous cutoff → next cutoff
 *   week  : (weekFrom − 1 day) 5:30 PM → weekTo 5:30 PM
 *   month : last day of prev(selMonth) 5:30 PM → last day of selMonth 5:30 PM
 *
 * Row-limit safety: agent table + role split derive from ONE GROUP BY aggregate;
 * RnR from one aggregate; profile names via one small dynamic query.
 */
public without sharing class MgmtCallSectionController {

    private static final Integer CUT_HOUR_UTC = 12;   // 5:30 PM IST
    private static final Integer CUT_MIN_UTC  = 0;

    private static final String COORD_PROFILE = 'Sunpure Profile';
    private static final String MGR_PROFILE   = 'Sales Manager Sunpure Profile';
private static final Set<String> EXCLUDED_USERS = new Set<String>{ 'Balaji Shanmugam' };
    private static final Set<String> CONNECTED_STATUSES = new Set<String>{
        'ANSWER','ANSWERED','CONNECTED','CALL COMPLETE','COMPLETED'
    };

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
            f = cutoff(fromD.addDays(-1));      // day before From, 5:30 PM (original pattern)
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
    public static String getCallSection(String period, String weekFrom, String weekTo,
                                        Integer selMonth, Integer selYear) {
        if (String.isBlank(period)) period = 'today';
        DateTime[] w = resolveWindow(period, weekFrom, weekTo, selMonth, selYear);
        DateTime f = w[0], t = w[1];

        Result r = new Result();
        r.errors      = new List<String>();
        r.period      = period;
        r.windowFrom  = f.format('dd MMM yyyy, hh:mm a', 'Asia/Kolkata');
        r.windowTo    = t.format('dd MMM yyyy, hh:mm a', 'Asia/Kolkata');

        if (!Schema.getGlobalDescribe().containsKey('Call_Detail__c')) {
            r.errors.add('Call_Detail__c object not found in org');
            return JSON.serialize(r);
        }

        try {
            /* ONE aggregate feeds the agent table AND the role split */
            Map<String,CallAgentRow>        byAgent       = new Map<String,CallAgentRow>();
            Map<String,Map<String,Integer>> statusByAgent = new Map<String,Map<String,Integer>>();
            Map<String,Id>                  ownerByName   = new Map<String,Id>();

            String soql =
    'SELECT Owner.Name n, OwnerId oid, Status__c st, Call_Type__c ct, ' +
    'COUNT(Id) cnt, SUM(Duration_in_Minutes__c) mins ' +
    'FROM Call_Detail__c ' +
    'WHERE CreatedDate >= :f AND CreatedDate <= :t ' +
    'AND Owner.Name NOT IN :EXCLUDED_USERS ' +
    'GROUP BY Owner.Name, OwnerId, Status__c, Call_Type__c';

            for (AggregateResult ar : (List<AggregateResult>) Database.query(soql)) {
                String name = (String) ar.get('n');
                if (String.isBlank(name)) name = 'Unassigned';
                Object oidObj = ar.get('oid');
                if (oidObj != null) ownerByName.put(name, (Id) oidObj);

                String  st   = (String)  ar.get('st');
                String  ct   = (String)  ar.get('ct');
                Integer cnt  = (Integer) ar.get('cnt');
                Decimal mins = (Decimal) ar.get('mins');

                if (!byAgent.containsKey(name)) {
                    CallAgentRow row = new CallAgentRow();
                    row.name = name;
                    byAgent.put(name, row);
                    statusByAgent.put(name, new Map<String,Integer>());
                }
                CallAgentRow row = byAgent.get(name);
                row.total   += cnt;
                row.minutes += (mins != null ? mins : 0);

                String  stU       = (st == null ? 'UNKNOWN' : st.toUpperCase());
                Boolean connected = CONNECTED_STATUSES.contains(stU);
                if (connected) row.answered += cnt; else row.notConnected += cnt;

                String  ctU       = (ct == null ? '' : ct.toUpperCase());
                Boolean isInbound = (ctU.contains('INBOUND') || ctU.contains('INCOMING'));
                if (isInbound) {
                    row.inbound += cnt;
                    if (connected) row.inboundConnected += cnt;
                } else {
                    row.outbound += cnt;
                    if (connected) row.outboundConnected += cnt;
                }

                Map<String,Integer> sm = statusByAgent.get(name);
                String lbl = (st == null ? 'Unknown' : st);
                sm.put(lbl, (sm.containsKey(lbl) ? sm.get(lbl) : 0) + cnt);
            }

            /* finalize per-agent derived fields */
            List<CallAgentRow> rows = new List<CallAgentRow>();
            for (CallAgentRow row : byAgent.values()) {
                row.connectPct     = row.total > 0
                    ? (Integer) Math.round(100.0 * row.answered / row.total) : 0;
                row.inboundMissed  = row.inbound  - row.inboundConnected;
                row.outboundMissed = row.outbound - row.outboundConnected;
                row.statusBreakdown = new List<StatusCount>();
                for (String k : statusByAgent.get(row.name).keySet()) {
                    StatusCount sc = new StatusCount();
                    sc.label = k;
                    sc.count = statusByAgent.get(row.name).get(k);
                    sc.connected = CONNECTED_STATUSES.contains(k.toUpperCase());
                    row.statusBreakdown.add(sc);
                }
                rows.add(row);
            }

            /* sort by total desc (original selection-sort behaviour) */
            for (Integer i = 0; i < rows.size(); i++) {
                for (Integer j = i + 1; j < rows.size(); j++) {
                    if (rows[j].total > rows[i].total) {
                        CallAgentRow tmp = rows[i]; rows[i] = rows[j]; rows[j] = tmp;
                    }
                }
            }

            /* resolve owner profiles → role bucketing.
               Dynamic SOQL: avoids deploy-time validator issues on User relations
               and fails soft (agents fall to Other) if resolution is unavailable. */
            Set<Id> ownerIds = new Set<Id>(ownerByName.values());
            Map<Id,String> profByUser = new Map<Id,String>();
            if (!ownerIds.isEmpty()) {
                try {
                    for (SObject so : Database.query(
                        'SELECT Id, Profile.Name FROM User WHERE Id IN :ownerIds')) {
                        SObject prof = so.getSObject('Profile');
                        profByUser.put((Id) so.get('Id'),
                            prof != null ? (String) prof.get('Name') : null);
                    }
                } catch (Exception e) { r.errors.add('profileResolve: ' + e.getMessage()); }
            }

            for (CallAgentRow row : rows) {
                Id oid = ownerByName.get(row.name);
                String pn = oid != null ? profByUser.get(oid) : null;
                if      (pn == COORD_PROFILE) { row.role = 'coord'; row.roleLabel = 'Sales Coordinators'; }
                else if (pn == MGR_PROFILE)   { row.role = 'mgr';   row.roleLabel = 'Sales Managers';     }
                else                          { row.role = 'other'; row.roleLabel = 'Other / Unassigned'; }

                /* role split derived from the same numbers (identical semantics
                   to the original's record-level load, without the 50k rows) */
                if (row.role == 'coord') {
                    r.callSplit.coordTotal        += row.total;
                    r.callSplit.coordConnected    += row.answered;
                    r.callSplit.coordNotConnected += row.notConnected;
                } else if (row.role == 'mgr') {
                    r.callSplit.mgrTotal          += row.total;
                    r.callSplit.mgrConnected      += row.answered;
                    r.callSplit.mgrNotConnected   += row.notConnected;
                } else {
                    r.callSplit.otherTotal        += row.total;
                }
            }

            /* RnR per agent — windowed count of RnR lead calls (Activity Log). Flags exactly ONE
               agent (rows already sorted by total desc, so an RnR tie resolves
               to the busier agent) — single indicator like the original. */
            try {
                Map<String,Integer> rnrByOwner = new Map<String,Integer>();
                List<String> rnrLike = CallLogData.resultLike('RnR');
                for (AggregateResult ar : [
                    SELECT Owner.Name n, COUNT(Id) c FROM Activity_Log__c
                    WHERE Type__c = :CallLogData.CALL AND Opportunity__c = null
                    AND Call_Result__c LIKE :rnrLike
                    AND Logged_At__c >= :f AND Logged_At__c <= :t
                     AND Owner.Name NOT IN :EXCLUDED_USERS
                    GROUP BY Owner.Name
                ]) {
                    String n = (String) ar.get('n');
                    if (n != null) rnrByOwner.put(n, (Integer) ar.get('c'));
                }
                Integer maxRnr = 0;
                for (CallAgentRow row : rows) {
                    row.rnrCount = rnrByOwner.containsKey(row.name) ? rnrByOwner.get(row.name) : 0;
                    if (row.rnrCount > maxRnr) maxRnr = row.rnrCount;
                }
                if (maxRnr > 0) {
                    for (CallAgentRow row : rows) {
                        if (row.rnrCount == maxRnr) { row.highestRnr = true; break; }
                    }
                }
            } catch (Exception e) { r.errors.add('rnr: ' + e.getMessage()); }

            r.callAgents = rows;

        } catch (Exception e) { r.errors.add('callAgents: ' + e.getMessage()); }

        return JSON.serialize(r);
    }

    /* ── DTOs ──────────────────────────────────────────────────────────── */

    public class Result {
        @AuraEnabled public String period;
        @AuraEnabled public String windowFrom;
        @AuraEnabled public String windowTo;
        @AuraEnabled public List<CallAgentRow> callAgents = new List<CallAgentRow>();
        @AuraEnabled public CallRoleSplit callSplit = new CallRoleSplit();
        @AuraEnabled public List<String> errors;
    }

    public class CallAgentRow {
        @AuraEnabled public String  name;
        @AuraEnabled public String  role;
        @AuraEnabled public String  roleLabel;
        @AuraEnabled public Integer inbound = 0;
        @AuraEnabled public Integer outbound = 0;
        @AuraEnabled public Integer answered = 0;
        @AuraEnabled public Integer notConnected = 0;
        @AuraEnabled public Integer inboundConnected = 0;
        @AuraEnabled public Integer inboundMissed = 0;
        @AuraEnabled public Integer outboundConnected = 0;
        @AuraEnabled public Integer outboundMissed = 0;
        @AuraEnabled public Integer total = 0;
        @AuraEnabled public Integer connectPct = 0;
        @AuraEnabled public Decimal minutes = 0;
        @AuraEnabled public Integer rnrCount = 0;
        @AuraEnabled public Boolean highestRnr = false;
        @AuraEnabled public List<StatusCount> statusBreakdown;
    }

    public class StatusCount {
        @AuraEnabled public String  label;
        @AuraEnabled public Integer count = 0;
        @AuraEnabled public Boolean connected = false;
    }

    public class CallRoleSplit {
        @AuraEnabled public Integer coordTotal = 0;
        @AuraEnabled public Integer coordConnected = 0;
        @AuraEnabled public Integer coordNotConnected = 0;
        @AuraEnabled public Integer mgrTotal = 0;
        @AuraEnabled public Integer mgrConnected = 0;
        @AuraEnabled public Integer mgrNotConnected = 0;
        @AuraEnabled public Integer otherTotal = 0;
    }
    
    /**
     * Drill-down: underlying Call_Detail__c rows for the window.
     * filterType: 'all' | 'agent' (filterValue = Owner.Name) | 'role' (filterValue = 'coord'|'mgr')
     * Mirrors AdminDashboardController.callDetailsByRole.
     */
    @AuraEnabled(cacheable=false)
    public static String getCallDrill(String period, String weekFrom, String weekTo,
                                      Integer selMonth, Integer selYear,
                                      String filterType, String filterValue) {
        if (String.isBlank(period)) period = 'today';
        DateTime[] w = resolveWindow(period, weekFrom, weekTo, selMonth, selYear);
        DateTime f = w[0], t = w[1];

        DrillResult out = new DrillResult();
        out.rows = new List<DrillRow>();
        out.errors = new List<String>();

        if (!Schema.getGlobalDescribe().containsKey('Call_Detail__c')) {
            out.errors.add('Call_Detail__c object not found in org');
            return JSON.serialize(out);
        }

        try {
String soql =
    'SELECT Id, Name, Owner.Name, Status__c, Call_Type__c, Call_From__c, Call_To__c, ' +
    'Start_Time__c, Duration_in_Minutes__c, Recording_File__c, Lead__r.Name, CreatedDate ' +
    'FROM Call_Detail__c WHERE CreatedDate >= :f AND CreatedDate <= :t ' +
    'AND Owner.Name NOT IN :EXCLUDED_USERS ';    // 👈 ADD

            Set<Id> userIds = new Set<Id>();
            String agentName;

            if (filterType == 'agent' && String.isNotBlank(filterValue)) {
                agentName = filterValue;
                soql += 'AND Owner.Name = :agentName ';
            } else if (filterType == 'role' && String.isNotBlank(filterValue)) {
                String profName = (filterValue == 'mgr') ? MGR_PROFILE : COORD_PROFILE;
                for (User u : (List<User>) Database.query(
                        'SELECT Id FROM User WHERE Profile.Name = :profName')) {
                    userIds.add(u.Id);
                }
                if (userIds.isEmpty()) return JSON.serialize(out);
                soql += 'AND OwnerId IN :userIds ';
            }

            soql += 'ORDER BY CreatedDate DESC LIMIT 500';

            for (SObject so : Database.query(soql)) {
                DrillRow r = new DrillRow();
                r.id       = (Id) so.get('Id');
                SObject lr = so.getSObject('Lead__r');
                r.leadName = lr != null ? (String) lr.get('Name') : (String) so.get('Name');
                SObject ow = so.getSObject('Owner');
                r.owner    = ow != null ? (String) ow.get('Name') : '';
                r.status   = (String) so.get('Status__c');
                r.callType = (String) so.get('Call_Type__c');
                r.fromNo   = String.valueOf(so.get('Call_From__c'));
                r.toNo     = String.valueOf(so.get('Call_To__c'));
                String st  = r.status == null ? '' : r.status.toUpperCase();
                r.connected = CONNECTED_STATUSES.contains(st);
                Object stamp = so.get('Start_Time__c') != null ? so.get('Start_Time__c') : so.get('CreatedDate');
                r.stamp    = stamp != null
                    ? ((DateTime) stamp).format('dd MMM yyyy, hh:mm a', 'Asia/Kolkata') : '';
                Object mins = so.get('Duration_in_Minutes__c');
                r.minutes  = mins != null ? String.valueOf(mins) + ' min' : '';
                Object rec  = so.get('Recording_File__c');
                r.recUrl   = rec != null ? String.valueOf(rec) : null;
                out.rows.add(r);
            }
        } catch (Exception e) { out.errors.add('drill: ' + e.getMessage()); }

        return JSON.serialize(out);
    }

    public class DrillResult {
        @AuraEnabled public List<DrillRow> rows;
        @AuraEnabled public List<String>   errors;
    }
    public class DrillRow {
        @AuraEnabled public Id      id;
        @AuraEnabled public String  leadName;
        @AuraEnabled public String  owner;
        @AuraEnabled public String  status;
        @AuraEnabled public String  callType;
        @AuraEnabled public String  fromNo;
        @AuraEnabled public String  toNo;
        @AuraEnabled public String  stamp;
        @AuraEnabled public String  minutes;
        @AuraEnabled public String  recUrl;
        @AuraEnabled public Boolean connected;
    }
}