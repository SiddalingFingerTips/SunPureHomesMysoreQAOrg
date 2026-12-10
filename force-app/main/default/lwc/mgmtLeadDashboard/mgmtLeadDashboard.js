import { LightningElement, track } from 'lwc';
import getLeadSection from '@salesforce/apex/MgmtLeadSectionController.getLeadSection';
import getLeadDrill from '@salesforce/apex/MgmtLeadSectionController.getLeadDrill';
import getEngagementDrill from '@salesforce/apex/MgmtLeadSectionController.getEngagementDrill';
import getSiteVisitDrill from '@salesforce/apex/MgmtLeadSectionController.getSiteVisitDrill';
import getTeamSection from '@salesforce/apex/MgmtTeamSectionController.getTeamSection';
import getTeamDrill from '@salesforce/apex/MgmtTeamSectionController.getTeamDrill';
import getEscalations from '@salesforce/apex/MgmtTeamSectionController.getEscalations';
import getDetailRecords from '@salesforce/apex/AdminDashboardController.getDetailRecords';
import getSourceMatrix from '@salesforce/apex/MgmtSourceMatrixController.getSourceMatrix';
import getBookingDrill from '@salesforce/apex/MgmtTeamSectionController.getBookingDrill';

const PERIOD_PILL = { today: 'TODAY', week: 'THIS WEEK', month: 'THIS MONTH' };

const PERIODS = [
    { value: 'today', label: 'Today' },
    { value: 'week', label: 'Weekly' },
    { value: 'month', label: 'Monthly' }
];

const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December'];

const PALETTE = ['#4f6bed', '#22a860', '#8a5bd6', '#f2a93b', '#e2543e',
    '#12b5a5', '#d05ca8', '#6b7690', '#3fb6e8', '#b8c22e'];

const MS_DAY = 86400000;


const PSM_METRICS = [
    { key: 'leads', label: 'Total Leads' },
    { key: 'followUp', label: 'Follow-up' },
    { key: 'rnr', label: 'RnR' },
    { key: 'interestedSV', label: 'Interested In SV' },
    { key: 'svDone', label: 'SV Done' },
    { key: 'svScheduled', label: 'SV Scheduled' },
    { key: 'sale', label: 'Bookings' },
    { key: 'notInterested', label: 'Not Interested' },
    { key: 'poor', label: 'Poor' },
    { key: 'leadToSvPct', label: 'Lead \u2192 SV %', pct: true },
    { key: 'svToSalePct', label: 'SV \u2192 Booking %', pct: true },
    { key: 'leadToBookingPct', label: 'Lead \u2192 Booking %', pct: true }
];
export default class MgmtLeadDashboard extends LightningElement {

    @track period = 'today';
    @track isLoading = false;
    @track loadError;

    @track weekFrom;
    @track weekTo;
    @track selMonth;
    @track selYear;

    @track totalLeads = 0;
    @track newLeads = 0;
    @track contacted = 0;
    @track interested = 0;
    @track notInterested = 0;

    @track svScheduled = 0;
    @track svDone = 0;
    @track rnr = 0;
    @track followUp = 0;
    @track poor = 0;

    @track statusSplit = [];
    @track sourceSplit = [];
    @track citySplit = [];
    @track ratingSplit = [];   // ★ ADD

    @track statusDonut = '';
    @track sourceDonut = '';
    @track cityDonut = '';
    @track ratingDonut = '';   // ★ ADD

    @track windowFrom = '';
    @track windowTo = '';
    @track asOf = '';

    // drill modal state
    @track drillOpen = false;
    @track drillLoading = false;
    @track drillTitle = '';
    @track drillSearch = '';
    _drillAll = [];              // unfiltered rows
    @track drillRows = [];
    @track drillKind = 'lead';    // ★ ADD — tracks which drill type is open    // filtered rows shown




    @track activeTab = 'coord';       // coord | mgr (Team Performance list)
    @track byTab = 'coord';           // coord | mgr (By Team Member cards)

    @track coordinators = [];
    @track coordTotal = {};
    @track managers = [];
    @track mgrTotal = {};

    @track rnrByOwner = [];
    @track notIntByOwner = [];
    @track svLostByOwner = [];

    @track esc = {};
    @track attnRole = 'coordinator';
    @track activeAlertTab = 'notContacted';
    _escFromIso = null; _escToIso = null;

    @track escDrillOpen = false;
    @track escDrillLoading = false;
    @track escDrillTitle = '';
    @track escDrillSearch = '';
    @track escDrillError = null;
    _escDrillAll = [];

    _matrix = { sources: [], projects: [], grand: null };
    @track psmExpanded = {};
    connectedCallback() {
        const now = new Date();
        this.weekFrom = this._iso(now);
        this.weekTo = this._iso(new Date(now.getTime() + 6 * MS_DAY));
        this.selMonth = now.getMonth() + 1;
        this.selYear = now.getFullYear();
        this.load();
    }

    _iso(d) { return d.toISOString().slice(0, 10); }

    _windowParams() {
        return {
            period: this.period,
            weekFrom: this.period === 'week' ? this.weekFrom : null,
            weekTo: this.period === 'week' ? this.weekTo : null,
            selMonth: this.period === 'month' ? this.selMonth : null,
            selYear: this.period === 'month' ? this.selYear : null
        };
    }

    /* ── filter UI state ────────────────────────────────────────────── */

