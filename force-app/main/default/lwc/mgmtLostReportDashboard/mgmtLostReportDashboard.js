import { LightningElement, track } from 'lwc';
import getLostReports   from '@salesforce/apex/MgmtLostReportController.getLostReports';
import getDetailRecords from '@salesforce/apex/AdminDashboardController.getDetailRecords';
import getTeamSection   from '@salesforce/apex/MgmtTeamSectionController.getTeamSection';
import getEscalations from '@salesforce/apex/MgmtTeamSectionController.getEscalations';

const PERIODS = [
    { value: 'today', label: 'Today'   },
    { value: 'week',  label: 'Weekly'  },
    { value: 'month', label: 'Monthly' }
];
const MONTHS = ['January','February','March','April','May','June',
                'July','August','September','October','November','December'];
const MS_DAY = 86400000;

export default class MgmtLostReportDashboard extends LightningElement {

    @track period    = 'today';
    @track isLoading = false;
    @track loadError;

    @track weekFrom;
    @track weekTo;
    @track selMonth;
    @track selYear;

    @track d = { sourceRnr: [], leadLostReport: [], leadLostByReason: [],
                 svLostReport: [], svLostByReason: [] };

    @track windowFrom = '';
    @track windowTo   = '';
    @track asOf       = '';
    _fromIso = null; _toIso = null;

    /* drill modal */
    @track showDetail    = false;
    @track detailLoading = false;
    @track detailRows    = [];
    @track detailTitle   = '';
    @track detailError   = null;

    @track detailSearch  = '';

    @track byTab = 'coord';           // coord | mgr
@track rnrByOwner = [];
@track notIntByOwner = [];
@track svLostByOwner = [];

/* ── Attention / Escalations state ── */
@track esc = {};
@track attnRole = 'coordinator';        // coordinator | manager
@track activeAlertTab = 'notContacted'; // notContacted | followup | overdue | missedCalls
_escFromIso = null; _escToIso = null;

/* escalation drill modal (separate from record drill) */
@track escDrillOpen = false;
@track escDrillLoading = false;
@track escDrillTitle = '';
@track escDrillSearch = '';
@track escDrillError = null;
_escDrillAll = [];

    connectedCallback() {
        const now = new Date();
        this.weekFrom = this._iso(now);
        this.weekTo   = this._iso(new Date(now.getTime() + 6 * MS_DAY));
        this.selMonth = now.getMonth() + 1;
        this.selYear  = now.getFullYear();
        this.load();
    }
    _iso(dt) { return dt.toISOString().slice(0, 10); }

    _windowParams() {
        return {
            period:   this.period,
            weekFrom: this.period === 'week'  ? this.weekFrom : null,
            weekTo:   this.period === 'week'  ? this.weekTo   : null,
            selMonth: this.period === 'month' ? this.selMonth : null,
            selYear:  this.period === 'month' ? this.selYear  : null
        };
    }

    /* ── filters ── */
    get periodButtons() {
        return PERIODS.map(p => ({ ...p, cls: 'seg-btn' + (p.value === this.period ? ' seg-btn-active' : '') }));
    }
    get showWeekFilter()  { return this.period === 'week'; }
    get showMonthFilter() { return this.period === 'month'; }
    get monthOptions() {
        return MONTHS.map((m, i) => ({ label:m, value:String(i+1), selected:(i+1)===Number(this.selMonth) }));
    }
    get yearOptions() {
        const y = new Date().getFullYear();
        return [y-2, y-1, y].map(v => ({ label:String(v), value:String(v), selected:v===Number(this.selYear) }));
    }
    handlePeriod(e) { const p = e.currentTarget.dataset.period; if (p && p !== this.period) { this.period = p; this.load(); } }
    handleWeekFrom(e) {
        this.weekFrom = e.target.value;
        if (this.weekFrom) { this.weekTo = this._iso(new Date(new Date(this.weekFrom).getTime() + 6 * MS_DAY)); this.load(); }
    }
    handleWeekTo(e) { this.weekTo = e.target.value; if (this.weekTo) this.load(); }
    handleMonth(e)  { this.selMonth = Number(e.target.value); this.load(); }
    handleYear(e)   { this.selYear  = Number(e.target.value); this.load(); }
    handleRefresh() { this.load(); }

