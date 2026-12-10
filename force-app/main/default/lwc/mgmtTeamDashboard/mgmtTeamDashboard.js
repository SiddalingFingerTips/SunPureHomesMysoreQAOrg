import { LightningElement, track } from 'lwc';
import getTeamSection from '@salesforce/apex/MgmtTeamSectionController.getTeamSection';
import getTeamDrill   from '@salesforce/apex/MgmtTeamSectionController.getTeamDrill';
import getEscalations from '@salesforce/apex/MgmtTeamSectionController.getEscalations';
import getDetailRecords from '@salesforce/apex/AdminDashboardController.getDetailRecords';

const PERIODS = [
    { value: 'today', label: 'Today'   },
    { value: 'week',  label: 'Weekly'  },
    { value: 'month', label: 'Monthly' }
];
const MONTHS = ['January','February','March','April','May','June',
                'July','August','September','October','November','December'];
const MS_DAY = 86400000;
const PERIOD_PILL = { today: 'TODAY', week: 'THIS WEEK', month: 'THIS MONTH' };

export default class MgmtTeamDashboard extends LightningElement {

    @track period = 'today';
    @track isLoading = false;
    @track loadError;

    @track weekFrom;
    @track weekTo;
    @track selMonth;
    @track selYear;

    @track activeTab = 'coord';       // coord | mgr (Team Performance list)
    @track byTab = 'coord';           // coord | mgr (By Team Member cards)

    @track coordinators = [];
    @track coordTotal = {};
    @track managers = [];
    @track mgrTotal = {};

    @track rnrByOwner = [];
    @track notIntByOwner = [];
    @track svLostByOwner = [];

    /* ── Attention / Escalations state ── */
    @track esc = {};                       // full EscResult payload
    @track attnRole = 'coordinator';       // coordinator | manager (profile tabs)
    @track activeAlertTab = 'notContacted';// notContacted | followup | overdue | missedCalls
    // window echoed for the escalation "View all" drill (getDetailRecords)
    _escFromIso = null; _escToIso = null;

    // escalation drill modal (separate from the team drill)
    @track escDrillOpen = false;
    @track escDrillLoading = false;
    @track escDrillTitle = '';
    @track escDrillSearch = '';
    @track escDrillError = null;
    _escDrillAll = [];

    @track windowFrom = '';
    @track windowTo = '';
    @track asOf = '';

    // drill modal
    @track drillOpen = false;
    @track drillLoading = false;
    @track drillTitle = '';
    @track drillSearch = '';
    _drillAll = [];
    @track drillRows = [];

    connectedCallback() {
        const now = new Date();
        this.weekFrom = this._iso(now);
        this.weekTo   = this._iso(new Date(now.getTime() + 6 * MS_DAY));
        this.selMonth = now.getMonth() + 1;
        this.selYear  = now.getFullYear();
        this.load();
    }

    _iso(d) { return d.toISOString().slice(0, 10); }
    _toCsv(headers, rows) {
        const esc = (val) => {
            const s = (val === null || val === undefined) ? '' : String(val);
            return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
        };
        return [headers, ...rows].map(row => row.map(esc).join(',')).join('\r\n');
    }

    _windowParams() {
        return {
            period:   this.period,
            weekFrom: this.period === 'week'  ? this.weekFrom : null,
            weekTo:   this.period === 'week'  ? this.weekTo   : null,
            selMonth: this.period === 'month' ? this.selMonth : null,
            selYear:  this.period === 'month' ? this.selYear  : null
        };
    }

    /* ── filters (identical to other tabs) ──────────────────────────── */

    get periodButtons() {
        return PERIODS.map(p => ({
            ...p, cls: 'seg-btn' + (p.value === this.period ? ' seg-btn-active' : '')
        }));
    }
    get showWeekFilter()  { return this.period === 'week'; }
    get showMonthFilter() { return this.period === 'month'; }
    get monthOptions() {
        return MONTHS.map((m, i) => ({
            label: m, value: String(i + 1), selected: (i + 1) === Number(this.selMonth)
        }));
    }
    get yearOptions() {
        const y = new Date().getFullYear();
        return [y - 2, y - 1, y].map(v => ({
            label: String(v), value: String(v), selected: v === Number(this.selYear)
        }));
    }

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
    handleMonth(event)  { this.selMonth = Number(event.target.value); this.load(); }
    handleYear(event)   { this.selYear  = Number(event.target.value); this.load(); }
    handleRefresh()     { this.load(); }

    /* ── data load ──────────────────────────────────────────────────── */