    get periodButtons() {
        return PERIODS.map(p => ({
            ...p,
            cls: 'seg-btn' + (p.value === this.period ? ' seg-btn-active' : '')
        }));
    }
    get showWeekFilter() { return this.period === 'week'; }
    get showMonthFilter() { return this.period === 'month'; }

    get monthOptions() {
        return MONTHS.map((m, i) => ({
            label: m, value: String(i + 1),
            selected: (i + 1) === Number(this.selMonth)
        }));
    }
    get yearOptions() {
        const y = new Date().getFullYear();
        return [y - 2, y - 1, y].map(v => ({
            label: String(v), value: String(v),
            selected: v === Number(this.selYear)
        }));
    }


    /* ── Team Performance: tab toggles ──────────────────────────────── */

    get perfTabs() {
        return [
            {
                value: 'coord', label: 'Sales Coordinators',
                cls: 'tab-btn' + (this.activeTab === 'coord' ? ' tab-active' : '')
            },
            {
                value: 'mgr', label: 'Sales Managers',
                cls: 'tab-btn' + (this.activeTab === 'mgr' ? ' tab-active' : '')
            }
        ];
    }
    get byTabs() {
        return [
            {
                value: 'coord', label: 'Sales Coordinator',
                cls: 'tab-btn' + (this.byTab === 'coord' ? ' tab-active' : '')
            },
            {
                value: 'mgr', label: 'Sales Manager',
                cls: 'tab-btn' + (this.byTab === 'mgr' ? ' tab-active' : '')
            }
        ];
    }
    handlePerfTab(event) { this.activeTab = event.currentTarget.dataset.tab; }
    handleByTab(event) { this.byTab = event.currentTarget.dataset.tab; }

    get showCoord() { return this.activeTab === 'coord'; }
    get showMgr() { return this.activeTab === 'mgr'; }
    get showByCoord() { return this.byTab === 'coord'; }
    get showByMgr() { return this.byTab === 'mgr'; }

    get periodPill() { return PERIOD_PILL[this.period] || 'TODAY'; }
    get hasCoords() { return this.coordinators.length > 0; }
    get hasMgrs() { return this.managers.length > 0; }

    /* ── Team Performance: drill (renamed — lead drill already uses drillOpen/_openDrill) ── */

    @track teamDrillOpen = false;
    @track teamDrillLoading = false;
    @track teamDrillTitle = '';
    @track teamDrillSearch = '';
    _teamDrillAll = [];
    @track teamDrillRows = [];

    handleTeamViewAll() { this._openTeamDrill('All leads in period', 'all', null, null); }
    handleMemberClick(event) {
        const name = event.currentTarget.dataset.owner;
        if (!name) return;
        if (name === '__ALL__') {
            this._openTeamDrill('All leads in period', 'all', null, null);
        } else {
            this._openTeamDrill('Leads — ' + name, 'owner', name, null);
        }
    }
    handleChipClick(event) {
        event.stopPropagation();
        const name = event.currentTarget.dataset.owner;
        const cat = event.currentTarget.dataset.cat;
        const label = event.currentTarget.dataset.label;
        if (!name) return;
        if (name === '__ALL__') {
            this._openTeamDrill(label + ' — All', 'all', null, cat);
        } else {
            this._openTeamDrill(label + ' — ' + name, 'owner', name, cat);
        }
    }
    closeTeamDrill() {
        this.teamDrillOpen = false;
        this.teamDrillRows = [];
        this._teamDrillAll = [];
        this.teamDrillSearch = '';
    }


    async handleSvChipClick(event) {
        event.stopPropagation();
        const name = event.currentTarget.dataset.owner;
        const ft = event.currentTarget.dataset.ft;
        const label = event.currentTarget.dataset.label;
        const scope = event.currentTarget.dataset.scope || 'sv';

        if (!name) return;
        this._lastTeamFilterType = ft;   // ★ ADD THIS LINE
        this.teamDrillTitle = label + ' — ' + (name === '__ALL__' ? 'All' : name);
        this.teamDrillOpen = true;
        this.teamDrillLoading = true;
        this.teamDrillSearch = '';
        this.teamDrillRows = [];
        this._teamDrillAll = [];
        try {
            const r = JSON.parse(await getSiteVisitDrill({
                ...this._windowParams(),
                filterType: ft,
                ownerName: name === '__ALL__' ? null : name,
                ownerScope: scope
            }));
            this._teamDrillAll = (r.rows || []).map((d, i) => ({
                ...d,
                key: d.id + '_' + i,
                recUrl: '/lightning/r/Site_Visit__c/' + d.svId + '/view'
            }));
            this.teamDrillRows = this._teamDrillAll;
        } catch (e) {
            console.error('SV drill load failed', e);
        } finally {
            this.teamDrillLoading = false;
        }
    }

