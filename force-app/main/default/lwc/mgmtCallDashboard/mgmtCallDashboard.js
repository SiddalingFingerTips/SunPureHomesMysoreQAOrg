import { LightningElement, track } from 'lwc';
import getCallSection from '@salesforce/apex/MgmtCallSectionController.getCallSection';
import getCallDrill   from '@salesforce/apex/MgmtCallSectionController.getCallDrill';

const PERIODS = [
    { value: 'today', label: 'Today'   },
    { value: 'week',  label: 'Weekly'  },
    { value: 'month', label: 'Monthly' }
];
const MONTHS = ['January','February','March','April','May','June',
                'July','August','September','October','November','December'];
const MS_DAY = 86400000;

export default class MgmtCallDashboard extends LightningElement {

    @track period = 'today';
    @track isLoading = false;
    @track loadError;

    @track weekFrom;
    @track weekTo;
    @track selMonth;
    @track selYear;

    @track roleGroups = [];
    @track grandTotal = {};
    @track split = {};

    @track windowFrom = '';
    @track windowTo = '';
    @track asOf = '';

    // drill modal state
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

    _windowParams() {
        return {
            period:   this.period,
            weekFrom: this.period === 'week'  ? this.weekFrom : null,
            weekTo:   this.period === 'week'  ? this.weekTo   : null,
            selMonth: this.period === 'month' ? this.selMonth : null,
            selYear:  this.period === 'month' ? this.selYear  : null
        };
    }

    /* ── filters (identical to Leads tab) ───────────────────────────── */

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
            const r = JSON.parse(await getCallSection(this._windowParams()));

            this.roleGroups = this._group(r.callAgents || []);
            this.grandTotal = this._totals(r.callAgents || []);

            const s = r.callSplit || {};
            this.split = {
                coordTotal:     s.coordTotal        || 0,
                coordConnected: s.coordConnected    || 0,
                coordMissed:    s.coordNotConnected || 0,
                mgrTotal:       s.mgrTotal          || 0,
                mgrConnected:   s.mgrConnected      || 0,
                mgrMissed:      s.mgrNotConnected   || 0
            };

            this.windowFrom = r.windowFrom || '';
            this.windowTo   = r.windowTo   || '';
            this.asOf = new Date().toLocaleTimeString('en-IN', {
                hour: '2-digit', minute: '2-digit', timeZone: 'Asia/Kolkata'
            });

