/**
 * SiteVisitCheckInService - Site Visit Scanner (one QR scan completes the visit)
 * ---------------------------------------------------------------------------------
 * Every visit has its own QR pass (QrCodeService), sent in the confirmation email.
 * At the end of the visit the assigned Sales Manager (visit owner, or a user with the
 * all-visits Custom Permission) scans it ONCE with the Site Visit Scanner:
 *   scan        -> Status = Completed (Site Visit Setting), Customer Checked In (Completed_By_Scan__c),
 *                  Checked In At (Scanned_At__c) = Completed Date/Time = now, Outcome Due
 *                  (Check_Out_Due__c) = now + Site Visit Setting Check_Out_Alert_Minutes__c; the QR expires
 *   saveOutcome -> later: Visit Rating, Next Action, Expected Closure, Remarks, Feedback (field set
 *                  Scanner_Completion), once; afterwards the validation rule Closed_Visit_Locked locks them
 * Safeguards (server side, record locked with FOR UPDATE): only the owner / all-visits user with edit
 * access; a retried scan (same Scan Id) returns the first result; scanner fields change only here.
 * Every scan / outcome save writes one Integration_Log__c (SUCCESS / REJECTED / ERROR); on an error the
 * visit change is rolled back first and the error is returned (not thrown), so the log is kept.
 * No QR code, hash or link is ever returned to the browser. Texts: Custom Labels SV_Scan_*.
 *
 * Change history
 * ---------------------------------------------------------------------------------
 * 2026-12-10  Basavaraju H S   Block and Unit Shown on visit completion (section "Block and Unit
 *                              Shown"): dropdown data for the Update Status window and the scanner
 *                              outcome drawer, and the server-side check in updateStatus / saveOutcome.
 * 2026-12-10  Basavaraju H S   Next Action on visit completion (section "Next Action: Follow-Up /
 *                              Re-visit"): Follow-up Call plans a Follow-Up for the visit owner, Re-visit
 *                              creates the next site visit; checked and created in updateStatus /
 *                              saveOutcome, like the Call / Update popup.
 * 2026-12-11  Basavaraju H S   updateStatus: a Completed Date & Time in the future is refused.
 * 2026-12-11  Basavaraju H S   Next Action: the Follow-Up / re-visit can be for any project the user can
 *                              see (keys followUpProject / visitProject; blank = the visit's project).
 */