    async load() {
        this.isLoading = true;
        this.loadError = undefined;
        try {
            const r = JSON.parse(await getTeamSection(this._windowParams()));

            this.coordinators = this._rankCoords(r.coordinators || []);
            this.coordTotal   = this._coordTotals(r.coordinators || []);
            this.managers     = this._rankMgrs(r.managers || []);
            this.mgrTotal     = this._mgrTotals(r.managers || []);

            this.rnrByOwner    = this._decorateOwners(r.rnrByOwner);
            this.notIntByOwner = this._decorateOwners(r.notIntByOwner);
            this.svLostByOwner = this._decorateOwners(r.svLostByOwner);

            this.windowFrom = r.windowFrom || '';
            this.windowTo   = r.windowTo   || '';
            this.asOf = new Date().toLocaleTimeString('en-IN', {
                hour: '2-digit', minute: '2-digit', timeZone: 'Asia/Kolkata'
            });

            // Attention — Escalations (live "today" concept; only fetch on Today)
            if (this.period === 'today') {
                try {
                    const e = JSON.parse(await getEscalations(this._windowParams()));
                    this.esc = e || {};
                    this._escFromIso = e.fromIso || null;
                    this._escToIso   = e.toIso   || null;
                    if (e.errors && e.errors.length) {
                        // eslint-disable-next-line no-console
                        console.warn('Escalation partial errors:', e.errors);
                    }
                } catch (ee) {
                    // eslint-disable-next-line no-console
                    console.error('Escalation load failed', ee);
                    this.esc = {};
                }
            } else {
                this.esc = {};
            }

            if (r.errors && r.errors.length) {
                // eslint-disable-next-line no-console
                console.warn('Team section partial errors:', r.errors);
            }
        } catch (e) {
            this.loadError = e?.body?.message || e?.message || 'Unknown error';
        } finally {
            this.isLoading = false;
        }
    }

