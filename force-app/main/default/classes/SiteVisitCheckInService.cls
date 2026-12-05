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
            Database.update(upd, true, AccessLevel.SYSTEM_MODE);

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