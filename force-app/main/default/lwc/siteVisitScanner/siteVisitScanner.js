import { LightningElement, wire } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { loadScript } from 'lightning/platformResourceLoader';
import { getBarcodeScanner } from 'lightning/mobileCapabilities';
import { getObjectInfo, getPicklistValues } from 'lightning/uiObjectInfoApi';
import JSQR from '@salesforce/resourceUrl/jsQR';
import myVisits from '@salesforce/apex/SiteVisitCheckInService.myVisits';
import scan from '@salesforce/apex/SiteVisitCheckInService.scan';
import saveOutcome from '@salesforce/apex/SiteVisitCheckInService.saveOutcome';
import projects from '@salesforce/apex/SiteVisitCheckInService.projects';

import SITE_VISIT from '@salesforce/schema/Site_Visit__c';
import NAME from '@salesforce/schema/Site_Visit__c.Name';
import CUSTOMER from '@salesforce/schema/Site_Visit__c.Customer_Name__c';
import PHONE from '@salesforce/schema/Site_Visit__c.Phone__c';
import EMAIL from '@salesforce/schema/Site_Visit__c.Email__c';
import STATUS from '@salesforce/schema/Site_Visit__c.Status__c';
import VISIT_TYPE from '@salesforce/schema/Site_Visit__c.Visit_Type__c';
import PROJECT from '@salesforce/schema/Site_Visit__c.Project__c';
import SCHEDULED from '@salesforce/schema/Site_Visit__c.Scheduled_Date_Time__c';
import COMPLETED_DT from '@salesforce/schema/Site_Visit__c.Completed_Date_Time__c';

import TITLE from '@salesforce/label/c.SV_Scanner_Title';
import SUBTITLE from '@salesforce/label/c.SV_Scan_Subtitle';
import SCAN_BUTTON from '@salesforce/label/c.SV_Scan_Button';
import TODAY from '@salesforce/label/c.SV_Scan_Today';
import UPCOMING from '@salesforce/label/c.SV_Scan_Upcoming';
import COMPLETED_TODAY from '@salesforce/label/c.SV_Scan_Completed_Today';
import SEARCH from '@salesforce/label/c.SV_Scan_Search';
import FILTERS from '@salesforce/label/c.SV_Scan_Filters';
import ALL from '@salesforce/label/c.SV_Scan_All';
import VIEW from '@salesforce/label/c.SV_Scan_View';
import SEARCH_BUTTON from '@salesforce/label/c.SV_Scan_Search_Button';
import VIEW_ALL from '@salesforce/label/c.SV_Scan_View_All';
import ACTION from '@salesforce/label/c.SV_Scan_Action';
import LIST_TITLE from '@salesforce/label/c.SV_Scan_List_Title';
import FROM_LABEL from '@salesforce/label/c.SV_Scan_From';
import TO_LABEL from '@salesforce/label/c.SV_Scan_To';
import CLEAR from '@salesforce/label/c.SV_Scan_Clear';
import REFRESH from '@salesforce/label/c.SV_Scan_Refresh';
import EMPTY from '@salesforce/label/c.SV_Scan_Empty';
import PREVIOUS from '@salesforce/label/c.SV_Scan_Previous';
import NEXT from '@salesforce/label/c.SV_Scan_Next';
import PAGE from '@salesforce/label/c.SV_Scan_Page';
import CAMERA_TITLE from '@salesforce/label/c.SV_Scan_Camera_Title';
import ALIGN from '@salesforce/label/c.SV_Scan_Align';
import UPLOAD from '@salesforce/label/c.SV_Scan_Upload';
import TORCH from '@salesforce/label/c.SV_Scan_Torch';
import FLIP from '@salesforce/label/c.SV_Scan_Flip';
import CLOSE from '@salesforce/label/c.SV_Scan_Close';
import NO_CAMERA from '@salesforce/label/c.SV_Scan_No_Camera';
import NO_CODE from '@salesforce/label/c.SV_Scan_No_Code';
import TOO_LARGE from '@salesforce/label/c.SV_Scan_Image_Too_Large';
import PROCESSING from '@salesforce/label/c.SV_Scan_Processing';
import DONE from '@salesforce/label/c.SV_Scan_Done';
import CANCEL from '@salesforce/label/c.SV_Scan_Cancel';
import OWNER from '@salesforce/label/c.SV_Scan_Owner';
import RETRY from '@salesforce/label/c.SV_Scan_Retry';
import ERROR from '@salesforce/label/c.SV_Scan_Error';
import CUSTOMER_LABEL from '@salesforce/label/c.SV_Scan_Customer';
import VISIT_LABEL from '@salesforce/label/c.SV_Scan_Visit';
import SHOWING from '@salesforce/label/c.SV_Scan_Showing';
import TRY_AGAIN from '@salesforce/label/c.SV_Scan_Try_Again';
import CLEAR_FILTERS from '@salesforce/label/c.SV_Scan_Clear_Filters';
import PENDING from '@salesforce/label/c.SV_Scan_Pending';
import VISIT_COMPLETED from '@salesforce/label/c.SV_Scan_Visit_Completed';
import OUTCOME_BUTTON from '@salesforce/label/c.SV_Scan_Outcome_Button';
import OUTCOME_PENDING from '@salesforce/label/c.SV_Scan_Outcome_Pending';
import OUTCOME_RECORDED from '@salesforce/label/c.SV_Scan_Outcome_Recorded';
import ADD_OUTCOME from '@salesforce/label/c.SV_Scan_Add_Outcome';
import COMPLETED_AT from '@salesforce/label/c.SV_Scan_Completed_At';
import OUTCOME_TITLE from '@salesforce/label/c.SV_Scan_Outcome_Title';
import SAVE_OUTCOME from '@salesforce/label/c.SV_Scan_Save_Outcome';
import COMPLETING from '@salesforce/label/c.SV_Scan_Completing';
// Block and Unit Shown (2026-12-10, Basavaraju H S)
import visitInventory from '@salesforce/apex/SiteVisitCheckInService.visitInventory';
import visitUnits from '@salesforce/apex/SiteVisitCheckInService.visitUnits';
import INVENTORY_SECTION from '@salesforce/label/c.SV_Inventory_Section';
import INVENTORY_BLOCK_PLACEHOLDER from '@salesforce/label/c.SV_Inventory_Block_Placeholder';
import INVENTORY_UNIT_PLACEHOLDER from '@salesforce/label/c.SV_Inventory_Unit_Placeholder';
import INVENTORY_NO_UNITS from '@salesforce/label/c.SV_Inventory_No_Units';
import INVENTORY_UNIT_REQUIRED from '@salesforce/label/c.SV_Inventory_Unit_Required';
// Next Action (2026-12-10, Basavaraju H S): the same texts as the Call / Update popup (leadCallCustomer)
import NEXT_ACTION_FIELD from '@salesforce/schema/Site_Visit__c.Next_Action__c';
import NEXT_ACTION_FOLLOW_UP from '@salesforce/label/c.SV_Next_Action_Follow_Up';
import NEXT_ACTION_REVISIT from '@salesforce/label/c.SV_Next_Action_Revisit';
import NA_NEXT_FOLLOW_UP from '@salesforce/label/c.Call_Outcome_Next_Follow_Up';
import NA_SITE_VISIT_DATE from '@salesforce/label/c.Call_Outcome_Site_Visit_Date';
import NA_DATE from '@salesforce/label/c.Call_Outcome_Date';
import NA_TIME from '@salesforce/label/c.Call_Outcome_Time';
import NA_PROJECT from '@salesforce/label/c.Call_Outcome_Project';
import NA_FU_SUBJECT from '@salesforce/label/c.Call_Outcome_Follow_Up_Subject_Field';
import NA_FOLLOW_UP_REQUIRED from '@salesforce/label/c.Call_Outcome_Follow_Up_Required';
import NA_FOLLOW_UP_PAST from '@salesforce/label/c.Call_Outcome_Follow_Up_Past';
import NA_SITE_VISIT_REQUIRED from '@salesforce/label/c.Call_Outcome_Site_Visit_Required';
import NA_SITE_VISIT_PAST from '@salesforce/label/c.Call_Outcome_Site_Visit_Past';
import NA_PROJECT_REQUIRED from '@salesforce/label/c.SV_Next_Action_Project_Required';   // 2026-12-11 Basavaraju H S
import DATE_RANGE from '@salesforce/label/c.SV_Scan_Date_Range';
import SEARCH_PROJECTS from '@salesforce/label/c.SV_Scan_Search_Projects';
import R_TODAY from '@salesforce/label/c.SV_Range_Today';
import R_YESTERDAY from '@salesforce/label/c.SV_Range_Yesterday';
import R_THIS_WEEK from '@salesforce/label/c.SV_Range_This_Week';
import R_PREVIOUS_WEEK from '@salesforce/label/c.SV_Range_Previous_Week';
import R_THIS_MONTH from '@salesforce/label/c.SV_Range_This_Month';
import R_PREVIOUS_MONTH from '@salesforce/label/c.SV_Range_Previous_Month';
import R_THIS_YEAR from '@salesforce/label/c.SV_Range_This_Year';
import R_LAST_YEAR from '@salesforce/label/c.SV_Range_Last_Year';
import R_LAST_7 from '@salesforce/label/c.SV_Range_Last_7_Days';
import R_LAST_30 from '@salesforce/label/c.SV_Range_Last_30_Days';
import R_NEXT_7 from '@salesforce/label/c.SV_Range_Next_7_Days';
import R_ALL_TIME from '@salesforce/label/c.SV_Range_All_Time';
import R_CUSTOM from '@salesforce/label/c.SV_Range_Custom';