public without sharing class SiteVisitCheckInService {

    public static final String STAGE_COMPLETED = 'COMPLETED';
    public static final String STAGE_ALREADY_COMPLETED = 'ALREADY_COMPLETED';
    public static final String STAGE_OUTCOME_SAVED = 'OUTCOME_SAVED';
    public static final String STAGE_EXPIRED = 'EXPIRED';
    public static final String STAGE_INACTIVE = 'INACTIVE';
    public static final String STAGE_REJECTED = 'REJECTED';
    public static final String STAGE_ERROR = 'ERROR';

    public static final String LOG_SUCCESS = 'SUCCESS';
    public static final String LOG_REJECTED = 'REJECTED';
    public static final String LOG_ERROR = 'ERROR';

    private static final String FIELD_SET = 'Scanner_Completion';
    private static final Integer PAGE_SIZE = 20;

    /** True while this class (or QrCodeService) writes the scanner-owned fields. */
    public static Boolean scannerUpdate = false;

    // ================================================================ DTOs (display fields only)
    public class Visit {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public String customer;
        @AuraEnabled public String phone;
        @AuraEnabled public String email;
        @AuraEnabled public String ownerName;
        @AuraEnabled public String status;
        @AuraEnabled public String visitType;
        @AuraEnabled public String project;
        @AuraEnabled public Id projectId;              // 2026-12-11 Basavaraju H S: default of the Next Action Project picker
        @AuraEnabled public Datetime scheduled;
        @AuraEnabled public Datetime completedAt;      // scan time (or Completed Date/Time)
        @AuraEnabled public Datetime outcomeDue;
        @AuraEnabled public Boolean byScan = false;     // completed by QR scan
        @AuraEnabled public Boolean outcomePending = false;
        @AuraEnabled public Boolean outcomeRecorded = false;
        @AuraEnabled public Boolean closed;
    }

    public class FormField {
        @AuraEnabled public String name;
        @AuraEnabled public Boolean required;
    }

    public class VisitPage {
        @AuraEnabled public List<Visit> rows = new List<Visit>();
        @AuraEnabled public Integer pageNumber;
        @AuraEnabled public Boolean hasMore = false;
        @AuraEnabled public Integer todayCount = 0;
        @AuraEnabled public Integer upcomingCount = 0;
        @AuraEnabled public Integer completedTodayCount = 0;
        @AuraEnabled public Integer outcomePendingCount = 0;
        @AuraEnabled public List<FormField> completionFields = new List<FormField>();
        @AuraEnabled public Integer checkOutAlertMinutes = 0;   // Outcome Alert Minutes (setting)
        @AuraEnabled public Boolean viewAll = false;   // all visits (Custom Permission), not only the user's own
    }

    public class ScanResult {
        @AuraEnabled public String stage;
        @AuraEnabled public String message;
        @AuraEnabled public Visit visit;
        @AuraEnabled public List<FormField> completionFields = new List<FormField>();
    }

    /** Site Visit QR Code card (record page). Image link only - never the code or its hash. */
    public class QrPass {
        @AuraEnabled public String state;          // ACTIVE, PENDING, EXPIRED, INACTIVE
        @AuraEnabled public String imageUrl;
        @AuraEnabled public String status;
        @AuraEnabled public String maskedEmail;
        @AuraEnabled public String message;
    }

    // ================================================================ List
    /**
     * Visits of the logged-in user (owner), with the user's own sharing and field access.
     * No tile and no dates given: today only.
     * quick: '' (today / the From-To dates), 'today', 'upcoming', 'completedToday', 'outcomePending'
     * (any date), 'all' (Date Range All Time: no date condition).
     */
    @AuraEnabled
    public static VisitPage myVisits(String search, Id projectId, String status, Date fromDate, Date toDate,
                                     String quick, Integer pageNumber) {
        try {
            Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
            Set<String> open = SiteVisitNotificationService.csv(s.Open_Visit_Statuses__c);
            Id me = UserInfo.getUserId();
            Datetime todayStart = Datetime.newInstance(Date.today(), Time.newInstance(0, 0, 0, 0));
            Datetime tomorrowStart = todayStart.addDays(1);
            String completed = s.Completed_Status__c;

            Map<String, Object> binds = new Map<String, Object>{
                'me' => me, 'open' => open, 'todayStart' => todayStart, 'tomorrowStart' => tomorrowStart,
                'completed' => completed };
            // Custom Permission: all visits (record access still applies - USER_MODE); otherwise the user's own
            Boolean viewAll = canSeeAllVisits();
            String scope = viewAll ? 'Id != null' : 'OwnerId = :me';
            String pendingCond = 'Status__c = :completed AND Completed_By_Scan__c = true AND Visit_Rating__c = null';
            List<String> conds = new List<String>{ scope };
            if (quick == 'today') {
                conds.add('Scheduled_Date_Time__c >= :todayStart AND Scheduled_Date_Time__c < :tomorrowStart');
            } else if (quick == 'upcoming') {
                conds.add('Scheduled_Date_Time__c >= :tomorrowStart AND Status__c IN :open');
            } else if (quick == 'completedToday') {
                conds.add('Status__c = :completed AND Completed_Date_Time__c >= :todayStart AND Completed_Date_Time__c < :tomorrowStart');
            } else if (quick == 'outcomePending') {
                conds.add(pendingCond);
            } else if (quick == 'all') {
                // Date Range "All Time": no date condition
            } else if (fromDate == null && toDate == null) {
                conds.add('Scheduled_Date_Time__c >= :todayStart AND Scheduled_Date_Time__c < :tomorrowStart');
            }
            if (fromDate != null) {
                binds.put('fromStart', Datetime.newInstance(fromDate, Time.newInstance(0, 0, 0, 0)));
                conds.add('Scheduled_Date_Time__c >= :fromStart');
            }
            if (toDate != null) {
                binds.put('toEnd', Datetime.newInstance(toDate.addDays(1), Time.newInstance(0, 0, 0, 0)));
                conds.add('Scheduled_Date_Time__c < :toEnd');
            }
            if (projectId != null) { binds.put('projectId', projectId); conds.add('Project__c = :projectId'); }
            if (String.isNotBlank(status)) { binds.put('status', status); conds.add('Status__c = :status'); }
            if (String.isNotBlank(search)) {
                binds.put('term', '%' + search.trim() + '%');
                conds.add('(Name LIKE :term OR Customer_Name__c LIKE :term OR Phone__c LIKE :term OR Owner.Name LIKE :term)');
            }
            Integer pageNo = pageNumber == null || pageNumber < 1 ? 1 : pageNumber;
            binds.put('lim', PAGE_SIZE + 1);
            binds.put('off', (pageNo - 1) * PAGE_SIZE);
            String soql = 'SELECT ' + String.join(listFields(), ', ') + ' FROM Site_Visit__c WHERE '
                + String.join(conds, ' AND ') + ' ORDER BY Scheduled_Date_Time__c ASC NULLS LAST, Name LIMIT :lim OFFSET :off';
            List<Site_Visit__c> recs = Database.queryWithBinds(soql, binds, AccessLevel.USER_MODE);

            VisitPage pg = new VisitPage();
            pg.pageNumber = pageNo;
            pg.hasMore = recs.size() > PAGE_SIZE;
            for (Integer i = 0; i < recs.size() && i < PAGE_SIZE; i++) pg.rows.add(toVisit(recs[i], open));

            Map<String, Object> cb = new Map<String, Object>{ 'me' => me, 'open' => open, 'todayStart' => todayStart,
                'tomorrowStart' => tomorrowStart, 'completed' => completed };
            pg.viewAll = viewAll;
            pg.todayCount = Database.countQueryWithBinds('SELECT COUNT() FROM Site_Visit__c WHERE ' + scope
                + ' AND Scheduled_Date_Time__c >= :todayStart AND Scheduled_Date_Time__c < :tomorrowStart', cb, AccessLevel.USER_MODE);
            pg.upcomingCount = Database.countQueryWithBinds('SELECT COUNT() FROM Site_Visit__c WHERE ' + scope
                + ' AND Scheduled_Date_Time__c >= :tomorrowStart AND Status__c IN :open', cb, AccessLevel.USER_MODE);
            pg.completedTodayCount = Database.countQueryWithBinds('SELECT COUNT() FROM Site_Visit__c WHERE ' + scope
                + ' AND Status__c = :completed AND Completed_Date_Time__c >= :todayStart AND Completed_Date_Time__c < :tomorrowStart',
                cb, AccessLevel.USER_MODE);
            pg.outcomePendingCount = Database.countQueryWithBinds('SELECT COUNT() FROM Site_Visit__c WHERE ' + scope
                + ' AND ' + pendingCond, cb, AccessLevel.USER_MODE);
            pg.completionFields = formFields();
            pg.checkOutAlertMinutes = checkOutAlertMinutes(s);
            return pg;
        } catch (Exception e) {
            throw auraError(e);
        }
    }

    /** Project filter of the scanner: the projects the user can see, by name. */
    public class Option {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
    }

    @AuraEnabled(cacheable=true)
    public static List<Option> projects() {
        try {
            List<Option> out = new List<Option>();
            for (Project__c p : [SELECT Id, Name FROM Project__c WITH USER_MODE ORDER BY Name LIMIT 1000]) {
                Option o = new Option();
                o.id = p.Id;
                o.name = p.Name;
                out.add(o);
            }
            return out;
        } catch (Exception e) {
            throw auraError(e);
        }
    }

    // ================================================================ Scan (one scan completes the visit)
    /** One accepted QR detection (scanId = new per scan, reused on a retry of the same request). */
    @AuraEnabled
    public static ScanResult scan(String qrText, String scanId) {
        Savepoint sp = Database.setSavepoint();
        Id visitId;
        try {
            if (String.isBlank(qrText) || String.isBlank(scanId) || scanId.length() > 40) {
                return rejected('scan', null, Label.SV_Scan_Invalid, scanId);
            }
            String h = QrCodeService.hash(qrText);
            List<Site_Visit__c> found = [SELECT Id, OwnerId, Owner.Name, Name, Customer_Name__c, Phone__c, Email__c,
                    Status__c, Visit_Type__c, Project__c, Project__r.Name, Scheduled_Date_Time__c, Completed_Date_Time__c,
                    Completed_By_Scan__c, Scanned_At__c, Visit_Rating__c, Check_Out_Due__c, QR_Last_Scan_Id__c
                FROM Site_Visit__c WHERE QR_Token_Hash__c = :h LIMIT 1 FOR UPDATE];
            if (found.isEmpty()) return rejected('scan', null, Label.SV_Scan_Invalid, scanId);
            Site_Visit__c v = found[0];
            visitId = v.Id;
            if (!canAct(v)) return rejected('scan', v.Id, Label.SV_Scan_Not_Assigned, scanId);

            Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
            Set<String> open = SiteVisitNotificationService.csv(s.Open_Visit_Statuses__c);
            ScanResult r = new ScanResult();
            r.completionFields = formFields();

            if (v.Completed_By_Scan__c == true && v.Status__c == s.Completed_Status__c) {
                r.visit = toVisit(v, open);
                // the same request again (lost response / double tap): the first answer, no change, no new log
                if (v.QR_Last_Scan_Id__c == scanId) {
                    r.stage = STAGE_COMPLETED; r.message = Label.SV_Scan_Visit_Completed; return r;
                }
                r.stage = STAGE_ALREADY_COMPLETED;
                r.message = String.format(Label.SV_Scan_Already_Completed,
                    new List<Object>{ (v.Scanned_At__c != null ? v.Scanned_At__c : v.Completed_Date_Time__c).format() });
                log('scan', v.Id, LOG_REJECTED, r.message, details(v, scanId, r.stage));
                return r;
            }
            if (v.Status__c == s.Completed_Status__c) {
                r.visit = toVisit(v, open);
                r.stage = STAGE_EXPIRED; r.message = Label.SV_Scan_Expired;
                log('scan', v.Id, LOG_REJECTED, r.message, details(v, scanId, r.stage));
                return r;
            }
            if (!open.contains(v.Status__c)) {
                r.visit = toVisit(v, open);
                r.stage = STAGE_INACTIVE;
                r.message = String.format(Label.SV_Scan_Inactive, new List<Object>{ v.Status__c });
                log('scan', v.Id, LOG_REJECTED, r.message, details(v, scanId, r.stage));
                return r;
            }

            Datetime now = System.now();
            Site_Visit__c upd = new Site_Visit__c(Id = v.Id, Status__c = s.Completed_Status__c,
                Completed_By_Scan__c = true, Scanned_At__c = now, Completed_Date_Time__c = now,
                Customer_Check_In__c = now, QR_Last_Scan_Id__c = scanId, Checked_In_By__c = UserInfo.getUserId());
            Integer alertMinutes = checkOutAlertMinutes(s);
            if (alertMinutes > 0) upd.Check_Out_Due__c = now.addMinutes(alertMinutes);   // Outcome Due
            systemUpdate(new List<Site_Visit__c>{ upd });

            v.Status__c = upd.Status__c;
            v.Completed_By_Scan__c = true;
            v.Scanned_At__c = now;
            v.Completed_Date_Time__c = now;
            v.Check_Out_Due__c = upd.Check_Out_Due__c;
            r.visit = toVisit(v, open);
            r.stage = STAGE_COMPLETED;
            r.message = Label.SV_Scan_Visit_Completed;
            log('scan', v.Id, LOG_SUCCESS, v.Name + ' completed by QR scan.', details(v, scanId, r.stage));
            return r;
        } catch (Exception e) {
            Database.rollback(sp);
            return failed('scan', visitId, e, new Map<String, Object>{ 'scanId' => scanId });
        }
    }

    // ================================================================ Outcome (later)
    /**
     * Outcome of a visit completed by QR scan (field set Scanner_Completion), once - while the Visit
     * Rating is still empty. values: field API name -> value; empty values are ignored.
     */
    @AuraEnabled
    public static ScanResult saveOutcome(Id visitId, Map<String, Object> values) {
        Savepoint sp = Database.setSavepoint();
        Map<String, Object> logged = new Map<String, Object>{ 'values' => values };
        try {
            List<Site_Visit__c> found = visitId == null ? new List<Site_Visit__c>() : [SELECT Id, OwnerId, Owner.Name, Name,
                    Customer_Name__c, Phone__c, Email__c, Status__c, Visit_Type__c, Project__c, Project__r.Name, Scheduled_Date_Time__c,
                    Completed_Date_Time__c, Completed_By_Scan__c, Scanned_At__c, Visit_Rating__c, Check_Out_Due__c
                FROM Site_Visit__c WHERE Id = :visitId LIMIT 1 FOR UPDATE];
            if (found.isEmpty()) return rejected('saveOutcome', visitId, Label.SV_Scan_Invalid, null);
            Site_Visit__c v = found[0];
            if (!canAct(v)) return rejected('saveOutcome', v.Id, Label.SV_Scan_Not_Assigned, null);
            if (v.Completed_By_Scan__c != true || v.Visit_Rating__c != null) {
                return rejected('saveOutcome', v.Id, Label.SV_Scan_Outcome_Locked, null);
            }

            Map<String, Schema.SObjectField> fieldMap = Schema.SObjectType.Site_Visit__c.fields.getMap();
            Map<String, Object> given = new Map<String, Object>();
            for (String key : (values == null ? new Map<String, Object>() : values).keySet()) {
                if (values.get(key) != null && String.isNotBlank(String.valueOf(values.get(key)))) {
                    given.put(key.toLowerCase(), values.get(key));
                }
            }
            Site_Visit__c upd = new Site_Visit__c(Id = v.Id);
            List<String> missing = new List<String>();
            for (FormField f : formFields()) {
                Schema.DescribeFieldResult d = fieldMap.get(f.name).getDescribe();
                Object value = given.get(f.name.toLowerCase());
                if (value == null) {
                    if (f.required) missing.add(d.getLabel());
                    continue;
                }
                if (!d.isUpdateable()) throw new ScannerException(d.getLabel());
                upd.put(d.getName(), convert(value, d));
            }
            if (!missing.isEmpty()) {
                return rejected('saveOutcome', v.Id, String.format(Label.SV_Scan_Outcome_Required,
                    new List<Object>{ String.join(missing, ', ') }), null);
            }
            // Block and Unit Shown (2026-12-10, Basavaraju H S): checked, then saved with the outcome
            String inventoryRefusal = applyInventory(v.Project__c, given, upd);
            if (inventoryRefusal != null) return rejected('saveOutcome', v.Id, inventoryRefusal, null);
            // Next Action (2026-12-10, Basavaraju H S): follow-up / re-visit inputs checked before the save
            String actionRefusal = nextActionRefusal(given);
            if (actionRefusal != null) return rejected('saveOutcome', v.Id, actionRefusal, null);
            Database.update(upd, true, AccessLevel.SYSTEM_MODE);
            // Next Action (2026-12-10, Basavaraju H S): the follow-up / re-visit is created after the visit is saved
            planNextAction(v.Id, given, logged);

            Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
            v.Visit_Rating__c = (String) upd.get('Visit_Rating__c');
            ScanResult r = new ScanResult();
            r.visit = toVisit(v, SiteVisitNotificationService.csv(s.Open_Visit_Statuses__c));
            r.visit.outcomePending = false;
            r.visit.outcomeRecorded = true;
            r.stage = STAGE_OUTCOME_SAVED;
            r.message = Label.SV_Scan_Outcome_Saved;
            logged.put('visitName', v.Name);
            log('saveOutcome', v.Id, LOG_SUCCESS, 'Outcome saved for ' + v.Name + '.', logged);
            return r;
        } catch (Exception e) {
            Database.rollback(sp);
            return failed('saveOutcome', visitId, e, logged);
        }
    }

    // ================================================================ GRE manual check-in (no QR)
    /**
     * GRE Reception Console (D-1): the customer is checked in without the QR pass - same result as
     * scan() (Completed, Customer Checked In, check-in time = now, outcome later by the Sales Manager),
     * without a scan id, plus the GRE's remarks. Same safeguards: record locked, canAct, open visit only.
     */
    public static ScanResult manualCheckIn(Id visitId, String remarks) {
        Savepoint sp = Database.setSavepoint();
        try {
            if (String.isBlank(remarks)) return rejected('manualCheckIn', visitId, Label.GRE_Remarks_Required, null);
            List<Site_Visit__c> found = visitId == null ? new List<Site_Visit__c>() : [SELECT Id, OwnerId, Owner.Name,
                    Name, Customer_Name__c, Phone__c, Email__c, Status__c, Visit_Type__c, Project__c, Project__r.Name,
                    Scheduled_Date_Time__c, Completed_Date_Time__c, Completed_By_Scan__c, Scanned_At__c, Visit_Rating__c,
                    Check_Out_Due__c, QR_Last_Scan_Id__c, Site_Visit_Remarks__c
                FROM Site_Visit__c WHERE Id = :visitId LIMIT 1 FOR UPDATE];
            if (found.isEmpty()) return rejected('manualCheckIn', visitId, Label.SV_Scan_Invalid, null);
            Site_Visit__c v = found[0];
            if (!canAct(v)) return rejected('manualCheckIn', v.Id, Label.SV_Scan_Not_Assigned, null);

            Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
            Set<String> open = SiteVisitNotificationService.csv(s.Open_Visit_Statuses__c);
            ScanResult r = new ScanResult();
            if (v.Status__c == s.Completed_Status__c) {
                r.visit = toVisit(v, open);
                r.stage = STAGE_ALREADY_COMPLETED;
                Datetime at = v.Scanned_At__c != null ? v.Scanned_At__c : v.Completed_Date_Time__c;
                r.message = String.format(Label.SV_Scan_Already_Completed,
                    new List<Object>{ at == null ? '' : at.format() });
                log('manualCheckIn', v.Id, LOG_REJECTED, r.message, details(v, null, r.stage));
                return r;
            }
            if (!open.contains(v.Status__c)) {
                r.visit = toVisit(v, open);
                r.stage = STAGE_INACTIVE;
                r.message = String.format(Label.SV_Scan_Inactive, new List<Object>{ v.Status__c });
                log('manualCheckIn', v.Id, LOG_REJECTED, r.message, details(v, null, r.stage));
                return r;
            }

            Datetime now = System.now();
            Site_Visit__c upd = new Site_Visit__c(Id = v.Id, Status__c = s.Completed_Status__c,
                Completed_By_Scan__c = true, Scanned_At__c = now, Completed_Date_Time__c = now,
                Customer_Check_In__c = now, Checked_In_By__c = UserInfo.getUserId(),
                Site_Visit_Remarks__c = appendRemarks(v.Site_Visit_Remarks__c, remarks));
            Integer alertMinutes = checkOutAlertMinutes(s);
            if (alertMinutes > 0) upd.Check_Out_Due__c = now.addMinutes(alertMinutes);
            systemUpdate(new List<Site_Visit__c>{ upd });

            v.Status__c = upd.Status__c;
            v.Completed_By_Scan__c = true;
            v.Scanned_At__c = now;
            v.Completed_Date_Time__c = now;
            v.Check_Out_Due__c = upd.Check_Out_Due__c;
            r.visit = toVisit(v, open);
            r.stage = STAGE_COMPLETED;
            r.message = Label.SV_Scan_Visit_Completed;
            log('manualCheckIn', v.Id, LOG_SUCCESS, v.Name + ' completed by manual check-in.', details(v, null, r.stage));
            return r;
        } catch (Exception e) {
            Database.rollback(sp);
            return failed('manualCheckIn', visitId, e, null);
        }
    }

    /**
     * GRE walk-in / create-and-complete: visits just inserted as Completed (prepareNew clears the check-in
     * fields on insert) are marked checked in now, by the running user, so the Sales Manager enters the
     * outcome later (same state as a QR check-in). Status and Completed Date/Time are not touched.
     */
    public static void markCheckedIn(List<Site_Visit__c> visits) {
        if (visits == null || visits.isEmpty()) return;
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        Integer alertMinutes = checkOutAlertMinutes(s);
        Datetime now = System.now();
        List<Site_Visit__c> updates = new List<Site_Visit__c>();
        for (Site_Visit__c v : visits) {
            Site_Visit__c upd = new Site_Visit__c(Id = v.Id, Completed_By_Scan__c = true, Scanned_At__c = now,
                Customer_Check_In__c = now, Checked_In_By__c = UserInfo.getUserId());
            if (alertMinutes > 0) upd.Check_Out_Due__c = now.addMinutes(alertMinutes);
            updates.add(upd);
        }
        systemUpdate(updates);
    }

    private static String appendRemarks(String existing, String remarks) {
        String add = remarks.trim();
        String joined = String.isBlank(existing) ? add : existing + '\n' + add;
        return joined.abbreviate(Schema.SObjectType.Site_Visit__c.fields.Site_Visit_Remarks__c.getLength());
    }

    // ================================================================ Update Status (record page button)
    /**
     * Site Visit "Update Status" button (Aura SiteVisitUpdateStatus; replaces the retired screen flows
     * Site_Visit_Update_Status, Site_Visit_Completed_Screen_flow, Cancel_Site_Visit_Screen_Flow and
     * Site_Visit_Reschedule).
     *   OUTCOME - completed by QR scan, no Visit Rating yet: the outcome form (saveOutcome)
     *   OPEN    - Status in Site Visit Setting Open_Visit_Statuses__c: Completed / Cancelled / Rescheduled
     *             (a Sales Co-ordinator - Custom Permission - only Cancelled / Rescheduled)
     *   CLOSED  - nothing can be changed
     * Writes run in USER_MODE (field access, sharing and validation rules apply, as with the screen flow);
     * any error rolls the whole change back and is logged (Integration_Log__c), never thrown.
     */
    public static final String MODE_OUTCOME = 'OUTCOME';
    public static final String MODE_OPEN = 'OPEN';
    public static final String MODE_CLOSED = 'CLOSED';
    public static final String STAGE_SAVED = 'SAVED';
    public static final String STAGE_RESCHEDULED = 'RESCHEDULED';

    /** Custom Permission of a Sales Co-ordinator: Cancelled / Rescheduled only (not Completed). */
    public static final String COORDINATOR_PERMISSION = 'Custom_Permission_for_Sales_Coordinator';

    @TestVisible private static Boolean coordinatorOverride;   // tests only

    private static Boolean isCoordinator() {
        if (coordinatorOverride != null) return coordinatorOverride;
        return FeatureManagement.checkPermission(COORDINATOR_PERMISSION);
    }

    public class StatusOption {
        @AuraEnabled public String value;
        @AuraEnabled public String label;
    }

    public class StatusForm {
        @AuraEnabled public String mode;
        @AuraEnabled public String message;
        @AuraEnabled public Visit visit;
        @AuraEnabled public String opportunityName;
        @AuraEnabled public String completedStatus;
        @AuraEnabled public String cancelledStatus;
        @AuraEnabled public String rescheduledStatus;
        @AuraEnabled public List<StatusOption> statuses = new List<StatusOption>();
        @AuraEnabled public List<FormField> completionFields = new List<FormField>();
    }

    public class StatusResult {
        @AuraEnabled public String stage;
        @AuraEnabled public String message;
        @AuraEnabled public Id recordId;   // the visit to open: the new visit after a reschedule
    }

    /** What the Update Status window shows for this visit. */
    @AuraEnabled
    public static StatusForm updateStatusForm(Id visitId) {
        try {
            StatusForm f = new StatusForm();
            Site_Visit__c v = statusVisit(visitId, false);
            Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
            Set<String> open = SiteVisitNotificationService.csv(s.Open_Visit_Statuses__c);
            f.completedStatus = s.Completed_Status__c;
            f.cancelledStatus = Label.PSR_Visit_Cancelled_Status;
            f.rescheduledStatus = s.Rescheduled_Status__c;
            if (v == null || !hasEditAccess(v.Id)) {
                f.mode = MODE_CLOSED;
                f.message = Label.SV_Update_Status_No_Access;
                return f;
            }
            f.visit = toVisit(v, open);
            f.opportunityName = v.Opportunity__r?.Name;
            f.completionFields = formFields();
            if (f.visit.outcomePending) {
                f.mode = MODE_OUTCOME;
            } else if (open.contains(v.Status__c)) {
                f.mode = MODE_OPEN;
                f.statuses = statusOptions(allowedStatuses(s));
            } else {
                f.mode = MODE_CLOSED;
                f.message = String.format(Label.SV_Scan_Inactive, new List<Object>{ v.Status__c });
            }
            return f;
        } catch (Exception e) {
            throw auraError(e);
        }
    }

    /**
     * Saves the chosen status of an open visit. values: field API name -> value (only the fields of the
     * chosen status are used). Rescheduled: the visit is cancelled (Customer Postponed) and a new visit
     * is created (same Lead, Opportunity, Project, Owner, Lead Source, Visit Type); its Id is returned.
     */
    @AuraEnabled
    public static StatusResult updateStatus(Id visitId, String status, Map<String, Object> values) {
        Savepoint sp = Database.setSavepoint();
        Map<String, Object> logged = new Map<String, Object>{ 'status' => status, 'values' => values };
        try {
            Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
            Site_Visit__c v = statusVisit(visitId, true);
            if (v == null || !hasEditAccess(v.Id)) {
                return statusRejected(visitId, Label.SV_Update_Status_No_Access, logged);
            }
            if (!SiteVisitNotificationService.csv(s.Open_Visit_Statuses__c).contains(v.Status__c)) {
                return statusRejected(v.Id, String.format(Label.SV_Scan_Inactive, new List<Object>{ v.Status__c }), logged);
            }
            if (String.isBlank(status) || !allowedStatuses(s).contains(status)) {
                return statusRejected(v.Id, Label.SV_Update_Status_Not_Allowed, logged);
            }

            Map<String, Object> given = new Map<String, Object>();
            for (String key : (values == null ? new Map<String, Object>() : values).keySet()) {
                if (values.get(key) != null && String.isNotBlank(String.valueOf(values.get(key)))) {
                    given.put(key.toLowerCase(), values.get(key));
                }
            }

            // Fields of the chosen status (API name -> required)
            Map<String, Boolean> fields = new Map<String, Boolean>();
            if (status == s.Completed_Status__c) {
                fields.put('Completed_Date_Time__c', false);
                for (FormField ff : formFields()) fields.put(ff.name, ff.required);
            } else if (status == s.Rescheduled_Status__c) {
                fields.put('Re_scheduled_Date_Time__c', true);
                fields.put('Reason_for_Rescheduling__c', true);
            } else {
                fields.put('Cancellation_Reason__c', true);
                fields.put('Cancelled_Date__c', false);
                fields.put('Cancelled_Reason__c', false);
            }

            Map<String, Schema.SObjectField> fieldMap = Schema.SObjectType.Site_Visit__c.fields.getMap();
            Site_Visit__c upd = new Site_Visit__c(Id = v.Id);
            List<String> missing = new List<String>();
            for (String name : fields.keySet()) {
                Schema.DescribeFieldResult d = fieldMap.get(name).getDescribe();
                Object value = given.get(name.toLowerCase());
                if (value == null) {
                    if (fields.get(name)) missing.add(d.getLabel());
                    continue;
                }
                upd.put(d.getName(), convert(value, d));
            }
            if (!missing.isEmpty()) {
                return statusRejected(v.Id, String.format(Label.SV_Scan_Outcome_Required,
                    new List<Object>{ String.join(missing, ', ') }), logged);
            }
            // Completed Date & Time (2026-12-11, Basavaraju H S): a completion cannot be dated in the future
            if (status == s.Completed_Status__c && upd.Completed_Date_Time__c != null
                    && upd.Completed_Date_Time__c > System.now()) {
                return statusRejected(v.Id, Label.SV_Completed_Date_Future, logged);
            }
            // Block and Unit Shown (2026-12-10, Basavaraju H S): Completed only; checked, then saved with the status
            if (status == s.Completed_Status__c) {
                String inventoryRefusal = applyInventory(v.Project__c, given, upd);
                if (inventoryRefusal != null) return statusRejected(v.Id, inventoryRefusal, logged);
                // Next Action (2026-12-10, Basavaraju H S): follow-up / re-visit inputs checked before the save
                String actionRefusal = nextActionRefusal(given);
                if (actionRefusal != null) return statusRejected(v.Id, actionRefusal, logged);
            }

            StatusResult r = new StatusResult();
            r.stage = STAGE_SAVED;
            r.recordId = v.Id;
            r.message = Label.SV_Update_Status_Saved;
            if (status == s.Rescheduled_Status__c) {
                Datetime newDate = (Datetime) upd.get('Re_scheduled_Date_Time__c');
                String reason = (String) upd.get('Reason_for_Rescheduling__c');
                Database.update(new Site_Visit__c(Id = v.Id, Status__c = Label.PSR_Visit_Cancelled_Status,
                    Cancellation_Reason__c = Label.SV_Reason_Customer_Postponed, Cancelled_Date__c = Date.today(),
                    Reason_for_Rescheduling__c = reason), true, AccessLevel.USER_MODE);
                Site_Visit__c next = new Site_Visit__c(Lead__c = v.Lead__c, Opportunity__c = v.Opportunity__c,
                    Project__c = v.Project__c, OwnerId = v.OwnerId, Lead_Source__c = v.Lead_Source__c,
                    Visit_Type__c = v.Visit_Type__c, Status__c = s.Rescheduled_Status__c,
                    Scheduled_Date_Time__c = newDate, Re_scheduled_Date_Time__c = newDate,
                    Reason_for_Rescheduling__c = reason, Site_Visit_Remarks__c = reason, Rescheduled_From__c = v.Id);
                Database.insert(next, true, AccessLevel.USER_MODE);
                r.stage = STAGE_RESCHEDULED;
                r.recordId = next.Id;
                r.message = Label.SV_Update_Status_Rescheduled;
                logged.put('newVisitId', next.Id);
            } else {
                upd.Status__c = status;
                if (status == s.Completed_Status__c && upd.Completed_Date_Time__c == null) {
                    upd.Completed_Date_Time__c = System.now();
                }
                if (status == Label.PSR_Visit_Cancelled_Status && upd.Cancelled_Date__c == null) {
                    upd.Cancelled_Date__c = Date.today();
                }
                Database.update(upd, true, AccessLevel.USER_MODE);
                // Next Action (2026-12-10, Basavaraju H S): Completed only; the follow-up / re-visit after the save
                if (status == s.Completed_Status__c) planNextAction(v.Id, given, logged);
            }
            logged.put('visitName', v.Name);
            log('updateStatus', v.Id, LOG_SUCCESS, v.Name + ': ' + status + '.', logged);
            return r;
        } catch (Exception e) {
            Database.rollback(sp);
            ScanResult failure = failed('updateStatus', visitId, e, logged);
            StatusResult r = new StatusResult();
            r.stage = STAGE_ERROR;
            r.message = failure.message;
            return r;
        }
    }

    /** The visit with the fields the Update Status window needs (record access: USER_MODE). */
    private static Site_Visit__c statusVisit(Id visitId, Boolean lock) {
        if (visitId == null) return null;
        String soql = 'SELECT Id, Name, OwnerId, Owner.Name, Customer_Name__c, Phone__c, Email__c, Status__c,'
            + ' Visit_Type__c, Project__c, Project__r.Name, Opportunity__c, Opportunity__r.Name, Lead__c,'
            + ' Lead_Source__c, Scheduled_Date_Time__c, Completed_Date_Time__c, Completed_By_Scan__c,'
            + ' Scanned_At__c, Visit_Rating__c, Check_Out_Due__c FROM Site_Visit__c WHERE Id = :visitId LIMIT 1'
            + (lock ? ' FOR UPDATE' : '');
        List<Site_Visit__c> found = Database.queryWithBinds(soql, new Map<String, Object>{ 'visitId' => visitId },
            AccessLevel.USER_MODE);
        return found.isEmpty() ? null : found[0];
    }

    private static Boolean hasEditAccess(Id recordId) {
        List<UserRecordAccess> acc = [SELECT RecordId, HasEditAccess FROM UserRecordAccess
                                      WHERE UserId = :UserInfo.getUserId() AND RecordId = :recordId LIMIT 1];
        return !acc.isEmpty() && acc[0].HasEditAccess;
    }

    /** Statuses the running user may choose (values from Site Visit Setting / Custom Label). */
    private static List<String> allowedStatuses(Site_Visit_Setting__mdt s) {
        List<String> out = new List<String>();
        if (!isCoordinator()) out.add(s.Completed_Status__c);
        out.add(Label.PSR_Visit_Cancelled_Status);
        out.add(s.Rescheduled_Status__c);
        return out;
    }

    /** Value + label of the Status picklist (labels from the org). */
    private static List<StatusOption> statusOptions(List<String> values) {
        Map<String, String> labels = new Map<String, String>();
        for (Schema.PicklistEntry e : Site_Visit__c.Status__c.getDescribe().getPicklistValues()) {
            if (e.isActive()) labels.put(e.getValue(), e.getLabel());
        }
        List<StatusOption> out = new List<StatusOption>();
        for (String value : values) {
            if (!labels.containsKey(value)) continue;
            StatusOption o = new StatusOption();
            o.value = value;
            o.label = labels.get(value);
            out.add(o);
        }
        return out;
    }

    private static StatusResult statusRejected(Id visitId, String message, Map<String, Object> logged) {
        log('updateStatus', visitId, LOG_REJECTED, message, logged);
        StatusResult r = new StatusResult();
        r.stage = STAGE_REJECTED;
        r.message = message;
        return r;
    }

    // ================================================================ Block and Unit Shown
    /*
     * Block and Unit Shown on visit completion
     * ---------------------------------------------------------------------------------
     * @author  Basavaraju H S
     * @since   2026-12-10
     *
     * The Sales Manager records the Block and the Unit shown to the customer when the visit is completed:
     * in the Update Status window (Completed, or the outcome after a QR scan) and in the Site Visit Scanner
     * outcome drawer. Both screens fill their two dropdowns from visitInventory / visitUnits, and both saves
     * (updateStatus for Completed, saveOutcome) check the choice with applyInventory before writing it.
     *
     *   Block       only for apartment projects: the Project's Property Type equals the Property Type of
     *               the Unit Price Setting "Apartment" (the same rule as Create Quote). Villas and plots sit
     *               under one placeholder block, so their Unit is chosen directly from the Project and the
     *               Block is taken from the Unit.
     *   Unit Shown  every unit of the Project (and Block), whatever its booking status. Mandatory when the
     *               Project has units; a visit without a Project, or a Project without units, is not blocked.
     *   Guard       the Unit must belong to the visit's Project and, for apartments, to the chosen Block.
     *               Anything else is refused and logged like every other refusal of this class.
     *
     * Access: the lists the user sees, and the Unit check, are read in USER_MODE (object, field and record
     * access apply). The Property Type and the "Project has units" count are configuration facts and are read
     * in SYSTEM_MODE, so a missing field permission cannot switch the rule off.
     */

    @TestVisible private static final String BLOCK_FIELD = 'Block__c';
    @TestVisible private static final String UNIT_SHOWN_FIELD = 'Unit_Shown__c';
    /** Unit Price Setting (DeveloperName) whose Property Type marks the projects that need a Block. */
    private static final String BLOCK_PROPERTY_SETTING = 'Apartment';
    /** Most blocks / units offered in one dropdown (one Project or one Block). */
    private static final Integer INVENTORY_LIMIT = 2000;

    /** What the Block / Unit Shown dropdowns show for a visit. Options use the label / value pair of StatusOption. */
    public class InventoryForm {
        @AuraEnabled public Id projectId;
        @AuraEnabled public String projectName;
        @AuraEnabled public String propertyType;
        @AuraEnabled public Boolean needsBlock = false;      // apartments: choose the Block first
        @AuraEnabled public Boolean unitRequired = false;    // the Project has units: Unit Shown is mandatory
        @AuraEnabled public String blockLabel;               // field labels from the org
        @AuraEnabled public String unitLabel;
        @AuraEnabled public List<StatusOption> blocks = new List<StatusOption>();
        @AuraEnabled public List<StatusOption> units = new List<StatusOption>();
        @AuraEnabled public Id blockId;                      // saved (or only) Block
        @AuraEnabled public Id unitId;                       // saved Unit Shown
        @AuraEnabled public String message;                  // no Project / no blocks / no units
    }

    /**
     * @description Block and Unit Shown dropdowns of a visit, with the values already saved on it.
     * @param visitId the Site Visit
     * @return the dropdown content
     */
    @AuraEnabled
    public static InventoryForm visitInventory(Id visitId) {
        try {
            Site_Visit__c v = statusVisit(visitId, false);
            if (v == null) throw new ScannerException(Label.SV_Update_Status_No_Access);
            InventoryForm f = new InventoryForm();
            f.blockLabel = Schema.SObjectType.Site_Visit__c.fields.Block__c.getLabel();
            f.unitLabel = Schema.SObjectType.Site_Visit__c.fields.Unit_Shown__c.getLabel();
            f.projectId = v.Project__c;
            f.projectName = v.Project__r?.Name;
            if (v.Project__c == null) {
                f.message = Label.SV_Inventory_No_Project;
                return f;
            }
            f.propertyType = projectType(v.Project__c);
            f.needsBlock = needsBlock(f.propertyType);
            f.unitRequired = projectHasUnits(v.Project__c);
            if (!f.unitRequired) {
                f.message = Label.SV_Inventory_No_Units;
                return f;
            }
            Site_Visit__c saved = [SELECT Block__c, Unit_Shown__c FROM Site_Visit__c WHERE Id = :v.Id WITH USER_MODE LIMIT 1];
            if (f.needsBlock) {
                f.blocks = blockOptions(v.Project__c);
                if (f.blocks.isEmpty()) {
                    f.message = Label.SV_Inventory_No_Blocks;
                    return f;
                }
                if (hasOption(f.blocks, saved.Block__c)) {
                    f.blockId = saved.Block__c;
                } else if (f.blocks.size() == 1) {
                    f.blockId = Id.valueOf(f.blocks[0].value);   // one block only: chosen for the user
                }
                if (f.blockId != null) f.units = unitOptions(v.Project__c, f.blockId);
            } else {
                f.units = unitOptions(v.Project__c, null);
            }
            if (hasOption(f.units, saved.Unit_Shown__c)) f.unitId = saved.Unit_Shown__c;
            return f;
        } catch (Exception e) {
            throw auraError(e);
        }
    }

    /**
     * @description Units of the visit's Project, limited to one Block (apartments). Called when the Block changes.
     * @param visitId the Site Visit
     * @param blockId the chosen Block (null: every unit of the Project)
     * @return unit options, naturally sorted (2 before 10)
     */
    @AuraEnabled
    public static List<StatusOption> visitUnits(Id visitId, Id blockId) {
        try {
            Site_Visit__c v = statusVisit(visitId, false);
            if (v == null) throw new ScannerException(Label.SV_Update_Status_No_Access);
            if (v.Project__c == null) return new List<StatusOption>();
            if (blockId != null && [SELECT COUNT() FROM Block__c WHERE Id = :blockId AND Project__c = :v.Project__c WITH USER_MODE] == 0) {
                throw new ScannerException(Label.SV_Inventory_Invalid_Unit);
            }
            return unitOptions(v.Project__c, blockId);
        } catch (Exception e) {
            throw auraError(e);
        }
    }

    /**
     * @description Checks the Block / Unit Shown given with a completion and adds them to the same update.
     *              Villas / plots: the Block is taken from the Unit. Nothing is written here.
     * @param projectId the visit's Project
     * @param given     form values (field API name in lower case -> value)
     * @param upd       the visit update being built by the caller
     * @return the refusal message, or null when the values are valid (or not needed)
     */
    @TestVisible
    private static String applyInventory(Id projectId, Map<String, Object> given, Site_Visit__c upd) {
        Id blockId = toId(given.get(BLOCK_FIELD.toLowerCase()));
        Id unitId = toId(given.get(UNIT_SHOWN_FIELD.toLowerCase()));
        if (projectId == null) {
            return blockId == null && unitId == null ? null : Label.SV_Inventory_Invalid_Unit;
        }
        if (unitId == null) {
            if (projectHasUnits(projectId)) return Label.SV_Inventory_Unit_Required;
            return blockId == null ? null : Label.SV_Inventory_Invalid_Unit;
        }
        List<Unit__c> units = [SELECT Id, Project_Lookup__c, Floor__r.Block__c FROM Unit__c
                               WHERE Id = :unitId WITH USER_MODE LIMIT 1];
        if (units.isEmpty() || units[0].Project_Lookup__c != projectId) return Label.SV_Inventory_Invalid_Unit;
        Id unitBlock = units[0].Floor__r?.Block__c;
        Boolean blockMissing = needsBlock(projectType(projectId)) && blockId == null;
        if (blockMissing || (blockId != null && blockId != unitBlock)) return Label.SV_Inventory_Invalid_Unit;
        requireUpdateable(BLOCK_FIELD);
        requireUpdateable(UNIT_SHOWN_FIELD);
        upd.put(BLOCK_FIELD, unitBlock);
        upd.put(UNIT_SHOWN_FIELD, unitId);
        return null;
    }

    /** Property Type of a Project; when blank, the Project Type of its units (as Create Quote reads it). */
    private static String projectType(Id projectId) {
        for (Project__c p : [SELECT Property_Type__c FROM Project__c WHERE Id = :projectId WITH SYSTEM_MODE LIMIT 1]) {
            if (String.isNotBlank(p.Property_Type__c)) return p.Property_Type__c;
        }
        for (Unit__c u : [SELECT Project_Type__c FROM Unit__c
                          WHERE Project_Lookup__c = :projectId AND Project_Type__c != null WITH SYSTEM_MODE LIMIT 1]) {
            return u.Project_Type__c;
        }
        return null;
    }

    /** True for apartment projects: the Block is chosen before the Unit. */
    private static Boolean needsBlock(String propertyType) {
        Unit_Price_Setting__mdt setting = Unit_Price_Setting__mdt.getInstance(BLOCK_PROPERTY_SETTING);
        return setting != null && String.isNotBlank(propertyType) && propertyType.equalsIgnoreCase(setting.Property_Type__c);
    }

    /** True when the Project has at least one unit (Unit Shown is then mandatory). */
    private static Boolean projectHasUnits(Id projectId) {
        return projectId != null && [SELECT COUNT() FROM Unit__c WHERE Project_Lookup__c = :projectId WITH SYSTEM_MODE LIMIT 1] > 0;
    }

    /** Blocks of a Project, by name. */
    private static List<StatusOption> blockOptions(Id projectId) {
        List<StatusOption> out = new List<StatusOption>();
        for (Block__c b : [SELECT Id, Name FROM Block__c WHERE Project__c = :projectId
                           WITH USER_MODE ORDER BY Name LIMIT :INVENTORY_LIMIT]) {
            out.add(inventoryOption(b.Id, b.Name));
        }
        return out;
    }

    /** Units of a Project (and Block), every booking status; label "Unit · Floor (Status)". */
    private static List<StatusOption> unitOptions(Id projectId, Id blockId) {
        List<Unit__c> found = blockId == null
            ? [SELECT Id, Name, toLabel(Booking_Status__c), Floor__r.Name FROM Unit__c
               WHERE Project_Lookup__c = :projectId WITH USER_MODE LIMIT :INVENTORY_LIMIT]
            : [SELECT Id, Name, toLabel(Booking_Status__c), Floor__r.Name FROM Unit__c
               WHERE Project_Lookup__c = :projectId AND Floor__r.Block__c = :blockId WITH USER_MODE LIMIT :INVENTORY_LIMIT];
        List<InventoryUnit> rows = new List<InventoryUnit>();
        for (Unit__c u : found) rows.add(new InventoryUnit(u, blockId != null));
        rows.sort();
        List<StatusOption> out = new List<StatusOption>();
        for (InventoryUnit r : rows) out.add(r.option);
        return out;
    }

    /** Sorts unit numbers naturally (2 before 10); shows the floor only when a Block was chosen (apartments). */
    private class InventoryUnit implements Comparable {
        StatusOption option;
        String key;
        InventoryUnit(Unit__c u, Boolean showFloor) {
            String label = u.Name;
            if (showFloor && u.Floor__r != null && String.isNotBlank(u.Floor__r.Name) && u.Floor__r.Name != u.Name) {
                label += ' · ' + u.Floor__r.Name;
            }
            if (String.isNotBlank(u.Booking_Status__c)) label += ' (' + u.Booking_Status__c + ')';
            option = inventoryOption(u.Id, label);
            String digits = u.Name.replaceAll('[^0-9]', '');
            key = (digits.length() > 0 && digits.length() <= 9 ? digits.leftPad(9, '0') : '999999999') + '|' + u.Name;
        }
        public Integer compareTo(Object other) {
            return key.compareTo(((InventoryUnit) other).key);
        }
    }

    private static StatusOption inventoryOption(Id value, String label) {
        StatusOption o = new StatusOption();
        o.value = value;
        o.label = label;
        return o;
    }

    private static Boolean hasOption(List<StatusOption> options, Id value) {
        if (value == null) return false;
        for (StatusOption o : options) {
            if (o.value == String.valueOf(value)) return true;
        }
        return false;
    }

    /** Form value -> Id (blank = null); a value that is not an Id is refused. */
    private static Id toId(Object value) {
        if (value == null || String.isBlank(String.valueOf(value))) return null;
        try {
            return Id.valueOf(String.valueOf(value).trim());
        } catch (StringException e) {
            throw new ScannerException(Label.SV_Inventory_Invalid_Unit);
        }
    }

    /** The running user must be able to edit the field (same check as the outcome fields). */
    private static void requireUpdateable(String fieldName) {
        Schema.DescribeFieldResult d = Schema.SObjectType.Site_Visit__c.fields.getMap().get(fieldName).getDescribe();
        if (!d.isUpdateable()) throw new ScannerException(d.getLabel());
    }

    // ================================================================ Next Action: Follow-Up / Re-visit
    /*
     * Next Action on visit completion
     * ---------------------------------------------------------------------------------
     * @author  Basavaraju H S
     * @since   2026-12-10
     *
     * When the visit is completed (Update Status: Completed, or the outcome after a QR scan; Site Visit
     * Scanner outcome drawer) the chosen Next Action plans the next step, the same way the Call / Update
     * popup (leadCallCustomer / LeadCallOutcomeService) does after a call:
     *   Follow-up Call  optional Next Follow-Up date and time (+ subject): a Follow-Up for the visit owner,
     *                   linked to the visit, its Lead, Opportunity and Project. A Planned follow-up the
     *                   visit already has is moved to the new date instead of adding a second one.
     *   Re-visit        required Site Visit date and time: a new site visit for the same Lead, Opportunity
     *                   and Project. The Site Visit trigger fills Status, Visit Type (Revisit), Visit Source
     *                   and Owner, and keeps the one-open-visit rule (SiteVisitDefaultService.oneOpenVisit).
     * The Next Action values are the Custom Labels SV_Next_Action_Follow_Up / SV_Next_Action_Revisit (the
     * Next_Action__c picklist API names). The screens send the extra keys below in the same values map;
     * nextActionRefusal checks them before the visit is saved and planNextAction creates the records after
     * it, inside the caller's savepoint, so a failure also rolls the completion back.
     * Owner: FollowUpService.beforeInsert always gives a new follow-up the Lead owner, so the visit owner is
     * set by an update right after the insert (system mode: the record then belongs to the Lead owner).
     */
    @TestVisible private static final String NEXT_FOLLOW_UP_KEY = 'nextFollowUp';
    @TestVisible private static final String FOLLOW_UP_SUBJECT_KEY = 'followUpSubject';
    @TestVisible private static final String SITE_VISIT_AT_KEY = 'siteVisitAt';
    private static final Integer SUBJECT_LIMIT = 255;
    // 2026-12-11 Basavaraju H S: project chosen in the card (any project the user can see; blank = the visit's)
    @TestVisible private static final String FOLLOW_UP_PROJECT_KEY = 'followUpProject';
    @TestVisible private static final String VISIT_PROJECT_KEY = 'visitProject';

    /** The Next Action inputs are refused with this message, or null when they can be saved. */
    @TestVisible
    private static String nextActionRefusal(Map<String, Object> given) {
        String nextAction = (String) given.get('next_action__c');
        if (nextAction == Label.SV_Next_Action_Follow_Up) {
            Object raw = given.get(NEXT_FOLLOW_UP_KEY.toLowerCase());
            if (raw == null) return null;                               // the follow-up is optional
            Datetime at = toDatetime(raw);
            if (at == null) return Label.Call_Outcome_Follow_Up_Required;
            if (at < System.now()) return Label.Call_Outcome_Follow_Up_Past;
            // 2026-12-11 Basavaraju H S: a chosen project must be one the user can see
            if (projectRefused(given.get(FOLLOW_UP_PROJECT_KEY.toLowerCase()))) return Label.SV_Next_Action_Project_Required;
        } else if (nextAction == Label.SV_Next_Action_Revisit) {
            Datetime at = toDatetime(given.get(SITE_VISIT_AT_KEY.toLowerCase()));
            if (at == null) return Label.Call_Outcome_Site_Visit_Required;
            if (at < System.now()) return Label.Call_Outcome_Site_Visit_Past;
            // 2026-12-11 Basavaraju H S: a chosen project must be one the user can see
            if (projectRefused(given.get(VISIT_PROJECT_KEY.toLowerCase()))) return Label.SV_Next_Action_Project_Required;
        }
        return null;
    }

    /** After the visit is saved: the follow-up / re-visit of the chosen Next Action (Ids added to the log). */
    private static void planNextAction(Id visitId, Map<String, Object> given, Map<String, Object> logged) {
        String nextAction = (String) given.get('next_action__c');
        Datetime followUpAt = toDatetime(given.get(NEXT_FOLLOW_UP_KEY.toLowerCase()));
        Boolean followUp = nextAction == Label.SV_Next_Action_Follow_Up && followUpAt != null;
        Boolean revisit = nextAction == Label.SV_Next_Action_Revisit;
        if (!followUp && !revisit) return;

        Site_Visit__c v = [SELECT Id, Name, OwnerId, Lead__c, Opportunity__c, Project__c
                           FROM Site_Visit__c WHERE Id = :visitId WITH SYSTEM_MODE LIMIT 1];
        if (followUp) {
            Object subject = given.get(FOLLOW_UP_SUBJECT_KEY.toLowerCase());
            // 2026-12-11 Basavaraju H S: the chosen project (blank = the visit's project)
            Id followUpProject = chosenProject(given.get(FOLLOW_UP_PROJECT_KEY.toLowerCase()), v.Project__c);
            logged.put('followUpId', planFollowUp(v, followUpAt, subject == null ? null : String.valueOf(subject), followUpProject));
        }
        if (revisit) {
            // 2026-12-11 Basavaraju H S: the chosen project (blank = the visit's project). One Opportunity per Lead
            // (LeadOpportunityService.dealKey), so the Lead's Opportunity is kept whatever the project.
            Site_Visit__c next = new Site_Visit__c(Lead__c = v.Lead__c, Opportunity__c = v.Opportunity__c,
                Project__c = chosenProject(given.get(VISIT_PROJECT_KEY.toLowerCase()), v.Project__c),
                Scheduled_Date_Time__c = toDatetime(given.get(SITE_VISIT_AT_KEY.toLowerCase())));
            Database.insert(next, true, AccessLevel.USER_MODE);
            logged.put('revisitId', next.Id);
        }
    }

    /** Follow-Up of the visit for the visit owner: the visit's Planned follow-up is moved, else one is created. */
    // 2026-12-11 Basavaraju H S: projectId = the project chosen in the card (blank there = the visit's project)
    private static Id planFollowUp(Site_Visit__c v, Datetime at, String subject, Id projectId) {
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        String typed = String.isBlank(subject) ? null : subject.trim().abbreviate(SUBJECT_LIMIT);
        List<User> owners = [SELECT Id FROM User WHERE Id = :v.OwnerId AND IsActive = true WITH SYSTEM_MODE LIMIT 1];
        Id ownerId = owners.isEmpty() ? null : owners[0].Id;

        List<Follow_Up__c> open = [SELECT Id, OwnerId FROM Follow_Up__c
                                   WHERE Site_Visit__c = :v.Id AND Status__c = :s.Follow_Up_Status__c
                                   WITH SYSTEM_MODE ORDER BY CreatedDate DESC LIMIT 1];
        if (!open.isEmpty()) {
            Follow_Up__c moved = new Follow_Up__c(Id = open[0].Id, Scheduled_Date__c = at);
            if (typed != null) moved.Subject__c = typed;
            if (ownerId != null) moved.OwnerId = ownerId;
            moved.Project__c = projectId;                               // 2026-12-11 Basavaraju H S: chosen project
            Database.update(moved, true, AccessLevel.SYSTEM_MODE);
            return moved.Id;
        }

        // 2026-12-11 Basavaraju H S: chosen project; the Lead's Opportunity is kept (one per Lead, LeadOpportunityService.dealKey)
        Follow_Up__c f = new Follow_Up__c(Site_Visit__c = v.Id, Lead__c = v.Lead__c, Opportunity__c = v.Opportunity__c,
            Project__c = projectId, Scheduled_Date__c = at,
            Subject__c = typed != null ? typed
                : String.format(Label.SV_Follow_Up_Subject, new List<Object>{ v.Name }).abbreviate(SUBJECT_LIMIT),
            Remarks__c = String.format(Label.SV_Next_Action_Follow_Up_Remarks, new List<Object>{ v.Name }));
        if (String.isNotBlank(s.Follow_Up_Type__c)) f.Follow_Up_Type__c = s.Follow_Up_Type__c;
        if (String.isNotBlank(s.Follow_Up_Status__c)) f.Status__c = s.Follow_Up_Status__c;
        Database.insert(f, true, AccessLevel.USER_MODE);

        Follow_Up__c saved = [SELECT OwnerId FROM Follow_Up__c WHERE Id = :f.Id WITH SYSTEM_MODE LIMIT 1];
        if (ownerId != null && saved.OwnerId != ownerId) {
            Database.update(new Follow_Up__c(Id = f.Id, OwnerId = ownerId), true, AccessLevel.SYSTEM_MODE);
        }
        return f.Id;
    }

    /*
     * Project chosen in a Next Action card
     * @author Basavaraju H S
     * @since  2026-12-11
     * chosenProject:  blank -> fallback (the visit's project); the Id of a project the user can see -> that
     *                 Id; anything else -> null.
     * projectRefused: a value was given but is not a project the user can see.
     */
    @TestVisible
    private static Id chosenProject(Object value, Id fallback) {
        if (value == null || String.isBlank(String.valueOf(value))) return fallback;
        Id projectId;
        try {
            projectId = Id.valueOf(String.valueOf(value).trim());
        } catch (Exception e) {
            return null;
        }
        if (projectId.getSobjectType() != Project__c.SObjectType) return null;
        List<Project__c> found = [SELECT Id FROM Project__c WHERE Id = :projectId WITH USER_MODE LIMIT 1];
        return found.isEmpty() ? null : found[0].Id;
    }

    @TestVisible
    private static Boolean projectRefused(Object value) {
        return value != null && String.isNotBlank(String.valueOf(value)) && chosenProject(value, null) == null;
    }

    /** Form value (ISO date-time) -> Datetime; blank or not a date-time = null. */
    private static Datetime toDatetime(Object value) {
        if (value == null || String.isBlank(String.valueOf(value))) return null;
        try {
            return (Datetime) JSON.deserialize('"' + String.valueOf(value).trim() + '"', Datetime.class);
        } catch (Exception e) {
            return null;
        }
    }

    // ================================================================ QR card (record page)
    /** QR pass of a visit for the Site Visit QR Code card; the user must be able to open the record. */
    @AuraEnabled
    public static QrPass qrPass(Id recordId) {
        try {
            return passFor(readableVisit(recordId));
        } catch (Exception e) {
            throw auraError(e);
        }
    }

    /** "Send QR Code": emails the QR pass to the customer (visit Email) again. */
    @AuraEnabled
    public static QrPass sendQrPass(Id recordId) {
        try {
            Site_Visit__c v = readableVisit(recordId);
            QrPass p = passFor(v);
            if (p.state != 'ACTIVE') throw new ScannerException(p.message);
            String customer = SiteVisitNotificationService.customerEmail(v);
            if (String.isBlank(customer)) throw new ScannerException(Label.SV_QR_No_Email);
            if (!SiteVisitNotificationService.sendQrPass(v.Id, v.Lead__c, customer)) {
                throw new ScannerException(Label.SV_QR_Send_Failed);
            }
            p.message = String.format(Label.SV_QR_Sent, new List<Object>{ p.maskedEmail });
            return p;
        } catch (Exception e) {
            throw auraError(e);
        }
    }

    /**
     * "Generate QR Code" (record card, QR still pending): new code + image on this visit. Needs edit
     * access; only for an open visit without a QR image (an existing QR is returned unchanged). No email.
     */
    @AuraEnabled
    public static QrPass generateQrPass(Id recordId) {
        try {
            List<UserRecordAccess> acc = recordId == null ? new List<UserRecordAccess>() : [SELECT RecordId, HasEditAccess
                FROM UserRecordAccess WHERE UserId = :UserInfo.getUserId() AND RecordId = :recordId LIMIT 1];
            if (acc.isEmpty() || !acc[0].HasEditAccess) throw new ScannerException(Label.SV_QR_No_Edit_Access);
            // lock: two clicks / two users make one QR
            Site_Visit__c v = [SELECT Id, Status__c, Email__c, Lead__c, Lead__r.Email, Lead__r.Primary_Email_Id__c,
                                      QR_Code_Image_URL__c, Customer_Checked_Out__c
                               FROM Site_Visit__c WHERE Id = :recordId LIMIT 1 FOR UPDATE];
            QrPass p = passFor(v);
            if (p.state == 'EXPIRED' || p.state == 'INACTIVE') throw new ScannerException(p.message);
            if (p.state != 'ACTIVE') {   // an existing QR (second click / another user) is kept as it is
                QrCodeService.regenerate(new Set<Id>{ v.Id });
                p = passFor(readableVisit(recordId));
                if (p.state != 'ACTIVE') throw new ScannerException(Label.SV_QR_Generate_Failed);
            }
            p.message = Label.SV_QR_Generated;
            return p;
        } catch (Exception e) {
            throw auraError(e);
        }
    }

    private static Site_Visit__c readableVisit(Id recordId) {
        List<UserRecordAccess> acc = recordId == null ? new List<UserRecordAccess>() : [SELECT RecordId, HasReadAccess
            FROM UserRecordAccess WHERE UserId = :UserInfo.getUserId() AND RecordId = :recordId LIMIT 1];
        if (acc.isEmpty() || !acc[0].HasReadAccess) throw new ScannerException(Label.SV_Scan_Invalid);
        return [SELECT Id, Status__c, Email__c, Lead__c, Lead__r.Email, Lead__r.Primary_Email_Id__c,
                       QR_Code_Image_URL__c, Customer_Checked_Out__c
                FROM Site_Visit__c WHERE Id = :recordId];
    }

    private static QrPass passFor(Site_Visit__c v) {
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        Set<String> open = SiteVisitNotificationService.csv(s.Open_Visit_Statuses__c);
        QrPass p = new QrPass();
        p.status = v.Status__c;
        p.maskedEmail = mask(SiteVisitNotificationService.customerEmail(v));
        if (v.Customer_Checked_Out__c != null || v.Status__c == s.Completed_Status__c) {
            p.state = 'EXPIRED'; p.message = Label.SV_Scan_Expired;
        } else if (!open.contains(v.Status__c)) {
            p.state = 'INACTIVE'; p.message = String.format(Label.SV_Scan_Inactive, new List<Object>{ v.Status__c });
        } else if (String.isBlank(v.QR_Code_Image_URL__c)) {
            p.state = 'PENDING'; p.message = Label.SV_QR_Pending;
        } else {
            p.state = 'ACTIVE'; p.imageUrl = v.QR_Code_Image_URL__c;
        }
        return p;
    }

    /** ba****@gmail.com */
    @TestVisible
    private static String mask(String email) {
        if (String.isBlank(email) || !email.contains('@')) return email;
        String local = email.substringBefore('@');
        String keep = local.left(Math.min(2, local.length()));
        return keep + '*'.repeat(Math.max(local.length() - keep.length(), 3)) + '@' + email.substringAfter('@');
    }

    // ================================================================ Shared
    /** Writes scanner-owned fields (completion by scan, QR fields). */
    public static void systemUpdate(List<Site_Visit__c> visits) {
        if (visits == null || visits.isEmpty()) return;
        Boolean before = scannerUpdate;
        scannerUpdate = true;
        try {
            Database.update(visits, true, AccessLevel.SYSTEM_MODE);
        } finally {
            scannerUpdate = before;
        }
    }

    /** API names of the completion form (field set Scanner_Completion). */
    public static List<String> completionFields() {
        List<String> names = new List<String>();
        Schema.FieldSet fs = Schema.SObjectType.Site_Visit__c.fieldSets.getMap().get(FIELD_SET);
        if (fs != null) for (Schema.FieldSetMember m : fs.getFields()) names.add(m.getFieldPath());
        return names;
    }

    /** Completion form fields with their required flag (field set Scanner_Completion). */
    public static List<FormField> formFields() {
        List<FormField> out = new List<FormField>();
        Schema.FieldSet fs = Schema.SObjectType.Site_Visit__c.fieldSets.getMap().get(FIELD_SET);
        if (fs == null) return out;
        for (Schema.FieldSetMember m : fs.getFields()) {
            FormField f = new FormField();
            f.name = m.getFieldPath();
            f.required = m.getRequired() || m.getDBRequired();
            out.add(f);
        }
        return out;
    }

    private static List<String> listFields() {
        return new List<String>{ 'Id', 'Name', 'Customer_Name__c', 'Phone__c', 'Email__c', 'Owner.Name', 'Status__c',
            'Visit_Type__c', 'Project__r.Name', 'Scheduled_Date_Time__c', 'Completed_Date_Time__c',
            'Completed_By_Scan__c', 'Scanned_At__c', 'Visit_Rating__c', 'Check_Out_Due__c' };
    }

    /** Custom Permission (assigned by profile / permission set): see and scan every visit, not only own ones. */
    public static final String ALL_VISITS_PERMISSION = 'Site_Visit_Scanner_All_Visits';

    @TestVisible private static Boolean allVisitsOverride;   // tests only

    private static Boolean canSeeAllVisits() {
        if (allVisitsOverride != null) return allVisitsOverride;
        return FeatureManagement.checkPermission(ALL_VISITS_PERMISSION);
    }

    /** Custom Permission of a GRE (GRE Reception Console): acts only on visits of projects where Project__c.GRE__c = the user. */
    public static final String GRE_PERMISSION = 'GRE_Reception';

    @TestVisible private static Boolean greOverride;   // tests only

    public static Boolean isGre() {
        if (greOverride != null) return greOverride;
        return FeatureManagement.checkPermission(GRE_PERMISSION);
    }

    private static Set<Id> greProjects;

    /** Projects whose GRE is the running user. */
    public static Set<Id> greProjectIds() {
        if (greProjects == null) {
            greProjects = new Map<Id, Project__c>([SELECT Id FROM Project__c WHERE GRE__c = :UserInfo.getUserId()]).keySet();
        }
        return greProjects;
    }

    /**
     * Owner of the visit (or a user with the all-visits permission) with edit access - checked on every scan and submit.
     * A GRE: only visits of the GRE's projects (D-15); the project mapping is the authority, edit access is not
     * required because the visit is written in system mode.
     */
    private static Boolean canAct(Site_Visit__c v) {
        Id me = UserInfo.getUserId();
        if (v.OwnerId != me && isGre()) {
            return v.Project__c != null && greProjectIds().contains(v.Project__c);
        }
        if (v.OwnerId != me && !canSeeAllVisits()) return false;
        List<UserRecordAccess> acc = [SELECT RecordId, HasEditAccess FROM UserRecordAccess
                                      WHERE UserId = :me AND RecordId = :v.Id LIMIT 1];
        return !acc.isEmpty() && acc[0].HasEditAccess;
    }

    /** Refused request: the message is returned and logged (REJECTED). */
    private static ScanResult rejected(String action, Id visitId, String message, String scanId) {
        ScanResult r = new ScanResult();
        r.stage = STAGE_REJECTED;
        r.message = message;
        log(action, visitId, LOG_REJECTED, message, new Map<String, Object>{ 'scanId' => scanId });
        return r;
    }

    /** Unexpected failure (validation rule, DML, ...): the change is already rolled back; logged (ERROR). */
    private static ScanResult failed(String action, Id visitId, Exception e, Map<String, Object> extra) {
        String msg = e instanceof DmlException ? ((DmlException) e).getDmlMessage(0) : e.getMessage();
        Map<String, Object> d = extra == null ? new Map<String, Object>() : extra.clone();
        d.put('exceptionType', e.getTypeName());
        d.put('stackTrace', e.getStackTraceString());
        log(action, visitId, LOG_ERROR, msg, d);
        ScanResult r = new ScanResult();
        r.stage = STAGE_ERROR;
        r.message = String.format(Label.SV_Scan_Error, new List<Object>{ msg });
        return r;
    }

    private static Map<String, Object> details(Site_Visit__c v, String scanId, String stage) {
        return new Map<String, Object>{ 'visitName' => v.Name, 'status' => v.Status__c, 'stage' => stage,
            'scanId' => scanId, 'owner' => v.Owner?.Name };
    }

    /**
     * One Integration_Log__c per scanner action (Apex Class = SiteVisitCheckInService.<action>,
     * Status Code = SUCCESS / REJECTED / ERROR). Never breaks the action itself.
     */
    @TestVisible
    private static void log(String action, Id visitId, String statusCode, String message, Map<String, Object> details) {
        try {
            Map<String, Object> d = details == null ? new Map<String, Object>() : details.clone();
            d.put('action', action);
            d.put('visitId', visitId);
            d.put('userId', UserInfo.getUserId());
            d.put('userName', UserInfo.getName());
            d.put('time', System.now());
            Database.insert(new Integration_Log__c(
                Apex_Class__c = ('SiteVisitCheckInService.' + action).left(255),
                Status_Code__c = statusCode,
                Error_Message__c = message == null ? null : message.abbreviate(32000),
                JSON__c = JSON.serializePretty(d, true).abbreviate(32000)), false, AccessLevel.SYSTEM_MODE);
        } catch (Exception ignore) {
            System.debug(LoggingLevel.ERROR, 'Scanner log failed: ' + ignore.getMessage() + ' / ' + message);
        }
    }

    /** Site Visit Setting minutes after the scan before a missing outcome is overdue (0 = off). */
    private static Integer checkOutAlertMinutes(Site_Visit_Setting__mdt s) {
        return s.Check_Out_Alert_Minutes__c == null || s.Check_Out_Alert_Minutes__c < 0 ? 0 : s.Check_Out_Alert_Minutes__c.intValue();
    }

    private static Visit toVisit(Site_Visit__c v, Set<String> open) {
        Visit x = new Visit();
        x.id = v.Id;
        x.name = v.Name;
        x.customer = v.Customer_Name__c;
        x.phone = v.Phone__c;
        x.email = v.Email__c;
        x.ownerName = v.Owner?.Name;
        x.status = v.Status__c;
        x.visitType = v.Visit_Type__c;
        x.project = v.Project__r == null ? null : v.Project__r.Name;
        // 2026-12-11 Basavaraju H S: Project Id for the Next Action Project picker (Project__r carries its Id
        // where only Project__r.Name was queried)
        x.projectId = v.isSet('Project__c') ? v.Project__c : (v.Project__r == null ? null : v.Project__r.Id);
        x.scheduled = v.Scheduled_Date_Time__c;
        x.byScan = v.Completed_By_Scan__c == true;
        x.completedAt = v.Scanned_At__c != null ? v.Scanned_At__c : v.Completed_Date_Time__c;
        x.outcomeDue = v.Check_Out_Due__c;
        x.outcomeRecorded = v.Visit_Rating__c != null;
        x.outcomePending = x.byScan && v.Visit_Rating__c == null;
        x.closed = !open.contains(v.Status__c);
        return x;
    }

    private static Object convert(Object value, Schema.DescribeFieldResult d) {
        if (value == null || (value instanceof String && String.isBlank((String) value))) return null;
        Schema.DisplayType t = d.getType();
        if (t == Schema.DisplayType.DATE) return Date.valueOf(String.valueOf(value));
        if (t == Schema.DisplayType.DATETIME) return (Datetime) JSON.deserialize('"' + String.valueOf(value) + '"', Datetime.class);
        if (t == Schema.DisplayType.BOOLEAN) return Boolean.valueOf(value);
        if (t == Schema.DisplayType.DOUBLE || t == Schema.DisplayType.CURRENCY || t == Schema.DisplayType.PERCENT) {
            return Decimal.valueOf(String.valueOf(value));
        }
        if (t == Schema.DisplayType.INTEGER) return Integer.valueOf(value);
        return String.valueOf(value);
    }

    public class ScannerException extends Exception {}

    private static AuraHandledException auraError(Exception e) {
        String msg = e instanceof DmlException ? ((DmlException) e).getDmlMessage(0) : e.getMessage();
        AuraHandledException ex = new AuraHandledException(msg);
        ex.setMessage(msg);
        return ex;
    }
}