    async handleBookingChipClick(event) {
        event.stopPropagation();
        const name = event.currentTarget.dataset.owner;
        const label = event.currentTarget.dataset.label;
        if (!name) return;
        this._lastTeamFilterType = 'booking';   // ★ ADD THIS LINE
        this.teamDrillTitle = label + ' — ' + (name === '__ALL__' ? 'All' : name);
        this.teamDrillOpen = true;
        this.teamDrillLoading = true;
        this.teamDrillSearch = '';
        this.teamDrillRows = [];
        this._teamDrillAll = [];
        try {
            const r = JSON.parse(await getBookingDrill({
                ...this._windowParams(),
                ownerName: name === '__ALL__' ? null : name
            }));
            this._teamDrillAll = (r.rows || []).map((d, i) => ({
                ...d,
                key: d.id + '_' + i,
                recUrl: '/lightning/r/Booking__c/' + d.id + '/view'
            }));
            this.teamDrillRows = this._teamDrillAll;
        } catch (e) {
            console.error('Booking drill load failed', e);
        } finally {
            this.teamDrillLoading = false;
        }
    }
    async _openTeamDrill(title, filterType, filterValue, category) {
        this._lastTeamFilterType = null;   // ★ ADD THIS LINE

        this.teamDrillTitle = title;
        this.teamDrillOpen = true;
        this.teamDrillLoading = true;
        this.teamDrillSearch = '';
        this.teamDrillRows = [];
        this._teamDrillAll = [];
        try {
            const r = JSON.parse(await getTeamDrill({
                ...this._windowParams(), filterType, filterValue, category: category || null
            }));
            this._teamDrillAll = (r.rows || []).map((d, i) => ({
                ...d,
                key: d.id + '_' + i,
                recUrl: '/lightning/r/Lead/' + d.id + '/view'
            }));
            this.teamDrillRows = this._teamDrillAll;
        } catch (e) {
            console.error('Team drill load failed', e);
        } finally {
            this.teamDrillLoading = false;
        }
    }

    handleTeamDrillSearch(event) {
        this.teamDrillSearch = (event.target.value || '').toLowerCase();
        if (!this.teamDrillSearch) { this.teamDrillRows = this._teamDrillAll; return; }
        const q = this.teamDrillSearch;
        this.teamDrillRows = this._teamDrillAll.filter(d =>
            (d.name && d.name.toLowerCase().includes(q)) ||
            (d.phone && d.phone.toLowerCase().includes(q)) ||
            (d.email && d.email.toLowerCase().includes(q)) ||
            (d.status && d.status.toLowerCase().includes(q)) ||
            (d.source && d.source.toLowerCase().includes(q))
        );
    }

    handleTeamDrillDownload() {
        try {
            const rows = this.teamDrillRows;
            if (!rows || !rows.length) return;

            const headers = ['Name', 'Phone', 'Project', 'City', 'Source', 'Status', 'Owner', 'Created'];
            const csvRows = rows.map(d => [
                d.name, d.phone, d.project, d.city, d.source, d.status, d.owner, d.created
            ]);
            const csvContent = this._toCsv(headers, csvRows);
            const dataUri = 'data:text/csv;charset=utf-8,' + encodeURIComponent('\uFEFF' + csvContent);

            const safeTitle = (this.teamDrillTitle || 'export').replace(/[^a-z0-9]+/gi, '_');
            const fileName = `${safeTitle}_${this._iso(new Date())}.csv`;

            const anchor = this.template.querySelector('.team-drill-hidden-anchor');
            if (!anchor) { console.error('Download anchor not found'); return; }
            anchor.href = dataUri;
            anchor.download = fileName;
            anchor.click();
        } catch (err) {
            console.error('CSV download failed:', err);
        }
    }

    get teamDrillCountLabel() {
        return this.teamDrillRows.length + ' of ' + this._teamDrillAll.length + ' records';
    }
    get teamDrillEmpty() { return !this.teamDrillLoading && this.teamDrillRows.length === 0; }

    /* ════════════════════════════════════════════════════════════════════
       ATTENTION — ESCALATIONS  (Today-only)
       ════════════════════════════════════════════════════════════════════ */
    get isEscToday() { return this.period === 'today'; }

    get isAttnCoord() { return this.attnRole === 'coordinator'; }
    get isAttnMgr() { return this.attnRole === 'manager'; }
    get attnCoordCss() { return 'team-tab' + (this.isAttnCoord ? ' on' : ''); }
    get attnMgrCss() { return 'team-tab' + (this.isAttnMgr ? ' on' : ''); }
    onAttnCoord() { this.attnRole = 'coordinator'; }
    onAttnMgr() {
        this.attnRole = 'manager';
        if (this.isAlertNC || this.isAlertMC) this.activeAlertTab = 'followup';
    }

    get isAlertNC() { return this.activeAlertTab === 'notContacted'; }
    get isAlertFU() { return this.activeAlertTab === 'followup'; }
    get isAlertOD() { return this.activeAlertTab === 'overdue'; }
    get isAlertMC() { return this.activeAlertTab === 'missedCalls'; }
    get alertNCCss() { return 'al-tab' + (this.isAlertNC ? ' on' : ''); }
    get alertFUCss() { return 'al-tab' + (this.isAlertFU ? ' on' : ''); }
    get alertODCss() { return 'al-tab' + (this.isAlertOD ? ' on' : ''); }
    get alertMCCss() { return 'al-tab' + (this.isAlertMC ? ' on' : ''); }
    onAlertNC() { this.activeAlertTab = 'notContacted'; }
    onAlertFU() { this.activeAlertTab = 'followup'; }
    onAlertOD() { this.activeAlertTab = 'overdue'; }
    onAlertMC() { this.activeAlertTab = 'missedCalls'; }

    get ncAlert() { return this.esc?.notContactedAlert || {}; }
    get fuAlert() { return (this.isAttnMgr ? this.esc?.followUpsAlertMgr : this.esc?.followUpsAlert) || {}; }
    get odAlert() { return (this.isAttnMgr ? this.esc?.overdueAlertMgr : this.esc?.overdueAlert) || {}; }
    get mcAlert() { return this.esc?.missedCallsAlert || {}; }

