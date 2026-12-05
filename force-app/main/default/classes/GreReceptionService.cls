/**
 * GreReceptionService - back end of the GRE Reception Console (LWC greReceptionConsole)
 * -------------------------------------------------------------------------------------
 * BRD 6.6 + decisions D-1 ... D-25 (docs/GRE_Reception_Console). Only a GRE (Custom Permission
 * GRE_Reception) may call it, and only for projects where Project__c.GRE__c = the GRE (D-15):
 *   getContext / getTodayVisits / search / getSalesManagers   read, project-scoped
 *   registerWalkIn            new Lead (Source Walkin, Owner = Sales Manager chosen manually or by
 *                             Round Robin) + Completed Site Visit (GRE Walk-in), one transaction (D-5)
 *   createAndCompleteVisit    existing Lead without an open visit: new Completed visit (Scenario 2)
 *   manualCheckIn / scan      existing scheduled visit: completed like a QR check-in (D-1, D-2)
 * Existing engines do the rest: LeadEnquiryService (duplicates), RoundRobinService (assignment),
 * SiteVisitTrigger (defaults, owner, Opportunity, notifications, follow-up), SiteVisitCheckInService.
 * Credit = visit / lead owner = Sales Manager (D-3, D-4, D-5). The GRE is recorded in
 * Site_Visit__c.Checked_In_By__c and as the creator of walk-in records.
 */