const AVATAR_TONES = ['blue', 'pink', 'green', 'amber', 'indigo'];
const MAX_UPLOAD_BYTES = 10 * 1024 * 1024;
const RANGE = { TODAY: 'today', ALL: 'allTime', CUSTOM: 'custom' };
const RANGES = [
    { value: 'today', label: R_TODAY }, { value: 'yesterday', label: R_YESTERDAY },
    { value: 'thisWeek', label: R_THIS_WEEK }, { value: 'previousWeek', label: R_PREVIOUS_WEEK },
    { value: 'thisMonth', label: R_THIS_MONTH }, { value: 'previousMonth', label: R_PREVIOUS_MONTH },
    { value: 'thisYear', label: R_THIS_YEAR }, { value: 'lastYear', label: R_LAST_YEAR },
    { value: 'last7', label: R_LAST_7 }, { value: 'last30', label: R_LAST_30 },
    { value: 'next7', label: R_NEXT_7 }, { value: 'allTime', label: R_ALL_TIME },
    { value: 'custom', label: R_CUSTOM }
];

/** yyyy-mm-dd of a local date (what the Apex Date parameters expect). */
function isoDate(d) {
    const p = (n) => String(n).padStart(2, '0');
    return d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate());
}
function addDays(d, n) { const x = new Date(d); x.setDate(x.getDate() + n); return x; }

/** From / To dates of a Date Range in the user's local calendar (null = no date filter for it). */
export function rangeDates(key, now = new Date()) {
    const t = new Date(now.getFullYear(), now.getMonth(), now.getDate());
    const monday = addDays(t, t.getDay() === 0 ? -6 : 1 - t.getDay());
    const y = t.getFullYear();
    const m = t.getMonth();
    const span = {
        yesterday: [addDays(t, -1), addDays(t, -1)],
        thisWeek: [monday, addDays(monday, 6)],
        previousWeek: [addDays(monday, -7), addDays(monday, -1)],
        thisMonth: [new Date(y, m, 1), new Date(y, m + 1, 0)],
        previousMonth: [new Date(y, m - 1, 1), new Date(y, m, 0)],
        thisYear: [new Date(y, 0, 1), new Date(y, 11, 31)],
        lastYear: [new Date(y - 1, 0, 1), new Date(y - 1, 11, 31)],
        last7: [addDays(t, -6), t],
        last30: [addDays(t, -29), t],
        next7: [t, addDays(t, 6)]
    }[key];
    return span ? { from: isoDate(span[0]), to: isoDate(span[1]) } : null;
}
const MAX_UPLOAD_SIDE = 1600;
const STAGE = {
    COMPLETED: 'COMPLETED',
    ALREADY_COMPLETED: 'ALREADY_COMPLETED',
    OUTCOME_SAVED: 'OUTCOME_SAVED',
    EXPIRED: 'EXPIRED',
    ERROR: 'ERROR'
};

/**
 * Site Visit Scanner: the logged-in Sales Manager's visits. At the end of a visit ONE scan of the
 * customer's QR completes it (green tick popup with the visit details); the outcome (field set
 * Scanner_Completion) is entered later with the Outcome button. All rules and permissions are checked
 * on the server (SiteVisitCheckInService), which also logs every action to Integration Log.
 * Camera: native scanner in the Salesforce mobile app; browser camera + jsQR elsewhere; image upload.
 *
 * Change history
 * 2026-12-10  Basavaraju H S  Outcome drawer: Block (apartments) and Unit Shown, from
 *                             SiteVisitCheckInService.visitInventory / visitUnits; checked again in saveOutcome.
 * 2026-12-10  Basavaraju H S  Outcome drawer: Next Action as the Call / Update popup - Follow-up Call shows the
 *                             Next Follow-Up Date card (optional), Re-visit the Site Visit Date & Time card
 *                             (required); saveOutcome creates the Follow-Up / the next site visit.
 * 2026-12-11  Basavaraju H S  The Next Action card sits directly below the Next Action field; a refused date
 *                             shows under the Date field; the Next Action change handler reads the field too.
 */