    get ncTotal() { return this.ncAlert?.totalCount ?? 0; }
    get fuTotal() { return this.fuAlert?.totalCount ?? 0; }
    get odTotal() { return this.odAlert?.totalCount ?? 0; }
    get mcTotal() { return this.mcAlert?.totalCount ?? 0; }

    get activeAlertData() {
        if (this.isAlertNC) return this.ncAlert;
        if (this.isAlertFU) return this.fuAlert;
        if (this.isAlertMC) return this.mcAlert;
        return this.odAlert;
    }
    get alertOwnerTitle() {
        return this.isAlertMC ? 'By Agent'
            : (this.isAttnMgr ? 'By Sales Manager' : 'By Sales Coordinator');
    }
    get alertOkLabel() { return this.isAlertMC ? 'No missed inbound calls ✓' : 'All clear ✓'; }

    get alertBuckets() {
        return (this.activeAlertData?.buckets || []).map(b => ({
            ...b,
            chipClass: `bkt-chip bkt-chip-${b.severity || 'grey'}${!b.count ? ' bkt-chip-empty' : ''}`
        }));
    }
    get alertOwners() {
        return (this.activeAlertData?.byOwner || []).slice()
            .sort((a, b) => (b.count || 0) - (a.count || 0))
            .map((r, i) => ({
                ...r,
                initials: this._ini(r.name),
                avStyle: this._avStyle(i),
                rowClass: r.critical ? 'own-row own-critical' : 'own-row',
                badgeClass: r.critical ? 'own-badge own-badge-red' : 'own-badge'
            }));
    }
    get alertRecords() {
        return (this.activeAlertData?.topRecords || []).map(r => ({
            ...r,
            dotClass: `rec-dot rec-${r.severity || 'grey'}`,
            ageClass: `rec-age rec-age-${r.severity || 'grey'}`
        }));
    }
    get hasAlertBuckets() { return (this.activeAlertData?.buckets || []).length > 0; }
    get hasAlertOwners() { return (this.activeAlertData?.byOwner || []).length > 0; }
    get hasAlertRecords() { return (this.activeAlertData?.topRecords || []).length > 0; }
    get noAlertRecords() { return !this.hasAlertRecords; }

    _ini(n) {
        return (n || '').split(' ').map(w => w[0] || '').join('').substring(0, 2).toUpperCase() || '?';
    }
    _avStyle(i) {
        const C = [
            ['#DBEAFE', '#1E40AF'], ['#DCFCE7', '#15803D'], ['#FEF3C7', '#92400E'],
            ['#F3E8FF', '#6B21A8'], ['#FEE2E2', '#991B1B'], ['#CCFBF1', '#0F766E'],
            ['#FFE4E6', '#9F1239'], ['#E0E7FF', '#3730A3']
        ];
        const c = C[i % C.length];
        return `background:${c[0]};color:${c[1]};`;
    }

    get alertViewType() {
        if (this.isAlertNC) return 'new';
        if (this.isAlertFU) return this.isAttnMgr ? 'alertFollowupMgr' : 'alertFollowup';
        if (this.isAlertMC) return 'alertMissed';
        return this.isAttnMgr ? 'alertOverdueMgr' : 'alertOverdue';
    }
    get alertViewLabel() {
        const who = this.isAttnMgr ? 'Managers' : 'Coordinators';
        if (this.isAlertNC) return 'Not Contacted — New Leads (today)';
        if (this.isAlertFU) return 'Follow-up Due Today · ' + who;
        if (this.isAlertMC) return 'Calls Missed Today (Inbound)';
        return 'Overdue Follow-ups · ' + who;
    }

    async onEscViewAll() {
        const type = this.alertViewType;
        const label = this.alertViewLabel;
        this.escDrillOpen = true;
        this.escDrillLoading = true;
        this.escDrillTitle = label;
        this.escDrillSearch = '';
        this.escDrillError = null;
        this._escDrillAll = [];
        try {
            const res = JSON.parse(await getDetailRecords({
                params: {
                    type,
                    period: 'today',
                    fromDate: this._escFromIso,
                    toDate: this._escToIso,
                    svScope: 'leadGen'
                }
            }));
            if (res.error) this.escDrillError = res.error;
            this._escDrillAll = (res.rows || []).map((r, i) => ({
                ...r,
                key: (r.id || 'row') + '_' + i,
                recordUrl: r.id ? '/lightning/r/' + r.id + '/view' : null,
                phoneShow: r.phone || '—',
                sourceShow: r.source || '—',
                statusShow: r.status || '—',
                respShow: r.custResponse || '—',
                ownerShow: r.owner || '—',
                cityShow: r.city || '—',
                projShow: r.project || '—',
                dateShow: r.createdDate || '—',
                recUrl: r.recUrl || null
            }));
        } catch (e) {
            this.escDrillError = e?.body?.message || e?.message || 'Failed to load';
        } finally {
            this.escDrillLoading = false;
        }
    }
    closeEscDrill() { this.escDrillOpen = false; this._escDrillAll = []; this.escDrillSearch = ''; }
    onEscDrillSearch(e) { this.escDrillSearch = (e.target.value || '').toLowerCase(); }