public without sharing class GreReceptionService {

    public static final String CHANNEL = 'GRE Walk-in';
    public static final String VISIT_SOURCE = 'GRE Walk-in';
    public static final String LEAD_SOURCE = 'Walkin';
    public static final String ASSIGN_MANUAL = 'Manual';
    public static final String ASSIGN_ROUND_ROBIN = 'Round Robin';
    public static final String ACTION_CHECK_IN = 'CHECK_IN';
    public static final String ACTION_CREATE = 'CREATE_AND_COMPLETE';
    public static final String ACTION_NONE = 'NONE';
    private static final Integer MAX_PAGE_SIZE = 50;

    // ================================================================ DTOs
    public class ProjectInfo {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public Integer todayCount = 0;
        @AuraEnabled public Integer awaitingCount = 0;
    }

    public class Context {
        @AuraEnabled public String greName;
        @AuraEnabled public Boolean available = false;   // User.Available__c (Home page availability toggle)
        @AuraEnabled public String role;                  // 'GRE' or 'Admin' (console admin)
        @AuraEnabled public List<ProjectInfo> projects = new List<ProjectInfo>();
    }

    public class VisitRow {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public Id leadId;
        @AuraEnabled public String leadNumber;
        @AuraEnabled public String customer;
        @AuraEnabled public String phone;
        @AuraEnabled public String projectName;
        @AuraEnabled public Datetime scheduled;
        @AuraEnabled public Datetime completedAt;
        @AuraEnabled public String visitType;
        @AuraEnabled public String visitSource;
        @AuraEnabled public String leadSource;
        @AuraEnabled public String salesManager;
        @AuraEnabled public String status;
        @AuraEnabled public Boolean isOpen = false;
        @AuraEnabled public Boolean outcomePending = false;
        @AuraEnabled public Boolean byQr = false;
    }

    public class Counts {
        @AuraEnabled public Integer today = 0;
        @AuraEnabled public Integer awaiting = 0;
        @AuraEnabled public Integer scheduled = 0;
        @AuraEnabled public Integer rescheduled = 0;
        @AuraEnabled public Integer completed = 0;
        @AuraEnabled public Integer walkIns = 0;
    }

    public class TodayPage {
        @AuraEnabled public List<VisitRow> rows = new List<VisitRow>();
        @AuraEnabled public Integer pageNumber = 1;
        @AuraEnabled public Integer pageSize;
        @AuraEnabled public Integer total = 0;
        @AuraEnabled public Counts counts = new Counts();
    }

    public class Customer {
        @AuraEnabled public Id leadId;
        @AuraEnabled public String leadNumber;
        @AuraEnabled public String name;
        @AuraEnabled public String mobile;
        @AuraEnabled public String email;
        @AuraEnabled public String leadSource;
        @AuraEnabled public String leadStage;
        @AuraEnabled public String ownerName;
        @AuraEnabled public String salesManagerName;
        @AuraEnabled public String salesCoordinatorName;
        @AuraEnabled public Id projectId;
        @AuraEnabled public String projectName;
        @AuraEnabled public Integer completedVisits = 0;
        @AuraEnabled public List<VisitRow> visits = new List<VisitRow>();
        @AuraEnabled public VisitRow openVisit;
        @AuraEnabled public String suggestedVisitType;
        @AuraEnabled public String action;
        @AuraEnabled public String message;
    }

    public class SearchResult {
        @AuraEnabled public List<Customer> customers = new List<Customer>();
        @AuraEnabled public String message;
    }

    public class SalesManager {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public Boolean available = false;
        @AuraEnabled public Boolean onLeave = false;
    }

    public class WalkInRequest {
        @AuraEnabled public String customerName { get; set; }
        @AuraEnabled public String mobile { get; set; }
        @AuraEnabled public String email { get; set; }
        @AuraEnabled public Id projectId { get; set; }
        @AuraEnabled public String assignment { get; set; }        // 'Manual' / 'Round Robin'
        @AuraEnabled public Id salesManagerId { get; set; }
        @AuraEnabled public String remarks { get; set; }
    }

    public class ActionResult {
        @AuraEnabled public Boolean success = false;
        @AuraEnabled public String stage;
        @AuraEnabled public String message;
        @AuraEnabled public Id leadId;
        @AuraEnabled public String leadNumber;
        @AuraEnabled public Id visitId;
        @AuraEnabled public String visitName;
        @AuraEnabled public String salesManagerName;
        @AuraEnabled public String assignment;
    }

    private class GreException extends Exception {}

    // ================================================================ Read
    @AuraEnabled
    public static Context getContext() {
        try {
            requireGre();
            Context c = new Context();
            c.greName = UserInfo.getName();
            c.role = SiteVisitCheckInService.isGre() ? 'GRE' : 'Admin';
            List<User> me = [SELECT Available__c FROM User WHERE Id = :UserInfo.getUserId()];
            c.available = !me.isEmpty() && me[0].Available__c == true;
            Map<Id, ProjectInfo> byId = new Map<Id, ProjectInfo>();
            for (Project__c p : [SELECT Id, Name FROM Project__c WHERE Id IN :projects() ORDER BY Name]) {
                ProjectInfo pi = new ProjectInfo();
                pi.id = p.Id;
                pi.name = p.Name;
                byId.put(p.Id, pi);
                c.projects.add(pi);
            }
            if (byId.isEmpty()) return c;
            Set<String> open = openStatuses();
            for (Site_Visit__c v : todayVisits(byId.keySet())) {
                ProjectInfo pi = byId.get(v.Project__c);
                if (pi == null) continue;
                pi.todayCount++;
                if (open.contains(v.Status__c)) pi.awaitingCount++;
            }
            return c;
        } catch (Exception e) {
            throw auraError('getContext', e);
        }
    }

    /**
     * Today's visits of one project. "Today" = scheduled, rescheduled or completed today.
     * filter: ALL, SCHEDULED, RESCHEDULED, COMPLETED, WALKIN. sortBy: name, customer, scheduled, salesManager, status.
     */
    @AuraEnabled
    public static TodayPage getTodayVisits(Id projectId, String filter, String sortBy, String sortDir,
                                           Integer pageNumber, Integer pageSize) {
        try {
            requireGre();
            requireProject(projectId);
            Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
            Set<String> open = openStatuses();
            List<Site_Visit__c> all = todayVisits(new Set<Id>{ projectId });

            TodayPage pg = new TodayPage();
            List<Site_Visit__c> kept = new List<Site_Visit__c>();
            for (Site_Visit__c v : all) {
                pg.counts.today++;
                if (open.contains(v.Status__c)) pg.counts.awaiting++;
                if (v.Status__c == s.New_Visit_Status__c) pg.counts.scheduled++;
                if (v.Status__c == s.Rescheduled_Status__c) pg.counts.rescheduled++;
                if (v.Status__c == s.Completed_Status__c) pg.counts.completed++;
                if (v.Visit_Source__c == VISIT_SOURCE) pg.counts.walkIns++;
                if (matchesFilter(v, filter, s)) kept.add(v);
            }
            List<VisitRow> rows = new List<VisitRow>();
            for (Site_Visit__c v : kept) rows.add(toRow(v, open));
            sortRows(rows, sortBy, sortDir);

            Integer size = pageSize == null || pageSize < 1 ? 10 : Math.min(pageSize, MAX_PAGE_SIZE);
            Integer pageNo = pageNumber == null || pageNumber < 1 ? 1 : pageNumber;
            pg.total = rows.size();
            pg.pageSize = size;
            pg.pageNumber = pageNo;
            for (Integer i = (pageNo - 1) * size; i < rows.size() && i < pageNo * size; i++) pg.rows.add(rows[i]);
            return pg;
        } catch (Exception e) {
            throw auraError('getTodayVisits', e);
        }
    }

    /**
     * Customer search by mobile (primary / secondary / WhatsApp, any format) or Lead ID (Ld-104 or 104),
     * limited to the GRE's projects (D-15). A match only in another project returns the D-17 message.
     */
    @AuraEnabled
    public static SearchResult search(String term, Id projectId) {
        try {
            requireGre();
            requireProject(projectId);
            SearchResult result = new SearchResult();
            String t = term == null ? '' : term.trim();
            if (t.length() < 2) {
                result.message = Label.GRE_Mobile_Invalid;
                return result;
            }
            List<Lead> matches = findLeads(t);
            if (matches.isEmpty()) return result;

            Set<Id> mine = projects();
            Set<Id> leadIds = new Map<Id, Lead>(matches).keySet();
            Map<Id, List<Site_Visit__c>> visitsByLead = new Map<Id, List<Site_Visit__c>>();
            Set<Id> inScope = new Set<Id>();
            for (Site_Visit__c v : [SELECT Id, Name, Lead__c, Lead__r.Lead_Id__c, Lead__r.LeadSource, Customer_Name__c,
                                           Phone__c, Project__c, Project__r.Name, Scheduled_Date_Time__c,
                                           Re_scheduled_Date_Time__c, Completed_Date_Time__c, Scanned_At__c,
                                           Visit_Type__c, Visit_Source__c, Owner.Name, Status__c, Completed_By_Scan__c,
                                           Visit_Rating__c, QR_Last_Scan_Id__c
                                    FROM Site_Visit__c WHERE Lead__c IN :leadIds AND Project__c IN :mine
                                    ORDER BY Scheduled_Date_Time__c DESC NULLS LAST LIMIT 500]) {
                if (!visitsByLead.containsKey(v.Lead__c)) visitsByLead.put(v.Lead__c, new List<Site_Visit__c>());
                visitsByLead.get(v.Lead__c).add(v);
                inScope.add(v.Lead__c);
            }
            for (Lead l : matches) if (l.Project__c != null && mine.contains(l.Project__c)) inScope.add(l.Id);

            if (inScope.isEmpty()) {
                result.message = Label.GRE_Exists_Other_Project;   // D-17
                return result;
            }
            Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
            Set<String> open = openStatuses();
            for (Lead l : matches) {
                if (!inScope.contains(l.Id)) continue;
                result.customers.add(toCustomer(l, visitsByLead.get(l.Id), projectId, open, s));
            }
            return result;
        } catch (Exception e) {
            throw auraError('search', e);
        }
    }

    /** All active Sales Managers of the active Sales Manager Round Robin (D-7), with availability. */
    @AuraEnabled
    public static List<SalesManager> getSalesManagers() {
        try {
            requireGre();
            List<SalesManager> out = new List<SalesManager>();
            Set<Id> seen = new Set<Id>();
            for (Round_Robin_Member__c m : salesManagerMembers()) {
                if (seen.contains(m.User__c)) continue;
                seen.add(m.User__c);
                SalesManager sm = new SalesManager();
                sm.id = m.User__c;
                sm.name = m.User__r.Name;
                sm.available = m.User__r.Available__c == true;
                sm.onLeave = !UserAvailabilityService.isWorking(m);
                out.add(sm);
            }
            return out;
        } catch (Exception e) {
            throw auraError('getSalesManagers', e);
        }
    }

    // ================================================================ Scenario 3 - new walk-in
    @AuraEnabled
    public static ActionResult registerWalkIn(WalkInRequest request) {
        Savepoint sp = Database.setSavepoint();
        try {
            requireGre();
            if (request == null) throw new GreException(Label.GRE_Name_Required);
            requireProject(request.projectId);
            String name = request.customerName == null ? '' : request.customerName.normalizeSpace();
            if (String.isBlank(name)) throw new GreException(Label.GRE_Name_Required);
            String mobile = tenDigitMobile(request.mobile);
            if (mobile == null) throw new GreException(Label.GRE_Mobile_Invalid);
            String email = String.isBlank(request.email) ? null : request.email.trim().toLowerCase();

            // Existing customer? (same keys as LeadEnquiryService: phones and emails)
            ActionResult blocked = existingCustomer(mobile, email);
            if (blocked != null) return blocked;

            Boolean manual = request.assignment == ASSIGN_MANUAL;
            Id manager;
            if (manual) {
                manager = request.salesManagerId;
                if (manager == null || !isActiveSalesManager(manager)) throw new GreException(Label.GRE_Invalid_Sales_Manager);
            } else {
                manager = RoundRobinService.nextSalesManager();
                if (manager == null) throw new GreException(Label.GRE_No_Sales_Manager);
            }

            Lead l = new Lead(
                LastName = name.contains(' ') ? name.substringAfter(' ') : name,
                FirstName = name.contains(' ') ? name.substringBefore(' ') : null,
                Company = name.left(255),
                Primary_Phone_No__c = mobile,
                Primary_Email_Id__c = email,
                Project__c = request.projectId,
                LeadSource = LEAD_SOURCE,
                OwnerId = manager,
                Sales_Manager__c = manager,
                Sales_Manager_Assignment__c = manual ? ASSIGN_MANUAL : ASSIGN_ROUND_ROBIN);

            List<LeadEnquiryService.EnquiryResult> results;
            RoundRobinService.keepPresetOwner = true;
            try {
                results = LeadEnquiryService.processEnquiries(new List<Lead>{ l }, CHANNEL);
            } finally {
                RoundRobinService.keepPresetOwner = false;
            }
            if (results.isEmpty() || results[0].isNewLead != true) {
                // registered at the same moment by someone else: nothing of this request is kept
                Database.rollback(sp);
                Id existingId = results.isEmpty() ? null : results[0].leadId;
                return refused('ALREADY_REGISTERED', String.format(Label.GRE_Already_Registered,
                    new List<Object>{ leadNumber(existingId) }));
            }
            Id leadId = results[0].leadId;

            shareWithActingGre(leadId);
            Site_Visit__c v = completedVisit(leadId, request.projectId, request.remarks);
            insert v;
            SiteVisitCheckInService.markCheckedIn(new List<Site_Visit__c>{ v });

            ActionResult r = success('WALK_IN_REGISTERED', leadId, v.Id);
            r.assignment = manual ? ASSIGN_MANUAL : ASSIGN_ROUND_ROBIN;
            log('registerWalkIn', 'SUCCESS', r.leadNumber + ' / ' + r.visitName + ' -> ' + r.salesManagerName
                + ' (' + r.assignment + ')');
            return r;
        } catch (Exception e) {
            Database.rollback(sp);
            return failed('registerWalkIn', e);
        }
    }

    /**
     * The visit insert runs code "with sharing" as the GRE (e.g. the Opportunity for the
     * visit reads the Lead). A walk-in Lead is owned by the Sales Manager, so the GRE must
     * be able to read it before the visit is saved. Normally LeadTrigger shares it; this
     * call keeps the console working even if that trigger line is lost. Admins see all.
     */
    private static void shareWithActingGre(Id leadId) {
        if (leadId == null || !SiteVisitCheckInService.isGre()) return;
        GreSharingService.shareLeads(new Map<Id, Id>{ leadId => UserInfo.getUserId() });
    }

    // ================================================================ Scenario 2 - existing lead, no open visit
    @AuraEnabled
    public static ActionResult createAndCompleteVisit(Id leadId, Id projectId, String remarks) {
        Savepoint sp = Database.setSavepoint();
        try {
            requireGre();
            requireProject(projectId);
            if (String.isBlank(remarks)) throw new GreException(Label.GRE_Remarks_Required);
            // lock the lead: two clicks / two GREs are applied one after the other
            List<Lead> leads = leadId == null ? new List<Lead>() : [SELECT Id, Project__c FROM Lead
                WHERE Id = :leadId AND IsConverted = false FOR UPDATE];
            if (leads.isEmpty() || !leadInScope(leads[0])) throw new GreException(Label.GRE_Not_Found);

            Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
            Set<String> open = openStatuses();
            for (Site_Visit__c v : [SELECT Id, Name, Status__c, Completed_Date_Time__c, Scanned_At__c
                                    FROM Site_Visit__c WHERE Lead__c = :leadId AND Project__c = :projectId]) {
                if (open.contains(v.Status__c)) {
                    return refused('OPEN_VISIT', String.format(Label.GRE_Open_Visit_Exists, new List<Object>{ v.Name }));
                }
                Datetime at = v.Completed_Date_Time__c;
                if (v.Status__c == s.Completed_Status__c && at != null && at.date() == Date.today()) {   // D-18
                    return refused('SAME_DAY', String.format(Label.GRE_Same_Day_Visit,
                        new List<Object>{ v.Name, at.format('h:mm a') }));
                }
            }
            shareWithActingGre(leadId);
            Site_Visit__c v = completedVisit(leadId, projectId, remarks);
            insert v;
            SiteVisitCheckInService.markCheckedIn(new List<Site_Visit__c>{ v });
            ActionResult r = success('VISIT_COMPLETED', leadId, v.Id);
            log('createAndCompleteVisit', 'SUCCESS', r.leadNumber + ' / ' + r.visitName);
            return r;
        } catch (Exception e) {
            Database.rollback(sp);
            return failed('createAndCompleteVisit', e);
        }
    }

    // ================================================================ Scenario 1 - scheduled visit
    @AuraEnabled
    public static ActionResult manualCheckIn(Id visitId, String remarks) {
        try {
            requireGre();
            return fromScan(SiteVisitCheckInService.manualCheckIn(visitId, remarks));
        } catch (Exception e) {
            return failed('manualCheckIn', e);
        }
    }

    /** QR pass scanned by the GRE: one scan completes the visit (D-2); project checked in SiteVisitCheckInService. */
    @AuraEnabled
    public static ActionResult scan(String qrText, String scanId) {
        try {
            requireGre();
            return fromScan(SiteVisitCheckInService.scan(qrText, scanId));
        } catch (Exception e) {
            return failed('scan', e);
        }
    }

    // ================================================================ Helpers - scope
    /**
     * Console admin (Custom Permission GRE_Console_Admin, permission set GRE_Console_Admin): the console for
     * every active project, without being a GRE - so the GRE Lead Source lock (GRE_Reception) does not apply.
     * A user who is both uses the GRE scope.
     */
    public static final String ADMIN_PERMISSION = 'GRE_Console_Admin';

    @TestVisible private static Boolean adminOverride;   // tests only

    public static Boolean isConsoleAdmin() {
        if (adminOverride != null) return adminOverride;
        return FeatureManagement.checkPermission(ADMIN_PERMISSION);
    }

    private static void requireGre() {
        if (!SiteVisitCheckInService.isGre() && !isConsoleAdmin()) throw new GreException(Label.GRE_Not_GRE);
    }

    private static Set<Id> adminProjects;

    /** GRE: projects where the user is the GRE. Console admin: every active project (and every project with a GRE). */
    private static Set<Id> projects() {
        if (SiteVisitCheckInService.isGre()) return SiteVisitCheckInService.greProjectIds();
        if (adminProjects == null) {
            adminProjects = new Map<Id, Project__c>([SELECT Id FROM Project__c
                WHERE Status__c = 'Active' OR GRE__c != null]).keySet();
        }
        return adminProjects;
    }

    private static void requireProject(Id projectId) {
        if (projectId == null || !projects().contains(projectId)) throw new GreException(Label.GRE_Not_Your_Project);
    }

    private static Boolean leadInScope(Lead l) {
        Set<Id> mine = projects();
        if (l.Project__c != null && mine.contains(l.Project__c)) return true;
        return [SELECT COUNT() FROM Site_Visit__c WHERE Lead__c = :l.Id AND Project__c IN :mine] > 0;
    }

    private static Set<String> openStatuses() {
        return SiteVisitNotificationService.csv(SiteVisitNotificationService.setting().Open_Visit_Statuses__c);
    }

    // ================================================================ Helpers - visits
    private static List<Site_Visit__c> todayVisits(Set<Id> projectIds) {
        Datetime startOfDay = Datetime.newInstance(Date.today(), Time.newInstance(0, 0, 0, 0));
        Datetime endOfDay = startOfDay.addDays(1);
        return [SELECT Id, Name, Lead__c, Lead__r.Lead_Id__c, Lead__r.LeadSource, Customer_Name__c, Phone__c,
                       Project__c, Project__r.Name, Scheduled_Date_Time__c, Re_scheduled_Date_Time__c,
                       Completed_Date_Time__c, Scanned_At__c, Visit_Type__c, Visit_Source__c, Owner.Name, Status__c,
                       Completed_By_Scan__c, Visit_Rating__c, QR_Last_Scan_Id__c
                FROM Site_Visit__c
                WHERE Project__c IN :projectIds
                  AND ((Scheduled_Date_Time__c >= :startOfDay AND Scheduled_Date_Time__c < :endOfDay)
                    OR (Re_scheduled_Date_Time__c >= :startOfDay AND Re_scheduled_Date_Time__c < :endOfDay)
                    OR (Completed_Date_Time__c >= :startOfDay AND Completed_Date_Time__c < :endOfDay))
                ORDER BY Scheduled_Date_Time__c ASC NULLS LAST, Name
                LIMIT 2000];
    }

    private static Boolean matchesFilter(Site_Visit__c v, String filter, Site_Visit_Setting__mdt s) {
        String f = filter == null ? 'ALL' : filter.toUpperCase();
        if (f == 'SCHEDULED') return v.Status__c == s.New_Visit_Status__c;
        if (f == 'RESCHEDULED') return v.Status__c == s.Rescheduled_Status__c;
        if (f == 'COMPLETED') return v.Status__c == s.Completed_Status__c;
        if (f == 'WALKIN') return v.Visit_Source__c == VISIT_SOURCE;
        return true;
    }

    private static VisitRow toRow(Site_Visit__c v, Set<String> open) {
        VisitRow r = new VisitRow();
        r.id = v.Id;
        r.name = v.Name;
        r.leadId = v.Lead__c;
        r.leadNumber = v.Lead__r?.Lead_Id__c;
        r.customer = v.Customer_Name__c;
        r.phone = v.Phone__c;
        r.projectName = v.Project__r?.Name;
        r.scheduled = v.Re_scheduled_Date_Time__c != null ? v.Re_scheduled_Date_Time__c : v.Scheduled_Date_Time__c;
        r.completedAt = v.Scanned_At__c != null ? v.Scanned_At__c : v.Completed_Date_Time__c;
        r.visitType = v.Visit_Type__c;
        r.visitSource = v.Visit_Source__c;
        r.leadSource = v.Lead__r?.LeadSource;
        r.salesManager = v.Owner?.Name;
        r.status = v.Status__c;
        r.isOpen = open.contains(v.Status__c);
        r.byQr = String.isNotBlank(v.QR_Last_Scan_Id__c);
        r.outcomePending = v.Completed_By_Scan__c == true && v.Visit_Rating__c == null;
        return r;
    }

    private class RowSort implements Comparable {
        VisitRow row; Object key; Boolean descending;
        RowSort(VisitRow row, Object key, Boolean descending) { this.row = row; this.key = key; this.descending = descending; }
        public Integer compareTo(Object other) {
            Object a = key, b = ((RowSort) other).key;
            Integer c;
            if (a == null && b == null) c = 0;
            else if (a == null) c = 1;
            else if (b == null) c = -1;
            else if (a instanceof Datetime) c = ((Datetime) a) < ((Datetime) b) ? -1 : (((Datetime) a) > ((Datetime) b) ? 1 : 0);
            else c = String.valueOf(a).toLowerCase().compareTo(String.valueOf(b).toLowerCase());
            return descending ? -c : c;
        }
    }

    private static void sortRows(List<VisitRow> rows, String sortBy, String sortDir) {
        String field = sortBy == null ? 'scheduled' : sortBy;
        Boolean descending = sortDir == 'desc';
        List<RowSort> wrapped = new List<RowSort>();
        for (VisitRow r : rows) {
            Object key = field == 'name' ? (Object) r.name
                : field == 'customer' ? (Object) r.customer
                : field == 'salesManager' ? (Object) r.salesManager
                : field == 'status' ? (Object) r.status
                : (Object) r.scheduled;
            wrapped.add(new RowSort(r, key, descending));
        }
        wrapped.sort();
        rows.clear();
        for (RowSort w : wrapped) rows.add(w.row);
    }

    private static Site_Visit__c completedVisit(Id leadId, Id projectId, String remarks) {
        Datetime now = System.now();
        return new Site_Visit__c(Lead__c = leadId, Project__c = projectId,
            Status__c = SiteVisitNotificationService.setting().Completed_Status__c,
            Visit_Source__c = VISIT_SOURCE, Scheduled_Date_Time__c = now, Completed_Date_Time__c = now,
            Site_Visit_Remarks__c = String.isBlank(remarks) ? null
                : remarks.trim().abbreviate(Schema.SObjectType.Site_Visit__c.fields.Site_Visit_Remarks__c.getLength()));
    }

    // ================================================================ Helpers - search / customers
    private static List<Lead> findLeads(String term) {
        String digits = term.replaceAll('[^0-9]', '');
        Boolean looksLikeId = term.toLowerCase().startsWith('ld') || (digits.length() > 0 && digits.length() < 7
            && digits.length() == term.replaceAll('[\\s-]', '').length());
        String q = 'SELECT Id, Lead_Id__c, Name, Primary_Phone_No__c, MobilePhone, Phone, Primary_Email_Id__c, Email,'
            + ' LeadSource, Status, Owner.Name, Sales_Manager__r.Name, Sales_Coordinator__r.Name, Project__c,'
            + ' Project__r.Name FROM Lead WHERE IsConverted = false AND Is_Duplicate__c = false AND ';
        Map<String, Object> binds = new Map<String, Object>();
        if (looksLikeId) {
            if (String.isBlank(digits)) return new List<Lead>();
            binds.put('ids', new Set<String>{ 'Ld-' + digits, 'Ld-' + digits.leftPad(3, '0') });
            q += 'Lead_Id__c IN :ids';
        } else {
            String key = GallaboxAPIHelper.normalizePhone(term);
            if (key == null) return new List<Lead>();
            binds.put('k', key);
            q += '(Primary_Phone_Key__c = :k OR Secondary_Phone_Key__c = :k OR WhatsApp_Phone_Key__c = :k)';
        }
        q += ' ORDER BY CreatedDate LIMIT 20';
        return Database.queryWithBinds(q, binds, AccessLevel.SYSTEM_MODE);
    }

    private static Customer toCustomer(Lead l, List<Site_Visit__c> visits, Id projectId, Set<String> open,
                                       Site_Visit_Setting__mdt s) {
        Customer c = new Customer();
        c.leadId = l.Id;
        c.leadNumber = l.Lead_Id__c;
        c.name = l.Name;
        c.mobile = String.isNotBlank(l.Primary_Phone_No__c) ? l.Primary_Phone_No__c
            : (String.isNotBlank(l.MobilePhone) ? l.MobilePhone : l.Phone);
        c.email = String.isNotBlank(l.Primary_Email_Id__c) ? l.Primary_Email_Id__c : l.Email;
        c.leadSource = l.LeadSource;
        c.leadStage = l.Status;
        c.ownerName = l.Owner?.Name;
        c.salesManagerName = l.Sales_Manager__r?.Name;
        c.salesCoordinatorName = l.Sales_Coordinator__r?.Name;
        c.projectId = l.Project__c;
        c.projectName = l.Project__r?.Name;
        Boolean completedToday = false;
        VisitRow completedTodayRow;
        if (visits != null) {
            for (Site_Visit__c v : visits) {
                VisitRow row = toRow(v, open);
                c.visits.add(row);
                if (v.Status__c == s.Completed_Status__c) c.completedVisits++;
                if (v.Project__c == projectId && row.isOpen && c.openVisit == null) c.openVisit = row;
                if (v.Project__c == projectId && v.Status__c == s.Completed_Status__c && v.Completed_Date_Time__c != null
                        && v.Completed_Date_Time__c.date() == Date.today()) {
                    completedToday = true;
                    completedTodayRow = row;
                }
            }
        }
        c.suggestedVisitType = c.completedVisits > 0 ? s.Revisit_Type__c : s.First_Visit_Type__c;
        if (c.openVisit != null) {
            c.action = ACTION_CHECK_IN;
        } else if (completedToday) {
            c.action = ACTION_NONE;   // D-18
            Datetime at = completedTodayRow.completedAt;
            c.message = String.format(Label.GRE_Same_Day_Visit,
                new List<Object>{ completedTodayRow.name, at == null ? '' : at.format('h:mm a') });
        } else {
            c.action = ACTION_CREATE;
        }
        return c;
    }

    /** Walk-in for a phone / email that already belongs to a lead: refused (in scope: use search; else D-17). */
    private static ActionResult existingCustomer(String mobile, String email) {
        String key = GallaboxAPIHelper.normalizePhone(mobile);
        Set<String> keys = new Set<String>();
        if (key != null) keys.add(key);
        Set<String> emails = new Set<String>();
        if (email != null) emails.add(email);
        List<Lead> found = [SELECT Id, Lead_Id__c, Project__c FROM Lead
                            WHERE IsConverted = false AND Is_Duplicate__c = false
                              AND (Primary_Phone_Key__c IN :keys OR Secondary_Phone_Key__c IN :keys
                                   OR WhatsApp_Phone_Key__c IN :keys
                                   OR Primary_Email_Id__c IN :emails OR Seconday_Email_Id__c IN :emails OR Email IN :emails)
                            ORDER BY CreatedDate LIMIT 5];
        if (found.isEmpty()) return null;
        for (Lead l : found) {
            if (leadInScope(l)) {
                return refused('ALREADY_REGISTERED', String.format(Label.GRE_Already_Registered,
                    new List<Object>{ l.Lead_Id__c }));
            }
        }
        return refused('OTHER_PROJECT', Label.GRE_Exists_Other_Project);   // D-17
    }

    // ================================================================ Helpers - sales managers
    private static List<Round_Robin_Member__c> salesManagerMembers() {
        return [SELECT Id, User__c, User__r.Name, User__r.Available__c, Working__c
                FROM Round_Robin_Member__c
                WHERE Active__c = true AND User__r.IsActive = true
                  AND Round_Robin__r.Active__c = true AND Round_Robin__r.User_Type__c = :RoundRobinService.SALES_MANAGER
                ORDER BY User__r.Name];
    }

    private static Boolean isActiveSalesManager(Id userId) {
        for (Round_Robin_Member__c m : salesManagerMembers()) if (m.User__c == userId) return true;
        return false;
    }

    /** 10-digit Indian mobile from any format (+91 98765 43210, 098765..., 9876543210); null when invalid. */
    @TestVisible
    private static String tenDigitMobile(String raw) {
        String key = GallaboxAPIHelper.normalizePhone(raw);
        if (key == null || key.length() != 12 || !key.startsWith('91')) return null;
        String ten = key.substring(2);
        return Pattern.matches('[6-9][0-9]{9}', ten) ? ten : null;
    }

    // ================================================================ Helpers - results
    private static String leadNumber(Id leadId) {
        if (leadId == null) return '';
        List<Lead> l = [SELECT Lead_Id__c FROM Lead WHERE Id = :leadId];
        return l.isEmpty() ? '' : l[0].Lead_Id__c;
    }

    private static ActionResult success(String stage, Id leadId, Id visitId) {
        ActionResult r = new ActionResult();
        r.success = true;
        r.stage = stage;
        Site_Visit__c v = [SELECT Name, Owner.Name, Lead__c, Lead__r.Lead_Id__c FROM Site_Visit__c WHERE Id = :visitId];
        r.leadId = leadId;
        r.leadNumber = v.Lead__r?.Lead_Id__c;
        r.visitId = visitId;
        r.visitName = v.Name;
        r.salesManagerName = v.Owner?.Name;
        r.message = Label.SV_Scan_Visit_Completed;
        return r;
    }

    private static ActionResult refused(String stage, String message) {
        ActionResult r = new ActionResult();
        r.success = false;
        r.stage = stage;
        r.message = message;
        log(stage, 'REJECTED', message);
        return r;
    }

    private static ActionResult fromScan(SiteVisitCheckInService.ScanResult s) {
        ActionResult r = new ActionResult();
        r.stage = s.stage;
        r.message = s.message;
        r.success = s.stage == SiteVisitCheckInService.STAGE_COMPLETED;
        if (s.visit != null) {
            r.visitId = s.visit.id;
            r.visitName = s.visit.name;
            r.salesManagerName = s.visit.ownerName;
        }
        return r;
    }

    private static ActionResult failed(String action, Exception e) {
        String msg = e instanceof DmlException ? ((DmlException) e).getDmlMessage(0) : e.getMessage();
        ActionResult r = new ActionResult();
        r.success = false;
        r.stage = 'ERROR';
        r.message = e instanceof GreException ? msg : String.format(Label.GRE_Error, new List<Object>{ msg });
        if (!(e instanceof GreException)) log(action, 'ERROR', msg + '\n' + e.getStackTraceString());
        return r;
    }

    private static AuraHandledException auraError(String action, Exception e) {
        String msg = e instanceof DmlException ? ((DmlException) e).getDmlMessage(0) : e.getMessage();
        if (!(e instanceof GreException)) log(action, 'ERROR', msg + '\n' + e.getStackTraceString());
        AuraHandledException ex = new AuraHandledException(msg);
        ex.setMessage(msg);
        return ex;
    }

    private static void log(String action, String statusCode, String message) {
        try {
            Database.insert(new Integration_Log__c(Apex_Class__c = ('GreReceptionService.' + action).left(255),
                Status_Code__c = statusCode, Error_Message__c = message == null ? null : message.abbreviate(32000),
                JSON__c = JSON.serialize(new Map<String, Object>{ 'userId' => UserInfo.getUserId(),
                    'userName' => UserInfo.getName(), 'time' => System.now() })), false, AccessLevel.SYSTEM_MODE);
        } catch (Exception ignore) {
            System.debug(LoggingLevel.ERROR, 'GRE log failed: ' + message);
        }
    }
}