    /* ── load ── */
    // async load() {
    //     this.isLoading = true;
    //     this.loadError = undefined;
    //     try {
    //         const r = JSON.parse(await getLostReports(this._windowParams()));
    //         this.d = {
    //             sourceRnr:        r.sourceRnr        || [],
    //             leadLostReport:   r.leadLostReport   || [],
    //             leadLostByReason: r.leadLostByReason || [],
    //             svLostReport:     r.svLostReport     || [],
    //             svLostByReason:   r.svLostByReason   || []
    //         };
    //         this._fromIso = r.fromIso || null;
    //         this._toIso   = r.toIso   || null;
    //         this.windowFrom = r.windowFrom || '';
    //         this.windowTo   = r.windowTo   || '';
    //         this.asOf = new Date().toLocaleTimeString('en-IN', { hour:'2-digit', minute:'2-digit', timeZone:'Asia/Kolkata' });
    //         if (r.errors && r.errors.length) {
    //             // eslint-disable-next-line no-console
    //             console.warn('Lost report partial errors:', r.errors);
    //         }
    //     } catch (e) {
    //         this.loadError = e?.body?.message || e?.message || 'Unknown error';
    //     } finally {
    //         this.isLoading = false;
    //     }
    // }

    _decorateOwners(rows) {
    return (rows || []).map((o, i) => ({
        ...o,
        key: o.name + '_' + i,
        countCls: 'owner-count' + (o.critical ? ' owner-count-crit' : '')
    }));
}

get byTabs() {
    return [
        { value: 'coord', label: 'Sales Coordinator',
          cls: 'tab-btn' + (this.byTab === 'coord' ? ' tab-active' : '') },
        // { value: 'mgr', label: 'Sales Manager',
        //   cls: 'tab-btn' + (this.byTab === 'mgr' ? ' tab-active' : '') }
    ];
}
handleByTab(e) { this.byTab = e.currentTarget.dataset.tab; }
get showByCoord() { return this.byTab === 'coord'; }
get showByMgr()   { return this.byTab === 'mgr'; }
get periodPill() {
    return { today: 'TODAY', week: 'THIS WEEK', month: 'THIS MONTH' }[this.period] || 'TODAY';
}

    async load() {
    this.isLoading = true;
    this.loadError = undefined;
    try {
        const [r, tr] = await Promise.all([
            getLostReports(this._windowParams()).then(JSON.parse),
            getTeamSection(this._windowParams()).then(JSON.parse)
        ]);

        this.d = {
            sourceRnr:        r.sourceRnr        || [],
            leadLostReport:   r.leadLostReport   || [],
            leadLostByReason: r.leadLostByReason || [],
            svLostReport:     r.svLostReport     || [],
            svLostByReason:   r.svLostByReason   || []
        };
        this._fromIso = r.fromIso || null;
        this._toIso   = r.toIso   || null;
        this.windowFrom = r.windowFrom || '';
        this.windowTo   = r.windowTo   || '';

        this.rnrByOwner    = this._decorateOwners(tr.rnrByOwner);
        this.notIntByOwner = this._decorateOwners(tr.notIntByOwner);
        this.svLostByOwner = this._decorateOwners(tr.svLostByOwner);
        this.rnrByOwner    = this._decorateOwners(tr.rnrByOwner);
        this.notIntByOwner = this._decorateOwners(tr.notIntByOwner);
        this.svLostByOwner = this._decorateOwners(tr.svLostByOwner);
        try {
            const e = JSON.parse(await getEscalations(this._windowParams()));
            this.esc = e || {};
            this._escFromIso = e.fromIso || null;
            this._escToIso   = e.toIso   || null;
            if (e.errors && e.errors.length) console.warn('Escalation partial errors:', e.errors);
        } catch (ee) {
            console.error('Escalation load failed', ee);
            this.esc = {};
        }

        this.asOf = new Date().toLocaleTimeString('en-IN', { hour:'2-digit', minute:'2-digit', timeZone:'Asia/Kolkata' });

        if (r.errors && r.errors.length) {
            console.warn('Lost report partial errors:', r.errors);
        }
        if (tr.errors && tr.errors.length) {
            console.warn('Team section partial errors:', tr.errors);
        }
    } catch (e) {
        this.loadError = e?.body?.message || e?.message || 'Unknown error';
    } finally {
        this.isLoading = false;
    }
}