    handleEscDrillDownload() {
        try {
            const rows = this.escDrillRows;
            if (!rows || !rows.length) return;

            const headers = ['Name', 'Phone', 'Project', 'City', 'Source', 'Status', 'Response', 'Owner', 'Date'];
            const csvRows = rows.map(r => [
                r.name, r.phoneShow, r.projShow, r.cityShow,
                r.sourceShow, r.statusShow, r.respShow, r.ownerShow, r.dateShow
            ]);
            const csvContent = this._toCsv(headers, csvRows);
            const dataUri = 'data:text/csv;charset=utf-8,' + encodeURIComponent('\uFEFF' + csvContent);

            const safeTitle = (this.escDrillTitle || 'export').replace(/[^a-z0-9]+/gi, '_');
            const fileName = `${safeTitle}_${this._iso(new Date())}.csv`;

            const anchor = this.template.querySelector('.esc-drill-hidden-anchor');
            if (!anchor) { console.error('Download anchor not found'); return; }
            anchor.href = dataUri;
            anchor.download = fileName;
            anchor.click();
        } catch (err) {
            console.error('CSV download failed:', err);
        }
    }

    get escDrillRows() {
        const q = this.escDrillSearch;
        if (!q) return this._escDrillAll;
        return this._escDrillAll.filter(r =>
            [r.name, r.phone, r.source, r.owner, r.project, r.city, r.status]
                .some(v => (v || '').toLowerCase().includes(q)));
    }
    get escDrillEmpty() { return !this.escDrillLoading && this.escDrillRows.length === 0 && !this.escDrillError; }
    get escDrillCountLabel() { return this.escDrillRows.length + ' of ' + this._escDrillAll.length + ' records'; }

    handlePeriod(event) {
        const p = event.currentTarget.dataset.period;
        if (p && p !== this.period) { this.period = p; this.load(); }
    }
    handleWeekFrom(event) {
        this.weekFrom = event.target.value;
        if (this.weekFrom) {
            this.weekTo = this._iso(new Date(new Date(this.weekFrom).getTime() + 6 * MS_DAY));
            this.load();
        }
    }
    handleWeekTo(event) { this.weekTo = event.target.value; if (this.weekTo) this.load(); }
    handleMonth(event) { this.selMonth = Number(event.target.value); this.load(); }
    handleYear(event) { this.selYear = Number(event.target.value); this.load(); }
    handleRefresh() { this.load(); }

    /* ── data load ──────────────────────────────────────────────────── */

    async load() {
        this.isLoading = true;
        this.loadError = undefined;
        try {
            const r = JSON.parse(await getLeadSection(this._windowParams()));

            this.totalLeads = r.totalLeads || 0;
            this.newLeads = r.newLeads || 0;
            this.contacted = r.contacted || 0;
            this.interested = r.interested || 0;
            this.notInterested = r.notInterested || 0;

            this.svScheduled = r.svScheduled || 0;
            this.svDone = r.svDone || 0;
            this.rnr = r.rnr || 0;
            this.followUp = r.followUp || 0;
            this.poor = r.poor || 0;

            this.statusSplit = this._decorate(r.statusSplit);
            this.sourceSplit = this._decorate(r.sourceSplit);
            this.citySplit = this._decorate(r.citySplit);
            this.ratingSplit = this._decorate(r.ratingSplit);   // ★ ADD

            this.statusDonut = this._donutStyle(this.statusSplit);
            this.sourceDonut = this._donutStyle(this.sourceSplit);

            this.cityDonut = this._donutStyle(this.citySplit);
            this.ratingDonut = this._donutStyle(this.ratingSplit);   // ★ ADD

            this.windowFrom = r.windowFrom || '';
            this.windowTo = r.windowTo || '';
            this.asOf = new Date().toLocaleTimeString('en-IN', {
                hour: '2-digit', minute: '2-digit', timeZone: 'Asia/Kolkata'
            });

            const tr = JSON.parse(await getTeamSection(this._windowParams()));

            this.coordinators = this._rankCoords(tr.coordinators || []);
            this.coordTotal = this._coordTotals(tr.coordinators || []);
            this.managers = this._rankMgrs(tr.managers || []);
            this.mgrTotal = this._mgrTotals(tr.managers || []);

            this.rnrByOwner = this._decorateOwners(tr.rnrByOwner);
            this.notIntByOwner = this._decorateOwners(tr.notIntByOwner);
            this.svLostByOwner = this._decorateOwners(tr.svLostByOwner);

            if (this.period === 'today') {
                try {
                    const e = JSON.parse(await getEscalations(this._windowParams()));
                    this.esc = e || {};
                    this._escFromIso = e.fromIso || null;
                    this._escToIso = e.toIso || null;
                } catch (ee) {
                    console.error('Escalation load failed', ee);
                    this.esc = {};
                }
            } else {
                this.esc = {};
            }

            if (tr.errors && tr.errors.length) {
                console.warn('Team section partial errors:', tr.errors);
            }

            const sr = JSON.parse(await getSourceMatrix(this._windowParams()));
            this._matrix = {
                sources: sr.sources || [],
                projects: sr.projects || [],
                grand: sr.grand || null
            };
            if (sr.errors && sr.errors.length) {
                console.warn('Source matrix partial errors:', sr.errors);
            }

            if (r.errors && r.errors.length) {
                // eslint-disable-next-line no-console
                console.warn('Lead section partial errors:', r.errors);
            }
        } catch (e) {
            this.loadError = e?.body?.message || e?.message || 'Unknown error';
        } finally {
            this.isLoading = false;
        }
    }

    _decorate(rows) {
        return (rows || []).map((r, i) => ({
            ...r,
            key: r.label + '_' + i,
            dotStyle: `background:${PALETTE[i % PALETTE.length]};`
        }));
    }