export default class SiteVisitScanner extends NavigationMixin(LightningElement) {
    labels = {
        title: TITLE, subtitle: SUBTITLE, scanButton: SCAN_BUTTON, today: TODAY, upcoming: UPCOMING,
        completedToday: COMPLETED_TODAY, search: SEARCH, filters: FILTERS, all: ALL, from: FROM_LABEL,
        to: TO_LABEL, clear: CLEAR, refresh: REFRESH, empty: EMPTY, previous: PREVIOUS, next: NEXT,
        cameraTitle: CAMERA_TITLE, align: ALIGN, upload: UPLOAD, torch: TORCH, flip: FLIP, close: CLOSE,
        processing: PROCESSING, done: DONE, cancel: CANCEL, customer: CUSTOMER_LABEL, visit: VISIT_LABEL,
        tryAgain: TRY_AGAIN, clearFilters: CLEAR_FILTERS, pending: PENDING, owner: OWNER,
        visitCompleted: VISIT_COMPLETED, outcomeButton: OUTCOME_BUTTON, outcomePending: OUTCOME_PENDING,
        outcomeRecorded: OUTCOME_RECORDED, addOutcome: ADD_OUTCOME, completedAt: COMPLETED_AT,
        outcomeTitle: OUTCOME_TITLE, saveOutcome: SAVE_OUTCOME, dateRange: DATE_RANGE,
        searchProjects: SEARCH_PROJECTS, view: VIEW, viewAll: VIEW_ALL, action: ACTION,
        searchButton: SEARCH_BUTTON
    };
    rangeOptions = RANGES;
    pageSize = 20;
    skeletonRows = [1, 2, 3, 4, 5];
    projectName;
    detected = false;
    mirrored = false;
    today = new Date();

    // list
    rows = [];
    counts = { today: 0, upcoming: 0, completedToday: 0, outcomePending: 0 };
    pageNumber = 1;
    hasMore = false;
    loading = false;
    listError;
    searchTerm = '';
    projectId;
    statusFilter = '';
    fromDate;
    toDate;
    quick = '';
    dateRange = RANGE.TODAY;   // Date Range filter (null while a tile other than Today is selected)
    showFilters = false;
    projectOptions;            // loaded when the Filters panel is first opened
    projectSearch = '';
    projectOpen = false;
    searchTimer;

    // labels / picklists from the org
    fieldLabels = {};
    recordTypeId;
    statusOptions = [];

    // scanning
    scannerOpen = false;
    cameraError;
    torchSupported = false;
    torchOn = false;
    facingMode = 'environment';
    stream;
    frameHandle;
    scanId;
    requestInFlight = false;
    jsQrReady;

    // results
    result;          // ScanResult from the server (scan popup)
    showResult = false;
    completionFields = [];
    checkOutAlertMinutes = 0;   // Outcome Alert Minutes (Site Visit Setting)
    viewAll = false;   // all visits (Custom Permission): Owner column shown

    // outcome form
    outcomeVisit;
    showForm = false;
    formCleared = false;
    submitting = false;
    formError;

    // Block and Unit Shown (2026-12-10, Basavaraju H S)
    inventory;               // InventoryForm of the visit in the outcome drawer
    inventoryUnits = [];     // unit options of the chosen Block (or of the Project)
    inventoryBlockId;
    inventoryUnitId;
    inventoryLoading = false;
    inventoryLabels = {
        section: INVENTORY_SECTION, blockPlaceholder: INVENTORY_BLOCK_PLACEHOLDER,
        unitPlaceholder: INVENTORY_UNIT_PLACEHOLDER, noUnits: INVENTORY_NO_UNITS, unitRequired: INVENTORY_UNIT_REQUIRED
    };

    // Next Action (2026-12-10, Basavaraju H S)
    nextActionCard;          // FOLLOW_UP / REVISIT / undefined
    fuDate;
    fuTime;
    fuSubject;
    visitDate;
    visitTime;
    // 2026-12-11 Basavaraju H S: project chosen in the card (any project the user can see; default = the visit's)
    fuProject;
    visitProject;
    nextActionLabels = {
        nextFollowUp: NA_NEXT_FOLLOW_UP, siteVisitDate: NA_SITE_VISIT_DATE, date: NA_DATE, time: NA_TIME,
        project: NA_PROJECT, fuSubject: NA_FU_SUBJECT,
        projectPlaceholder: NA_PROJECT_REQUIRED     // 2026-12-11 Basavaraju H S
    };

    // ------------------------------------------------------------------ org metadata
    @wire(getObjectInfo, { objectApiName: SITE_VISIT })
    wiredInfo({ data }) {
        if (!data) return;
        this.recordTypeId = data.defaultRecordTypeId;
        const f = data.fields;
        const label = (field) => (f[field.fieldApiName] ? f[field.fieldApiName].label : field.fieldApiName);
        this.fieldLabels = {
            name: label(NAME), customer: label(CUSTOMER), phone: label(PHONE), email: label(EMAIL), status: label(STATUS),
            visitType: label(VISIT_TYPE), project: label(PROJECT), scheduled: label(SCHEDULED),
            completedDate: label(COMPLETED_DT)
        };
    }

    @wire(getPicklistValues, { recordTypeId: '$recordTypeId', fieldApiName: STATUS })
    wiredStatus({ data }) {
        if (data) {
            this.statusOptions = [{ label: this.labels.all, value: '' }]
                .concat(data.values.map((v) => ({ label: v.label, value: v.value })));
        }
    }

    connectedCallback() {
        this.loadVisits();
    }

    disconnectedCallback() {
        try { document.body.style.overflow = ''; } catch { /* not available */ }
        this.stopPinning();
        this.stopCamera();
        clearTimeout(this.searchTimer);
    }

    // ------------------------------------------------------------------ list
    async loadVisits() {
        this.loading = true;
        this.listError = undefined;
        try {
            const page = await myVisits({
                search: this.searchTerm, projectId: this.projectId || null, status: this.statusFilter || null,
                fromDate: this.fromDate || null, toDate: this.toDate || null, quick: this.quick,
                pageNumber: this.pageNumber
            });
            this.checkOutAlertMinutes = page.checkOutAlertMinutes || 0;
            this.viewAll = page.viewAll === true;
            this.completionFields = page.completionFields || [];
            this.rows = page.rows.map((r) => this.decorate(r));
            this.hasMore = page.hasMore;
            this.counts = { today: page.todayCount, upcoming: page.upcomingCount,
                completedToday: page.completedTodayCount, outcomePending: page.outcomePendingCount || 0 };
        } catch (e) {
            this.listError = this.message(e);
        } finally {
            this.loading = false;
        }
    }