    /* top 2 green / bottom 2 red by convPct — always applied (like original);
       on small teams a member in both sets stays neutral */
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
            // Open = still-open (Scheduled/Rescheduled) + blank-status visits:
            // SV Sched − Done − Cancelled − Lost, so every row reconciles
            open: Math.max(0, (m.scheduled || 0) - (m.svDone || 0)
                              - (m.cancelled || 0) - (m.lost || 0)),
            rowCls: 'member-row row-click'
                + (topSet.has(m.name) ? ' rank-top' : '')
                + (botSet.has(m.name) ? ' rank-bottom' : ''),
            barStyle: `width:${m.convPct}%;`
        }));
    }

    _coordTotals(rows) {
        const t = { assigned: 0, notContacted: 0, rnr: 0, notInterested: 0,
                    svScheduled: 0, svDone: 0 };
        rows.forEach(c => {
            t.assigned      += c.assigned || 0;
            t.notContacted  += c.notContacted || 0;
            t.rnr           += c.rnr || 0;
            t.notInterested += c.notInterested || 0;
            t.svScheduled   += c.svScheduled || 0;
            t.svDone        += c.svDone || 0;
        });
        t.count   = rows.length;
        t.convPct = t.assigned > 0 ? Math.round(100 * t.svDone / t.assigned) : 0;
        t.barStyle = `width:${t.convPct}%;`;
        return t;
    }

    _mgrTotals(rows) {
        const t = { scheduled: 0, svDone: 0, cancelled: 0, lost: 0, bookings: 0 };
        rows.forEach(m => {
            t.scheduled += m.scheduled || 0;
            t.svDone    += m.svDone || 0;
            t.cancelled += m.cancelled || 0;
            t.lost      += m.lost || 0;
            t.bookings  += m.bookings || 0;
        });
        t.count   = rows.length;
        t.open    = Math.max(0, t.scheduled - t.svDone - t.cancelled - t.lost);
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

    /* ── tab toggles ─────────────────────────────────────────────────── */

    get perfTabs() {
        return [
            { value: 'coord', label: 'Sales Coordinators',
              cls: 'tab-btn' + (this.activeTab === 'coord' ? ' tab-active' : '') },
            { value: 'mgr', label: 'Sales Managers',
              cls: 'tab-btn' + (this.activeTab === 'mgr' ? ' tab-active' : '') }
        ];
    }
    get byTabs() {
        return [
            { value: 'coord', label: 'Sales Coordinator',
              cls: 'tab-btn' + (this.byTab === 'coord' ? ' tab-active' : '') },
            { value: 'mgr', label: 'Sales Manager',
              cls: 'tab-btn' + (this.byTab === 'mgr' ? ' tab-active' : '') }
        ];
    }
    handlePerfTab(event) { this.activeTab = event.currentTarget.dataset.tab; }
    handleByTab(event)   { this.byTab = event.currentTarget.dataset.tab; }

    get showCoord()   { return this.activeTab === 'coord'; }
    get showMgr()     { return this.activeTab === 'mgr'; }
    get showByCoord() { return this.byTab === 'coord'; }
    get showByMgr()   { return this.byTab === 'mgr'; }
    get showTeamPerformance() {
    return false;
}

    get periodPill() { return PERIOD_PILL[this.period] || 'TODAY'; }

    /* ── drill ───────────────────────────────────────────────────────── */

    handleViewAll() { this._openDrill('All leads in period', 'all', null); }
    handleMemberClick(event) {
        const name = event.currentTarget.dataset.owner;
        if (name) this._openDrill('Leads — ' + name, 'owner', name);
    }
    closeDrill() { this.drillOpen = false; this.drillRows = []; this._drillAll = []; this.drillSearch = ''; }
    stopProp(e)  { e.stopPropagation(); }

    async _openDrill(title, filterType, filterValue) {
        this.drillTitle = title;
        this.drillOpen = true;
        this.drillLoading = true;
        this.drillSearch = '';
        this.drillRows = [];
        this._drillAll = [];
        try {
            const r = JSON.parse(await getTeamDrill({
                ...this._windowParams(), filterType, filterValue
            }));
            this._drillAll = (r.rows || []).map((d, i) => ({
                ...d,
                key: d.id + '_' + i,
                recUrl: '/lightning/r/Lead/' + d.id + '/view'
            }));
            this.drillRows = this._drillAll;
        } catch (e) {
            // eslint-disable-next-line no-console
            console.error('Team drill load failed', e);
        } finally {
            this.drillLoading = false;
        }
    }

    handleDrillSearch(event) {
        this.drillSearch = (event.target.value || '').toLowerCase();
        if (!this.drillSearch) { this.drillRows = this._drillAll; return; }
        const q = this.drillSearch;
        this.drillRows = this._drillAll.filter(d =>
            (d.name   && d.name.toLowerCase().includes(q))  ||
            (d.phone  && d.phone.toLowerCase().includes(q)) ||
            (d.email  && d.email.toLowerCase().includes(q)) ||
            (d.status && d.status.toLowerCase().includes(q))||
            (d.source && d.source.toLowerCase().includes(q))
        );
    }

    handleDrillDownload() {
        try {
            const rows = this.drillRows;
            if (!rows || !rows.length) return;

            const headers = ['Name','Phone','Project','City','Source','Status','Owner','Created'];
            const csvRows = rows.map(d => [
                d.name, d.phone, d.project, d.city, d.source, d.status, d.owner, d.created
            ]);
            const csvContent = this._toCsv(headers, csvRows);
            const dataUri = 'data:text/csv;charset=utf-8,' + encodeURIComponent('\uFEFF' + csvContent);

            const safeTitle = (this.drillTitle || 'export').replace(/[^a-z0-9]+/gi, '_');
            const fileName  = `${safeTitle}_${this._iso(new Date())}.csv`;

            const anchor = this.template.querySelector('.drill-hidden-anchor');
            if (!anchor) { console.error('Download anchor not found'); return; }
            anchor.href = dataUri;
            anchor.download = fileName;
            anchor.click();
        } catch (err) {
            console.error('CSV download failed:', err);
        }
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
    get hasCoords() { return this.coordinators.length > 0; }
    get hasMgrs()   { return this.managers.length > 0; }

    /* ════════════════════════════════════════════════════════════════════
       ATTENTION — ESCALATIONS  (ported from AdminDashboard, Today-only)
       ════════════════════════════════════════════════════════════════════ */
    get isEscToday() { return this.period === 'today'; }

    /* profile tabs (Sales Coordinator / Sales Manager) */
    get isAttnCoord()  { return this.attnRole === 'coordinator'; }
    get isAttnMgr()    { return this.attnRole === 'manager'; }
    get attnCoordCss() { return 'team-tab' + (this.isAttnCoord ? ' on' : ''); }
    get attnMgrCss()   { return 'team-tab' + (this.isAttnMgr ? ' on' : ''); }
    onAttnCoord()      { this.attnRole = 'coordinator'; }
    onAttnMgr() {
        this.attnRole = 'manager';
        // Not Contacted / Calls Missed are coordinator-only — jump to a manager tab
        if (this.isAlertNC || this.isAlertMC) this.activeAlertTab = 'followup';
    }

    /* alert tabs */
    get isAlertNC()  { return this.activeAlertTab === 'notContacted'; }
    get isAlertFU()  { return this.activeAlertTab === 'followup'; }
    get isAlertOD()  { return this.activeAlertTab === 'overdue'; }
    get isAlertMC()  { return this.activeAlertTab === 'missedCalls'; }
    get alertNCCss() { return 'al-tab' + (this.isAlertNC ? ' on' : ''); }
    get alertFUCss() { return 'al-tab' + (this.isAlertFU ? ' on' : ''); }
    get alertODCss() { return 'al-tab' + (this.isAlertOD ? ' on' : ''); }
    get alertMCCss() { return 'al-tab' + (this.isAlertMC ? ' on' : ''); }
    onAlertNC()      { this.activeAlertTab = 'notContacted'; }
    onAlertFU()      { this.activeAlertTab = 'followup'; }
    onAlertOD()      { this.activeAlertTab = 'overdue'; }
    onAlertMC()      { this.activeAlertTab = 'missedCalls'; }

    /* per-tab summary sources (manager tabs use the *Mgr blocks) */
    get ncAlert() { return this.esc?.notContactedAlert || {}; }
    get fuAlert() { return (this.isAttnMgr ? this.esc?.followUpsAlertMgr : this.esc?.followUpsAlert) || {}; }
    get odAlert() { return (this.isAttnMgr ? this.esc?.overdueAlertMgr   : this.esc?.overdueAlert)   || {}; }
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
                avStyle:  this._avStyle(i),
                rowClass:   r.critical ? 'own-row own-critical' : 'own-row',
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
    get hasAlertBuckets() { return (this.activeAlertData?.buckets    || []).length > 0; }
    get hasAlertOwners()  { return (this.activeAlertData?.byOwner    || []).length > 0; }
    get hasAlertRecords() { return (this.activeAlertData?.topRecords || []).length > 0; }
    get noAlertRecords()  { return !this.hasAlertRecords; }

    _ini(n) {
        return (n || '').split(' ').map(w => w[0] || '').join('').substring(0, 2).toUpperCase() || '?';
    }
    _avStyle(i) {
        const C = [
            ['#DBEAFE','#1E40AF'],['#DCFCE7','#15803D'],['#FEF3C7','#92400E'],
            ['#F3E8FF','#6B21A8'],['#FEE2E2','#991B1B'],['#CCFBF1','#0F766E'],
            ['#FFE4E6','#9F1239'],['#E0E7FF','#3730A3']
        ];
        const c = C[i % C.length];
        return `background:${c[0]};color:${c[1]};`;
    }

    /* ── Escalation "View all" — reuses AdminDashboardController.getDetailRecords ── */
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
        const type  = this.alertViewType;
        const label = this.alertViewLabel;
        this.escDrillOpen    = true;
        this.escDrillLoading = true;
        this.escDrillTitle   = label;
        this.escDrillSearch  = '';
        this.escDrillError   = null;
        this._escDrillAll    = [];
        try {
            const res = JSON.parse(await getDetailRecords({
                params: {
                    type,
                    period:   'today',
                    fromDate: this._escFromIso,
                    toDate:   this._escToIso,
                    svScope:  'leadGen'
                }
            }));
            if (res.error) this.escDrillError = res.error;
            this._escDrillAll = (res.rows || []).map((r, i) => ({
                ...r,
                key: (r.id || 'row') + '_' + i,
                recordUrl: r.id ? '/lightning/r/' + r.id + '/view' : null,
                phoneShow:  r.phone   || '—',
                sourceShow: r.source  || '—',
                statusShow: r.status  || '—',
                respShow:   r.custResponse || '—',
                ownerShow:  r.owner   || '—',
                cityShow:   r.city    || '—',
                projShow:   r.project || '—',
                dateShow:   r.createdDate || '—',
                recUrl:     r.recUrl || null
            }));
        } catch (e) {
            this.escDrillError = e?.body?.message || e?.message || 'Failed to load';
        } finally {
            this.escDrillLoading = false;
        }
    }
    closeEscDrill()    { this.escDrillOpen = false; this._escDrillAll = []; this.escDrillSearch = ''; }
    onEscDrillSearch(e){ this.escDrillSearch = (e.target.value || '').toLowerCase(); }

    handleEscDrillDownload() {
        try {
            const rows = this.escDrillRows;
            if (!rows || !rows.length) return;

            const headers = ['Name','Phone','Project','City','Source','Status','Response','Owner','Date'];
            const csvRows = rows.map(r => [
                r.name, r.phoneShow, r.projShow, r.cityShow,
                r.sourceShow, r.statusShow, r.respShow, r.ownerShow, r.dateShow
            ]);
            const csvContent = this._toCsv(headers, csvRows);
            const dataUri = 'data:text/csv;charset=utf-8,' + encodeURIComponent('\uFEFF' + csvContent);

            const safeTitle = (this.escDrillTitle || 'export').replace(/[^a-z0-9]+/gi, '_');
            const fileName  = `${safeTitle}_${this._iso(new Date())}.csv`;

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
    get escDrillEmpty()      { return !this.escDrillLoading && this.escDrillRows.length === 0 && !this.escDrillError; }
    get escDrillCountLabel() { return this.escDrillRows.length + ' of ' + this._escDrillAll.length + ' records'; }
}