    _toCsv(headers, rows) {
        const esc = (val) => {
            const s = (val === null || val === undefined) ? '' : String(val);
            return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
        };
        return [headers, ...rows].map(row => row.map(esc).join(',')).join('\r\n');
    }

    _donutStyle(rows) {
        const base = 'width:9.5rem;height:9.5rem;border-radius:50%;position:relative;flex-shrink:0;';
        const total = rows.reduce((s, r) => s + r.count, 0);
        if (!total) return base + 'background:#eef1f7;';
        let acc = 0;
        const stops = rows.map((r, i) => {
            const from = (acc / total) * 360;
            acc += r.count;
            const to = (acc / total) * 360;
            return `${PALETTE[i % PALETTE.length]} ${from.toFixed(1)}deg ${to.toFixed(1)}deg`;
        });
        return base + `background:conic-gradient(${stops.join(',')});`;
    }

    /* ── drill-down: tiles / View all / legend rows ─────────────────── */

    _rankSets(rows) {
        if (rows.length < 2) return { topSet: new Set(), botSet: new Set() };
        const ranked = [...rows].sort((a, b) => b.convPct - a.convPct);
        const topSet = new Set(ranked.slice(0, 2).map(x => x.name));
        const botSet = new Set(ranked.slice(-2).map(x => x.name));
        for (const n of [...topSet]) {
            if (botSet.has(n)) { topSet.delete(n); botSet.delete(n); }
        }
        return { topSet, botSet };
    }

    _rankCoords(rows) {
        const { topSet, botSet } = this._rankSets(rows);
        return rows.map((c, i) => ({
            ...c,
            key: c.name + '_' + i,
            initials: c.name.split(' ').map(x => x[0]).join('').slice(0, 2).toUpperCase(),
            rowCls: 'member-row row-click'
                + (topSet.has(c.name) ? ' rank-top' : '')
                + (botSet.has(c.name) ? ' rank-bottom' : ''),
            barStyle: `width:${c.convPct}%;`
        }));
    }

    _rankMgrs(rows) {
        const { topSet, botSet } = this._rankSets(rows);
        return rows.map((m, i) => ({
            ...m,
            key: m.name + '_' + i,
            initials: m.name.split(' ').map(x => x[0]).join('').slice(0, 2).toUpperCase(),
            open: Math.max(0, (m.scheduled || 0) - (m.svDone || 0)
                - (m.cancelled || 0) - (m.lost || 0)),
            rowCls: 'member-row row-click'
                + (topSet.has(m.name) ? ' rank-top' : '')
                + (botSet.has(m.name) ? ' rank-bottom' : ''),
            barStyle: `width:${m.convPct}%;`
        }));
    }

    _coordTotals(rows) {
        const t = {
            assigned: 0, notContacted: 0, followUp: 0, rnr: 0, interestedSV: 0,
            notInterested: 0, poor: 0, svScheduled: 0, svDone: 0
        };
        rows.forEach(c => {
            t.assigned += c.assigned || 0;
            t.notContacted += c.notContacted || 0;
            t.followUp += c.followUp || 0;
            t.rnr += c.rnr || 0;
            t.interestedSV += c.interestedSV || 0;
            t.notInterested += c.notInterested || 0;
            t.poor += c.poor || 0;
            t.svScheduled += c.svScheduled || 0;
            t.svDone += c.svDone || 0;
        });
        t.count = rows.length;
        t.convPct = t.assigned > 0 ? Math.round(100 * t.svDone / t.assigned) : 0;
        t.barStyle = `width:${t.convPct}%;`;
        return t;
    }
    _mgrTotals(rows) {
        const t = { scheduled: 0, svDone: 0, cancelled: 0, lost: 0, bookings: 0, open: 0 };
        rows.forEach(m => {
            t.scheduled += m.scheduled || 0;
            t.svDone += m.svDone || 0;
            t.cancelled += m.cancelled || 0;
            t.lost += m.lost || 0;
            t.bookings += m.bookings || 0;
            t.open += Math.max(0, (m.scheduled || 0) - (m.svDone || 0) - (m.cancelled || 0) - (m.lost || 0));
        });
        t.count = rows.length;
        t.convPct = t.svDone > 0 ? Math.round(100 * t.bookings / t.svDone) : 0;
        t.barStyle = `width:${t.convPct}%;`;
        return t;
    }

    _decorateOwners(rows) {
        return (rows || []).map((o, i) => ({
            ...o,
            key: o.name + '_' + i,
            countCls: 'owner-count' + (o.critical ? ' owner-count-crit' : '')
        }));
    }

    handleRatingClick(event) {
        const v = event.currentTarget.dataset.value;
        if (v) this._openDrill('Leads — Rating: ' + v, 'rating', v);
    }

    get hasRatingRows() { return this.ratingSplit.length > 0; }

    handleTileClick(event) {
        const spec = event.currentTarget.dataset.drill;
        if (!spec) return;
        const [type, value, title] = spec.split('|');
        if (type === 'svdrill') {
            this._openDrill(title, value, null, 'sv');
        } else if (type === 'engagement') {
            this._openDrill(title, value, null, 'engagement');
        } else {
            this._openDrill(title, type, value || null, 'lead');
        }
    }
    handleViewAllLeads() {
        this._openDrill('Total Leads', 'all', null);
    }
    handleStatusClick(event) {
        const v = event.currentTarget.dataset.value;
        if (v) this._openDrill('Leads — Status: ' + v, 'status', v);
    }
    handleSourceClick(event) {
        const v = event.currentTarget.dataset.value;
        if (v) this._openDrill('Leads — Source: ' + v, 'source', v);
    }
    handleCityClick(event) {
        const v = event.currentTarget.dataset.value;
        if (v) this._openDrill('Leads — City: ' + v, 'city', v);
    }
    closeDrill() { this.drillOpen = false; this.drillRows = []; this._drillAll = []; this.drillSearch = ''; }
    stopProp(e) { e.stopPropagation(); }



