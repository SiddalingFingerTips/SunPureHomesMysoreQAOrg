public without sharing class AdminDashboardController {

    private static final Integer CUT_HOUR_UTC = 13;
    private static final Integer CUT_MIN_UTC  = 0;

    // ── Whole-dashboard scoping ─────────────────────────────────────────────
    private static final Boolean SCOPE_TO_GEN_LEADS = true;
    private static Set<Id> gLeadIds = new Set<Id>();
    private static final String COORD_PROFILE = 'Sunpure Profile';
    private static final String MGR_PROFILE   = 'Sales Manager Sunpure Profile';
private static final Set<String> EXCLUDED_USERS = new Set<String>{ 'Balaji Shanmugam' };
    private static Boolean  gIsToday = false;
    private static DateTime gFromDT;
    private static DateTime gToDT;

    // Site-Visit scope toggle: 'leadGen' (this period's leads) | 'activity' (visit
    // scheduled/completed inside the period). Today always behaves as activity.
    private static String gSvScope = 'leadGen';
    private static Boolean useActivityScope() { return gIsToday || gSvScope == 'activity'; }

    private static Date gDateFrom;
    private static Date gDateTo;

    private static Date parseDateOnly(String s) {
        if (String.isBlank(s)) return null;
        try { return Date.valueOf(s.substring(0,10)); } catch (Exception e) { return null; }
    }
    private static Date winDate(DateTime dt, Boolean isFrom) {
        if (isFrom && gDateFrom != null) return gDateFrom;
        if (!isFrom && gDateTo != null) return gDateTo;
        return dt != null ? dt.dateGmt() : null;
    }
    private static String dStr(Date d) {
        return d.year() + '-' + String.valueOf(d.month()).leftPad(2,'0')
                        + '-' + String.valueOf(d.day()).leftPad(2,'0');
    }

    private static final String OWNER_FIELD = 'Owner.Name';

    @AuraEnabled(cacheable=false) 
    public static String getDashboardData(Map<String, String> params) {
        if (params == null) params = new Map<String, String>();

        String period  = params.containsKey('period')   ? params.get('period')   : 'today';
        String fromStr = params.containsKey('fromDate') ? params.get('fromDate') : null;
        String toStr   = params.containsKey('toDate')   ? params.get('toDate')   : null;

        DateTime fromDT = parseDateTime(fromStr);
        DateTime toDT   = parseDateTime(toStr);

        DashboardResult r = new DashboardResult();
        r.errors    = new List<String>();
        r.debugInfo = 'Period:' + period + ' | From:' + fromDT + ' | To:' + toDT;

        try {
            gLeadIds = new Map<Id,Lead>([
                SELECT Id FROM Lead WHERE CreatedDate >= :fromDT AND CreatedDate <= :toDT 
                        AND Owner.Name NOT IN :EXCLUDED_USERS
LIMIT 50000
            ]).keySet();
        } catch(Exception e) { r.errors.add('leadScope: ' + e.getMessage()); gLeadIds = new Set<Id>(); }

        gIsToday  = (period == 'today');
        gFromDT   = fromDT;
        gToDT     = toDT;
        gSvScope  = params.containsKey('svScope') ? params.get('svScope') : 'leadGen';
        gDateFrom = parseDateOnly(params.get('dateFrom'));
        gDateTo   = parseDateOnly(params.get('dateTo'));

        try { r.totalLeads      = countLeads(fromDT, toDT, null);         } catch(Exception e){ r.errors.add('totalLeads: '     + e.getMessage()); }
        try { r.newLeads        = countLeads(fromDT, toDT, 'New');        } catch(Exception e){ r.errors.add('newLeads: '        + e.getMessage()); }
        try { r.contactedLeads  = countLeads(fromDT, toDT, 'Contacted');  } catch(Exception e){ r.errors.add('contactedLeads: '  + e.getMessage()); }
        try { r.interestedLeads = countLeads(fromDT, toDT, 'Interested'); } catch(Exception e){ r.errors.add('interestedLeads: ' + e.getMessage()); }
try { r.notInterested   = countNotInterestedByLatestTask(fromDT, toDT); } catch(Exception e){ r.errors.add('notInterested: ' + e.getMessage()); }        try { r.notContacted    = countLeads(fromDT, toDT, 'New');        } catch(Exception e){ r.errors.add('notContacted: '    + e.getMessage()); }

        try { r.journey         = buildJourneyData(fromDT, toDT);   } catch(Exception e){ r.errors.add('journey: '     + e.getMessage()); r.journey = new JourneyData(); }
        try { r.sources         = getSourceWise(fromDT, toDT);      } catch(Exception e){ r.errors.add('sources: '     + e.getMessage()); r.sources = new List<SourceRow>(); }
        try { r.cities          = getCityWise(fromDT, toDT);        } catch(Exception e){ r.errors.add('cities: '      + e.getMessage()); r.cities  = new List<CityRow>(); }
        try { r.scAssigned      = getSCAssignment(fromDT, toDT);    } catch(Exception e){ r.errors.add('scAssigned: '  + e.getMessage()); r.scAssigned = new List<OwnerRow>(); }
        try { r.svScheduled     = getSVScheduled(fromDT, toDT);     } catch(Exception e){ r.errors.add('svScheduled: ' + e.getMessage()); r.svScheduled = new List<SVOwnerRow>(); }
        try { r.svByOwner       = getSVByOwner(fromDT, toDT);       } catch(Exception e){ r.errors.add('svByOwner: '   + e.getMessage()); r.svByOwner   = new List<SVPerfRow>(); }
        try { r.svByOwnerProject= getSVByOwnerProject(fromDT, toDT);} catch(Exception e){ r.errors.add('svByOwnerProject: ' + e.getMessage()); r.svByOwnerProject = new List<SVOwnerProjRow>(); }
        try { r.managerPerf     = getManagerPerf(fromDT, toDT);     } catch(Exception e){ r.errors.add('managerPerf: ' + e.getMessage()); r.managerPerf = new List<ManagerRow>(); }
        try { r.svDoneThisMonth = getSVDoneCurrentMonth(fromDT, toDT); } catch(Exception e){ r.errors.add('svDoneThisMonth: ' + e.getMessage()); r.svDoneThisMonth = new List<SVDoneRow>(); }
        try { r.svDoneOldMonth  = getSVDoneOldMonth(fromDT, toDT);  } catch(Exception e){ r.errors.add('svDoneOldMonth: '  + e.getMessage()); r.svDoneOldMonth  = new List<SVDoneRow>(); }
        try { r.svSplit         = getSVSplitSummary(fromDT, toDT);  } catch(Exception e){ r.errors.add('svSplit: '         + e.getMessage()); r.svSplit         = new SVSplitSummary(); }
        try { r.oppSVByOwner    = getOppSVByOwner(fromDT, toDT);    } catch(Exception e){ r.errors.add('oppSVByOwner: '    + e.getMessage()); r.oppSVByOwner    = new List<SVTypeRow>(); }
        try { r.svCancelled     = getSVCancelledLost(fromDT, toDT); } catch(Exception e){ r.errors.add('svCancelled: ' + e.getMessage()); r.svCancelled = new List<SVCancelRow>(); }
        try { r.oppByOwner      = getOppByOwner(fromDT, toDT);      } catch(Exception e){ r.errors.add('oppByOwner: '  + e.getMessage()); r.oppByOwner = new List<OppOwnerRow>(); }
        try { r.projects        = getProjectWise(fromDT, toDT);     } catch(Exception e){ r.errors.add('projects: '    + e.getMessage()); r.projects = new List<ProjectRow>(); }
       try { r.projectSourceMatrix = getProjectSourceMatrix(fromDT, toDT); } catch(Exception e){ r.errors.add('projectSourceMatrix: ' + e.getMessage()); r.projectSourceMatrix = new ProjectSourceMatrix(); }
        try { r.inventory       = getInventory();                    } catch(Exception e){ r.errors.add('inventory: '   + e.getMessage()); r.inventory = new List<InventoryRow>(); }
        try { r.bookings        = getBookings(fromDT, toDT);        } catch(Exception e){ r.errors.add('bookings: '    + e.getMessage()); r.bookings = new List<BookingRow>(); }
        try { r.opportunities   = getOpportunities(fromDT, toDT);   } catch(Exception e){ r.errors.add('opportunities: ' + e.getMessage()); r.opportunities = new OppSummary(); }

        try { r.notContactedAlert = getNotContactedSummary(fromDT, toDT); } catch(Exception e){ r.errors.add('notContactedAlert: ' + e.getMessage()); r.notContactedAlert = new AlertSummary(); }
        try { r.followUpsAlert    = getFollowUpsDueSummary();              } catch(Exception e){ r.errors.add('followUpsAlert: '    + e.getMessage()); r.followUpsAlert    = new AlertSummary(); }
        try { r.overdueAlert      = getOverdueSummary();                   } catch(Exception e){ r.errors.add('overdueAlert: '      + e.getMessage()); r.overdueAlert      = new AlertSummary(); }
        try { r.followUpsAlertMgr = buildFollowUpSummary(false, true);     } catch(Exception e){ r.errors.add('followUpsAlertMgr: ' + e.getMessage()); r.followUpsAlertMgr = new AlertSummary(); }
        try { r.overdueAlertMgr   = buildFollowUpSummary(true,  true);     } catch(Exception e){ r.errors.add('overdueAlertMgr: '   + e.getMessage()); r.overdueAlertMgr   = new AlertSummary(); }
        try { r.missedCallsAlert  = getMissedCallsAlert(fromDT, toDT);     } catch(Exception e){ r.errors.add('missedCallsAlert: '  + e.getMessage()); r.missedCallsAlert  = new AlertSummary(); }

        try { r.sourceRnr    = getSourceRnrAnalysis(fromDT, toDT); } catch(Exception e){ r.errors.add('sourceRnr: '    + e.getMessage()); r.sourceRnr    = new List<SourceRnrRow>(); }
        try { r.rnrByOwner    = getRnrByOwner();                    } catch(Exception e){ r.errors.add('rnrByOwner: '    + e.getMessage()); r.rnrByOwner    = new List<OwnerCountRow>(); }
        try { r.notIntByOwner = getNotInterestedByOwner(fromDT, toDT);} catch(Exception e){ r.errors.add('notIntByOwner: ' + e.getMessage()); r.notIntByOwner = new List<OwnerCountRow>(); }
        try { r.svLostByOwner = getSVLostByOwner();                 } catch(Exception e){ r.errors.add('svLostByOwner: ' + e.getMessage()); r.svLostByOwner = new List<OwnerCountRow>(); }
        try { r.rnrByOwnerMgr    = oppDispoByOwner('RnR', fromDT, toDT);            } catch(Exception e){ r.errors.add('rnrByOwnerMgr: '    + e.getMessage()); r.rnrByOwnerMgr    = new List<OwnerCountRow>(); }
        try { r.notIntByOwnerMgr = oppDispoByOwner('Not Interested', fromDT, toDT); } catch(Exception e){ r.errors.add('notIntByOwnerMgr: ' + e.getMessage()); r.notIntByOwnerMgr = new List<OwnerCountRow>(); }
        try { r.missedCalls  = getMissedCallsToday();               } catch(Exception e){ r.errors.add('missedCalls: '  + e.getMessage()); r.missedCalls  = new List<MissedCallRow>(); }
        try { r.leadLostReport = getLeadLostReport(fromDT, toDT);  } catch(Exception e){ r.errors.add('leadLostReport: ' + e.getMessage()); r.leadLostReport = new List<LostRow>(); }
        try { r.leadLostByReason = getLeadLostByReason(fromDT, toDT); } catch(Exception e){ r.errors.add('leadLostByReason: ' + e.getMessage()); r.leadLostByReason = new List<ReasonRow>(); }
        try { r.svLostByReason   = oppSvLostByReason(fromDT, toDT);   } catch(Exception e){ r.errors.add('svLostByReason: '   + e.getMessage()); r.svLostByReason   = new List<ReasonRow>(); }
        try { r.svLostReport   = getSVLostReport(fromDT, toDT);    } catch(Exception e){ r.errors.add('svLostReport: '   + e.getMessage()); r.svLostReport   = new List<SVLostRow>(); }
        try { r.callAgents     = getCallDetailsByAgent(fromDT, toDT); } catch(Exception e){ r.errors.add('callAgents: ' + e.getMessage()); r.callAgents = new List<CallAgentRow>(); }
        try { r.callSplit      = getCallRoleSplit(fromDT, toDT);      } catch(Exception e){ r.errors.add('callSplit: '  + e.getMessage()); r.callSplit  = new CallRoleSplit(); }

        Long marketingSpend = 0;
        Long collectionVal  = 0;
        try { marketingSpend = getMarketingSpend(fromDT, toDT);  } catch(Exception e){ r.errors.add('marketingSpend: '  + e.getMessage()); }
        try { collectionVal  = getCollectionValue(fromDT, toDT); } catch(Exception e){ r.errors.add('collectionValue: ' + e.getMessage()); }

        try { r.businessImpact = getBusinessImpact(fromDT, toDT, collectionVal); }
        catch(Exception e){ r.errors.add('businessImpact: ' + e.getMessage()); r.businessImpact = new BusinessImpact(); }

        nullSafe(r);

        try { r.conv = buildConversionSummary(r, marketingSpend, collectionVal); } catch(Exception e){ r.errors.add('conv: ' + e.getMessage()); r.conv = new ConversionSummary(); }

        return JSON.serialize(r);
    }

    /* ═══════════════════════════════════════════════════════════════════════
       LIGHTWEIGHT SV-SCOPE RELOAD
       Returns ONLY the four Site-Visit sections that the scope toggle affects
       (owner-wise, project-wise, SV-done current/old). The LWC calls this when
       the "This <period>'s leads ↔ Activity" toggle flips, so it can patch just
       those sections instead of re-running the whole dashboard (no spinner, no
       full-page refresh). Same window/scope plumbing as getDashboardData.
       ═══════════════════════════════════════════════════════════════════════ */
    @AuraEnabled(cacheable=false)
    public static String getSiteVisitSections(Map<String,String> params) {
        if (params == null) params = new Map<String,String>();
        String   period = params.containsKey('period') ? params.get('period') : 'today';
        DateTime fromDT = parseDateTime(params.containsKey('fromDate') ? params.get('fromDate') : null);
        DateTime toDT   = parseDateTime(params.containsKey('toDate')   ? params.get('toDate')   : null);

        gIsToday  = (period == 'today');
        gFromDT   = fromDT;
        gToDT     = toDT;
        gDateFrom = parseDateOnly(params.get('dateFrom'));
        gDateTo   = parseDateOnly(params.get('dateTo'));
        gSvScope  = params.containsKey('svScope') ? params.get('svScope') : 'leadGen';

        // generated-lead scope (needed by the leadGen branch of each section)
        try {
            gLeadIds = new Map<Id,Lead>([
                SELECT Id FROM Lead WHERE CreatedDate >= :fromDT AND CreatedDate <= :toDT     AND Owner.Name NOT IN :EXCLUDED_USERS LIMIT 50000

            ]).keySet();
        } catch(Exception e) { gLeadIds = new Set<Id>(); }

        Map<String,Object> out = new Map<String,Object>();
        List<String> errors = new List<String>();
        try { out.put('svByOwner',        getSVByOwner(fromDT, toDT));        } catch(Exception e){ errors.add('svByOwner: '+e.getMessage());        out.put('svByOwner',        new List<SVPerfRow>()); }
        try { out.put('svByOwnerProject', getSVByOwnerProject(fromDT, toDT)); } catch(Exception e){ errors.add('svByOwnerProject: '+e.getMessage()); out.put('svByOwnerProject', new List<SVOwnerProjRow>()); }
        try { out.put('svDoneThisMonth',  getSVDoneCurrentMonth(fromDT, toDT));} catch(Exception e){ errors.add('svDoneThisMonth: '+e.getMessage());  out.put('svDoneThisMonth',  new List<SVDoneRow>()); }
        try { out.put('svDoneOldMonth',   getSVDoneOldMonth(fromDT, toDT));   } catch(Exception e){ errors.add('svDoneOldMonth: '+e.getMessage());   out.put('svDoneOldMonth',   new List<SVDoneRow>()); }
        out.put('errors', errors);
        return JSON.serialize(out);
    }

    private static DateTime parseDateTime(String s) {
        if (String.isBlank(s)) {
            DateTime now = DateTime.now();
            DateTime cut = DateTime.newInstanceGmt(now.yearGmt(), now.monthGmt(), now.dayGmt(), CUT_HOUR_UTC, CUT_MIN_UTC, 0);
            return now < cut ? cut.addDays(-1) : cut;
        }
        String clean = s.replace('T', ' ').replaceAll('\\.\\d+Z$', '').replace('Z', '');
        return DateTime.valueOfGmt(clean);
    }

    private static Integer mapGetI(Map<String,Integer> m, String k) {
        return (m != null && m.containsKey(k)) ? m.get(k) : 0;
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
    private static String fmtMoney(Long v) {
        if (v == null || v == 0) return '—';
        String digits = String.valueOf(Math.abs(v));
        String out = '';
        Integer len = digits.length();
        for (Integer i = 0; i < len; i++) {
            Integer fromEnd = len - i;
            out += digits.substring(i, i+1);
            if (fromEnd > 1) {
                if (fromEnd == 4) out += ',';
                else if (fromEnd > 4 && Math.mod(fromEnd, 2) == 1) out += ',';
            }
        }
        return '₹' + out;
    }

    private static Integer countLeads(DateTime f, DateTime t, String status) {
        if (String.isBlank(status)) {
            return [SELECT COUNT() FROM Lead WHERE CreatedDate >= :f AND CreatedDate <= :t                 AND Owner.Name NOT IN :EXCLUDED_USERS];

        }
        return [SELECT COUNT() FROM Lead WHERE CreatedDate >= :f AND CreatedDate <= :t AND Status = :status                 AND Owner.Name NOT IN :EXCLUDED_USERS
];
    }
    private static Integer countLeadsByStatuses(DateTime f, DateTime t, List<String> statuses) {
        return [SELECT COUNT() FROM Lead WHERE CreatedDate >= :f AND CreatedDate <= :t AND Status IN :statuses];
    }
    
           private static Integer countNotInterestedByLatestTask(DateTime f, DateTime t) {
        return [
            SELECT COUNT() FROM Lead
            WHERE CreatedDate >= :f AND CreatedDate <= :t
                    AND Owner.Name NOT IN :EXCLUDED_USERS

            AND Customer_Response__c = 'Not Interested'
        ];
    }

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

                Map<Id,String> latestSV = new Map<Id,String>();
                for (Site_Visit__c sv : [
                    SELECT Lead__c, Status__c FROM Site_Visit__c
                    WHERE Lead__c IN :leadIds
                    ORDER BY CreatedDate DESC, Id DESC
                ]) {
                    if (sv.Lead__c != null && !latestSV.containsKey(sv.Lead__c))
                        latestSV.put(sv.Lead__c, sv.Status__c);
                }
                for (String s : latestSV.values()) {
                    if      (s == 'Cancelled')      j.svCancelled++;
                    else if (s == 'Not Interested') j.svLost++;
                    else if (s == 'Rescheduled')    j.svRescheduled++;
                    else if (s == 'Missed')         j.svMissed++;
                    else if (s != null && s.toLowerCase().contains('visit')) j.revisit++;
                }
            }
        } catch(Exception e) {}

        return j;
    }

    private static List<SourceRow> getSourceWise(DateTime f, DateTime t) {
        List<SourceRow> rows = new List<SourceRow>();
        for (AggregateResult ar : [
            SELECT LeadSource s, COUNT(Id) n FROM Lead
            WHERE CreatedDate >= :f AND CreatedDate <= :t
            AND Owner.Name NOT IN :EXCLUDED_USERS

            GROUP BY LeadSource ORDER BY COUNT(Id) DESC LIMIT 15
        ]) {
            SourceRow r = new SourceRow();
            r.source = ar.get('s') != null ? (String)ar.get('s') : 'Unknown';
            r.count  = (Integer)ar.get('n');
            rows.add(r);
        }
        return rows;
    }

    private static List<CityRow> getCityWise(DateTime f, DateTime t) {
        List<CityRow> rows = new List<CityRow>();
        for (AggregateResult ar : [
            SELECT City__c c, COUNT(Id) n FROM Lead
            WHERE CreatedDate >= :f AND CreatedDate <= :t AND City__c != null
            AND Owner.Name NOT IN :EXCLUDED_USERS

            GROUP BY City__c ORDER BY COUNT(Id) DESC LIMIT 10
        ]) {
            CityRow r = new CityRow();
            r.city  = (String)ar.get('c');
            r.count = (Integer)ar.get('n');
            rows.add(r);
        }
        return rows;
    }

    private static List<OwnerRow> getSCAssignment(DateTime f, DateTime t) {
        Map<String,OwnerRow> ownerMap = new Map<String,OwnerRow>();
        Map<Id,String> leadOwner = new Map<Id,String>();
        for (Lead l : [
            SELECT Id, Owner.Name, Status FROM Lead
            WHERE CreatedDate >= :f AND CreatedDate <= :t LIMIT 50000
        ]) {
            String name = (l.Owner != null && l.Owner.Name != null) ? l.Owner.Name : 'Unassigned';
                if (EXCLUDED_USERS.contains(name)) continue;     
            leadOwner.put(l.Id, name);
            if (!ownerMap.containsKey(name)) { OwnerRow r = new OwnerRow(); r.name = name; ownerMap.put(name, r); }
            OwnerRow row = ownerMap.get(name);
            row.assigned++;
            String st = l.Status;
            if (st == 'New') row.notContacted++; else row.contacted++;
            if (st == 'Interested')                              row.interested++;
            if (st == 'Not Interested' || st == 'Not interested') row.notInterested++;
        }

        if (!leadOwner.isEmpty()) {
            for (Lead l : [
                SELECT Id FROM Lead
                WHERE Id IN :leadOwner.keySet() AND Customer_Response__c = 'RnR'
            ]) {
                String name = leadOwner.get(l.Id);
                if (ownerMap.containsKey(name)) ownerMap.get(name).rnr++;
            }
        }

        try {
            for (AggregateResult ar : [
                SELECT Lead__r.Owner.Name n, COUNT_DISTINCT(Lead__c) c FROM Site_Visit__c
                WHERE Lead__c IN :gLeadIds GROUP BY Lead__r.Owner.Name
            ]) {
                String name = (String)ar.get('n');
                if (ownerMap.containsKey(name)) ownerMap.get(name).svScheduled = (Integer)ar.get('c');
            }
            for (AggregateResult ar : [
                SELECT Lead__r.Owner.Name n, COUNT_DISTINCT(Lead__c) c FROM Site_Visit__c
                WHERE Lead__c IN :gLeadIds AND Status__c = 'Completed' GROUP BY Lead__r.Owner.Name
            ]) {
                String name = (String)ar.get('n');
                if (ownerMap.containsKey(name)) ownerMap.get(name).svDone = (Integer)ar.get('c');
            }
        } catch (Exception e) {}

        List<OwnerRow> rows = new List<OwnerRow>();
        for (OwnerRow row : ownerMap.values()) {
            row.pending     = row.assigned - row.contacted;
            row.leadToSvPct = pct(row.svDone, row.assigned);
            row.convPct     = row.leadToSvPct;
            rows.add(row);
        }
        return rows;
    }

    private static List<SVOwnerRow> getSVScheduled(DateTime f, DateTime t) {
        Map<String,SVOwnerRow> ownerMap = new Map<String,SVOwnerRow>();
        for (AggregateResult ar : [
            SELECT Owner.Name n, Status__c st, COUNT(Id) cnt FROM Site_Visit__c
            WHERE Lead__c IN :gLeadIds
            GROUP BY Owner.Name, Status__c
        ]) {
            String  name = (String)ar.get('n');
            String  st   = (String)ar.get('st');
            Integer cnt  = (Integer)ar.get('cnt');
            if (!ownerMap.containsKey(name)) {
                SVOwnerRow row = new SVOwnerRow();
                row.name = name; row.scheduled = 0; row.confirmed = 0;
                ownerMap.put(name, row);
            }
            ownerMap.get(name).scheduled += cnt;
            if (st == 'Completed') ownerMap.get(name).confirmed += cnt;
        }
        List<SVOwnerRow> rows = new List<SVOwnerRow>();
        for (SVOwnerRow row : ownerMap.values()) {
            row.convPct = pct(row.confirmed, row.scheduled);
            rows.add(row);
        }
        return rows;
    }

    /* Unified per-owner Site-Visit performance. Scope follows the toggle:
       activity (visit dates in window, any lead) vs lead-gen (period's leads). */
    private static List<SVPerfRow> getSVByOwner(DateTime f, DateTime t) {
        Map<String,SVPerfRow> m = new Map<String,SVPerfRow>();
        List<AggregateResult> ars;
        if (useActivityScope()) {
            ars = [
                SELECT Owner.Name n, Status__c st, COUNT(Id) cnt FROM Site_Visit__c
                WHERE Scheduled_Date_Time__c >= :f AND Scheduled_Date_Time__c <= :t
                GROUP BY Owner.Name, Status__c
            ];
        } else {
            ars = [
                SELECT Owner.Name n, Status__c st, COUNT(Id) cnt FROM Site_Visit__c
                WHERE Lead__c IN :gLeadIds
                GROUP BY Owner.Name, Status__c
            ];
        }
        for (AggregateResult ar : ars) {
            String  name = (String)ar.get('n');
            if (name == null) name = 'Unassigned';
                if (EXCLUDED_USERS.contains(name)) continue;     
            String  st   = (String)ar.get('st');
            Integer cnt  = (Integer)ar.get('cnt');
            if (!m.containsKey(name)) {
                SVPerfRow r = new SVPerfRow();
                r.name = name;
                m.put(name, r);
            }
            SVPerfRow r = m.get(name);
            r.total += cnt;
            String s = (st == null) ? '' : st.trim().toLowerCase();
            if      (s == 'completed')                       r.done        += cnt;
            else if (s == 'rescheduled')                     r.rescheduled += cnt;
            else if (s == 'cancelled' || s == 'canceled')    r.cancelled   += cnt;
            else if (s == 'not interested' || s == 'lost')   r.lost        += cnt;
            else if (s == 'scheduled')                       r.scheduled   += cnt;
        }
        List<SVPerfRow> rows = new List<SVPerfRow>();
        for (SVPerfRow r : m.values()) {
            r.convPct = pct(r.done, r.total);
            rows.add(r);
        }
        return rows;
    }

    private static List<SVOwnerProjRow> getSVByOwnerProject(DateTime f, DateTime t) {
        Map<String,SVOwnerProjRow> m = new Map<String,SVOwnerProjRow>();
        List<AggregateResult> ars;
        if (useActivityScope()) {
            ars = [
                SELECT Owner.Name o, Project__r.Name p, Status__c st, COUNT(Id) cnt
                FROM Site_Visit__c
                WHERE Scheduled_Date_Time__c >= :f AND Scheduled_Date_Time__c <= :t
                GROUP BY Owner.Name, Project__r.Name, Status__c
            ];
        } else {
            ars = [
                SELECT Owner.Name o, Project__r.Name p, Status__c st, COUNT(Id) cnt
                FROM Site_Visit__c
                WHERE Lead__c IN :gLeadIds
                GROUP BY Owner.Name, Project__r.Name, Status__c
            ];
        }
        for (AggregateResult ar : ars) {
            String owner = (String)ar.get('o');  if (owner == null) owner = 'Unassigned';
                if (EXCLUDED_USERS.contains(owner)) continue;     
            String proj  = (String)ar.get('p');  if (proj  == null) proj  = 'No project';
            String st    = (String)ar.get('st');
            Integer cnt  = (Integer)ar.get('cnt');
            String key = owner + '||' + proj;
            if (!m.containsKey(key)) {
                SVOwnerProjRow r = new SVOwnerProjRow();
                r.owner = owner; r.project = proj;
                m.put(key, r);
            }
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
        for (SVOwnerProjRow r : m.values()) {
            r.convPct = pct(r.done, r.total);
            rows.add(r);
        }
        return rows;
    }

    private static List<ManagerRow> getManagerPerf(DateTime f, DateTime t) {
        Map<String,ManagerRow> m = new Map<String,ManagerRow>();
        try {
            for (Site_Visit__c sv : [
                SELECT Owner.Name, Status__c, Scheduled_Date_Time__c, Completed_Date_Time__c
                FROM Site_Visit__c
                WHERE (Scheduled_Date_Time__c >= :f AND Scheduled_Date_Time__c <= :t)
                   OR (Completed_Date_Time__c >= :f AND Completed_Date_Time__c <= :t)
                LIMIT 50000
            ]) {
                String name = (sv.Owner != null && sv.Owner.Name != null) ? sv.Owner.Name : 'Unassigned';
                  if (EXCLUDED_USERS.contains(name)) continue;   
                if (!m.containsKey(name)) { ManagerRow r = new ManagerRow(); r.name = name; m.put(name, r); }
                ManagerRow r = m.get(name);
                Boolean schedIn = sv.Scheduled_Date_Time__c != null
                    && sv.Scheduled_Date_Time__c >= f && sv.Scheduled_Date_Time__c <= t;
                Boolean compIn  = sv.Completed_Date_Time__c != null
                    && sv.Completed_Date_Time__c >= f && sv.Completed_Date_Time__c <= t;
                String st = sv.Status__c != null ? sv.Status__c.trim().toLowerCase() : '';
                r.total++;
                if (schedIn)                                              r.scheduled++;
                if (compIn && st == 'completed')                          r.svDone++;
                if (schedIn && (st == 'cancelled' || st == 'canceled'))   r.cancelled++;
                if (schedIn && (st == 'not interested' || st == 'lost'))  r.lost++;
            }
        } catch (Exception e) {}

Date bF = winDate(f, true);
Date bT = winDate(t, false);
for (AggregateResult ar : [
    SELECT Owner.Name n, COUNT(Id) cnt FROM Booking__c
    WHERE Booking_Date__c >= :bF AND Booking_Date__c <= :bT
    AND Owner.Name NOT IN :EXCLUDED_USERS
    GROUP BY Owner.Name
]) {
            String name = (String)ar.get('n');
            if (String.isBlank(name)) continue;
            if (!m.containsKey(name)) { ManagerRow r = new ManagerRow(); r.name = name; m.put(name, r); }
            m.get(name).bookings = (Integer)ar.get('cnt');
        }

        List<ManagerRow> rows = new List<ManagerRow>();
        for (ManagerRow r : m.values()) {
            r.convPct = pct(r.bookings, r.svDone);
            rows.add(r);
        }
        for (Integer i=0;i<rows.size();i++)
            for (Integer j=i+1;j<rows.size();j++)
                if (rows[j].bookings > rows[i].bookings ||
                   (rows[j].bookings == rows[i].bookings && rows[j].svDone > rows[i].svDone)) {
                    ManagerRow tmp=rows[i]; rows[i]=rows[j]; rows[j]=tmp;
                }
        return rows;
    }

    private static List<SVDoneRow> svDoneTodayByMonth(DateTime f, DateTime t, Boolean wantCurrentMonth) {
        Date monthStart = Date.today().toStartOfMonth();
        Map<String,Integer> byOwner = new Map<String,Integer>();
        try {
            for (Site_Visit__c sv : [
                SELECT Owner.Name, Lead__r.CreatedDate, Opportunity__r.Lead__r.CreatedDate
                FROM Site_Visit__c
                WHERE Status__c = 'Completed'
                AND Completed_Date_Time__c >= :f AND Completed_Date_Time__c <= :t
            ]) {
                DateTime created = (sv.Lead__r != null) ? sv.Lead__r.CreatedDate : null;
                if (created == null && sv.Opportunity__r != null && sv.Opportunity__r.Lead__r != null)
                    created = sv.Opportunity__r.Lead__r.CreatedDate;
                Boolean isCurrent = (created != null) && (created >= monthStart);
                if (isCurrent != wantCurrentMonth) continue;
                String name = (sv.Owner != null && sv.Owner.Name != null) ? sv.Owner.Name : 'Unassigned';
                if (EXCLUDED_USERS.contains(name)) continue;     
                byOwner.put(name, (byOwner.containsKey(name) ? byOwner.get(name) : 0) + 1);
            }
        } catch (Exception e) {}

        List<SVDoneRow> rows = new List<SVDoneRow>();
        for (String k : byOwner.keySet()) {
            SVDoneRow r = new SVDoneRow(); r.name = k; r.done = byOwner.get(k); rows.add(r);
        }
        for (Integer i=0;i<rows.size();i++)
            for (Integer j=i+1;j<rows.size();j++)
                if (rows[j].done > rows[i].done) { SVDoneRow tmp=rows[i]; rows[i]=rows[j]; rows[j]=tmp; }
        return rows;
    }

    /* SV Done — current-month leads. Toggle-aware: activity scope keys on the
       completion window; lead-gen scope keeps the original (all completed visits
       for the period's leads, split by lead month). */
    private static List<SVDoneRow> getSVDoneCurrentMonth(DateTime f, DateTime t) {
        if (useActivityScope()) return svDoneTodayByMonth(f, t, true);

        DateTime monthStart = DateTime.newInstance(
            Date.today().toStartOfMonth(), Time.newInstance(0,0,0,0));

        Set<Id> currentMonthLeadIds = new Set<Id>();
        for (Lead l : [
            SELECT Id FROM Lead WHERE CreatedDate >= :monthStart LIMIT 5000
        ]) { currentMonthLeadIds.add(l.Id); }

        List<SVDoneRow> rows = new List<SVDoneRow>();
        if (!currentMonthLeadIds.isEmpty()) {
            for (AggregateResult ar : [
                SELECT Owner.Name n, COUNT(Id) done FROM Site_Visit__c
                WHERE Lead__c IN :gLeadIds
                AND Status__c = 'Completed' AND Lead__c IN :currentMonthLeadIds
                GROUP BY Owner.Name ORDER BY COUNT(Id) DESC
            ]) {
                SVDoneRow r = new SVDoneRow();
                r.name = (String)ar.get('n');
                r.done = (Integer)ar.get('done');
                rows.add(r);
            }
        }
        return rows;
    }

    private static List<SVDoneRow> getSVDoneOldMonth(DateTime f, DateTime t) {
        if (useActivityScope()) return svDoneTodayByMonth(f, t, false);

        DateTime monthStart = DateTime.newInstance(
            Date.today().toStartOfMonth(), Time.newInstance(0,0,0,0));

        Set<Id> oldLeadIds = new Set<Id>();
        for (Lead l : [
            SELECT Id FROM Lead WHERE CreatedDate < :monthStart LIMIT 5000
        ]) { oldLeadIds.add(l.Id); }

        List<SVDoneRow> rows = new List<SVDoneRow>();
        if (!oldLeadIds.isEmpty()) {
            for (AggregateResult ar : [
                SELECT Owner.Name n, COUNT(Id) done FROM Site_Visit__c
                WHERE Lead__c IN :gLeadIds
                AND Status__c = 'Completed' AND Lead__c IN :oldLeadIds
                GROUP BY Owner.Name ORDER BY COUNT(Id) DESC
            ]) {
                SVDoneRow r = new SVDoneRow();
                r.name = (String)ar.get('n');
                r.done = (Integer)ar.get('done');
                rows.add(r);
            }
        }
        return rows;
    }

    private static SVSplitSummary getSVSplitSummary(DateTime f, DateTime t) {
        SVSplitSummary s = new SVSplitSummary();
        DateTime wStart = f;
        DateTime wEnd   = t;
        try {
            for (Site_Visit__c sv : [
                SELECT Lead__c, Opportunity__c, Status__c, Visit_Type__c,
                       Scheduled_Date_Time__c, Completed_Date_Time__c
                FROM Site_Visit__c
                WHERE (Scheduled_Date_Time__c >= :wStart AND Scheduled_Date_Time__c <= :wEnd)
                   OR (Completed_Date_Time__c >= :wStart AND Completed_Date_Time__c <= :wEnd)
                LIMIT 50000
            ]) {
                Boolean sched = sv.Scheduled_Date_Time__c != null
                    && sv.Scheduled_Date_Time__c >= wStart && sv.Scheduled_Date_Time__c <= wEnd;
                Boolean comp  = sv.Completed_Date_Time__c != null
                    && sv.Completed_Date_Time__c >= wStart && sv.Completed_Date_Time__c <= wEnd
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

    private static List<SVTypeRow> getOppSVByOwner(DateTime f, DateTime t) {
        DateTime wStart = f;
        DateTime wEnd   = t;
        Map<String,SVTypeRow> m = new Map<String,SVTypeRow>();
        try {
            for (Site_Visit__c sv : [
                SELECT Owner.Name, Status__c, Visit_Type__c,
                       Scheduled_Date_Time__c, Completed_Date_Time__c
                FROM Site_Visit__c
                WHERE Opportunity__c != null
                AND ((Scheduled_Date_Time__c >= :wStart AND Scheduled_Date_Time__c <= :wEnd)
                  OR (Completed_Date_Time__c >= :wStart AND Completed_Date_Time__c <= :wEnd))
                LIMIT 50000
            ]) {
                String name = (sv.Owner != null && sv.Owner.Name != null) ? sv.Owner.Name : 'Unassigned';
                if (EXCLUDED_USERS.contains(name)) continue;
                if (!m.containsKey(name)) { SVTypeRow r = new SVTypeRow(); r.name = name; m.put(name, r); }
                SVTypeRow r = m.get(name);
                if (sv.Scheduled_Date_Time__c != null
                    && sv.Scheduled_Date_Time__c >= wStart && sv.Scheduled_Date_Time__c <= wEnd) r.scheduled++;
                if (sv.Completed_Date_Time__c != null
                    && sv.Completed_Date_Time__c >= wStart && sv.Completed_Date_Time__c <= wEnd
                    && sv.Status__c == 'Completed') r.done++;
                String st = sv.Status__c != null ? sv.Status__c.trim().toLowerCase() : '';
                Boolean schedInWin = sv.Scheduled_Date_Time__c != null
                    && sv.Scheduled_Date_Time__c >= wStart && sv.Scheduled_Date_Time__c <= wEnd;
                if (schedInWin && st == 'rescheduled')                      r.rescheduled++;
                if (schedInWin && (st == 'lost' || st == 'not interested')) r.lost++;
                String vt = sv.Visit_Type__c != null ? sv.Visit_Type__c.toLowerCase() : '';
                if (vt.contains('first')) r.first++;
                else if (vt.contains('revisit') || vt.contains('re-visit') || vt.contains('repeat')) r.revisit++;
                r.total++;
            }
        } catch (Exception e) {}
        List<SVTypeRow> rows = m.values();
        for (SVTypeRow r : rows) r.convPct = pct(r.done, r.scheduled);
        for (Integer i=0;i<rows.size();i++)
            for (Integer j=i+1;j<rows.size();j++)
                if (rows[j].done > rows[i].done) { SVTypeRow tmp=rows[i]; rows[i]=rows[j]; rows[j]=tmp; }
        return rows;
    }

    private static List<SVCancelRow> getSVCancelledLost(DateTime f, DateTime t) {
        Map<String,SVCancelRow> ownerMap = new Map<String,SVCancelRow>();
        for (AggregateResult ar : [
            SELECT Owner.Name n, Status__c st, COUNT(Id) cnt FROM Site_Visit__c
            WHERE Status__c IN ('Cancelled','Not Interested','Missed')
            AND Lead__c IN :gLeadIds
               AND Owner.Name NOT IN :EXCLUDED_USERS 
            GROUP BY Owner.Name, Status__c
        ]) {
            String  name = (String)ar.get('n');
            String  st   = (String)ar.get('st');
            Integer cnt  = (Integer)ar.get('cnt');
            if (!ownerMap.containsKey(name)) {
                SVCancelRow r = new SVCancelRow();
                r.name = name; r.cancelled = 0; r.lost = 0; r.missed = 0;
                ownerMap.put(name, r);
            }
            if (st == 'Cancelled')      ownerMap.get(name).cancelled += cnt;
            if (st == 'Not Interested') ownerMap.get(name).lost      += cnt;
            if (st == 'Missed')         ownerMap.get(name).missed    += cnt;
        }
        return ownerMap.values();
    }

    /* ═══ OPPORTUNITY BY OWNER — ratings + stages (created in the period) ═══ */
    private static List<OppOwnerRow> getOppByOwner(DateTime f, DateTime t) {
        Map<String,OppOwnerRow>         m  = new Map<String,OppOwnerRow>();
        Map<String,Map<String,Integer>> sg = new Map<String,Map<String,Integer>>();

        Map<String, Schema.SObjectField> oFlds = Schema.SObjectType.Opportunity.fields.getMap();
        String rf = oFlds.containsKey('rating__c') ? 'Rating__c'
                  : (oFlds.containsKey('rating') ? 'Rating' : null);
        String ratingSel = rf != null ? (', ' + rf) : '';

        String q = 'SELECT Owner.Name, StageName' + ratingSel
                 + ' FROM Opportunity WHERE CreatedDate >= :f AND CreatedDate <= :t LIMIT 20000';

        for (SObject so : Database.query(q)) {
            SObject ow = so.getSObject('Owner');
            String name = (ow != null && ow.get('Name') != null) ? (String) ow.get('Name') : 'Unassigned';
            if (EXCLUDED_USERS.contains(name)) continue;     
            if (!m.containsKey(name)) { OppOwnerRow r = new OppOwnerRow(); r.name = name; m.put(name, r); sg.put(name, new Map<String,Integer>()); }
            OppOwnerRow r = m.get(name);
            r.total++;

            String ru = (rf != null && so.get(rf) != null) ? String.valueOf(so.get(rf)).toUpperCase() : '';
            if      (ru.contains('HOT'))  r.hot++;
            else if (ru.contains('WARM')) r.warm++;
            else if (ru.contains('COLD')) r.cold++;

            String stg = (String) so.get('StageName');
            String key = String.isBlank(stg) ? '(no stage)' : stg;
            Map<String,Integer> sm = sg.get(name);
            sm.put(key, (sm.containsKey(key) ? sm.get(key) : 0) + 1);
            String sl = key.toLowerCase();
            if      (sl.contains('won'))  r.won++;
            else if (sl.contains('lost')) r.lost++;
            else                          r.open++;
        }

        List<OppOwnerRow> rows = new List<OppOwnerRow>();
        for (OppOwnerRow r : m.values()) {
            r.stages = new List<StageCount>();
            Map<String,Integer> sm = sg.get(r.name);
            for (String k : sm.keySet()) {
                StageCount sc = new StageCount(); sc.label = k; sc.count = sm.get(k);
                r.stages.add(sc);
            }
            rows.add(r);
        }
        for (Integer i=0;i<rows.size();i++)
            for (Integer j=i+1;j<rows.size();j++)
                if (rows[j].total > rows[i].total) { OppOwnerRow tmp=rows[i]; rows[i]=rows[j]; rows[j]=tmp; }
        return rows;
    }

    private static List<ProjectRow> getProjectWise(DateTime f, DateTime t) {
        Map<String,ProjectRow> pm = new Map<String,ProjectRow>();
        Set<Id> projIds = new Set<Id>();

        for (AggregateResult ar : [
            SELECT Project__c pid, COUNT(Id) cnt FROM Lead
            WHERE CreatedDate >= :f AND CreatedDate <= :t AND Project__c != null
            GROUP BY Project__c ORDER BY COUNT(Id) DESC LIMIT 20
        ]) {
            String pid = (String)ar.get('pid');
            if (pid == null) continue;
            projIds.add(pid);
            ProjectRow r = new ProjectRow();
            r.projectName = pid;
            r.leads       = (Integer)ar.get('cnt');
            r.svScheduled = 0; r.svDone = 0; r.bookings = 0;
            pm.put(pid, r);
        }

        for (AggregateResult ar : [
            SELECT Project__c pid, COUNT(Id) cnt FROM Site_Visit__c
            WHERE Scheduled_Date_Time__c >= :f AND Scheduled_Date_Time__c <= :t
            AND Project__c != null GROUP BY Project__c
        ]) {
            String  pid = (String)ar.get('pid');
            if (pid == null) continue;
            projIds.add(pid);
            if (!pm.containsKey(pid)) {
                ProjectRow r = new ProjectRow();
                r.projectName = pid; r.leads = 0;
                r.svScheduled = 0; r.svDone = 0; r.bookings = 0;
                pm.put(pid, r);
            }
            pm.get(pid).svScheduled = (Integer)ar.get('cnt');
        }
        for (AggregateResult ar : [
            SELECT Project__c pid, COUNT(Id) cnt FROM Site_Visit__c
            WHERE Completed_Date_Time__c >= :f AND Completed_Date_Time__c <= :t
            AND Status__c = 'Completed' AND Project__c != null GROUP BY Project__c
        ]) {
            String  pid = (String)ar.get('pid');
            if (pid == null) continue;
            projIds.add(pid);
            if (!pm.containsKey(pid)) {
                ProjectRow r = new ProjectRow();
                r.projectName = pid; r.leads = 0;
                r.svScheduled = 0; r.svDone = 0; r.bookings = 0;
                pm.put(pid, r);
            }
            pm.get(pid).svDone = (Integer)ar.get('cnt');
        }

        for (AggregateResult ar : [
            SELECT Project__c pid, COUNT(Id) cnt FROM Booking__c
            WHERE Opportunity__r.Lead__c IN :gLeadIds AND Project__c != null
            GROUP BY Project__c
        ]) {
            String  pid = (String)ar.get('pid');
            Integer cnt = (Integer)ar.get('cnt');
            if (pid == null) continue;
            projIds.add(pid);
            if (pm.containsKey(pid)) pm.get(pid).bookings = cnt;
        }
        // ── RnR / Follow-up / Not Interested / Poor per project ──
        // Lead.Customer_Response__c per lead, mapped to the lead's project.
        for (Lead l : [
            SELECT Id, Project__c, Customer_Response__c FROM Lead
            WHERE CreatedDate >= :f AND CreatedDate <= :t AND Project__c != null
            LIMIT 50000
        ]) {
            String pid = l.Project__c;
            if (!pm.containsKey(pid)) continue;
            String resp = l.Customer_Response__c;
            ProjectRow r = pm.get(pid);
            if      (resp == 'RnR')            r.rnr++;
            else if (resp == 'Follow-Up')      r.followUp++;
            else if (resp == 'Not Interested') r.notInterested++;
            else if (resp == 'Poor')           r.poor++;
        }
        if (!projIds.isEmpty()) {
            for (Project__c p : [SELECT Id, Name FROM Project__c WHERE Id IN :projIds]) {
                if (pm.containsKey(p.Id)) pm.get(p.Id).projectName = p.Name;
            }
        }

        for (ProjectRow r : pm.values()) {
            r.leadToSvPct    = pct(r.svDone,   r.leads);
            r.svToBookingPct = pct(r.bookings, r.svDone);
            r.convPct        = pct(r.bookings, r.leads);
        }
        return pm.values();
    }

    private static MatrixCell psmCell(Map<String,MatrixCell> m, Id pid, String src) {
        String k = pid + '||' + src;
        if (!m.containsKey(k)) { MatrixCell c = new MatrixCell(); c.source = src; m.put(k, c); }
        return m.get(k);
    }
    private static void psmAdd(MatrixCell d, MatrixCell s) {
        d.leads += s.leads; d.followUp += s.followUp; d.rnr += s.rnr;
        d.svScheduled += s.svScheduled; d.svDone += s.svDone;
        d.notInterested += s.notInterested; d.poor += s.poor; d.sale += s.sale;
    }
    private static void psmFinal(MatrixCell c) {
        c.leadToSvPct = pct(c.svDone, c.leads);
        c.svToSalePct = pct(c.sale,   c.svDone);
    }

    private static ProjectSourceMatrix getProjectSourceMatrix(DateTime f, DateTime t) {
        ProjectSourceMatrix out = new ProjectSourceMatrix();

        Map<Id,Id>             leadProj = new Map<Id,Id>();
        Map<Id,String>         leadSrc  = new Map<Id,String>();
        Set<Id>                projIds  = new Set<Id>();
        Set<String>            srcSet   = new Set<String>();
        Map<String,MatrixCell> cell     = new Map<String,MatrixCell>();   // pid||source -> cell

       
       // 1. Leads created in the window that carry a project.
        //    Walkin / Calls fan out by Lead_Sub_Source__c → "SubSource (Source)";
        //    blank sub-source → "Others (Source)". All other sources stay as-is.
        Set<String> fanOut = new Set<String>{ 'walkin', 'calls' };
        for (Lead l : [
            SELECT Id, Project__c, LeadSource, Lead_Sub_Source__c,Customer_Response__c FROM Lead
            WHERE CreatedDate >= :f AND CreatedDate <= :t AND Project__c != null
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
            projIds.add(l.Project__c);
            srcSet.add(src);
          
            MatrixCell a = psmCell(cell, l.Project__c, src);
            a.leads++;

            String resp = l.Customer_Response__c;
            if      (resp == 'Follow-Up')      a.followUp++;
            else if (resp == 'RnR')            a.rnr++;
            else if (resp == 'Not Interested') a.notInterested++;
            else if (resp == 'Poor')           a.poor++;
        }
        if (leadProj.isEmpty()) return out;   // genuinely no project-tagged leads in window

        // 2. Latest call-task disposition per lead
       // 2. Latest call-task disposition per lead
        /*try {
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
        } catch (Exception e) { /* tasks unavailable — leave dispo counts at 0  }*/

        // 3. Site visits for those leads (scheduled / completed inside the window)
        try {
            for (Site_Visit__c sv : [
                SELECT Lead__c, Status__c, Scheduled_Date_Time__c, Completed_Date_Time__c
                FROM Site_Visit__c WHERE Lead__c IN :leadProj.keySet() LIMIT 50000
            ]) {
                if (sv.Lead__c == null || !leadProj.containsKey(sv.Lead__c)) continue;
                MatrixCell a = psmCell(cell, leadProj.get(sv.Lead__c), leadSrc.get(sv.Lead__c));
                if (sv.Scheduled_Date_Time__c != null
                    && sv.Scheduled_Date_Time__c >= f && sv.Scheduled_Date_Time__c <= t) a.svScheduled++;
                if (sv.Status__c == 'Completed' && sv.Completed_Date_Time__c != null
                    && sv.Completed_Date_Time__c >= f && sv.Completed_Date_Time__c <= t) a.svDone++;
            }
        } catch (Exception e) { /* SV unavailable — leave SV counts at 0 */ }

        // 4. Sales (bookings) attributed to the lead's project + source via Opportunity → Lead
        try {
            for (Booking__c b : [
                SELECT Opportunity__r.Lead__c FROM Booking__c
                WHERE Opportunity__r.Lead__c IN :leadProj.keySet() LIMIT 50000
            ]) {
                Id lid = b.Opportunity__r != null ? b.Opportunity__r.Lead__c : null;
                if (lid == null || !leadProj.containsKey(lid)) continue;
                psmCell(cell, leadProj.get(lid), leadSrc.get(lid)).sale++;
            }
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

        return out;
    }

    private static List<InventoryRow> getInventory() {
        List<InventoryRow> rows = new List<InventoryRow>();
        Map<String,Schema.SObjectType> gd = Schema.getGlobalDescribe();
        if (!gd.containsKey('Unit__c')) return rows;
        Map<String,Schema.SObjectField> fm = gd.get('Unit__c').getDescribe().fields.getMap();

        List<String> projFields = new List<String>();
        for (String fld : new List<String>{'Project_Lookup__c','Project__c','Project_Name__c'})
            if (fm.containsKey(fld.toLowerCase())) projFields.add(fld);
        if (projFields.isEmpty()) return rows;

        String statF = fm.containsKey('booking_status__c') ? 'Booking_Status__c'
                     : (fm.containsKey('status__c') ? 'Status__c' : null);

        String sel = String.join(projFields, ', ');
        if (statF != null) sel += ', ' + statF;
        String q = 'SELECT ' + sel + ' FROM Unit__c LIMIT 50000';

        Map<String,InventoryRow> invMap = new Map<String,InventoryRow>();
        Set<Id> projIds = new Set<Id>();
        for (SObject u : Database.query(q)) {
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
                InventoryRow r = new InventoryRow();
                r.projectName = (pname != null ? pname : pid); r.total = 0;
                r.available = 0; r.booked = 0; r.blocked = 0;
                invMap.put(pid, r);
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
        rows.addAll(invMap.values());
        return rows;
    }

private static List<BookingRow> getBookings(DateTime f, DateTime t) {
    List<BookingRow> rows     = new List<BookingRow>();
    Date bF = winDate(f, true);
    Date bT = winDate(t, false);
    List<Booking__c> bookings = [
        SELECT Id, Name, Project__r.Name, Owner.Name,
               Stage__c, Booking_Amount__c, Block_Wing_Tower__c,
               Floor__c, Source__c, Date_of_Booking__c,
               Opportunity__c, Opportunity__r.Name
        FROM Booking__c
        WHERE Booking_Date__c >= :bF AND Booking_Date__c <= :bT
            AND Owner.Name NOT IN :EXCLUDED_USERS 
        ORDER BY Booking_Date__c DESC LIMIT 100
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

    for (Booking__c b : bookings) {
        BookingRow r     = new BookingRow();
        r.id             = b.Id;
        r.bookingName    = b.Name;
        r.projectName    = b.Project__r != null ? b.Project__r.Name : '';
        r.salesManager   = b.Owner      != null ? b.Owner.Name      : '';
        r.stage          = b.Stage__c;
        r.blockWingTower = b.Block_Wing_Tower__c;
        r.floor          = b.Floor__c;
        r.source         = b.Source__c;
        r.leadName       = b.Opportunity__c != null
                           ? (oppToLeadName.containsKey(b.Opportunity__c)
                              ? oppToLeadName.get(b.Opportunity__c) : '')
                           : '';
        r.value          = b.Booking_Amount__c != null ? b.Booking_Amount__c.longValue() : 0;
        r.formattedValue = fmtCurrency(r.value);
        rows.add(r);
    }
    return rows;
}

    private static OppSummary getOpportunities(DateTime f, DateTime t) {
        OppSummary s = new OppSummary();
        s.hot = 0; s.warm = 0; s.cold = 0; s.totalValue = 0;

        String oppRatingField = null;
        Map<String, Schema.SObjectField> oppFields = Schema.SObjectType.Opportunity.fields.getMap();
        if      (oppFields.containsKey('rating__c')) oppRatingField = 'Rating__c';
        else if (oppFields.containsKey('rating'))    oppRatingField = 'Rating';

        Boolean counted = false;
        Set<Id> genLeadIds = gLeadIds;
        if (oppRatingField != null) {
            try {
                String q = 'SELECT ' + oppRatingField + ' rt FROM Opportunity '
                         + 'WHERE Lead__c IN :genLeadIds LIMIT 20000';
                for (SObject so : Database.query(q)) {
                    Object rv = so.get(oppRatingField);
                    String ru = rv != null ? String.valueOf(rv).toUpperCase() : '';
                    if      (ru.contains('HOT'))  s.hot++;
                    else if (ru.contains('WARM')) s.warm++;
                    else if (ru.contains('COLD')) s.cold++;
                }
                counted = true;
            } catch (Exception e) { counted = false; }
        }

        if (!counted) {
            for (AggregateResult ar : [
                SELECT Rating r, COUNT(Id) cnt FROM Lead
                WHERE CreatedDate >= :f AND CreatedDate <= :t AND Rating != null
                GROUP BY Rating
            ]) {
                String  rating = (String)ar.get('r');
                Integer cnt    = (Integer)ar.get('cnt');
                if (rating == 'Hot')  s.hot  += cnt;
                if (rating == 'Warm') s.warm += cnt;
                if (rating == 'Cold') s.cold += cnt;
            }
        }

        Set<Id> leadIds = new Set<Id>();
        for (Lead l : [
            SELECT Id FROM Lead WHERE CreatedDate >= :f AND CreatedDate <= :t LIMIT 2000
        ]) { leadIds.add(l.Id); }

        if (!leadIds.isEmpty()) {
            for (AggregateResult ar : [
                SELECT SUM(Amount) total FROM Opportunity
                WHERE Lead__c IN :leadIds
                AND StageName NOT IN ('Closed Won','Closed Lost')
            ]) {
                Decimal total = (Decimal)ar.get('total');
                if (total != null) s.totalValue = total.longValue();
            }
        }
        return s;
    }

    /* ═══ BUSINESS IMPACT (now incl. live "currently scheduled" backlog) ═══ */
    private static BusinessImpact getBusinessImpact(DateTime f, DateTime t, Long collectionVal) {
        BusinessImpact b = new BusinessImpact();

        b.svScheduled = [
            SELECT COUNT() FROM Site_Visit__c
            WHERE Scheduled_Date_Time__c >= :f AND Scheduled_Date_Time__c <= :t
        ];

        // Open visits scheduled WITHIN the selected period (Status still 'Scheduled'),
        // using the same 5:30 PM window (f/t) as every other tile. This is a subset
        // of SV Scheduled — the ones not yet completed / cancelled / rescheduled —
        // so it now scales with Today / Week / Month / Quarter and reconciles below.
        b.svCurrentlyScheduled = [
            SELECT COUNT() FROM Site_Visit__c
            WHERE Status__c = 'Scheduled'
            AND Scheduled_Date_Time__c >= :f AND Scheduled_Date_Time__c <= :t
        ];

        b.svCompleted = [
            SELECT COUNT() FROM Site_Visit__c
            WHERE Completed_Date_Time__c >= :f AND Completed_Date_Time__c <= :t
            AND Status__c = 'Completed'
        ];

      Date bF2 = winDate(f, true);
Date bT2 = winDate(t, false);
for (AggregateResult ar : [
    SELECT COUNT(Id) cnt, SUM(Booking_Amount__c) val FROM Booking__c
    WHERE Booking_Date__c >= :bF2 AND Booking_Date__c <= :bT2
        AND Owner.Name NOT IN :EXCLUDED_USERS  
]) {
            b.bookings     = (Integer) ar.get('cnt');
            Decimal v      = (Decimal) ar.get('val');
            b.bookingValue = (v != null ? v.longValue() : 0);
        }
        b.formattedBookingValue = fmtCurrency(b.bookingValue);

        b.collectionValue     = (collectionVal != null ? collectionVal : 0);
        b.formattedCollection = fmtCurrency(b.collectionValue);

        try {
            Map<String, Schema.SObjectField> oFlds = Schema.SObjectType.Opportunity.fields.getMap();
            String rf = oFlds.containsKey('rating__c') ? 'Rating__c' : (oFlds.containsKey('rating') ? 'Rating' : null);
            if (rf != null && oFlds.containsKey('closure_expected_date__c')) {
                Date dFrom = gDateFrom, dTo = gDateTo, todayDate = Date.today();
                String q = 'SELECT ' + rf + ', StageName FROM Opportunity WHERE ';
                if (dFrom != null && dTo != null)
                    q += 'Closure_Expected_Date__c >= :dFrom AND Closure_Expected_Date__c <= :dTo ';
                else
                    q += 'Closure_Expected_Date__c = :todayDate ';
                q += 'LIMIT 20000';
                for (SObject so : Database.query(q)) {
                    String ru  = so.get(rf) != null ? String.valueOf(so.get(rf)).toUpperCase() : '';
                    String stg = (String) so.get('StageName');
                    Boolean lost = stg != null && stg.toLowerCase().contains('lost');
                    if      (lost)                b.oppLost++;
                    else if (ru.contains('HOT'))  b.oppHot++;
                    else if (ru.contains('WARM')) b.oppWarm++;
                    else if (ru.contains('COLD')) b.oppCold++;
                }
            }
        } catch (Exception e) {}

        return b;
    }

    private static Long getMarketingSpend(DateTime f, DateTime t) {
        Long total = 0;
        try {
            String fromStr = dStr(winDate(f, true));
            String toStr   = dStr(winDate(t, false));
            String soql = 'SELECT SUM(Amount__c) total FROM Marketing_Spend__c '
                        + 'WHERE Spend_Date__c >= ' + fromStr
                        + ' AND Spend_Date__c <= ' + toStr;
            List<AggregateResult> res = Database.query(soql);
            if (!res.isEmpty()) {
                Decimal d = (Decimal)res[0].get('total');
                if (d != null) total = d.longValue();
            }
        } catch(Exception e) { total = 0; }
        return total;
    }

    private static Long getCollectionValue(DateTime f, DateTime t) {
        Long total = 0;
        try {
            String fromStr = dStr(winDate(f, true));
            String toStr   = dStr(winDate(t, false));
            String soql = 'SELECT SUM(Amount__c) total FROM Collection__c '
                        + 'WHERE Collection_Date__c >= ' + fromStr
                        + ' AND Collection_Date__c <= ' + toStr;
            List<AggregateResult> res = Database.query(soql);
            if (!res.isEmpty()) {
                Decimal d = (Decimal)res[0].get('total');
                if (d != null) total = d.longValue();
            }
        } catch(Exception e) { total = 0; }
        return total;
    }

    private static List<SourceRnrRow> getSourceRnrAnalysis(DateTime f, DateTime t) {
        Map<String,Integer> totalBySource  = contactedBySource(f, t);
        Map<String,Integer> rnrBySource    = dispoBySource('Sub_Status__c',          'RnR',            f, t);
        Map<String,Integer> lostBySource   = dispoBySource('Sub_Status__c',          'Not Interested', f, t);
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

    public class DispoRow {
        public Id leadId; public String leadName, owner, source, reason, remarks, dateShow;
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

    private static List<OwnerCountRow> dispoByOwner(String field, String value, DateTime f, DateTime t) {
        Map<String,Integer> m = new Map<String,Integer>();
        for (DispoRow d : dispoRows(field, value, f, t)) {
            String nm = String.isBlank(d.owner) ? 'Unassigned' : d.owner;
            m.put(nm, (m.containsKey(nm) ? m.get(nm) : 0) + 1);
        }
        return ownerRowsSorted(m);
    }

    private static Map<String,Integer> dispoBySource(String field, String value, DateTime f, DateTime t) {
        Map<String,Integer> m = new Map<String,Integer>();
        for (DispoRow d : dispoRows(field, value, f, t)) {
            m.put(d.source, (m.containsKey(d.source) ? m.get(d.source) : 0) + 1);
        }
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
        for (Lead l : [SELECT Id, LeadSource FROM Lead WHERE Id IN :callsPerLead.keySet()]) {
            Integer c = callsPerLead.get(l.Id);
            m.put(l.LeadSource, (m.containsKey(l.LeadSource) ? m.get(l.LeadSource) : 0) + c);
        }
        return m;
    }

    private static List<LeadDetailRow> dispoDetailRows(String field, String value,
                                       String srcFilter, String reasonFilter, DateTime f, DateTime t) {
        List<LeadDetailRow> rows = new List<LeadDetailRow>();
        for (DispoRow d : dispoRows(field, value, f, t)) {
            if (srcFilter != null) {
                if (srcFilter == 'Unknown') { if (d.source != null) continue; }
                else if (d.source != srcFilter) continue;
            }
            if (reasonFilter != null) {
                if (reasonFilter == 'Not specified') { if (String.isNotBlank(d.reason)) continue; }
                else if (d.reason != reasonFilter) continue;
            }
            LeadDetailRow r = new LeadDetailRow();
            r.id          = d.leadId;
            r.name        = d.leadName;
            r.owner       = d.owner;
            r.source      = d.source;
            r.status      = value;
            r.custResponse= value;
            r.extra       = (d.reason != null ? ('Reason: ' + d.reason) : '')
                          + (String.isNotBlank(d.remarks) ? ('  · ' + d.remarks) : '');
            r.createdDate = d.dateShow;
            rows.add(r);
        }
        return rows;
    }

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
                FROM Opportunity WHERE Id IN :latestByOpp.keySet()
            ]);
        } catch (Exception e) {
            opps = new Map<Id, Opportunity>([
                SELECT Id, Name, StageName, Owner.Name
                FROM Opportunity WHERE Id IN :latestByOpp.keySet()
            ]);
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

    private static List<OwnerCountRow> oppSvLostByOwner(DateTime f, DateTime t) {
        Map<String,Integer> m = new Map<String,Integer>();
        for (DispoRow d : oppSvLostRows(f, t)) {
            String nm = String.isBlank(d.owner) ? 'Unassigned' : d.owner;
            m.put(nm, (m.containsKey(nm) ? m.get(nm) : 0) + 1);
        }
        return ownerRowsSorted(m);
    }

    private static Map<String, List<DispoRow>> gOppDispoCache = new Map<String, List<DispoRow>>();

    private static List<DispoRow> oppDispoRows(String value, DateTime f, DateTime t) {
        List<DispoRow> out = new List<DispoRow>();
        if (f == null || t == null || String.isBlank(value)) return out;
        String key = value + '|' + String.valueOf(f) + '|' + String.valueOf(t);
        if (gOppDispoCache.containsKey(key)) return gOppDispoCache.get(key);

        List<Task> tasks = new List<Task>();
        Set<Id> oppIds = new Set<Id>();
        try {
            for (Task tk : [
                SELECT WhatId, What.Type, Owner.Name, Reason_for_Not_Intrested__c,
                       Remarks__c, LastModifiedDate
                FROM Task
                WHERE Customer_Response_SM__c = :value
                AND LastModifiedDate >= :f AND LastModifiedDate <= :t
                AND WhatId != null
                ORDER BY LastModifiedDate DESC
            ]) {
                if (tk.What != null && tk.What.Type == 'Opportunity') {
                    tasks.add(tk); oppIds.add(tk.WhatId);
                }
            }
        } catch (Exception e) { gOppDispoCache.put(key, out); return out; }
        if (tasks.isEmpty()) { gOppDispoCache.put(key, out); return out; }

        Map<Id, Opportunity> opps;
        try {
            opps = new Map<Id, Opportunity>([
                SELECT Id, Name, Owner.Name, Lead__r.LeadSource
                FROM Opportunity WHERE Id IN :oppIds]);
        } catch (Exception e) {
            opps = new Map<Id, Opportunity>([
                SELECT Id, Name, Owner.Name FROM Opportunity WHERE Id IN :oppIds]);
        }

        for (Task tk : tasks) {
            Opportunity o = opps.get(tk.WhatId);
            DispoRow d = new DispoRow();
            d.leadId   = tk.WhatId;
            d.leadName = (o != null) ? o.Name : '';
            d.owner    = (tk.Owner != null && tk.Owner.Name != null) ? tk.Owner.Name
                        : ((o != null && o.Owner != null) ? o.Owner.Name : 'Unassigned');
            d.source   = (o != null && o.Lead__r != null) ? o.Lead__r.LeadSource : null;
            d.reason   = (String) tk.get('Reason_for_Not_Intrested__c');
            d.remarks  = (String) tk.get('Remarks__c');
            d.dateShow = tk.LastModifiedDate != null ? tk.LastModifiedDate.format('dd MMM, hh:mm a') : '';
            out.add(d);
        }
        gOppDispoCache.put(key, out);
        return out;
    }

    private static List<OwnerCountRow> oppDispoByOwner(String value, DateTime f, DateTime t) {
        Map<String,Integer> m = new Map<String,Integer>();
        for (DispoRow d : oppDispoRows(value, f, t)) {
            String nm = String.isBlank(d.owner) ? 'Unassigned' : d.owner;
            m.put(nm, (m.containsKey(nm) ? m.get(nm) : 0) + 1);
        }
        return ownerRowsSorted(m);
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

    private static List<LeadDetailRow> oppSvLostDetailRows(String srcFilter, String reasonFilter,
                                                           DateTime f, DateTime t) {
        List<LeadDetailRow> rows = new List<LeadDetailRow>();
        for (DispoRow d : oppSvLostRows(f, t)) {
            if (srcFilter != null) {
                if (srcFilter == 'Unknown') { if (d.source != null) continue; }
                else if (d.source != srcFilter) continue;
            }
            if (reasonFilter != null) {
                if (reasonFilter == 'Not specified') { if (String.isNotBlank(d.reason)) continue; }
                else if (d.reason != reasonFilter) continue;
            }
            LeadDetailRow r = new LeadDetailRow();
            r.id          = d.leadId;
            r.name        = d.leadName;
            r.owner       = d.owner;
            r.source      = d.source;
            r.status      = 'Closed Lost';
            r.custResponse= 'Not Interested';
            r.extra       = (d.reason != null ? ('Reason: ' + d.reason) : '')
                          + (String.isNotBlank(d.remarks) ? ('  · ' + d.remarks) : '');
            r.createdDate = d.dateShow;
            rows.add(r);
        }
        return rows;
    }

    private static List<OwnerCountRow> ownerRowsSorted(Map<String,Integer> m) {
        List<OwnerCountRow> rows = new List<OwnerCountRow>();
        for (String nm : m.keySet()) {
            OwnerCountRow r = new OwnerCountRow();
            r.name = nm; r.count = m.get(nm);
            rows.add(r);
        }
        for (Integer i=0;i<rows.size();i++)
            for (Integer j=i+1;j<rows.size();j++)
                if (rows[j].count > rows[i].count) { OwnerCountRow tmp=rows[i]; rows[i]=rows[j]; rows[j]=tmp; }
        if (!rows.isEmpty()) rows[0].critical = true;
        return rows;
    }

    private static List<OwnerCountRow> getRnrByOwner() {
        return dispoByOwner('Sub_Status__c', 'RnR', gFromDT, gToDT);
    }
    private static List<OwnerCountRow> getNotInterestedByOwner(DateTime f, DateTime t) {
        return dispoByOwner('Sub_Status__c', 'Not Interested', f, t);
    }
    private static List<OwnerCountRow> getSVLostByOwner() {
        return oppSvLostByOwner(gFromDT, gToDT);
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
            missed.add(c);
            String oname = c.Owner != null ? c.Owner.Name : 'Unassigned';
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

    private static List<MissedCallRow> getMissedCallsToday() {
        List<MissedCallRow> rows  = new List<MissedCallRow>();
        Date                today = Date.today();

        List<Task> tasks = [
            SELECT Id, WhoId, Who.Name, Owner.Name, Subject, ActivityDate
            FROM Task
            WHERE ActivityDate = :today AND IsClosed = false
            AND Sub_Status__c = 'RnR'
            AND WhoId != null
            ORDER BY CreatedDate DESC LIMIT 50
        ];

        Set<Id> leadWhoIds = new Set<Id>();
        for (Task tsk : tasks) {
            if (tsk.WhoId != null && String.valueOf(tsk.WhoId).startsWith('00Q')) {
                leadWhoIds.add(tsk.WhoId);
            }
        }

        Map<Id,String> leadSourceMap = new Map<Id,String>();
        if (!leadWhoIds.isEmpty()) {
            for (Lead l : [SELECT Id, LeadSource FROM Lead WHERE Id IN :leadWhoIds]) {
                leadSourceMap.put(l.Id, l.LeadSource);
            }
        }

        for (Task tsk : tasks) {
            MissedCallRow r = new MissedCallRow();
            r.id       = tsk.Id;
            r.leadName = tsk.Who   != null ? tsk.Who.Name  : '';
            r.source   = leadSourceMap.containsKey(tsk.WhoId)
                         ? leadSourceMap.get(tsk.WhoId) : '';
            r.owner    = tsk.Owner != null ? tsk.Owner.Name : '';
            r.subject  = tsk.Subject;
            rows.add(r);
        }
        return rows;
    }

    public class ReasonRow {
        @AuraEnabled public String reason;
        @AuraEnabled public Integer count = 0;
        @AuraEnabled public Integer pct = 0;
    }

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

    private static List<LeadDetailRow> svMonthDetails(String linkType, String value, DateTime f, DateTime t) {
        List<LeadDetailRow> out = new List<LeadDetailRow>();
        DateTime wStart = f;
        DateTime wEnd   = t;
        String wh = '((Scheduled_Date_Time__c >= :wStart AND Scheduled_Date_Time__c <= :wEnd) '
                  + 'OR (Completed_Date_Time__c >= :wStart AND Completed_Date_Time__c <= :wEnd))';
        if (linkType == 'opp')       wh += ' AND Opportunity__c != null';
        else if (linkType == 'lead') wh += ' AND Lead__c != null AND Opportunity__c = null';
        if (value != null)           wh += ' AND Owner.Name = :value';
        String soql = 'SELECT Id, Name, Status__c, Visit_Type__c, Scheduled_Date_Time__c, '
                    + 'Completed_Date_Time__c, Owner.Name, Project__r.Name, '
                    + 'Lead__r.Name, Lead__r.Phone, Opportunity__r.Name, Opportunity__r.Lead__r.Phone '
                    + 'FROM Site_Visit__c WHERE ' + wh
                    + ' ORDER BY Scheduled_Date_Time__c DESC NULLS LAST LIMIT 500';
        try {
            for (Site_Visit__c sv : (List<Site_Visit__c>) Database.query(soql)) {
                LeadDetailRow r = new LeadDetailRow();
                r.id     = sv.Id;
                r.name   = (sv.Lead__r != null) ? sv.Lead__r.Name
                         : (sv.Opportunity__r != null ? sv.Opportunity__r.Name : sv.Name);
                r.phone  = (sv.Lead__r != null) ? sv.Lead__r.Phone
                         : (sv.Opportunity__r != null && sv.Opportunity__r.Lead__r != null
                            ? sv.Opportunity__r.Lead__r.Phone : null);
                r.status  = sv.Status__c;
                r.source  = sv.Visit_Type__c;
                r.owner   = sv.Owner != null ? sv.Owner.Name : '';
                r.project = sv.Project__r != null ? sv.Project__r.Name : '';
                DateTime stamp = sv.Scheduled_Date_Time__c != null
                               ? sv.Scheduled_Date_Time__c : sv.Completed_Date_Time__c;
                r.createdDate = stamp != null ? stamp.format('dd MMM yyyy, hh:mm a') : '';
                if (sv.Completed_Date_Time__c != null)
                    r.extra = 'Done ' + sv.Completed_Date_Time__c.format('dd MMM, hh:mm a');
                out.add(r);
            }
        } catch (Exception e) {}
        return out;
    }

    private static List<CallAgentRow> getCallDetailsByAgent(DateTime f, DateTime t) {
        List<CallAgentRow> rows = new List<CallAgentRow>();
        if (!Schema.getGlobalDescribe().containsKey('Call_Detail__c')) return rows;

        Map<String,CallAgentRow> byAgent = new Map<String,CallAgentRow>();
        Map<String,Map<String,Integer>> statusByAgent = new Map<String,Map<String,Integer>>();
        Map<String,Id> ownerByName = new Map<String,Id>();
        String soql =
            'SELECT Owner.Name n, OwnerId oid, Status__c st, Call_Type__c ct, COUNT(Id) cnt, SUM(Duration_in_Minutes__c) mins ' +
            'FROM Call_Detail__c ' +
            'WHERE CreatedDate >= :f AND CreatedDate <= :t ' +
            'GROUP BY Owner.Name, OwnerId, Status__c, Call_Type__c';
        for (AggregateResult ar : (List<AggregateResult>) Database.query(soql)) {
            String name = (String) ar.get('n');
            if (String.isBlank(name)) name = 'Unassigned';
                if (EXCLUDED_USERS.contains(name)) continue; 
            Object oidObj = ar.get('oid');
            if (oidObj != null) ownerByName.put(name, (Id) oidObj);
            String st  = (String) ar.get('st');
            String ct  = (String) ar.get('ct');
            Integer cnt = (Integer) ar.get('cnt');
            Decimal mins = (Decimal) ar.get('mins');
            if (!byAgent.containsKey(name)) {
                CallAgentRow r = new CallAgentRow();
                r.name = name;
                byAgent.put(name, r);
                statusByAgent.put(name, new Map<String,Integer>());
            }
            CallAgentRow r = byAgent.get(name);
            r.total += cnt;
            r.minutes += (mins != null ? mins : 0);
            String stU = (st == null ? 'UNKNOWN' : st.toUpperCase());
            Boolean connected = (stU == 'ANSWER' || stU == 'ANSWERED' || stU == 'CONNECTED'
                || stU == 'CALL COMPLETE' || stU == 'COMPLETED');
            if (connected) r.answered += cnt;
            else r.notConnected += cnt;
            String ctU = (ct == null ? '' : ct.toUpperCase());
            Boolean isInbound = (ctU.contains('INBOUND') || ctU.contains('INCOMING'));
            if (isInbound) {
                r.inbound += cnt;
                if (connected) r.inboundConnected += cnt;
            } else {
                r.outbound += cnt;
                if (connected) r.outboundConnected += cnt;
            }
            Map<String,Integer> sm = statusByAgent.get(name);
            String lbl = (st == null ? 'Unknown' : st);
            sm.put(lbl, (sm.containsKey(lbl) ? sm.get(lbl) : 0) + cnt);
        }
        for (CallAgentRow r : byAgent.values()) {
            r.connectPct = r.total > 0 ? (Integer) Math.round(100.0 * r.answered / r.total) : 0;
            r.inboundMissed  = r.inbound  - r.inboundConnected;
            r.outboundMissed = r.outbound - r.outboundConnected;
            r.statusBreakdown = new List<StatusCount>();
            for (String k : statusByAgent.get(r.name).keySet()) {
                StatusCount sc = new StatusCount();
                sc.label = k; sc.count = statusByAgent.get(r.name).get(k);
                r.statusBreakdown.add(sc);
            }
            rows.add(r);
        }
        for (Integer i = 0; i < rows.size(); i++) {
            for (Integer j = i + 1; j < rows.size(); j++) {
                if (rows[j].total > rows[i].total) {
                    CallAgentRow tmp = rows[i]; rows[i] = rows[j]; rows[j] = tmp;
                }
            }
        }
        Set<Id> ownerIds = new Set<Id>(ownerByName.values());
        Map<Id,String> profByUser = new Map<Id,String>();
        if (!ownerIds.isEmpty())
            for (User u : [SELECT Id, Profile.Name FROM User WHERE Id IN :ownerIds])
                profByUser.put(u.Id, u.Profile.Name);
        for (CallAgentRow r : rows) {
            Id oid = ownerByName.get(r.name);
            String pn = oid != null ? profByUser.get(oid) : null;
            if      (pn == COORD_PROFILE) { r.role = 'coord'; r.roleLabel = 'Sales Coordinators'; }
            else if (pn == MGR_PROFILE)   { r.role = 'mgr';   r.roleLabel = 'Sales Managers';     }
            else                          { r.role = 'other'; r.roleLabel = 'Other / Unassigned'; }
        }
        return rows;
    }

private static CallRoleSplit getCallRoleSplit(DateTime f, DateTime t) {
    CallRoleSplit s = new CallRoleSplit();
    if (!Schema.getGlobalDescribe().containsKey('Call_Detail__c')) return s;
    Set<String> connected = new Set<String>{
        'ANSWER','ANSWERED','CONNECTED','CALL COMPLETE','COMPLETED'
    };
    List<SObject> calls = Database.query(
        'SELECT Status__c, OwnerId FROM Call_Detail__c '
      + 'WHERE CreatedDate >= :f AND CreatedDate <= :t LIMIT 50000');

    Set<Id> ownerIds = new Set<Id>();
    for (SObject so : calls) { Object o = so.get('OwnerId'); if (o != null) ownerIds.add((Id) o); }

    Map<Id,String> profByUser = new Map<Id,String>();
    Map<Id,String> nameByUser = new Map<Id,String>();
    if (!ownerIds.isEmpty())
        for (User u : [SELECT Id, Name, Profile.Name FROM User WHERE Id IN :ownerIds]) {
            profByUser.put(u.Id, u.Profile.Name);
            nameByUser.put(u.Id, u.Name);
        }

    for (SObject so : calls) {
        Object  o    = so.get('OwnerId');
        if (o != null && EXCLUDED_USERS.contains(nameByUser.get((Id) o))) continue;

        String  pn   = (o != null) ? profByUser.get((Id) o) : null;
        String  st   = (String) so.get('Status__c');
        Boolean conn = (st != null) && connected.contains(st.toUpperCase());

        String role;
        if      (pn == COORD_PROFILE) role = 'coord';
        else if (pn == MGR_PROFILE)   role = 'mgr';
        else                          role = 'other';

        if (role == 'coord')      { s.coordTotal++; if (conn) s.coordConnected++; else s.coordNotConnected++; }
        else if (role == 'mgr')   { s.mgrTotal++;   if (conn) s.mgrConnected++;   else s.mgrNotConnected++;   }
        else                      { s.otherTotal++; }
    }
    return s;
}

    private static List<LeadDetailRow> callDetailsByRole(String role, DateTime f, DateTime t) {
        List<LeadDetailRow> rows = new List<LeadDetailRow>();
        if (!Schema.getGlobalDescribe().containsKey('Call_Detail__c')) return rows;
        String profName = (role == 'mgr') ? MGR_PROFILE : COORD_PROFILE;
        Set<Id> userIds = new Set<Id>();
        for (User u : [SELECT Id FROM User WHERE Profile.Name = :profName]) userIds.add(u.Id);
        if (userIds.isEmpty()) return rows;
        String soql =
            'SELECT Id, Name, Owner.Name, Status__c, Call_Type__c, Call_From__c, Call_To__c, ' +
            'Start_Time__c, Duration_in_Minutes__c, Recording_File__c, Lead__r.Name, CreatedDate ' +
            'FROM Call_Detail__c WHERE CreatedDate >= :f AND CreatedDate <= :t AND OwnerId IN :userIds ' +
            'ORDER BY CreatedDate DESC LIMIT 500';
        for (SObject so : Database.query(soql)) {
            LeadDetailRow r = new LeadDetailRow();
            r.id     = (Id) so.get('Id');
            Object lr = so.getSObject('Lead__r') != null ? so.getSObject('Lead__r').get('Name') : null;
            r.name   = lr != null ? (String) lr : (String) so.get('Name');
            r.phone  = (String) so.get('Call_To__c');
            r.status = (String) so.get('Status__c');
            r.source = (String) so.get('Call_Type__c');
            Object ownerObj = so.getSObject('Owner') != null ? so.getSObject('Owner').get('Name') : null;
            r.owner  = ownerObj != null ? (String) ownerObj : '';
            Object stamp = so.get('Start_Time__c') != null ? so.get('Start_Time__c') : so.get('CreatedDate');
            r.createdDate = stamp != null ? ((DateTime) stamp).format('dd MMM yyyy, hh:mm a') : '';
            Object mins = so.get('Duration_in_Minutes__c');
            r.extra  = mins != null ? String.valueOf(mins) + ' min' : '';
            Object rec = so.get('Recording_File__c');
            r.recUrl = rec != null ? String.valueOf(rec) : null;
            rows.add(r);
        }
        return rows;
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

    private static AlertSummary buildFollowUpSummary(Boolean overdue, Boolean mgr) {
        AlertSummary s = new AlertSummary();
        s.buckets    = new List<BucketRow>();
        s.byOwner    = new List<OwnerCountRow>();
        s.topRecords = new List<AlertRecord>();
        Date today = Date.today();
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

    private static AlertSummary getFollowUpsDueSummary() { return buildFollowUpSummary(false, false); }
    private static AlertSummary getOverdueSummary() { return buildFollowUpSummary(true, false); }

    private static BucketRow bucketRow(String lbl, Integer cnt, Integer mx, String sev) {
        BucketRow b = new BucketRow();
        b.label    = lbl;
        b.count    = cnt;
        b.barPct   = Math.round(((Decimal)cnt / mx * 100).doubleValue());
        b.severity = sev;
        return b;
    }

    private static ConversionSummary buildConversionSummary(
            DashboardResult r, Long marketingSpend, Long collectionVal) {

        ConversionSummary c = new ConversionSummary();

        Integer totalSched = 0;
        for (SVOwnerRow row : r.svScheduled)
            totalSched += (row.scheduled != null ? row.scheduled : 0);

        Integer totalDone = 0;
        for (SVDoneRow row : r.svDoneThisMonth) totalDone += (row.done != null ? row.done : 0);
        for (SVDoneRow row : r.svDoneOldMonth)  totalDone += (row.done != null ? row.done : 0);

        if (gIsToday && r.journey != null) {
            totalSched = r.journey.svScheduled != null ? r.journey.svScheduled : 0;
            totalDone  = r.journey.svDone      != null ? r.journey.svDone      : 0;
        }

        c.totalSVScheduled  = totalSched;
        c.totalSVDone       = totalDone;
        c.totalBookings     = r.bookings != null ? r.bookings.size() : 0;

        c.leadToContact     = pct(r.contactedLeads,  r.totalLeads);
        c.contactToInterest = pct(r.interestedLeads, r.contactedLeads);
        c.interestToSV      = pct(totalSched,         r.interestedLeads);
        c.leadToSV          = pct(totalSched,         r.totalLeads);
        c.svToDone          = pct(totalDone,          totalSched);
        c.doneToBooking     = pct(c.totalBookings,    totalDone);
        c.svToBooking       = pct(c.totalBookings,    totalDone);
        c.overallConversion = pct(c.totalBookings,    r.totalLeads);

        Long totalValue = 0;
        if (r.bookings != null)
            for (BookingRow b : r.bookings) totalValue += (b.value != null ? b.value : 0);
        c.totalBookingValue = totalValue;
        c.formattedValue    = fmtCurrency(totalValue);

        c.marketingSpend  = marketingSpend != null ? marketingSpend : 0;
        c.formattedSpend  = fmtCurrency(c.marketingSpend);
        c.cpl             = costPer(c.marketingSpend, r.totalLeads);
        c.costPerSV       = costPer(c.marketingSpend, totalDone);
        c.costPerBooking  = costPer(c.marketingSpend, c.totalBookings);

        c.collectionValue     = collectionVal != null ? collectionVal : 0;
        c.formattedCollection = fmtCurrency(c.collectionValue);

        return c;
    }

    private static String costPer(Long spend, Integer count) {
        if (spend == null || spend == 0 || count == null || count == 0) return '—';
        return fmtMoney((Long)(spend / count));
    }

    private static void nullSafe(DashboardResult r) {
        if (r.totalLeads        == null) r.totalLeads        = 0;
        if (r.newLeads          == null) r.newLeads          = 0;
        if (r.contactedLeads    == null) r.contactedLeads    = 0;
        if (r.interestedLeads   == null) r.interestedLeads   = 0;
        if (r.notInterested     == null) r.notInterested     = 0;
        if (r.notContacted      == null) r.notContacted      = 0;
        if (r.journey           == null) r.journey           = new JourneyData();
        if (r.businessImpact    == null) r.businessImpact    = new BusinessImpact();
        if (r.sources           == null) r.sources           = new List<SourceRow>();
        if (r.cities            == null) r.cities            = new List<CityRow>();
        if (r.scAssigned        == null) r.scAssigned        = new List<OwnerRow>();
        if (r.svScheduled       == null) r.svScheduled       = new List<SVOwnerRow>();
        if (r.svByOwner         == null) r.svByOwner         = new List<SVPerfRow>();
        if (r.svByOwnerProject  == null) r.svByOwnerProject  = new List<SVOwnerProjRow>();
        if (r.svDoneThisMonth   == null) r.svDoneThisMonth   = new List<SVDoneRow>();
        if (r.svDoneOldMonth    == null) r.svDoneOldMonth    = new List<SVDoneRow>();
        if (r.svSplit           == null) r.svSplit           = new SVSplitSummary();
        if (r.oppSVByOwner      == null) r.oppSVByOwner      = new List<SVTypeRow>();
        if (r.svCancelled       == null) r.svCancelled       = new List<SVCancelRow>();
        if (r.oppByOwner        == null) r.oppByOwner        = new List<OppOwnerRow>();
        if (r.projects          == null) r.projects          = new List<ProjectRow>();
        if (r.inventory         == null) r.inventory         = new List<InventoryRow>();
        if (r.bookings          == null) r.bookings          = new List<BookingRow>();
        if (r.opportunities     == null) r.opportunities     = new OppSummary();
        if (r.sourceRnr         == null) r.sourceRnr         = new List<SourceRnrRow>();
        if (r.rnrByOwner        == null) r.rnrByOwner        = new List<OwnerCountRow>();
        if (r.notIntByOwner     == null) r.notIntByOwner     = new List<OwnerCountRow>();
        if (r.svLostByOwner     == null) r.svLostByOwner     = new List<OwnerCountRow>();
        if (r.rnrByOwnerMgr     == null) r.rnrByOwnerMgr     = new List<OwnerCountRow>();
        if (r.notIntByOwnerMgr  == null) r.notIntByOwnerMgr  = new List<OwnerCountRow>();
        if (r.missedCalls       == null) r.missedCalls       = new List<MissedCallRow>();
        if (r.callSplit         == null) r.callSplit         = new CallRoleSplit();
        if (r.leadLostReport    == null) r.leadLostReport    = new List<LostRow>();
        if (r.leadLostByReason  == null) r.leadLostByReason  = new List<ReasonRow>();
        if (r.svLostByReason    == null) r.svLostByReason    = new List<ReasonRow>();
        if (r.svLostReport      == null) r.svLostReport      = new List<SVLostRow>();
        if (r.notContactedAlert == null) r.notContactedAlert = new AlertSummary();
        if (r.followUpsAlert    == null) r.followUpsAlert    = new AlertSummary();
        if (r.overdueAlert      == null) r.overdueAlert      = new AlertSummary();
        if (r.followUpsAlertMgr == null) r.followUpsAlertMgr = new AlertSummary();
        if (r.overdueAlertMgr   == null) r.overdueAlertMgr   = new AlertSummary();
        if (r.missedCallsAlert  == null) r.missedCallsAlert  = new AlertSummary();
    }

    @AuraEnabled(cacheable=false)
    public static String getDetailRecords(Map<String,String> params) {
        if (params == null) params = new Map<String,String>();
        String   type  = params.containsKey('type')  ? params.get('type')  : 'total';
        String   value = params.containsKey('value') ? params.get('value') : null;
        if (String.isBlank(value)) value = null;
        DateTime f     = parseDateTime(params.containsKey('fromDate') ? params.get('fromDate') : null);
        DateTime t     = parseDateTime(params.containsKey('toDate')   ? params.get('toDate')   : null);
        gDateFrom = parseDateOnly(params.get('dateFrom'));
        gDateTo   = parseDateOnly(params.get('dateTo'));
        gIsToday  = (params.get('period') == 'today');
        gSvScope  = params.containsKey('svScope') ? params.get('svScope') : 'leadGen';

        try {
            gLeadIds = new Map<Id,Lead>([
                SELECT Id FROM Lead WHERE CreatedDate >= :f AND CreatedDate <= :t
                        AND Owner.Name NOT IN :EXCLUDED_USERS

                LIMIT 50000
            ]).keySet();
        } catch(Exception e) { gLeadIds = new Set<Id>(); }

        DetailResult res = new DetailResult();
        res.rows = new List<LeadDetailRow>();
        try {
                       if (type == 'biBookings')                       res.rows = bookingDetailsByDate(f, t);
            else if (type == 'biSvScheduled')               res.rows = bizImpactSvDetails('Scheduled', f, t);
            else if (type == 'biSvCompleted')               res.rows = bizImpactSvDetails('Completed', f, t);
            else if (type == 'svOpenNow')                   res.rows = svOpenNowDetails(f, t);
         else if (type == 'biOppAll' || type == 'biOppHot' || type == 'biOppWarm' || type == 'biOppCold' || type == 'biOppLost'
    || type == 'biOppOpen' || type == 'biOppQualify' || type == 'biOppPropose' || type == 'biOppClosedWon')
                                    res.rows = bizImpactOppDetails(type, f, t);
            else if (type == 'bookings')                    res.rows = bookingDetails(f, t);
            else if (type == 'call')                        res.rows = callDetails(value, f, t);
            else if (type == 'callCoord')                   res.rows = callDetailsByRole('coord', f, t);
            else if (type == 'callMgr')                     res.rows = callDetailsByRole('mgr',  f, t);
            else if (type == 'hot' || type == 'warm' || type == 'cold') res.rows = oppDetails(type, f, t);
            else if (type == 'svMonthOpp')                  res.rows = svMonthDetails('opp',  value, f, t);
            else if (type == 'svMonthLead')                 res.rows = svMonthDetails('lead', value, f, t);
            else if (type == 'svMonthAll')                  res.rows = svMonthDetails('all',  value, f, t);
            else if (type == 'svDoneCur')                   res.rows = svDoneMonthDetails(true,  value, f, t);
            else if (type == 'svDoneOld')                   res.rows = svDoneMonthDetails(false, value, f, t);
            /*else if (type == 'svLost') {
                res.rows = oppSvLostDetailRows(null, null, f, t);
            }*/
            else if (type != null && type.startsWith('sv')) {
                res.rows = siteVisitDetails(type, value, f, t);
            }
            else if (type == 'respRnr')                     res.rows = responseLeadDetails('RnR', f, t);
            else if (type == 'respFollowUp')                res.rows = responseLeadDetails('Follow-Up', f, t);
            else if (type == 'respPoor')                    res.rows = responseLeadDetails('Poor', f, t);
            else if (type == 'respIntSV')                   res.rows = responseLeadDetails('Interested In Site Visit', f, t);
            else if (type == 'respNotCalled')               res.rows = notCalledLeadDetails(f, t);
            else if (type == 'alertFollowup')               res.rows = followUpTaskDetails(false);
            else if (type == 'alertOverdue')                res.rows = followUpTaskDetails(true);
            else if (type == 'alertFollowupMgr')            res.rows = followUpTaskDetails(false, true);
            else if (type == 'alertOverdueMgr')             res.rows = followUpTaskDetails(true,  true);
            else if (type == 'alertMissed')                 res.rows = missedInboundCallDetails(f, t);
            else if (type == 'dispoRnr')                    res.rows = dispoDetailRows('Sub_Status__c', 'RnR', null, null, f, t);
            else if (type == 'leadLostTask')                res.rows = dispoDetailRows('Sub_Status__c', 'Not Interested', null, null, f, t);
            else if (type == 'leadLostReason')              res.rows = dispoDetailRows('Sub_Status__c', 'Not Interested', null, value, f, t);
            else if (type == 'srcRnr')                      res.rows = dispoDetailRows('Sub_Status__c', 'RnR', value, null, f, t);
            else if (type == 'srcLeadLost')                 res.rows = dispoDetailRows('Sub_Status__c', 'Not Interested', value, null, f, t);
            else if (type == 'srcSvLost')                   res.rows = oppSvLostDetailRows(value, null, f, t);
            else if (type == 'svLostReason')                res.rows = oppSvLostDetailRows(null, value, f, t);
            else                                            res.rows = leadDetails(type, value, f, t);
        } catch (Exception e) {
            res.error = e.getMessage();
        }
        res.count = res.rows.size();
        return JSON.serialize(res);
    }
    
        private static List<LeadDetailRow> svDetailsByDate(String dateField, String status, DateTime f, DateTime t) {
        String wh = dateField + ' >= :f AND ' + dateField + ' <= :t';
        if (status != null) wh += ' AND Status__c = :status';
        String soql = 'SELECT Id, Name, Status__c, Scheduled_Date_Time__c, Completed_Date_Time__c, CreatedDate, '
                    + 'Owner.Name, Project__r.Name, Lead__r.Name, Lead__r.Phone, Lead__r.Email, Lead__r.LeadSource '
                    + 'FROM Site_Visit__c WHERE ' + wh
                    + ' ORDER BY ' + dateField + ' DESC LIMIT 500';
        List<LeadDetailRow> rows = new List<LeadDetailRow>();
        for (Site_Visit__c sv : (List<Site_Visit__c>) Database.query(soql)) {
            LeadDetailRow r = new LeadDetailRow();
            r.id      = sv.Id;
            r.name    = sv.Lead__r    != null ? sv.Lead__r.Name       : sv.Name;
            r.phone   = sv.Lead__r    != null ? sv.Lead__r.Phone      : null;
            r.email   = sv.Lead__r    != null ? sv.Lead__r.Email      : null;
            r.source  = sv.Lead__r    != null ? sv.Lead__r.LeadSource : null;
            r.status  = sv.Status__c;
            r.owner   = sv.Owner      != null ? sv.Owner.Name      : '';
            r.project = sv.Project__r != null ? sv.Project__r.Name : '';
            DateTime stamp = (dateField == 'Completed_Date_Time__c')
                           ? (sv.Completed_Date_Time__c != null ? sv.Completed_Date_Time__c : sv.CreatedDate)
                           : (sv.Scheduled_Date_Time__c != null ? sv.Scheduled_Date_Time__c : sv.CreatedDate);
            r.createdDate = stamp != null ? stamp.format('dd MMM yyyy, hh:mm a') : '';
            rows.add(r);
        }
        return rows;
    }

    /* Business Impact "SV Scheduled" / "SV Completed" tile drill — same basis as
       getBusinessImpact(): lead-cohort scoped + status-based, no date filter on SV. */
    private static List<LeadDetailRow> bizImpactSvDetails(String statusWanted, DateTime f, DateTime t) {
        List<LeadDetailRow> rows = new List<LeadDetailRow>();
        if (gLeadIds.isEmpty()) return rows;

        List<String> statuses = (statusWanted == 'Scheduled')
            ? new List<String>{'Scheduled','Rescheduled'}
            : new List<String>{'Completed'};

        String soql = 'SELECT Id, Name, Status__c, Scheduled_Date_Time__c, Completed_Date_Time__c, CreatedDate, '
                    + 'Owner.Name, Project__r.Name, Lead__r.Name, Lead__r.Phone, Lead__r.Email, Lead__r.LeadSource, Lead__r.Status '
                    + 'FROM Site_Visit__c WHERE Lead__c IN :gLeadIds AND Status__c IN :statuses '
                    + 'ORDER BY Scheduled_Date_Time__c DESC NULLS LAST LIMIT 500';

        for (Site_Visit__c sv : (List<Site_Visit__c>) Database.query(soql)) {
            LeadDetailRow r = new LeadDetailRow();
            r.id      = sv.Id;
            r.name    = sv.Lead__r != null ? sv.Lead__r.Name : sv.Name;
            r.phone   = sv.Lead__r != null ? sv.Lead__r.Phone : null;
            r.email   = sv.Lead__r != null ? sv.Lead__r.Email : null;
            r.source  = sv.Lead__r != null ? sv.Lead__r.LeadSource : null;
            r.status  = sv.Status__c;
            r.custResponse = (sv.Lead__r != null && sv.Lead__r.Status != null) ? 'Lead: ' + sv.Lead__r.Status : '—';
            r.owner   = sv.Owner != null ? sv.Owner.Name : '';
            r.project = sv.Project__r != null ? sv.Project__r.Name : '';
            DateTime stamp = sv.Scheduled_Date_Time__c != null ? sv.Scheduled_Date_Time__c
                           : (sv.Completed_Date_Time__c != null ? sv.Completed_Date_Time__c : sv.CreatedDate);
            r.createdDate = stamp != null ? stamp.format('dd MMM yyyy, hh:mm a') : '';
            rows.add(r);
        }
        return rows;
    }

    /* Live open backlog drill — visits currently in Scheduled status (no date filter). */
    private static List<LeadDetailRow> svOpenNowDetails(DateTime f, DateTime t) {
        List<LeadDetailRow> rows = new List<LeadDetailRow>();
        for (Site_Visit__c sv : [
            SELECT Id, Name, Status__c, Scheduled_Date_Time__c, CreatedDate,
                   Owner.Name, Project__r.Name, Lead__r.Name, Lead__r.Phone, Lead__r.Email, Lead__r.LeadSource
            FROM Site_Visit__c WHERE Status__c = 'Scheduled'
            AND Scheduled_Date_Time__c >= :f AND Scheduled_Date_Time__c <= :t
            ORDER BY Scheduled_Date_Time__c ASC NULLS LAST LIMIT 500
        ]) {
            LeadDetailRow r = new LeadDetailRow();
            r.id = sv.Id;
            r.name = sv.Lead__r != null ? sv.Lead__r.Name : sv.Name;
            r.phone = sv.Lead__r != null ? sv.Lead__r.Phone : null;
            r.email = sv.Lead__r != null ? sv.Lead__r.Email : null;
            r.source = sv.Lead__r != null ? sv.Lead__r.LeadSource : null;
            r.status = sv.Status__c;
            r.owner = sv.Owner != null ? sv.Owner.Name : '';
            r.project = sv.Project__r != null ? sv.Project__r.Name : '';
            r.createdDate = sv.Scheduled_Date_Time__c != null ? sv.Scheduled_Date_Time__c.format('dd MMM yyyy, hh:mm a') : '';
            rows.add(r);
        }
        return rows;
    }

    private static List<LeadDetailRow> oppDetails(String type, DateTime f, DateTime t) {
        List<LeadDetailRow> rows = new List<LeadDetailRow>();
        Map<String, Schema.SObjectField> oppFields = Schema.SObjectType.Opportunity.fields.getMap();
        String rf = oppFields.containsKey('rating__c') ? 'Rating__c'
                  : (oppFields.containsKey('rating') ? 'Rating' : null);
        if (rf == null) return leadDetails(type, null, f, t);

        String want = type.substring(0,1).toUpperCase() + type.substring(1);
        String wantU = want.toUpperCase();
        Boolean hasLead = oppFields.containsKey('lead__c');
        String  leadSel = hasLead ? ', Lead__r.Name, Lead__r.Phone' : '';
        Set<Id> genLeadIds = gLeadIds;
        try {
            String q = 'SELECT Id, Name, StageName, Amount, Owner.Name, CreatedDate, ' + rf + leadSel
                     + ' FROM Opportunity WHERE Lead__r.CreatedDate >= :f AND Lead__r.CreatedDate <= :t '
                     + 'ORDER BY CreatedDate DESC LIMIT 2000';
            for (SObject so : Database.query(q)) {
                Object rv = so.get(rf);
                String ru = rv != null ? String.valueOf(rv).toUpperCase() : '';
                if (!ru.contains(wantU)) continue;
                LeadDetailRow r = new LeadDetailRow();
                r.id     = (Id) so.get('Id');
                SObject leadObj = hasLead ? so.getSObject('Lead__r') : null;
                r.name   = leadObj != null && leadObj.get('Name') != null
                           ? (String) leadObj.get('Name') : (String) so.get('Name');
                r.phone  = leadObj != null ? (String) leadObj.get('Phone') : null;
                r.status = (String) so.get('StageName');
                SObject ownerObj = so.getSObject('Owner');
                r.owner  = ownerObj != null ? (String) ownerObj.get('Name') : '';
                Object amt = so.get('Amount');
                r.extra  = amt != null ? fmtCurrency(((Decimal) amt).longValue()) : '';
                Object cd = so.get('CreatedDate');
                r.createdDate = cd != null ? ((DateTime) cd).format('dd MMM yyyy, hh:mm a') : '';
                rows.add(r);
                if (rows.size() >= 500) break;
            }
        } catch (Exception e) {
            return leadDetails(type, null, f, t);
        }
        return rows;
    }

    private static List<LeadDetailRow> leadDetails(String type, String value, DateTime f, DateTime t) {
        String wh = 'CreatedDate >= :f AND CreatedDate <= :t';
        if      (type == 'new')                      wh += ' AND Status = \'New\'';
        else if (type == 'contacted')                wh += ' AND Status = \'Contacted\'';
        else if (type == 'interested')               wh += ' AND Status = \'Interested\'';
        else if (type == 'notInterested')            wh += ' AND Status IN (\'Not Interested\',\'Not interested\')';
        else if (type == 'hot')                      wh += ' AND Rating = \'Hot\'';
        else if (type == 'warm')                     wh += ' AND Rating = \'Warm\'';
        else if (type == 'cold')                     wh += ' AND Rating = \'Cold\'';
        else if (type == 'source' && value == 'Unknown') wh += ' AND LeadSource = null';
        else if (type == 'source' && value != null)  wh += ' AND LeadSource = :value';
        else if (type == 'owner'  && value != null)  wh += ' AND ' + OWNER_FIELD + ' = :value';
        else if (type == 'city'   && value != null)  wh += ' AND City__c = :value';

        String soql = 'SELECT Id, Name, Phone, Email, LeadSource, Status, Owner.Name, '
                    + 'City__c, Project__r.Name, CreatedDate FROM Lead WHERE ' + wh
                    + ' ORDER BY CreatedDate DESC LIMIT 500';

        List<LeadDetailRow> rows = new List<LeadDetailRow>();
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
            rows.add(r);
            byId.put(l.Id, r);
        }
        if (!byId.isEmpty()) {
            try {
                Set<Id> ids = byId.keySet();
                Map<Id,String> latest = new Map<Id,String>();
                for (Task tk : [
                    SELECT WhoId, Sub_Status__c FROM Task
                    WHERE WhoId IN :ids AND WhoId != null
                    ORDER BY CreatedDate DESC, Id DESC
                ]) {
                    if (!latest.containsKey(tk.WhoId)) latest.put(tk.WhoId, tk.Sub_Status__c);
                }
                for (Id lid : byId.keySet()) {
                    String resp = latest.get(lid);
                    byId.get(lid).custResponse = (resp == null || resp == '') ? 'No call yet' : resp;
                }
            } catch (Exception e) {}
        }
        return rows;
    }

       private static List<LeadDetailRow> responseLeadDetails(String subStatus, DateTime f, DateTime t) {
        List<LeadDetailRow> rows = new List<LeadDetailRow>();

        // Funnel tile basis-oda match aagum padi — Lead.Customer_Response__c
        // field direct-a, Task lookup illama.
        for (Lead l : [
            SELECT Id, Name, Phone, Email, LeadSource, Status, Owner.Name, City__c,
                   Project__r.Name, CreatedDate, Customer_Response__c
            FROM Lead
            WHERE CreatedDate >= :f AND CreatedDate <= :t
            AND Customer_Response__c = :subStatus
            ORDER BY CreatedDate DESC LIMIT 500
        ]) {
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
            r.createdDate  = l.CreatedDate != null ? l.CreatedDate.format('dd MMM, hh:mm a') : '';
            r.custResponse = l.Customer_Response__c;
            rows.add(r);
        }
        return rows;
    }
     private static List<LeadDetailRow> notCalledLeadDetails(DateTime f, DateTime t) {
        List<LeadDetailRow> rows = new List<LeadDetailRow>();

        // Funnel tile basis-oda match aagum padi — Customer_Response__c blank/null.
        for (Lead l : [
            SELECT Id, Name, Phone, Email, LeadSource, Status, Owner.Name, City__c,
                   Project__r.Name, CreatedDate
            FROM Lead
            WHERE CreatedDate >= :f AND CreatedDate <= :t
            AND (Customer_Response__c = null OR Customer_Response__c = '')
            ORDER BY CreatedDate DESC LIMIT 500
        ]) {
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
            r.createdDate  = l.CreatedDate != null ? l.CreatedDate.format('dd MMM, hh:mm a') : '';
            r.custResponse = 'Not Called';
            rows.add(r);
        }
        return rows;
    }

    private static List<LeadDetailRow> siteVisitDetails(String type, String value, DateTime f, DateTime t) {
        List<String> statuses = new List<String>();
        if      (type == 'svDone')      { statuses = new List<String>{'Completed'}; }
        else if (type == 'svCancelled') { statuses = new List<String>{'Cancelled'}; }
        else if (type == 'svLost')      { statuses = new List<String>{'Not Interested','Not interested'}; }
        else if (type == 'svMissed')    { statuses = new List<String>{'Missed'}; }

        // Funnel tiles (Cancelled/Lost/Missed) count each lead's LATEST SV only —
        // dedup here-um matching venum, illena drill count-a tile-a vida jaasthi varum.
        Set<String> latestOnlyTypes = new Set<String>{'svCancelled','svLost','svMissed','svRescheduled'};
        if (latestOnlyTypes.contains(type)) {
            String leadInPeriod2 = 'Lead__r.CreatedDate >= :f AND Lead__r.CreatedDate <= :t';
            String ownerClause = String.isNotBlank(value) ? ' AND Owner.Name = :value' : '';
            String soqlAll = 'SELECT Id, Name, Status__c, Visit_Type__c, Scheduled_Date_Time__c, '
                        + 'Completed_Date_Time__c, CreatedDate, Owner.Name, Project__r.Name, '
                        + 'Lead__c, Lead__r.Name, Lead__r.Phone, Lead__r.Email, Lead__r.LeadSource, Lead__r.Status '
                        + 'FROM Site_Visit__c WHERE ' + leadInPeriod2 + ownerClause
                        + ' ORDER BY Lead__c, CreatedDate DESC, Id DESC';
            Map<Id,Site_Visit__c> latestByLead = new Map<Id,Site_Visit__c>();
            for (Site_Visit__c sv : (List<Site_Visit__c>) Database.query(soqlAll)) {
                if (sv.Lead__c != null && !latestByLead.containsKey(sv.Lead__c))
                    latestByLead.put(sv.Lead__c, sv);
            }
            List<LeadDetailRow> rows = new List<LeadDetailRow>();
            for (Site_Visit__c sv : latestByLead.values()) {
                Boolean match = statuses.isEmpty() ? false : statuses.contains(sv.Status__c);
                if (type == 'svRescheduled') match = (sv.Status__c == 'Rescheduled');
                if (!match) continue;
                LeadDetailRow r = new LeadDetailRow();
                r.id      = sv.Id;
                r.name    = sv.Lead__r != null ? sv.Lead__r.Name : sv.Name;
                r.phone   = sv.Lead__r != null ? sv.Lead__r.Phone : null;
                r.email   = sv.Lead__r != null ? sv.Lead__r.Email : null;
                r.source  = sv.Lead__r != null ? sv.Lead__r.LeadSource : null;
                r.status  = sv.Status__c;
                r.custResponse = (sv.Lead__r != null && sv.Lead__r.Status != null) ? 'Lead: ' + sv.Lead__r.Status : '—';
                r.owner   = sv.Owner != null ? sv.Owner.Name : '';
                r.project = sv.Project__r != null ? sv.Project__r.Name : '';
                DateTime stamp = sv.Scheduled_Date_Time__c != null ? sv.Scheduled_Date_Time__c
                               : (sv.Completed_Date_Time__c != null ? sv.Completed_Date_Time__c : sv.CreatedDate);
                r.createdDate = stamp != null ? stamp.format('dd MMM yyyy, hh:mm a') : '';
                rows.add(r);
            }
            return rows;
        }

        String wh;
        String leadInPeriod = 'Lead__r.CreatedDate >= :f AND Lead__r.CreatedDate <= :t';
        if (type == 'svAll') {
            wh = useActivityScope() ? 'Scheduled_Date_Time__c >= :f AND Scheduled_Date_Time__c <= :t'
                          : leadInPeriod;
        } else if (type == 'svScheduled') {
            wh = leadInPeriod + ' AND Scheduled_Date_Time__c >= :f AND Scheduled_Date_Time__c <= :t';
        } else if (type == 'svDone') {
            wh = leadInPeriod + ' AND Completed_Date_Time__c >= :f AND Completed_Date_Time__c <= :t AND Status__c = \'Completed\'';
        } else {
            wh = leadInPeriod;
            if (!statuses.isEmpty()) wh += ' AND Status__c IN :statuses';
        }
        if (value != null) wh += ' AND Owner.Name = :value';

        String orderField = (type == 'svAll') ? 'CreatedDate'
                          : (type == 'svDone' ? 'Completed_Date_Time__c' : 'Scheduled_Date_Time__c');
        String soql = 'SELECT Id, Name, Status__c, Scheduled_Date_Time__c, Completed_Date_Time__c, CreatedDate, '
                    + 'Owner.Name, Project__r.Name, Lead__r.Name, Lead__r.Phone, Lead__r.Email, Lead__r.LeadSource, Lead__r.Status, '
                    + 'Opportunity__r.Name, Opportunity__r.Lead__r.Name, Opportunity__r.Lead__r.Phone '
                    + 'FROM Site_Visit__c WHERE ' + wh
                    + ' ORDER BY ' + orderField + ' DESC LIMIT 500';

        List<LeadDetailRow> rows = new List<LeadDetailRow>();
        for (Site_Visit__c sv : (List<Site_Visit__c>) Database.query(soql)) {
            LeadDetailRow r = new LeadDetailRow();
            r.id      = sv.Id;
            r.name    = sv.Lead__r != null ? sv.Lead__r.Name
                      : (sv.Opportunity__r != null && sv.Opportunity__r.Lead__r != null ? sv.Opportunity__r.Lead__r.Name
                      : (sv.Opportunity__r != null ? sv.Opportunity__r.Name : sv.Name));
            r.phone   = sv.Lead__r != null ? sv.Lead__r.Phone
                      : (sv.Opportunity__r != null && sv.Opportunity__r.Lead__r != null ? sv.Opportunity__r.Lead__r.Phone : null);
            r.email   = sv.Lead__r    != null ? sv.Lead__r.Email      : null;
            r.source  = sv.Lead__r    != null ? sv.Lead__r.LeadSource : null;
            r.status  = sv.Status__c;
            r.custResponse = (sv.Lead__r != null && sv.Lead__r.Status != null)
                             ? 'Lead: ' + sv.Lead__r.Status : '—';
            r.owner   = sv.Owner      != null ? sv.Owner.Name      : '';
            r.project = sv.Project__r != null ? sv.Project__r.Name : '';
            DateTime stamp = sv.Scheduled_Date_Time__c != null ? sv.Scheduled_Date_Time__c
                           : (sv.Completed_Date_Time__c != null ? sv.Completed_Date_Time__c : sv.CreatedDate);
            r.createdDate = stamp != null ? stamp.format('dd MMM yyyy, hh:mm a') : '';
            rows.add(r);
        }
        return rows;
    }

    private static List<LeadDetailRow> svDoneMonthDetails(Boolean wantCurrent, String value, DateTime f, DateTime t) {
        DateTime monthStart = DateTime.newInstance(Date.today().toStartOfMonth(), Time.newInstance(0,0,0,0));
        String wh = useActivityScope()
            ? 'Status__c = \'Completed\' AND Completed_Date_Time__c >= :f AND Completed_Date_Time__c <= :t'
            : 'Status__c = \'Completed\' AND Lead__r.CreatedDate >= :f AND Lead__r.CreatedDate <= :t';
        if (value != null) wh += ' AND Owner.Name = :value';
        String soql = 'SELECT Id, Name, Status__c, Scheduled_Date_Time__c, Completed_Date_Time__c, CreatedDate, '
                    + 'Owner.Name, Project__r.Name, Lead__r.Name, Lead__r.Phone, Lead__r.Email, Lead__r.LeadSource, Lead__r.CreatedDate, '
                    + 'Opportunity__r.Name, Opportunity__r.Lead__r.Name, Opportunity__r.Lead__r.Phone, Opportunity__r.Lead__r.CreatedDate '
                    + 'FROM Site_Visit__c WHERE ' + wh
                    + ' ORDER BY Completed_Date_Time__c DESC NULLS LAST LIMIT 500';
        List<LeadDetailRow> rows = new List<LeadDetailRow>();
        for (Site_Visit__c sv : (List<Site_Visit__c>) Database.query(soql)) {
            DateTime created = (sv.Lead__r != null) ? sv.Lead__r.CreatedDate
                             : (sv.Opportunity__r != null && sv.Opportunity__r.Lead__r != null
                                ? sv.Opportunity__r.Lead__r.CreatedDate : null);
            Boolean isCurrent = (created != null) && (created >= monthStart);
            if (isCurrent != wantCurrent) continue;
            LeadDetailRow r = new LeadDetailRow();
            r.id     = sv.Id;
            r.name   = sv.Lead__r != null ? sv.Lead__r.Name
                     : (sv.Opportunity__r != null && sv.Opportunity__r.Lead__r != null ? sv.Opportunity__r.Lead__r.Name
                     : (sv.Opportunity__r != null ? sv.Opportunity__r.Name : sv.Name));
            r.phone  = sv.Lead__r != null ? sv.Lead__r.Phone
                     : (sv.Opportunity__r != null && sv.Opportunity__r.Lead__r != null ? sv.Opportunity__r.Lead__r.Phone : null);
            r.email  = sv.Lead__r != null ? sv.Lead__r.Email      : null;
            r.source = sv.Lead__r != null ? sv.Lead__r.LeadSource : null;
            r.status = sv.Status__c;
            r.owner  = sv.Owner != null ? sv.Owner.Name : '';
            r.project= sv.Project__r != null ? sv.Project__r.Name : '';
            DateTime stamp = sv.Completed_Date_Time__c != null ? sv.Completed_Date_Time__c
                           : (sv.Scheduled_Date_Time__c != null ? sv.Scheduled_Date_Time__c : sv.CreatedDate);
            r.createdDate = stamp != null ? stamp.format('dd MMM yyyy, hh:mm a') : '';
            rows.add(r);
        }
        return rows;
    }

    /*private static List<LeadDetailRow> svDetailsByDate(String dateField, String status, DateTime f, DateTime t) {
        String wh = dateField + ' >= :f AND ' + dateField + ' <= :t';
        if (status != null) wh += ' AND Status__c = :status';
        String soql = 'SELECT Id, Name, Status__c, Scheduled_Date_Time__c, Completed_Date_Time__c, CreatedDate, '
                    + 'Owner.Name, Project__r.Name, Lead__r.Name, Lead__r.Phone, Lead__r.Email, Lead__r.LeadSource '
                    + 'FROM Site_Visit__c WHERE ' + wh
                    + ' ORDER BY ' + dateField + ' DESC LIMIT 500';
        List<LeadDetailRow> rows = new List<LeadDetailRow>();
        for (Site_Visit__c sv : (List<Site_Visit__c>) Database.query(soql)) {
            LeadDetailRow r = new LeadDetailRow();
            r.id      = sv.Id;
            r.name    = sv.Lead__r    != null ? sv.Lead__r.Name       : sv.Name;
            r.phone   = sv.Lead__r    != null ? sv.Lead__r.Phone      : null;
            r.email   = sv.Lead__r    != null ? sv.Lead__r.Email      : null;
            r.source  = sv.Lead__r    != null ? sv.Lead__r.LeadSource : null;
            r.status  = sv.Status__c;
            r.owner   = sv.Owner      != null ? sv.Owner.Name      : '';
            r.project = sv.Project__r != null ? sv.Project__r.Name : '';
            DateTime stamp = (dateField == 'Completed_Date_Time__c')
                           ? (sv.Completed_Date_Time__c != null ? sv.Completed_Date_Time__c : sv.CreatedDate)
                           : (sv.Scheduled_Date_Time__c != null ? sv.Scheduled_Date_Time__c : sv.CreatedDate);
            r.createdDate = stamp != null ? stamp.format('dd MMM yyyy, hh:mm a') : '';
            rows.add(r);
        }
        return rows;
    }*/

private static List<LeadDetailRow> bookingDetailsByDate(DateTime f, DateTime t) {
    List<LeadDetailRow> rows = new List<LeadDetailRow>();
    Date bF = winDate(f, true);
    Date bT = winDate(t, false);
    List<Booking__c> bks = [
        SELECT Id, Name, Project__r.Name, Owner.Name, Stage__c, Source__c,
               Booking_Amount__c, CreatedDate, Block_Wing_Tower__c, Opportunity__c,
               Date_of_Booking__c
        FROM Booking__c
        WHERE Booking_Date__c >= :bF AND Booking_Date__c <= :bT
        ORDER BY Booking_Date__c DESC LIMIT 500
    ];

    Set<Id> oppIds = new Set<Id>();
    for (Booking__c b : bks) if (b.Opportunity__c != null) oppIds.add(b.Opportunity__c);

    Map<Id,String> oppLead = new Map<Id,String>();
    if (!oppIds.isEmpty())
        for (Opportunity o : [SELECT Id, Lead__r.Name FROM Opportunity WHERE Id IN :oppIds AND Lead__c != null])
            if (o.Lead__r != null) oppLead.put(o.Id, o.Lead__r.Name);

    for (Booking__c b : bks) {
        LeadDetailRow r = new LeadDetailRow();
        r.id      = b.Id;
        r.name    = (b.Opportunity__c != null && oppLead.containsKey(b.Opportunity__c)) ? oppLead.get(b.Opportunity__c) : b.Name;
        r.owner   = b.Owner      != null ? b.Owner.Name      : '';
        r.project = b.Project__r != null ? b.Project__r.Name : '';
        r.source  = b.Source__c;
        r.status  = b.Stage__c;
        r.extra   = b.Booking_Amount__c != null ? fmtCurrency(b.Booking_Amount__c.longValue()) : '';
        r.createdDate = b.Date_of_Booking__c != null
                      ? b.Date_of_Booking__c.format()
                      : (b.CreatedDate != null ? b.CreatedDate.format('dd MMM yyyy, hh:mm a') : '');
        rows.add(r);
    }
    return rows;
}
    private static List<LeadDetailRow> oppDetailsByClosure(String type, DateTime f, DateTime t) {
        List<LeadDetailRow> rows = new List<LeadDetailRow>();
        Map<String, Schema.SObjectField> oFlds = Schema.SObjectType.Opportunity.fields.getMap();
        String rf = oFlds.containsKey('rating__c') ? 'Rating__c' : (oFlds.containsKey('rating') ? 'Rating' : null);
        if (rf == null || !oFlds.containsKey('closure_expected_date__c')) return rows;
        String wantU = type.replace('biOpp', '').toUpperCase();
        Boolean hasLead = oFlds.containsKey('lead__c');
        String  leadSel = hasLead ? ', Lead__r.Name, Lead__r.Phone' : '';
        Date dFrom = gDateFrom, dTo = gDateTo, todayDate = Date.today();
        String q = 'SELECT Id, Name, StageName, Amount, Owner.Name, Closure_Expected_Date__c, ' + rf + leadSel
                 + ' FROM Opportunity WHERE ';
        if (dFrom != null && dTo != null)
            q += 'Closure_Expected_Date__c >= :dFrom AND Closure_Expected_Date__c <= :dTo ';
        else
            q += 'Closure_Expected_Date__c = :todayDate ';
        q += 'ORDER BY Closure_Expected_Date__c DESC LIMIT 2000';
        for (SObject so : Database.query(q)) {
            String ru  = so.get(rf) != null ? String.valueOf(so.get(rf)).toUpperCase() : '';
            String stg = (String) so.get('StageName');
            Boolean lost = stg != null && stg.toLowerCase().contains('lost');
            Boolean match = (wantU == 'LOST') ? lost : (!lost && ru.contains(wantU));
            if (!match) continue;
            LeadDetailRow r = new LeadDetailRow();
            r.id   = (Id) so.get('Id');
            SObject leadObj = hasLead ? so.getSObject('Lead__r') : null;
            r.name  = (leadObj != null && leadObj.get('Name') != null) ? (String) leadObj.get('Name') : (String) so.get('Name');
            r.phone = leadObj != null ? (String) leadObj.get('Phone') : null;
            r.status = (String) so.get('StageName');
            SObject ownerObj = so.getSObject('Owner');
            r.owner = ownerObj != null ? (String) ownerObj.get('Name') : '';
            Object amt = so.get('Amount');
            r.extra = amt != null ? fmtCurrency(((Decimal) amt).longValue()) : '';
            Object cd = so.get('Closure_Expected_Date__c');
            r.createdDate = cd != null ? String.valueOf(cd) : '';
            rows.add(r);
            if (rows.size() >= 500) break;
        }
        return rows;
    }
    
    /* Business Impact Opportunity cards drill — mirrors MgmtConversionController.getBusinessImpact
   logic EXACTLY: CreatedDate window + exact Rating / StageName match, no closure-date filter. */
private static List<LeadDetailRow> bizImpactOppDetails(String type, DateTime f, DateTime t) {
    List<LeadDetailRow> rows = new List<LeadDetailRow>();
    Map<String, Schema.SObjectField> oFlds = Schema.SObjectType.Opportunity.fields.getMap();
    String rf = oFlds.containsKey('rating__c') ? 'Rating__c' : (oFlds.containsKey('rating') ? 'Rating' : null);
    if (rf == null) return rows;

    Boolean hasLead = oFlds.containsKey('lead__c');
    String  leadSel = hasLead ? ', Lead__r.Name, Lead__r.Phone' : '';

    String q = 'SELECT Id, Name, StageName, Amount, Owner.Name, CreatedDate, ' + rf + leadSel
             + ' FROM Opportunity WHERE CreatedDate >= :f AND CreatedDate <= :t '
             + 'ORDER BY CreatedDate DESC LIMIT 2000';

    for (SObject so : Database.query(q)) {
        String ru  = so.get(rf) != null ? String.valueOf(so.get(rf)).toUpperCase() : '';
        String stg = (String) so.get('StageName');

        Boolean match = false;
if      (type == 'biOppAll')       match = true;
else if (type == 'biOppHot')       match = ru.contains('HOT');
else if (type == 'biOppWarm')      match = ru.contains('WARM');
else if (type == 'biOppCold')      match = ru.contains('COLD');
else if (type == 'biOppLost')      match = (stg == 'Closed Lost');
else if (type == 'biOppOpen')      match = (stg == 'Qualify' || stg == 'Propose');
else if (type == 'biOppQualify')   match = (stg == 'Qualify');
else if (type == 'biOppPropose')   match = (stg == 'Propose');
else if (type == 'biOppClosedWon') match = (stg == 'Closed Won');
if (!match) continue;

        LeadDetailRow r = new LeadDetailRow();
        r.id     = (Id) so.get('Id');
        SObject leadObj = hasLead ? so.getSObject('Lead__r') : null;
        r.name   = (leadObj != null && leadObj.get('Name') != null) ? (String) leadObj.get('Name') : (String) so.get('Name');
        r.phone  = leadObj != null ? (String) leadObj.get('Phone') : null;
        r.status = stg;
        SObject ownerObj = so.getSObject('Owner');
        r.owner  = ownerObj != null ? (String) ownerObj.get('Name') : '';
        Object amt = so.get('Amount');
        r.extra  = amt != null ? fmtCurrency(((Decimal) amt).longValue()) : '';
        Object cd = so.get('CreatedDate');
        r.createdDate = cd != null ? ((DateTime) cd).format('dd MMM yyyy, hh:mm a') : '';
        rows.add(r);
        if (rows.size() >= 500) break;
    }
    return rows;
}

    private static List<LeadDetailRow> bookingDetails(DateTime f, DateTime t) {
        List<LeadDetailRow> rows = new List<LeadDetailRow>();
        for (Booking__c b : [
            SELECT Id, Name, Project__r.Name, Owner.Name, Stage__c,
                   Source__c, Date_of_Booking__c, CreatedDate, Block_Wing_Tower__c
            FROM Booking__c
            WHERE Opportunity__r.Lead__r.CreatedDate >= :f AND Opportunity__r.Lead__r.CreatedDate <= :t
            ORDER BY CreatedDate DESC LIMIT 500
        ]) {
            LeadDetailRow r = new LeadDetailRow();
            r.id      = b.Id;
            r.name    = b.Name;
            r.owner   = b.Owner      != null ? b.Owner.Name      : '';
            r.project = b.Project__r != null ? b.Project__r.Name : '';
            r.source  = b.Source__c;
            r.status  = b.Stage__c;
            r.extra   = b.Block_Wing_Tower__c;
            r.createdDate = b.Date_of_Booking__c != null
                          ? b.Date_of_Booking__c.format()
                          : (b.CreatedDate != null ? b.CreatedDate.format('dd MMM yyyy') : '');
            rows.add(r);
        }
        return rows;
    }

    private static List<LeadDetailRow> followUpTaskDetails(Boolean overdue) {
        return followUpTaskDetails(overdue, false);
    }
    private static List<LeadDetailRow> followUpTaskDetails(Boolean overdue, Boolean mgr) {
        List<LeadDetailRow> rows = new List<LeadDetailRow>();
        Date today = Date.today();
        String wh  = overdue ? 'ActivityDate < :today' : 'ActivityDate = :today';
        String rel = mgr ? 'WhatId != null' : 'WhoId != null';
        List<Task> tasks;
        try {
            tasks = Database.query(
                'SELECT Id, Subject, Status, ActivityDate, Who.Name, WhoId, What.Name, What.Type, '
              + 'Owner.Name, Sub_Status__c FROM Task WHERE ' + wh + ' AND IsClosed = false AND ' + rel + ' '
              + 'ORDER BY ActivityDate ASC LIMIT 500'
            );
        } catch (Exception e) { return rows; }
        Set<Id> leadIds = new Set<Id>();
        if (!mgr) for (Task tk : tasks) if (tk.WhoId != null && String.valueOf(tk.WhoId).startsWith('00Q')) leadIds.add(tk.WhoId);
        Map<Id,Lead> leadMap = leadIds.isEmpty() ? new Map<Id,Lead>() :
            new Map<Id,Lead>([SELECT Id, LeadSource, Phone, City__c, Project__r.Name FROM Lead WHERE Id IN :leadIds]);
        for (Task tk : tasks) {
            if (mgr && (tk.What == null || tk.What.Type != 'Opportunity')) continue;
            LeadDetailRow r = new LeadDetailRow();
            r.id           = tk.Id;
            r.name         = mgr ? (tk.What != null ? tk.What.Name : '(no name)')
                                 : (tk.Who  != null ? tk.Who.Name  : '(no name)');
            r.owner        = tk.Owner != null ? tk.Owner.Name : '';
            r.status       = tk.Status;
            r.custResponse = tk.Sub_Status__c;
            r.createdDate  = tk.ActivityDate != null ? String.valueOf(tk.ActivityDate) : '';
            r.extra        = tk.Subject;
            Lead l = leadMap.get(tk.WhoId);
            if (l != null) {
                r.source  = l.LeadSource;
                r.phone   = l.Phone;
                r.city    = l.City__c;
                r.project = l.Project__r != null ? l.Project__r.Name : '';
            }
            rows.add(r);
        }
        return rows;
    }

    private static List<LeadDetailRow> missedInboundCallDetails(DateTime f, DateTime t) {
        List<LeadDetailRow> rows = new List<LeadDetailRow>();
        if (!Schema.getGlobalDescribe().containsKey('Call_Detail__c')) return rows;
        Set<String> connected = new Set<String>{'ANSWER','ANSWERED','CONNECTED','CALL COMPLETE','COMPLETED'};
        String soql =
            'SELECT Id, Name, Owner.Name, Status__c, Call_Type__c, Call_From__c, Call_To__c, ' +
            'Start_Time__c, Recording_File__c, Lead__r.Name, CreatedDate ' +
            'FROM Call_Detail__c WHERE CreatedDate >= :f AND CreatedDate <= :t ' +
            'ORDER BY CreatedDate DESC LIMIT 1000';
        for (SObject so : Database.query(soql)) {
            String ct = ((String)(so.get('Call_Type__c') == null ? '' : so.get('Call_Type__c'))).toUpperCase();
            if (!(ct.contains('INBOUND') || ct.contains('INCOMING'))) continue;
            String st = ((String)(so.get('Status__c') == null ? '' : so.get('Status__c'))).toUpperCase();
            if (connected.contains(st)) continue;
            LeadDetailRow r = new LeadDetailRow();
            r.id = (Id) so.get('Id');
            Object ln = so.getSObject('Lead__r') != null ? so.getSObject('Lead__r').get('Name') : null;
            r.name   = ln != null ? (String) ln : 'Inbound caller';
            r.phone  = (String) so.get('Call_From__c');
            r.status = (String) so.get('Status__c');
            r.source = (String) so.get('Call_Type__c');
            Object ownerObj = so.getSObject('Owner') != null ? so.getSObject('Owner').get('Name') : null;
            r.owner  = ownerObj != null ? (String) ownerObj : '';
            Object stamp = so.get('Start_Time__c') != null ? so.get('Start_Time__c') : so.get('CreatedDate');
            r.createdDate = stamp != null ? ((DateTime) stamp).format('dd MMM yyyy, hh:mm a') : '';
            Object rec = so.get('Recording_File__c');
            r.recUrl = rec != null ? String.valueOf(rec) : null;
            rows.add(r);
        }
        return rows;
    }

    private static List<LeadDetailRow> callDetails(String value, DateTime f, DateTime t) {
        List<LeadDetailRow> rows = new List<LeadDetailRow>();
        if (!Schema.getGlobalDescribe().containsKey('Call_Detail__c')) return rows;
        String wh = 'CreatedDate >= :f AND CreatedDate <= :t';
        if (String.isNotBlank(value) && value != 'Unassigned') wh += ' AND Owner.Name = :value';
        String soql =
            'SELECT Id, Name, Owner.Name, Status__c, Call_Type__c, Call_From__c, Call_To__c, ' +
            'Start_Time__c, Duration_in_Minutes__c, Recording_File__c, Lead__c, CreatedDate ' +
            'FROM Call_Detail__c WHERE ' + wh + ' ORDER BY CreatedDate DESC LIMIT 500';
        for (SObject so : Database.query(soql)) {
            LeadDetailRow r = new LeadDetailRow();
            r.id     = (Id) so.get('Id');
            r.name   = (String) so.get('Name');
            r.phone  = (String) so.get('Call_To__c');
            r.status = (String) so.get('Status__c');
            r.source = (String) so.get('Call_Type__c');
            Object ownerObj = so.getSObject('Owner') != null ? so.getSObject('Owner').get('Name') : null;
            r.owner  = ownerObj != null ? (String) ownerObj : '';
            Object stamp = so.get('Start_Time__c') != null ? so.get('Start_Time__c') : so.get('CreatedDate');
            r.createdDate = stamp != null ? ((DateTime) stamp).format('dd MMM yyyy, hh:mm a') : '';
            Object mins = so.get('Duration_in_Minutes__c');
            r.extra = mins != null ? String.valueOf(mins) + ' min' : '';
            Object rec = so.get('Recording_File__c');
            r.recUrl = rec != null ? String.valueOf(rec) : null;
            rows.add(r);
        }
        return rows;
    }

    /* ─────────────────────── RESULT WRAPPER CLASSES (JSON-serialized) ─────────────────────── */

    public class DashboardResult {
        public Integer totalLeads = 0, newLeads = 0, contactedLeads = 0,
                       notContacted = 0, notInterested = 0, interestedLeads = 0;
        public BusinessImpact   businessImpact;
        public JourneyData      journey;
        public ConversionSummary conv;
        public SVSplitSummary   svSplit;
        public CallRoleSplit    callSplit;
        public OppSummary       opportunities;
        public AlertSummary     followUpsAlert, followUpsAlertMgr, overdueAlert, overdueAlertMgr,
                                missedCallsAlert, notContactedAlert;
        public ProjectSourceMatrix projectSourceMatrix;
        public List<SourceRow>        sources;
        public List<CityRow>          cities;
        public List<OwnerRow>         scAssigned;
        public List<SVOwnerRow>       svScheduled;
        public List<SVPerfRow>        svByOwner;
        public List<SVOwnerProjRow>   svByOwnerProject;
        public List<SVTypeRow>        oppSVByOwner;
        public List<SVCancelRow>      svCancelled;
        public List<SVDoneRow>        svDoneThisMonth;
        public List<SVDoneRow>        svDoneOldMonth;
        public List<OppOwnerRow>      oppByOwner;
        public List<ProjectRow>       projects;
        public List<InventoryRow>     inventory;
        public List<BookingRow>       bookings;
        public List<ManagerRow>       managerPerf;
        public List<CallAgentRow>     callAgents;
        public List<SourceRnrRow>     sourceRnr;
        public List<MissedCallRow>    missedCalls;
        public List<LostRow>          leadLostReport;
        public List<ReasonRow>        leadLostByReason;
        public List<SVLostRow>        svLostReport;
        public List<ReasonRow>        svLostByReason;
        public List<OwnerCountRow>    notIntByOwner, notIntByOwnerMgr,
                                      rnrByOwner, rnrByOwnerMgr, svLostByOwner;
        public List<String>           errors = new List<String>();
        public String                 debugInfo;
    }

    public class JourneyData {
        public Integer newLeads = 0, contacted = 0, notCalled = 0, missedCall = 0, rnr = 0, poor = 0,
                       interested = 0, notInterested = 0, notIntTask = 0, followUp = 0,
                       interestedInSV = 0, revisit = 0,
                       svScheduled = 0, svDone = 0, svCancelled = 0, svLost = 0,
                       svMissed = 0, svRescheduled = 0;
    }

    public class ConversionSummary {
        public Integer leadToContact = 0, leadToSV = 0, contactToInterest = 0, interestToSV = 0,
                       svToDone = 0, svToBooking = 0, doneToBooking = 0, overallConversion = 0,
                       totalSVScheduled = 0, totalSVDone = 0, totalBookings = 0;
        public Long    totalBookingValue = 0, collectionValue = 0, marketingSpend = 0;
        public String  cpl, costPerSV, costPerBooking,
                       formattedSpend, formattedValue, formattedCollection;
    }

    public class BusinessImpact {
        public Integer svScheduled = 0;
        public Integer svCurrentlyScheduled = 0;
        public Integer svCompleted = 0;
        public Integer bookings = 0;
        public Long    bookingValue = 0;
        public String  formattedBookingValue = '—';
        public Long    collectionValue = 0;
        public String  formattedCollection = '—';
        public Integer oppHot = 0, oppWarm = 0, oppCold = 0, oppLost = 0;
    }

    public class OppOwnerRow {
        public String  name;
        public Integer total = 0, hot = 0, warm = 0, cold = 0, open = 0, won = 0, lost = 0;
        public List<StageCount> stages;
    }
    public class StageCount {
        public String  label;
        public Integer count = 0;
    }

    public class SourceRow  { public String source; public Integer count = 0; }
    public class CityRow    { public String city;   public Integer count = 0; }

    public class SVDoneRow  { public String name; public Integer done = 0, scheduled = 0; }

    public class SVTypeRow {
        public String  name;
        public Integer scheduled = 0, done = 0, first = 0, revisit = 0,
                       rescheduled = 0, lost = 0, total = 0, convPct = 0;
    }

    public class SVSplitSummary {
        public Integer oppScheduled = 0, oppDone = 0, oppFirst = 0, oppRevisit = 0, oppTotal = 0,
                       leadScheduled = 0, leadDone = 0, leadFirst = 0, leadRevisit = 0, leadTotal = 0;
    }

    public class OwnerRow {
        public String  name;
        public Integer assigned = 0, contacted = 0, notContacted = 0, interested = 0,
                       notInterested = 0, rnr = 0, svScheduled = 0, pending = 0,
                       svDone = 0, convPct = 0, leadToSvPct = 0;
    }

    public class SVOwnerRow {
        public String  name;
        public Integer scheduled = 0, confirmed = 0, convPct = 0;
    }

    public class SVCancelRow {
        public String  name;
        public Integer cancelled = 0, lost = 0, missed = 0;
    }

    public class SVPerfRow {
        public String  name;
        public Integer scheduled = 0, done = 0, cancelled = 0, rescheduled = 0,
                       lost = 0, total = 0, convPct = 0;
    }

    public class SVOwnerProjRow {
        public String  owner, project;
        public Integer scheduled = 0, done = 0, cancelled = 0, rescheduled = 0,
                       lost = 0, total = 0, convPct = 0;
    }

    public class CallAgentRow {
        public String  name, role, roleLabel;
        public Integer inbound = 0, outbound = 0, answered = 0, notConnected = 0,
                       inboundConnected = 0, inboundMissed = 0,
                       outboundConnected = 0, outboundMissed = 0,
                       total = 0, connectPct = 0;
        public Decimal minutes = 0;
        public List<StatusCount> statusBreakdown;
    }
    public class StatusCount { public String label; public Integer count = 0; }

    public class CallRoleSplit {
        public Integer coordTotal = 0, coordConnected = 0, coordNotConnected = 0,
                       mgrTotal = 0, mgrConnected = 0, mgrNotConnected = 0, otherTotal = 0;
    }

    public class ProjectRow {
        public String  projectName;
        public Integer leads = 0, svScheduled = 0, svDone = 0, bookings = 0,
                       convPct = 0, leadToSvPct = 0, svToBookingPct = 0,
                       rnr = 0, followUp = 0, notInterested = 0, poor = 0;
    }
    public class MatrixCell {
        @AuraEnabled public String  source;
        @AuraEnabled public Integer leads = 0, followUp = 0, rnr = 0, svScheduled = 0,
                                    svDone = 0, notInterested = 0, poor = 0, sale = 0,
                                    leadToSvPct = 0, svToSalePct = 0;
    }
    public class ProjectMatrixRow {
        @AuraEnabled public String           projectName;
        @AuraEnabled public List<MatrixCell> sources;
        @AuraEnabled public MatrixCell       total;
    }
    public class ProjectSourceMatrix {
        @AuraEnabled public List<String>           sources  = new List<String>();
        @AuraEnabled public List<ProjectMatrixRow> projects = new List<ProjectMatrixRow>();
        @AuraEnabled public ProjectMatrixRow       grand;
    }

    public class ManagerRow {
        public String  name;
        public Integer total = 0, scheduled = 0, svDone = 0, cancelled = 0,
                       lost = 0, bookings = 0, convPct = 0;
    }

    public class InventoryRow {
        public String  projectName;
        public Integer total = 0, available = 0, blocked = 0, booked = 0;
    }

    public class BookingRow {
        public Id      id;
        public String  bookingName, leadName, projectName, salesManager,
                       source, stage, floor, blockWingTower, formattedValue;
        public Long    value = 0;
    }

    public class OppSummary {
        public Integer hot = 0, warm = 0, cold = 0;
        public Long    totalValue = 0;
    }

    public class SourceRnrRow implements Comparable {
        public String  source;
        public Integer total = 0, rnrCount = 0, leadLost = 0, svLost = 0, rnrPct = 0;
        public Integer compareTo(Object o) {
            SourceRnrRow other = (SourceRnrRow)o;
            return other.rnrPct - this.rnrPct;
        }
    }

    public class MissedCallRow {
        public String  id;
        public String  leadName, owner, source, subject;
    }

    public class LostRow {
        public String  id;
        public String  leadName, owner, source, reason;
        public Integer daysSince = 0;
    }

    public class SVLostRow {
        public String  id;
        public String  leadName, owner, projectName, reason;
        public Integer daysSince = 0;
    }

    public class AlertSummary {
        public Integer totalCount = 0;
        public List<BucketRow>     buckets;
        public List<OwnerCountRow> byOwner;
        public List<AlertRecord>   topRecords;
    }

    public class BucketRow {
        public String  label, severity;
        public Integer count = 0;
        public Integer barPct = 0;
    }

    public class OwnerCountRow {
        public String  name, subtitle;
        public Integer count = 0;
        public Boolean critical = false;
    }

    public class AlertRecord {
        public String  id;
        public String  leadName, owner, source, severity, ageLabel;
    }

    public class DetailResult {
        public Integer count = 0;
        public String  error;
        public List<LeadDetailRow> rows = new List<LeadDetailRow>();
    }

    public class LeadDetailRow {
        public String  id;
        public String  name, phone, email, status, source, owner, project,
                       city, createdDate, custResponse, extra, recUrl;
    }
}