            if (r.errors && r.errors.length) {
                // eslint-disable-next-line no-console
                console.warn('Call section partial errors:', r.errors);
            }
        } catch (e) {
            this.loadError = e?.body?.message || e?.message || 'Unknown error';
        } finally {
            this.isLoading = false;
        }
    }

    _group(rows) {
        const order = ['Sales Coordinators', 'Sales Managers', 'Other / Unassigned'];
        const map = new Map();
        rows.forEach(a => {
            const key = a.roleLabel || 'Other / Unassigned';
            if (!map.has(key)) map.set(key, []);
            map.get(key).push(this._decorateAgent(a));
        });
        return order.filter(k => map.has(k)).map(k => ({
            key: k,
            label: k,
            subLabel: k + ' — subtotal',
            rows: map.get(k),
            subtotal: this._totals(map.get(k))
        }));
    }

    _decorateAgent(a) {
        const chips = (a.statusBreakdown || []).map((s, i) => ({
            ...s,
            key: a.name + '_' + s.label + '_' + i,
            cls: 'chip ' + (s.connected ? 'chip-green' : 'chip-red')
        }));
        return {
            ...a,
            key: a.name,
            initials: a.name.split(' ').map(x => x[0]).join('').slice(0, 2).toUpperCase(),
            minutesDisp: Math.round(a.minutes || 0),
            chips,
            barStyle: `width:${a.connectPct}%;`,
            rowCls: 'agent-row row-click' + (a.highestRnr ? ' rnr-row' : ''),
            showRnrBadge: !!a.highestRnr
        };
    }

    _totals(rows) {
        const t = { total: 0, inbound: 0, inboundMissed: 0, outbound: 0,
                    outboundConnected: 0, outboundMissed: 0, minutes: 0, answered: 0 };
        rows.forEach(a => {
            t.total             += a.total || 0;
            t.inbound           += a.inbound || 0;
            t.inboundMissed     += a.inboundMissed || 0;
            t.outbound          += a.outbound || 0;
            t.outboundConnected += a.outboundConnected || 0;
            t.outboundMissed    += a.outboundMissed || 0;
            t.minutes           += a.minutes || 0;
            t.answered          += a.answered || 0;
        });
        t.minutesDisp = Math.round(t.minutes);
        t.connectPct  = t.total > 0 ? Math.round(100 * t.answered / t.total) : 0;
        t.barStyle    = `width:${t.connectPct}%;`;
        return t;
    }

    /* ── drill-down (row click / View all / profile row) ────────────── */

    handleViewAll() {
        this._openDrill('All calls in period', 'all', null);
    }
    handleAgentClick(event) {
        const name = event.currentTarget.dataset.agent;
        if (name) this._openDrill('Calls — ' + name, 'agent', name);
    }
    handleRoleClick(event) {
        const role = event.currentTarget.dataset.role;
        const label = role === 'mgr' ? 'Sales Manager' : 'Sales Coordinator';
        this._openDrill('Calls — ' + label, 'role', role);
    }
    closeDrill() { this.drillOpen = false; this.drillRows = []; this._drillAll = []; this.drillSearch = ''; }
    stopProp(event) { event.stopPropagation(); }

    async _openDrill(title, filterType, filterValue) {
        this.drillTitle = title;
        this.drillOpen = true;
        this.drillLoading = true;
        this.drillSearch = '';
        this.drillRows = [];
        this._drillAll = [];
        try {
            const r = JSON.parse(await getCallDrill({
                ...this._windowParams(), filterType, filterValue
            }));
            this._drillAll = (r.rows || []).map((d, i) => ({
                ...d,
                key: d.id + '_' + i,
                statusCls: 'chip ' + (d.connected ? 'chip-green' : 'chip-red'),
                hasRec: !!d.recUrl,
                openUrl: '/lightning/r/Call_Detail__c/' + d.id + '/view'
            }));
            this.drillRows = this._drillAll;
        } catch (e) {
            // eslint-disable-next-line no-console
            console.error('Drill load failed', e);
        } finally {
            this.drillLoading = false;
        }
    }

    // search inside the drill (lead name / agent / phone / status / type)
    handleDrillSearch(event) {
        this.drillSearch = (event.target.value || '').toLowerCase();
        if (!this.drillSearch) { this.drillRows = this._drillAll; return; }
        const q = this.drillSearch;
        this.drillRows = this._drillAll.filter(d =>
            (d.leadName && d.leadName.toLowerCase().includes(q)) ||
            (d.owner    && d.owner.toLowerCase().includes(q))    ||
            (d.fromNo   && String(d.fromNo).toLowerCase().includes(q)) ||
            (d.toNo     && String(d.toNo).toLowerCase().includes(q))   ||
            (d.status   && d.status.toLowerCase().includes(q))   ||
            (d.callType && d.callType.toLowerCase().includes(q))
        );
    }
    handleDownload() {
        try {
            const rows = this.drillRows;
            if (!rows || !rows.length) return;

            const headers = ['Lead/Call','Agent','Status','Type','Time','Duration'];
            const csvRows = rows.map(d => [
                d.leadName, d.owner, d.status, d.callType, d.stamp, d.minutes
            ]);

            const esc = (val) => {
                const s = (val === null || val === undefined) ? '' : String(val);
                return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
            };
            const csvContent = [headers, ...csvRows]
                .map(row => row.map(esc).join(','))
                .join('\r\n');
            const dataUri = 'data:text/csv;charset=utf-8,' + encodeURIComponent('\uFEFF' + csvContent);

            const safeTitle = (this.drillTitle || 'export').replace(/[^a-z0-9]+/gi, '_');
            const fileName  = `${safeTitle}_${this._iso(new Date())}.csv`;

            // anchor lives inside this component's own template — Lightning Web
            // Security blocks clicking detached elements from document.createElement()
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
    get hasAgents() { return this.roleGroups.length > 0; }
}