    get showCustomerResponse() { return this.drillKind !== 'sv'; }

    async _openDrill(title, filterType, filterValue, kind = 'lead') {
        this.drillTitle = title;
        this.drillKind = kind;          // ★ ADD THIS LINE
        this._lastDrillFilterType = filterType;   // ★ ADD THIS LINE
        this.drillOpen = true;
        this.drillLoading = true;
        this.drillSearch = '';
        this.drillRows = [];
        this._drillAll = [];
        try {
            let r;
            if (kind === 'sv') {
                r = JSON.parse(await getSiteVisitDrill({
                    ...this._windowParams(), filterType
                }));
            } else if (kind === 'engagement') {
                r = JSON.parse(await getEngagementDrill({
                    ...this._windowParams(), filterType
                }));
            } else {
                r = JSON.parse(await getLeadDrill({
                    ...this._windowParams(), filterType, filterValue
                }));
            }
            this._drillAll = (r.rows || []).map((d, i) => ({
                ...d,
                key: d.id + '_' + i,
                recUrl: kind === 'sv'
                    ? '/lightning/r/Site_Visit__c/' + d.svId + '/view'
                    : '/lightning/r/Lead/' + d.id + '/view'
            }));
            this.drillRows = this._drillAll;
        } catch (e) {
            // eslint-disable-next-line no-console
            console.error('Drill load failed', e);
        } finally {
            this.drillLoading = false;
        }
    }

    // search inside the drill (name / phone / email / source)
    handleDrillSearch(event) {
        this.drillSearch = (event.target.value || '').toLowerCase();
        if (!this.drillSearch) { this.drillRows = this._drillAll; return; }
        const q = this.drillSearch;
        this.drillRows = this._drillAll.filter(d =>
            (d.name && d.name.toLowerCase().includes(q)) ||
            (d.phone && d.phone.toLowerCase().includes(q)) ||
            (d.email && d.email.toLowerCase().includes(q)) ||
            (d.source && d.source.toLowerCase().includes(q))
        );
    }

    handleDownload() {
        try {
            const rows = this.drillRows;
            if (!rows || !rows.length) return;

            const headers = ['Name', 'Phone', 'Project', 'City', 'Source', 'Status', 'Customer Response', 'Owner/Rep', 'Date'];
            const csvRows = rows.map(d => [
                d.name, d.phone, d.project, d.city, d.source, d.status, d.owner, d.created
            ]);

            const esc = (val) => {
                const s = (val === null || val === undefined) ? '' : String(val);
                return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
            };

            const csvContent = [headers, ...csvRows]
                .map(row => row.map(esc).join(','))
                .join('\r\n');

            const csvData = '\uFEFF' + csvContent;
            const dataUri = 'data:text/csv;charset=utf-8,' + encodeURIComponent(csvData);

            const safeTitle = (this.drillTitle || 'export').replace(/[^a-z0-9]+/gi, '_');
            const fileName = `${safeTitle}_${this._iso(new Date())}.csv`;

            // use the anchor that lives INSIDE this component's own template —
            // Lightning Web Security blocks clicking detached elements created
            // via document.createElement()
            const anchor = this.template.querySelector('.drill-hidden-anchor');
            if (!anchor) {
                console.error('Download anchor not found in template');
                return;
            }
            anchor.href = dataUri;
            anchor.download = fileName;
            anchor.click();
        } catch (err) {
            console.error('CSV download failed:', err);
        }
    }
    get teamDrillDateLabel() {
        const ft = this._lastTeamFilterType;
        if (ft === 'svDone') return 'COMPLETED DATE';
        if (ft === 'svScheduled') return 'SCHEDULED DATE';
        if (ft === 'open') return 'SCHEDULED DATE';
        if (ft === 'cancelled') return 'CANCELLED DATE';
        if (ft === 'lost') return 'LOST DATE';
        if (ft === 'booking') return 'BOOKING DATE';
        return 'CREATED DATE';
    }

    get drillDateLabel() {
        if (this.drillKind !== 'sv') return 'CREATED DATE';
        const ft = this._lastDrillFilterType;
        if (ft === 'svDone') return 'COMPLETED DATE';
        if (ft === 'svScheduled' || ft === 'open') return 'SCHEDULED DATE';
        if (ft === 'cancelled') return 'CANCELLED DATE';
        if (ft === 'lost') return 'LOST DATE';
        return 'DATE';
    }

    get drillCountLabel() {
        return this.drillRows.length + ' of ' + this._drillAll.length + ' records';
    }
    get drillWindowLabel() { return this.windowFrom + ' → ' + this.windowTo; }
    get drillEmpty() { return !this.drillLoading && this.drillRows.length === 0; }

    get windowLabel() {
        return this.windowFrom && this.windowTo
            ? `${this.windowFrom} → ${this.windowTo} (IST)` : '';
    }
    get hasStatusRows() { return this.statusSplit.length > 0; }
    get hasSourceRows() { return this.sourceSplit.length > 0; }
    get hasCityRows() { return this.citySplit.length > 0; }