    decorate(r) {
        // colours by state, never by picklist text
        let tone = 'blue';
        if (r.closed) tone = r.completedAt ? 'green' : 'grey';
        // Outcome: saffron while pending, red once the Outcome Due time (setting minutes) has passed
        const now = Date.now();
        const due = r.outcomeDue ? new Date(r.outcomeDue).getTime()
            : (r.completedAt && this.checkOutAlertMinutes > 0
                ? new Date(r.completedAt).getTime() + this.checkOutAlertMinutes * 60000 : null);
        const overdue = r.outcomePending && due !== null && now >= due;
        const badge = { blue: 'badge_scheduled', green: 'badge_completed', grey: 'badge_closed' }[tone];
        return {
            ...r,
            statusClass: 'badge ' + badge,
            isCompletedStatus: tone === 'green',
            initials: this.initials(r.customer),
            avatarClass: 'avatar avatar_' + AVATAR_TONES[this.hash(r.customer || r.name) % AVATAR_TONES.length],
            completedClass: 'pill pill-green',
            outcomeClass: 'outcome-btn' + (overdue ? ' outcome-overdue' : ''),
            viewTitle: r.outcomeRecorded ? OUTCOME_RECORDED : '',
            outcomeBlockClass: 'outcome-btn btn_block' + (overdue ? ' outcome-overdue' : ''),
            customerLabel: r.customer || r.name,
            phoneHref: r.phone ? 'tel:' + String(r.phone).replace(/[^\d+]/g, '') : null,
            cardMeta: [r.project, this.viewAll ? r.ownerName : null].filter((x) => x).join(' · '),
            recordedClass: 'pill pill-green recorded'
        };
    }

    /** Stable small number for a name, so a customer always gets the same avatar colour. */
    hash(text) {
        let h = 0;
        for (const ch of String(text || '')) h = (h * 31 + ch.charCodeAt(0)) % 9973;
        return h;
    }

    initials(name) {
        if (!name) return '?';
        const parts = String(name).trim().split(/\s+/);
        return ((parts[0] || '').charAt(0) + (parts.length > 1 ? parts[parts.length - 1].charAt(0) : '')).toUpperCase();
    }

    // Refreshes keep the current rows on screen (no skeleton swap, no jump to the top);
    // the skeleton is shown only while there is nothing to show yet.
    get hasRows() { return this.rows.length > 0; }
    get showSkeleton() { return this.loading && this.rows.length === 0; }
    get listBodyClass() { return 'list-body' + (this.loading ? ' is-refreshing' : ''); }
    get showingText() {
        const start = (this.pageNumber - 1) * this.pageSize + 1;
        return SHOWING.replace('{0}', start).replace('{1}', start + this.rows.length - 1);
    }
    get filterChips() {
        const chips = [];
        if (this.searchTerm) chips.push({ key: 'search', label: '"' + this.searchTerm + '"' });
        if (this.projectId) chips.push({ key: 'project', label: (this.fieldLabels.project || '') + ': ' + (this.projectName || '…') });
        if (this.statusFilter) {
            const opt = this.statusOptions.find((o) => o.value === this.statusFilter);
            chips.push({ key: 'status', label: (this.fieldLabels.status || '') + ': ' + (opt ? opt.label : this.statusFilter) });
        }
        if (this.dateRange && this.dateRange !== RANGE.TODAY) {
            const label = this.dateRange === RANGE.CUSTOM
                ? (this.fromDate || '…') + ' – ' + (this.toDate || '…')
                : RANGES.find((r) => r.value === this.dateRange).label;
            chips.push({ key: 'dates', label });
        }
        if (this.quick && this.quick !== 'all') {
            const q = { today: TODAY, upcoming: UPCOMING, completedToday: COMPLETED_TODAY, outcomePending: OUTCOME_PENDING }[this.quick];
            chips.push({ key: 'quick', label: q });
        }
        return chips;
    }
    get hasChips() { return this.filterChips.length > 0; }
    get activeFilterCount() { return this.filterChips.length; }
    get filterButtonClass() { return 'btn btn_soft filter-btn' + (this.showFilters ? ' filter-btn_open' : ''); }
    get showEmpty() { return !this.loading && !this.listError && this.rows.length === 0; }
    get pageLabel() { return PAGE.replace('{0}', this.pageNumber); }
    get prevDisabled() { return this.pageNumber <= 1 || this.loading; }
    get nextDisabled() { return !this.hasMore || this.loading; }
    // No tile and no dates = the default list, which is today's visits (server side).
    get isTodayView() { return !this.quick && this.dateRange === RANGE.TODAY; }
    get isCustomRange() { return this.dateRange === RANGE.CUSTOM; }
    get todayTileClass() { return 'kpi tile tile-blue' + (this.isTodayView ? ' tile-active' : ''); }
    get upcomingTileClass() { return 'kpi tile tile-amber' + (this.quick === 'upcoming' ? ' tile-active' : ''); }
    get completedTileClass() { return 'kpi tile tile-green' + (this.quick === 'completedToday' ? ' tile-active' : ''); }
    get pendingTileClass() { return 'kpi tile tile-pending' + (this.quick === 'outcomePending' ? ' tile-active' : ''); }

    /** List filter pills (same quick filters as the summary cards). */
    get pillButtons() {
        return [
            { value: 'today', text: TODAY + ' (' + this.counts.today + ')', pressed: this.isTodayView },
            { value: 'upcoming', text: UPCOMING + ' (' + this.counts.upcoming + ')', pressed: this.quick === 'upcoming' },
            { value: 'completedToday', text: COMPLETED_TODAY + ' (' + this.counts.completedToday + ')', pressed: this.quick === 'completedToday' },
            { value: 'outcomePending', text: OUTCOME_PENDING + ' (' + this.counts.outcomePending + ')', pressed: this.quick === 'outcomePending' }
        ].map((p) => ({ ...p, pillClass: 'pill' + (p.pressed ? ' pill_active' : '') }));
    }

    get listTitle() {
        return LIST_TITLE.replace('{0}', this.rows.length + (this.hasMore ? '+' : ''));
    }

    /** View All: every visit the user can see (Date Range = All Time). */
    handleViewAll(event) {
        event.preventDefault();
        this.setRange(RANGE.ALL);
        this.reload();
    }

    removeChip(event) {
        const key = event.currentTarget.dataset.key;
        if (key === 'search') this.searchTerm = '';
        if (key === 'project') { this.projectId = undefined; this.projectName = undefined; this.projectSearch = ''; }
        if (key === 'status') this.statusFilter = '';
        if (key === 'dates') this.setRange(RANGE.TODAY);
        if (key === 'quick') { this.quick = ''; this.setRange(RANGE.TODAY); }
        this.reload();
    }

    handleSearchKey(event) {
        if (event.key === 'Enter') this.runSearch();
    }

    /** Search button (GRE layout): search now instead of waiting for the typing pause. */
    runSearch() {
        clearTimeout(this.searchTimer);
        this.reload();
    }

    handleSearch(event) {
        this.searchTerm = event.target.value;
        clearTimeout(this.searchTimer);
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this.searchTimer = setTimeout(() => { this.pageNumber = 1; this.loadVisits(); }, 400);
    }

    toggleFilters() {
        this.showFilters = !this.showFilters;
        if (this.showFilters) this.loadProjects();
    }