    get windowLabel() {
        return this.windowFrom && this.windowTo ? `${this.windowFrom} → ${this.windowTo} (IST)` : '';
    }
    get periodTag() {
        switch (this.period) {
            case 'today': return 'today';
            case 'week':  return 'this week';
            case 'month': return MONTHS[Number(this.selMonth) - 1] + ' ' + this.selYear;
            default:      return this.period;
        }
    }


    /* ── ATTENTION — ESCALATIONS ── */
get isEscToday() { return true; }
get isAttnCoord()  { return this.attnRole === 'coordinator'; }
get isAttnMgr()    { return this.attnRole === 'manager'; }
get attnCoordCss() { return 'team-tab' + (this.isAttnCoord ? ' on' : ''); }
get attnMgrCss()   { return 'team-tab' + (this.isAttnMgr ? ' on' : ''); }
onAttnCoord()      { this.attnRole = 'coordinator'; }
onAttnMgr() {
    this.attnRole = 'manager';
    if (this.isAlertNC || this.isAlertMC) this.activeAlertTab = 'followup';
}

get isAlertNC()  { return this.activeAlertTab === 'notContacted'; }
get isAlertFU()  { return this.activeAlertTab === 'followup'; }
get isAlertOD()  { return this.activeAlertTab === 'overdue'; }
get isAlertMC()  { return this.activeAlertTab === 'missedCalls'; }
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
    return this.isAlertMC ? 'By Agent' : (this.isAttnMgr ? 'By Sales Manager' : 'By Sales Coordinator');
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

/* ── View all → uses AdminDashboardController.getDetailRecords ── */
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
            params: { type, period: 'today', fromDate: this._escFromIso, toDate: this._escToIso, svScope: 'leadGen' }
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
closeEscDrill()     { this.escDrillOpen = false; this._escDrillAll = []; this.escDrillSearch = ''; }
onEscDrillSearch(e) { this.escDrillSearch = (e.target.value || '').toLowerCase(); }

get escDrillRows() {
    const q = this.escDrillSearch;
    if (!q) return this._escDrillAll;
    return this._escDrillAll.filter(r =>
        [r.name, r.phone, r.source, r.owner, r.project, r.city, r.status]
            .some(v => (v || '').toLowerCase().includes(q)));
}
get escDrillEmpty()      { return !this.escDrillLoading && this.escDrillRows.length === 0 && !this.escDrillError; }
get escDrillCountLabel() { return this.escDrillRows.length + ' of ' + this._escDrillAll.length + ' records'; }

handleEscDrillDownload() {
    try {
        const rows = this.escDrillRows;
        if (!rows || !rows.length) return;
        const headers = ['Name','Phone','Project','City','Source','Status','Response','Owner','Date'];
        const csvRows = rows.map(r => [
            r.name, r.phoneShow, r.projShow, r.cityShow,
            r.sourceShow, r.statusShow, r.respShow, r.ownerShow, r.dateShow
        ]);
        const esc = (val) => {
            const s = (val === null || val === undefined) ? '' : String(val);
            return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
        };
        const csvContent = [headers, ...csvRows].map(row => row.map(esc).join(',')).join('\r\n');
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

    /* ════════ LEAD LOSS ════════ */
    get leadLostCount() { return (this.d?.leadLostReport || []).length; }
    get hasLeadLost()   { return this.leadLostCount > 0; }
    // rate uses total leads in window; this component doesn't load lead totals,
    // so the source's "X% of all leads" is shown against reasons total instead.
    get leadLostRate() {
        const tot = (this.d?.leadLostByReason || []).reduce((a, r) => a + (r.count || 0), 0);
        return tot ? Math.round(this.leadLostCount / tot * 100) : 0;
    }

    get enrichedLeadLostReasons() {
        const arr = this.d?.leadLostByReason || [];
        const max = arr.reduce((a, r) => Math.max(a, r.count || 0), 1);
        return arr.map(r => ({
            reason: r.reason, count: r.count, pct: r.pct,
            barStyle: `width:${Math.round((r.count || 0) / max * 100)}%;`,
            drillLabel: `Lead Lost — ${r.reason}`
        }));
    }
    get leadLostCategories() { return this._categoryAgg(this.d?.leadLostReport); }

    get leadLossTopOwner()  { return this._topBy(this.d?.leadLostReport, 'owner'); }
    get leadLossTopSource() { return this._topBy(this.d?.leadLostReport, 'source'); }
    get hasLeadLossOwner()  { return !!this.leadLossTopOwner; }
    get hasLeadLossSource() { return !!this.leadLossTopSource; }

    /* ════════ SV LOSS ════════ */
    get svLostCount() { return (this.d?.svLostReport || []).length; }
    get hasSVLost()   { return this.svLostCount > 0; }
    get enrichedSVLostReasons() {
        const arr = this.d?.svLostByReason || [];
        const max = arr.reduce((a, r) => Math.max(a, r.count || 0), 1);
        return arr.map(r => ({
            reason: r.reason, count: r.count, pct: r.pct,
            barStyle: `width:${Math.round((r.count || 0) / max * 100)}%;`,
            drillLabel: `SV Lost — ${r.reason}`
        }));
    }
    get svLossTopOwner() { return this._topBy(this.d?.svLostReport, 'owner'); }
    get hasSvLossOwner() { return !!this.svLossTopOwner; }

    /* ════════ SOURCE RNR TABLE ════════ */
    get hasSourceRnr() { return (this.d?.sourceRnr || []).length > 0; }
    get noLeadLost()   { return !this.hasLeadLost; }
    get noSVLost()     { return !this.hasSVLost; }
    get noSourceRnr()  { return !this.hasSourceRnr; }
    get enrichedSourceRnr() {
        return (this.d?.sourceRnr || []).map(r => ({
            ...r,
            rnrPctCss: (r.rnrPct || 0) >= 50 ? 'rnr-pct' : 'src-n',
            rnrLabel:  `${r.source} — RnR (dispositioned ${this.periodTag})`,
            llLabel:   `${r.source} — Lead Lost ${this.periodTag} (Not Interested)`,
            svlLabel:  `${r.source} — SV Lost ${this.periodTag}`
        }));
    }

    /* ── helpers (ported from source) ── */
    _lossCategory(reason) {
        const s = (reason || '').toLowerCase();
        if (!s.trim()) return 'Not specified';
        if (/budget|price|pricing|cost|expensive|afford|finance|loan|emi|payment|costly|high\s*rate/.test(s)) return 'Budget / Price';
        if (/location|area|distance|far|connectiv|locality|too\s*far|reach/.test(s)) return 'Location';
        if (/amenit|facilit|club|gym|pool|garden|feature/.test(s)) return 'Amenities';
        if (/competitor|other\s*builder|booked\s*else|another\s*project|elsewhere/.test(s)) return 'Competitor';
        if (/layout|design|size|carpet|vastu|floor\s*plan|configuration|bhk|plan\s*not/.test(s)) return 'Layout / Size';
        if (/no\s*response|not\s*respond|unreachable|not\s*pick|rnr|no\s*answer|switched\s*off|busy/.test(s)) return 'No response';
        if (/drop|postpone|not\s*interested|not\s*buying|plan\s*chang|on\s*hold|later|delay|cancel/.test(s)) return 'Plan dropped';
        return 'Other';
    }
    _categoryAgg(arr) {
        const m = {};
        (arr || []).forEach(r => { const c = this._lossCategory(r.reason); m[c] = (m[c] || 0) + 1; });
        const total = Object.values(m).reduce((a, b) => a + b, 0) || 1;
        const max   = Object.values(m).reduce((a, b) => Math.max(a, b), 1);
        return Object.keys(m).map(k => ({
            key: k, label: k, count: m[k], pct: Math.round(m[k] / total * 100),
            barStyle: `width:${Math.round(m[k] / max * 100)}%;`
        })).sort((a, b) => b.count - a.count);
    }
    _topBy(arr, field) {
        const m = {};
        (arr || []).forEach(r => { const k = (r[field] && String(r[field]).trim()) || '—'; m[k] = (m[k] || 0) + 1; });
        const e = Object.entries(m).sort((a, b) => b[1] - a[1])[0];
        return e ? { name: e[0], count: e[1] } : null;
    }

    /* ════════ DRILL — reuses AdminDashboardController.getDetailRecords ════════ */
    async onDrill(e) {
        const el = e.currentTarget;
        const type = el.dataset.type;
        if (!type) return;
        const value = el.dataset.value || null;
        const label = el.dataset.label || type;

        this.showDetail    = true;
        this.detailLoading = true;
        this.detailRows    = [];
        this.detailError   = null;
        this.detailSearch  = '';
        this.detailTitle   = label;
        try {
            const res = JSON.parse(await getDetailRecords({
                params: { type, value, period: this.period,
                          fromDate: this._fromIso, toDate: this._toIso, svScope: 'leadGen' }
            }));
            if (res.error) this.detailError = res.error;
            this.detailRows = res.rows || [];
        } catch (err) {
            this.detailError = err?.body?.message || err?.message || 'Failed to load details';
        } finally {
            this.detailLoading = false;
        }
    }
    closeDetail()     { this.showDetail = false; }
    stopProp(e)       { e.stopPropagation(); }
    onDetailSearch(e) { this.detailSearch = (e.target.value || '').toLowerCase(); }

    handleDownload() {
        try {
            const rows = this.filteredDetailRows;
            if (!rows || !rows.length) return;

            const headers = ['Name','Source','Status','Owner','Reason/Remarks','Date'];
            const csvRows = rows.map(r => [
                r.name, r.sourceShow, r.statusShow, r.ownerShow, r.extraShow, r.dateShow
            ]);

            const esc = (val) => {
                const s = (val === null || val === undefined) ? '' : String(val);
                return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
            };
            const csvContent = [headers, ...csvRows]
                .map(row => row.map(esc).join(','))
                .join('\r\n');
            const dataUri = 'data:text/csv;charset=utf-8,' + encodeURIComponent('\uFEFF' + csvContent);

            const safeTitle = (this.detailTitle || 'export').replace(/[^a-z0-9]+/gi, '_');
            const fileName  = `${safeTitle}_${this._iso(new Date())}.csv`;

            // anchor lives inside this component's own template — Lightning Web
            // Security blocks clicking detached elements from document.createElement()
            const anchor = this.template.querySelector('.dd-hidden-anchor');
            if (!anchor) { console.error('Download anchor not found'); return; }
            anchor.href = dataUri;
            anchor.download = fileName;
            anchor.click();
        } catch (err) {
            console.error('CSV download failed:', err);
        }
    }

    get detailCount()    { return this.detailRows.length; }
    get filteredCount()  { return this.filteredDetailRows.length; }
    get hasDetailRows()  { return this.detailRows.length > 0; }
    get hasDetailError() { return !!this.detailError; }
    get noDetailRows()   { return !this.detailLoading && this.detailRows.length === 0 && !this.detailError; }
    get filteredDetailRows() {
        const q = this.detailSearch;
        const base = !q ? this.detailRows : this.detailRows.filter(r =>
            [r.name, r.phone, r.source, r.owner, r.project, r.status, r.extra]
                .some(v => (v || '').toLowerCase().includes(q)));
        return base.map(r => ({
            ...r,
            recordUrl:   r.id ? `/lightning/r/${r.id}/view` : null,
            phoneShow:   r.phone   || '—',
            sourceShow:  r.source  || '—',
            projectShow: r.project || '—',
            statusShow:  r.status  || '—',
            ownerShow:   r.owner   || '—',
            extraShow:   r.extra   || '',
            dateShow:    r.createdDate || '—'
        }));
    }
}