    _psmCells(cell) {
        return PSM_METRICS.map(def => ({
            key: def.key,
            show: def.pct ? (cell?.[def.key] || 0) + '%' : (cell?.[def.key] || 0),
            cls: def.pct ? 'num psm-pct' : 'num'
        }));
    }
    _psmBuild(row) {
        const names = this._matrix.sources || [];
        const cells = row?.sources || [];
        const sourceRows = names.map((nm, i) => ({
            key: nm,
            label: nm,
            values: this._psmCells(cells[i])
        }));
        const totalRow = { key: '__total__', label: 'Total', values: this._psmCells(row?.total) };
        return { sourceRows, totalRow };
    }

    get hasPsm() { return (this._matrix.projects || []).length > 0; }
    get psmEmptyMsg() {
        return 'No leads with a Project in this period. Try the Monthly or Quarterly view, '
            + 'or check that leads have a Project populated.';
    }
    get psmHeaderCols() { return PSM_METRICS.map(m => ({ key: m.key, label: m.label })); }

    get psmGrand() { return this._psmBuild(this._matrix.grand); }
    get psmGrandRows() { return this.psmGrand.sourceRows; }
    get psmGrandTotalRow() { return this.psmGrand.totalRow; }

    // get psmProjects() {
    //     return (this._matrix.projects || []).map((p, i) => {
    //         const exp = !!this.psmExpanded[p.projectName];
    //         const built = exp ? this._psmBuild(p) : { sourceRows: [], totalRow: null };
    //         return {
    //             uiKey: p.projectName + '#' + i,
    //             projectName: p.projectName,
    //             leads: p.total?.leads || 0,
    //             svDone: p.total?.svDone || 0,
    //             sale: p.total?.sale || 0,
    //             leadToSv: p.total?.leadToSvPct || 0,
    //             expanded: exp,
    //             chevron: exp ? '\u25be' : '\u25b8',
    //             sourceRows: built.sourceRows,
    //             totalRow: built.totalRow
    //         };
    //     });
    // }

    get psmProjects() {
        return (this._matrix.projects || []).map((p, i) => {
            const exp = !!this.psmExpanded[p.projectName];
            const totalValues = this._psmCells(p.total);
            const kpiValues = PSM_METRICS.map((m, mi) => ({
                key: m.key, label: m.label,
                show: totalValues[mi].show, cls: totalValues[mi].cls
            }));
            const sourceRows = exp
                ? (this._matrix.sources || []).map((nm, si) => ({
                    key: nm,
                    label: nm,
                    values: this._psmCells((p.sources || [])[si])
                }))
                : [];
            return {
                uiKey: p.projectName + '#' + i,
                projectName: p.projectName,
                expanded: exp,
                chevron: exp ? '\u25be' : '\u25b8',
                kpiValues,           // ★ always full 11 metrics — open & close ellathulayum same
                sourceRows,
                totalRow: { key: '__total__', label: 'Total', values: totalValues }
            };
        });
    }
    get psmAllExpanded() {
        const ps = this._matrix.projects || [];
        return ps.length > 0 && ps.every(p => this.psmExpanded[p.projectName]);
    }
    get psmExpandAllLabel() { return this.psmAllExpanded ? 'Collapse all' : 'Expand all'; }

    onPsmToggle(e) {
        const k = e.currentTarget.dataset.proj;
        this.psmExpanded = { ...this.psmExpanded, [k]: !this.psmExpanded[k] };
    }
    onPsmExpandAll() {
        const open = !this.psmAllExpanded, map = {};
        (this._matrix.projects || []).forEach(p => { map[p.projectName] = open; });
        this.psmExpanded = map;
    }

    _psmCsvRows(sourceRows, totalRow) {
        const headers = ['Source', ...PSM_METRICS.map(m => m.label)];
        const rows = sourceRows.map(s => [s.label, ...s.values.map(v => v.show)]);
        if (totalRow) rows.push([totalRow.label, ...totalRow.values.map(v => v.show)]);
        return [headers, ...rows];
    }

    _psmDownloadCsv(title, tableRows) {
        try {
            const esc = (val) => {
                const s = (val === null || val === undefined) ? '' : String(val);
                return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
            };
            const csvContent = tableRows.map(row => row.map(esc).join(',')).join('\r\n');
            const dataUri = 'data:text/csv;charset=utf-8,' + encodeURIComponent('\uFEFF' + csvContent);

            const safeTitle = (title || 'export').replace(/[^a-z0-9]+/gi, '_');
            const fileName = `${safeTitle}_${this._iso(new Date())}.csv`;

            const anchor = this.template.querySelector('.psm-hidden-anchor');
            if (!anchor) { console.error('Download anchor not found'); return; }
            anchor.href = dataUri;
            anchor.download = fileName;
            anchor.click();
        } catch (err) {
            console.error('CSV download failed:', err);
        }
    }

    onDownloadGrand() {
        const { sourceRows, totalRow } = this.psmGrand;
        this._psmDownloadCsv('All_Projects_Total', this._psmCsvRows(sourceRows, totalRow));
    }

    onDownloadProject(event) {
        event.stopPropagation();
        const projName = event.currentTarget.dataset.proj;
        const proj = (this._matrix.projects || []).find(p => p.projectName === projName);
        if (!proj) return;
        const built = this._psmBuild(proj);
        this._psmDownloadCsv(projName, this._psmCsvRows(built.sourceRows, built.totalRow));
    }
}