    handleStatus(event) { this.statusFilter = event.detail.value; this.reload(); }
    handleFrom(event) { this.fromDate = event.target.value || undefined; this.reload(); }
    handleTo(event) { this.toDate = event.target.value || undefined; this.reload(); }

    // ---- Date Range: Today / ... / All Time / Custom (From and To only for Custom)
    handleRange(event) {
        this.setRange(event.detail.value);
        this.reload();
    }

    setRange(key) {
        this.dateRange = key;
        this.quick = key === RANGE.ALL ? 'all' : '';
        if (key === RANGE.CUSTOM) return;   // dates come from the From / To inputs
        const dates = rangeDates(key);
        this.fromDate = dates ? dates.from : undefined;
        this.toDate = dates ? dates.to : undefined;
    }

    // ---- Project: searchable dropdown of the projects the user can see
    async loadProjects() {
        if (this.projectOptions) return;
        try {
            this.projectOptions = await projects();
        } catch (e) {
            this.projectOptions = [];
            this.toast(this.message(e), 'error');
        }
    }

    get filteredProjects() {
        const term = (this.projectSearch || '').trim().toLowerCase();
        const showAll = !term || term === (this.projectName || '').toLowerCase();
        return (this.projectOptions || [])
            .filter((p) => showAll || p.name.toLowerCase().includes(term))
            .map((p) => ({ ...p, cls: 'pp-option' + (p.id === this.projectId ? ' pp-selected' : '') }));
    }
    get noProjectMatch() { return this.projectOptions && this.filteredProjects.length === 0; }

    openProjects() {
        this.projectOpen = true;
        this.loadProjects();
    }

    closeProjects() {
        this.projectOpen = false;
        this.projectSearch = this.projectName || '';   // typed text without a pick is dropped
    }

    handleProjectSearch(event) {
        this.projectSearch = event.target.value;
        this.projectOpen = true;
    }

    // mousedown (before the input loses focus) so the pick is not lost
    pickProject(event) {
        event.preventDefault();
        this.projectId = event.currentTarget.dataset.id;
        this.projectName = event.currentTarget.dataset.name;
        this.projectSearch = this.projectName;
        this.projectOpen = false;
        this.reload();
    }

    clearProject() {
        this.projectId = undefined;
        this.projectName = undefined;
        this.projectSearch = '';
        this.reload();
    }

    clearFilters() {
        this.projectId = undefined;
        this.projectName = undefined;
        this.projectSearch = '';
        this.statusFilter = '';
        this.searchTerm = '';
        this.setRange(RANGE.TODAY);
        this.reload();
    }

    quickFilter(event) {
        const q = event.currentTarget.dataset.quick;
        // Today (or unselecting the active tile) = Date Range Today; any other tile has its own dates.
        if (q === 'today' || this.quick === q) {
            this.setRange(RANGE.TODAY);
        } else {
            this.quick = q;
            this.dateRange = null;
            this.fromDate = undefined;
            this.toDate = undefined;
        }
        this.reload();
    }

    reload() {
        this.pageNumber = 1;
        this.loadVisits();
    }

    previousPage() { if (this.pageNumber > 1) { this.pageNumber -= 1; this.loadVisits(); } }
    nextPage() { if (this.hasMore) { this.pageNumber += 1; this.loadVisits(); } }

    openRecord(event) {
        event.preventDefault();
        this[NavigationMixin.Navigate]({
            type: 'standard__recordPage',
            attributes: { recordId: event.currentTarget.dataset.id, actionName: 'view' }
        });
    }

    // ------------------------------------------------------------------ scanning
    newScanId() {
        if (window.crypto && window.crypto.randomUUID) return window.crypto.randomUUID();
        const bytes = new Uint8Array(16);
        window.crypto.getRandomValues(bytes);
        return Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
    }

    async startScan() {
        if (this.scannerOpen || this.requestInFlight) return;
        this.scanId = this.newScanId();
        this.cameraError = undefined;
        const native = getBarcodeScanner();
        if (native && native.isAvailable()) {
            this.nativeScan(native);
            return;
        }
        this.scannerOpen = true;
        this.detected = false;
        await this.ensureJsQr();
        await this.nextFrame();   // the scanner panel (video / canvas) is rendered
        this.startCamera();
    }

    nativeScan(native) {
        native.beginCapture({
            barcodeTypes: [native.barcodeTypes.QR],
            instructionText: ALIGN,
            successText: PROCESSING,
            showSuccessCheckMark: true,
            vibrateOnSuccess: true,
            enableBulkScan: false,
            enableMultiScan: false
        }).then((code) => {
            native.endCapture();
            this.handleCode(code && code.value);
        }).catch(() => {
            native.endCapture();
        });
    }

    nextFrame() {
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        return new Promise((resolve) => window.requestAnimationFrame(() => resolve()));
    }

    ensureJsQr() {
        if (!this.jsQrReady) this.jsQrReady = loadScript(this, JSQR);
        return this.jsQrReady;
    }

    async startCamera() {
        this.stopCamera();
        try {
            if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) throw new Error('no camera');
            this.stream = await navigator.mediaDevices.getUserMedia({
                video: { facingMode: { ideal: this.facingMode }, width: { ideal: 1280 }, height: { ideal: 720 } },
                audio: false
            });
            if (!this.scannerOpen) { this.stopCamera(); return; }
            const video = this.refs.video;
            video.srcObject = this.stream;
            video.setAttribute('playsinline', 'true');
            await video.play();
            const track = this.stream.getVideoTracks()[0];
            const settings = track && track.getSettings ? track.getSettings() : {};
            // webcams / front cameras are mirrored so the preview feels natural (decoding is unaffected)
            this.mirrored = settings.facingMode !== 'environment';
            const caps = track && track.getCapabilities ? track.getCapabilities() : {};
            this.torchSupported = Boolean(caps && caps.torch);
            this.torchOn = false;
            this.scanFrames();
        } catch {
            this.cameraError = NO_CAMERA;
        }
    }

    scanFrames() {
        const video = this.refs.video;
        const canvas = this.refs.canvas;
        if (!video || !canvas || !this.stream) return;
        const tick = () => {
            if (!this.stream || this.requestInFlight) return;
            if (video.readyState >= 2 && video.videoWidth) {
                canvas.width = video.videoWidth;
                canvas.height = video.videoHeight;
                const ctx = canvas.getContext('2d', { willReadFrequently: true });
                ctx.drawImage(video, 0, 0, canvas.width, canvas.height);
                const img = ctx.getImageData(0, 0, canvas.width, canvas.height);
                const found = window.jsQR(img.data, img.width, img.height, { inversionAttempts: 'dontInvert' });
                if (found && found.data) {
                    // stop at the first detection: no second request from the same frame stream
                    this.detected = true;
                    if (window.navigator.vibrate) window.navigator.vibrate(80);
                    this.stopCamera();
                    this.handleCode(found.data).then(() => { this.scannerOpen = false; this.detected = false; });
                    return;
                }
            }
            // eslint-disable-next-line @lwc/lwc/no-async-operation
            this.frameHandle = window.requestAnimationFrame(tick);
        };
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this.frameHandle = window.requestAnimationFrame(tick);
    }

    stopCamera() {
        if (this.frameHandle) window.cancelAnimationFrame(this.frameHandle);
        this.frameHandle = undefined;
        if (this.stream) this.stream.getTracks().forEach((t) => t.stop());
        this.stream = undefined;
        this.torchSupported = false;
        this.torchOn = false;
    }

    get videoClass() { return 'video' + (this.mirrored ? ' mirror' : ''); }
    get viewportClass() { return 'viewport' + (this.detected ? ' is-detected' : ''); }
    get laserClass() { return 'laser' + (this.detected || this.requestInFlight ? ' laser-stop' : ''); }

    retryCamera() {
        this.cameraError = undefined;
        this.startCamera();
    }

    closeScanner() {
        this.stopCamera();
        this.scannerOpen = false;
    }

    async toggleTorch() {
        const track = this.stream && this.stream.getVideoTracks()[0];
        if (!track) return;
        try {
            await track.applyConstraints({ advanced: [{ torch: !this.torchOn }] });
            this.torchOn = !this.torchOn;
        } catch {
            this.torchSupported = false;
        }
    }

    flipCamera() {
        this.facingMode = this.facingMode === 'environment' ? 'user' : 'environment';
        this.startCamera();
    }

    chooseFile() {
        this.refs.file.click();
    }

    async handleFile(event) {
        const file = event.target.files && event.target.files[0];
        event.target.value = '';
        if (!file) return;
        if (file.size > MAX_UPLOAD_BYTES) { this.cameraError = TOO_LARGE; return; }
        try {
            await this.ensureJsQr();
            const code = await this.decodeImage(file);
            if (!code) { this.cameraError = NO_CODE; return; }
            this.stopCamera();
            this.detected = true;
            await this.handleCode(code);
            this.scannerOpen = false;
            this.detected = false;
        } catch {
            this.cameraError = NO_CODE;
        }
    }

    decodeImage(file) {
        return new Promise((resolve, reject) => {
            const url = URL.createObjectURL(file);
            const img = new Image();
            img.onload = () => {
                const scale = Math.min(1, MAX_UPLOAD_SIDE / Math.max(img.width, img.height));
                const canvas = this.refs.canvas;
                canvas.width = Math.round(img.width * scale);
                canvas.height = Math.round(img.height * scale);
                const ctx = canvas.getContext('2d', { willReadFrequently: true });
                ctx.drawImage(img, 0, 0, canvas.width, canvas.height);
                const data = ctx.getImageData(0, 0, canvas.width, canvas.height);
                URL.revokeObjectURL(url);
                const found = window.jsQR(data.data, data.width, data.height, { inversionAttempts: 'attemptBoth' });
                resolve(found ? found.data : null);
            };
            img.onerror = () => { URL.revokeObjectURL(url); reject(new Error('image')); };
            img.src = url;
        });
    }

    /** One detected code -> one server request (retried once with the same scan id on network loss). */
    async handleCode(text) {
        if (!text || this.requestInFlight) return;
        this.requestInFlight = true;
        try {
            let res;
            try {
                res = await scan({ qrText: text, scanId: this.scanId });
            } catch (e) {
                if (!this.isNetworkError(e)) throw e;
                this.toast(RETRY, 'warning');
                res = await scan({ qrText: text, scanId: this.scanId });   // same scan id: same outcome
            }
            this.showStage(res);
        } catch (e) {
            this.showStage({ stage: STAGE.ERROR, message: ERROR.replace('{0}', this.message(e)) });
        } finally {
            this.requestInFlight = false;
        }
    }

    showStage(res) {
        this.result = { ...res, visit: res.visit ? this.decorate(res.visit) : null };
        if (res.completionFields && res.completionFields.length) this.completionFields = res.completionFields;
        this.showResult = true;
        if (res.stage === STAGE.COMPLETED && window.navigator.vibrate) window.navigator.vibrate([60, 40, 120]);
        this.loadVisits();
    }

    get isCompleted() { return this.result && this.result.stage === STAGE.COMPLETED; }
    get resultKind() {
        const st = this.result && this.result.stage;
        if (st === STAGE.COMPLETED) return 'success';
        if (st === STAGE.ALREADY_COMPLETED) return 'info';
        if (st === STAGE.EXPIRED) return 'muted';
        return 'error';
    }
    get resultTitle() { return this.isCompleted ? VISIT_COMPLETED : CAMERA_TITLE; }
    get resultHeroClass() { return 'hero hero-' + this.resultKind; }
    get resultIcon() {
        return { info: 'utility:clock', muted: 'utility:lock', error: 'utility:warning' }[this.resultKind];
    }
    get resultCanAddOutcome() {
        return this.result && this.result.visit && this.result.visit.outcomePending === true;
    }
    get todayDate() { return this.today; }
    get submitLabel() { return this.submitting ? COMPLETING : SAVE_OUTCOME; }

    closeResult() {
        this.showResult = false;
        this.result = undefined;
    }

    // ------------------------------------------------------------------ drawer (same as GRE)
    get drawerOpen() { return this.showResult || this.showForm; }
    get overlayClass() { return 'overlay'; }
    get drawerClass() { return 'drawer'; }
    get drawerTitle() { return this.showForm ? this.labels.outcomeTitle : this.resultTitle; }
    get drawerSubtitle() {
        const v = this.showForm ? this.outcomeVisit : (this.result && this.result.visit);
        return v ? [v.name, v.customer].filter((x) => x).join(' · ') : '';
    }
    get drawerIcon() {
        if (this.showForm) return 'utility:edit_form';
        return { success: 'utility:success', info: 'utility:clock', muted: 'utility:lock', error: 'utility:warning' }[this.resultKind];
    }
    get drawerIconClass() {
        if (this.showForm) return 'drawer__icon drawer__icon_purple';
        return 'drawer__icon drawer__icon_' + ({ success: 'green', info: 'purple', muted: 'blue', error: 'pink' }[this.resultKind]);
    }

    closeDrawer() {
        if (this.submitting) return;
        if (this.showForm) this.cancelForm();
        else this.closeResult();
    }

    handleOverlay() { this.closeDrawer(); }

    handleDrawerKey(event) {
        if (event.key === 'Escape') this.closeDrawer();
    }

    renderedCallback() {
        // The drawer is fixed to the visible screen: it opens where the user is. The page behind
        // does not scroll while it is open, and keeps its scroll position when it closes.
        const open = this.drawerOpen;
        if (open !== this.drawerWasOpen) {
            this.drawerWasOpen = open;
            try { document.body.style.overflow = open ? 'hidden' : ''; } catch { /* not available */ }
            if (open) {
                const panel = this.template.querySelector('.drawer');
                if (panel && panel.focus) panel.focus({ preventScroll: true });
            } else {
                this.restoreFocus();
            }
        }
        // drawer and camera window: keep them on the visible screen while either is open
        if (open || this.scannerOpen) {
            this.pinToScreen();
            this.startPinning();
        } else {
            this.stopPinning();
        }
    }

    /**
     * Inside some Salesforce page containers (mobile app, mobile browser) "fixed" is measured from
     * the top of the container instead of the screen, so a panel opened lower down the page would
     * appear at the top of the page. This moves each fixed layer (data-pin) back onto the visible
     * screen. Where fixed works normally the layer is already at the top of the screen: no change.
     */
    pinToScreen() {
        this.template.querySelectorAll('[data-pin]').forEach((el) => {
            const offset = el.getBoundingClientRect().top;
            if (Math.abs(offset) < 1) return;
            const top = parseFloat(window.getComputedStyle(el).top) || 0;
            el.style.top = (top - offset) + 'px';
            el.style.bottom = 'auto';
            el.style.height = window.innerHeight + 'px';
        });
    }

    /** Re-pin when the page behind scrolls or the screen size changes (capture: any scroller). */
    startPinning() {
        if (this.pinHandler) return;
        this.pinHandler = () => {
            if (this.pinFrame) return;
            // one re-pin per frame while the page scrolls
            // eslint-disable-next-line @lwc/lwc/no-async-operation
            this.pinFrame = window.requestAnimationFrame(() => {
                this.pinFrame = null;
                this.pinToScreen();
            });
        };
        window.addEventListener('scroll', this.pinHandler, true);
        window.addEventListener('resize', this.pinHandler);
    }

    stopPinning() {
        if (!this.pinHandler) return;
        window.removeEventListener('scroll', this.pinHandler, true);
        window.removeEventListener('resize', this.pinHandler);
        if (this.pinFrame) window.cancelAnimationFrame(this.pinFrame);
        this.pinFrame = null;
        this.pinHandler = null;
    }

    /** After the drawer closes: back to the button that opened it, without moving the page. */
    restoreFocus() {
        const id = this.returnFocusId;
        this.returnFocusId = null;
        if (!id) return;
        const buttons = [...this.template.querySelectorAll('button[data-id]')].filter((b) => b.dataset.id === id);
        const target = buttons.find((b) => b.getClientRects().length > 0) || buttons[0];
        if (target && target.focus) target.focus({ preventScroll: true });
    }

    // ------------------------------------------------------------------ outcome (later)
    /** "Add Outcome now" in the scan popup. */
    addOutcomeFromResult() {
        const v = this.result && this.result.visit;
        this.closeResult();
        if (v) this.openOutcomeFor(v);
    }

    /** Outcome button in the list (desktop table or mobile card). */
    openOutcome(event) {
        event.stopPropagation();
        const v = this.rows.find((r) => r.id === event.currentTarget.dataset.id);
        if (v) {
            this.returnFocusId = v.id;
            this.openOutcomeFor(v);
        }
    }

    openOutcomeFor(v) {
        this.outcomeVisit = v;
        this.formError = undefined;
        this.formCleared = false;
        this.showForm = true;
        this.loadInventory(v.id);   // Block and Unit Shown (2026-12-10, Basavaraju H S)
        this.setNextAction(undefined);   // Next Action (2026-12-10, Basavaraju H S): no card until one is chosen
    }

    cancelForm() {
        this.showForm = false;
        this.outcomeVisit = undefined;
    }

    // The outcome inputs always start empty: nothing saved on the visit is shown in them.
    // (only on the first load of each opened form, so nothing the user typed is ever cleared)
    clearFormInputs() {
        if (this.formCleared) return;
        this.formCleared = true;
        this.template.querySelectorAll('lightning-input-field').forEach((f) => { f.value = null; });
    }

    submitForm() {
        if (this.submitting) return;
        const inputs = [...this.template.querySelectorAll('lightning-input-field')];
        const valid = inputs.reduce((ok, f) => (typeof f.reportValidity !== 'function' || f.reportValidity() !== false) && ok, true);
        if (!valid) return;
        const values = {};
        inputs.forEach((f) => { values[f.fieldName] = f.value; });
        // Block and Unit Shown (2026-12-10, Basavaraju H S): checked here, and again in Apex
        if (!this.addInventoryValues(values)) return;
        // Next Action (2026-12-10, Basavaraju H S): follow-up / re-visit date checked here, and again in Apex
        if (!this.addNextActionValues(values)) return;
        this.doSave(values);
    }

    async doSave(values) {
        this.submitting = true;
        this.formError = undefined;
        try {
            let res;
            try {
                res = await saveOutcome({ visitId: this.outcomeVisit.id, values });
            } catch (e) {
                if (!this.isNetworkError(e)) throw e;
                this.toast(RETRY, 'warning');
                res = await saveOutcome({ visitId: this.outcomeVisit.id, values });
            }
            if (res.stage === STAGE.OUTCOME_SAVED) {
                this.showForm = false;
                this.outcomeVisit = undefined;
                this.toast(res.message, 'success');
                this.loadVisits();
            } else {
                this.formError = res.message;
            }
        } catch (e) {
            this.formError = this.message(e);
        } finally {
            this.submitting = false;
        }
    }

    // ------------------------------------------------------------------ Block and Unit Shown
    // 2026-12-10  Basavaraju H S
    // The outcome drawer also records the Block (apartments only) and the Unit shown to the customer.
    // Lists: SiteVisitCheckInService.visitInventory / visitUnits. saveOutcome checks the choice again.

    /** Loads the dropdowns of the visit opened in the drawer; an answer for another visit is ignored. */
    async loadInventory(visitId) {
        this.inventory = undefined;
        this.inventoryUnits = [];
        this.inventoryBlockId = undefined;
        this.inventoryUnitId = undefined;
        this.inventoryLoading = true;
        const current = () => this.outcomeVisit && this.outcomeVisit.id === visitId;
        try {
            const inventory = await visitInventory({ visitId });
            if (!current() || !inventory) return;
            this.inventory = inventory;
            this.inventoryUnits = inventory.units || [];
            this.inventoryBlockId = inventory.blockId || undefined;
            this.inventoryUnitId = inventory.unitId || undefined;
        } catch (e) {
            if (current()) this.formError = this.message(e);
        } finally {
            if (current()) this.inventoryLoading = false;
        }
    }

    /** A new Block clears the Unit and loads that Block's units. */
    async handleInventoryBlock(event) {
        const blockId = event.detail.value;
        const visitId = this.outcomeVisit && this.outcomeVisit.id;
        this.inventoryBlockId = blockId;
        this.inventoryUnitId = undefined;
        this.inventoryUnits = [];
        this.formError = undefined;
        if (!blockId || !visitId) return;
        this.inventoryLoading = true;
        try {
            const units = await visitUnits({ visitId, blockId });
            if (this.inventoryBlockId === blockId) this.inventoryUnits = units || [];
        } catch (e) {
            if (this.inventoryBlockId === blockId) this.formError = this.message(e);
        } finally {
            if (this.inventoryBlockId === blockId) this.inventoryLoading = false;
        }
    }

    handleInventoryUnit(event) {
        this.inventoryUnitId = event.detail.value;
        this.formError = undefined;
    }

    get showInventoryBlock() {
        return !!(this.inventory && this.inventory.needsBlock && this.inventory.blocks && this.inventory.blocks.length);
    }

    get inventoryUnitDisabled() {
        return this.inventoryLoading || !this.inventoryUnits.length;
    }

    get showInventoryNoUnits() {
        return !!this.inventoryBlockId && !this.inventoryLoading && !this.inventoryUnits.length;
    }

    /** Adds Block / Unit Shown to the outcome values; false (with a message) while loading or when one is missing. */
    addInventoryValues(values) {
        if (this.inventoryLoading) return false;
        const inventory = this.inventory;
        if (inventory && inventory.unitRequired) {
            const boxes = [...this.template.querySelectorAll('lightning-combobox[data-inventory]')];
            const valid = boxes.reduce((ok, b) => (typeof b.reportValidity !== 'function' || b.reportValidity() !== false) && ok, true);
            if (!valid || (inventory.needsBlock && !this.inventoryBlockId) || !this.inventoryUnitId) {
                this.formError = this.inventoryLabels.unitRequired;
                return false;
            }
        }
        values.Block__c = this.inventoryBlockId || null;
        values.Unit_Shown__c = this.inventoryUnitId || null;
        return true;
    }

    // ------------------------------------------------------------------ Next Action
    // 2026-12-10  Basavaraju H S
    // As the Call / Update popup (leadCallCustomer): Follow-up Call -> Next Follow-Up Date (optional; date and time
    // together, in the future), Re-visit -> Site Visit Date & Time (required, in the future). Sent to saveOutcome as
    // nextFollowUp / followUpSubject / siteVisitAt (ISO date-time); Apex creates the Follow-Up / the next visit.

    /** Next Action changed in the outcome inputs (value from the event, else from the field: laptop and phone). */
    handleCompletionField(event) {
        const field = event.target;
        if (!field || field.fieldName !== NEXT_ACTION_FIELD.fieldApiName) return;
        const value = event.detail && event.detail.value !== undefined ? event.detail.value : field.value;
        this.setNextAction(value);
    }

    /** The outcome fields, each marked when it is Next Action (its card is drawn directly below it). */
    get completionFieldItems() {
        return (this.completionFields || []).map((f) => ({ ...f, isNextAction: f.name === NEXT_ACTION_FIELD.fieldApiName }));
    }

    /** Shows the card of the chosen Next Action; a different card starts empty. */
    setNextAction(value) {
        let card;
        if (value && value === NEXT_ACTION_FOLLOW_UP) card = 'FOLLOW_UP';
        else if (value && value === NEXT_ACTION_REVISIT) card = 'REVISIT';
        if (card !== this.nextActionCard) {
            this.fuDate = undefined;
            this.fuTime = undefined;
            this.fuSubject = undefined;
            this.visitDate = undefined;
            this.visitTime = undefined;
            // 2026-12-11 Basavaraju H S: the Project picker starts on the visit's project
            const visitProjectId = (this.outcomeVisit && this.outcomeVisit.projectId) || undefined;
            this.fuProject = visitProjectId;
            this.visitProject = visitProjectId;
        }
        if (card) this.loadProjects();   // 2026-12-11 Basavaraju H S: the list the Filters panel uses, loaded once
        this.nextActionCard = card;
    }

    /** Project picker options of the cards: every project the user can see (2026-12-11, Basavaraju H S). */
    get nextActionProjectOptions() {
        return (this.projectOptions || []).map((p) => ({ label: p.name, value: p.id }));
    }

    /** Date / time / subject inputs of the cards (data-name = the property). */
    handleNextActionInput(event) {
        this[event.target.dataset.name] = event.detail.value;
        this.formError = undefined;
        this.setDateError('');   // 2026-12-11: a new value clears the error under the Date field
    }

    /** Message under the Date field of the shown card (empty = no error). */
    setDateError(message) {
        const input = this.template.querySelector('lightning-input[data-date]');
        if (input && typeof input.setCustomValidity === 'function') {
            input.setCustomValidity(message);
            if (typeof input.reportValidity === 'function') input.reportValidity();
        }
    }

    get showFollowUpCard() {
        return this.nextActionCard === 'FOLLOW_UP';
    }

    get showRevisitCard() {
        return this.nextActionCard === 'REVISIT';
    }

    get nextActionMinDate() {
        return new Date().toISOString().slice(0, 10);
    }

    /** Adds the follow-up / re-visit date to the outcome values; false (with a message) when it cannot be saved. */
    addNextActionValues(values) {
        const card = this.nextActionCard;
        if (!card) return true;
        const followUp = card === 'FOLLOW_UP';
        const date = followUp ? this.fuDate : this.visitDate;
        const time = followUp ? this.fuTime : this.visitTime;
        if (followUp && !date && !time) return true; // the follow-up is optional
        const at = date && time ? this.toIsoDateTime(date, time) : null;
        if (!at) {
            this.formError = followUp ? NA_FOLLOW_UP_REQUIRED : NA_SITE_VISIT_REQUIRED;
            this.setDateError(this.formError);
            return false;
        }
        if (new Date(at).getTime() < Date.now()) {
            this.formError = followUp ? NA_FOLLOW_UP_PAST : NA_SITE_VISIT_PAST;
            this.setDateError(this.formError);
            return false;
        }
        // 2026-12-11 Basavaraju H S: the re-visit needs a project
        if (!followUp && !this.visitProject) {
            this.formError = NA_PROJECT_REQUIRED;
            const picker = this.template.querySelector('lightning-combobox[data-name="visitProject"]');
            if (picker && typeof picker.reportValidity === 'function') picker.reportValidity();
            return false;
        }
        if (followUp) {
            values.nextFollowUp = at;
            values.followUpSubject = this.fuSubject || null;
            values.followUpProject = this.fuProject || null;   // 2026-12-11 Basavaraju H S
        } else {
            values.siteVisitAt = at;
            values.visitProject = this.visitProject;           // 2026-12-11 Basavaraju H S
        }
        return true;
    }

    /** Local date + time -> ISO date-time (same as leadCallCustomer.nextFollowUp); invalid = null. */
    toIsoDateTime(date, time) {
        const d = new Date(date + 'T' + time);
        return isNaN(d.getTime()) ? null : d.toISOString();
    }

    // ------------------------------------------------------------------ helpers
    isNetworkError(e) {
        return !e || e.status === 0 || !e.body;
    }

    message(e) {
        if (!e) return '';
        if (e.body) {
            if (Array.isArray(e.body)) return e.body.map((x) => x.message).join(' ');
            if (e.body.pageErrors && e.body.pageErrors.length) return e.body.pageErrors.map((x) => x.message).join(' ');
            if (e.body.message) return e.body.message;
        }
        return e.message || String(e);
    }

    toast(title, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, variant }));
    }
}