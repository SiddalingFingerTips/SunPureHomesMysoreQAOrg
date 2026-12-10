import { LightningElement, track } from 'lwc';
import getSourceMatrix from '@salesforce/apex/MgmtSourceMatrixController.getSourceMatrix';

/* ── Period tabs ── */
const PERIODS = [
    { value: 'today', label: 'Today'   },
    { value: 'week',  label: 'Weekly'  },
    { value: 'month', label: 'Monthly' }
];
const MONTHS = ['January','February','March','April','May','June',
                'July','August','September','October','November','December'];
const MS_DAY = 86400000;

/* ── Source-wise Matrix rows: order matches the customer's sheet ── */
const PSM_METRICS = [
    { key:'leads',         label:'Total Leads' },
    { key:'followUp',      label:'Follow-up' },
    { key:'rnr',           label:'RnR' },
    { key:'svDone',        label:'Site Visits Done' },
    { key:'svScheduled',   label:'Site Visit Scheduled' },
    { key:'notInterested', label:'Not Interested' },
    { key:'poor',          label:'Poor' },
    { key:'leadToSvPct',   label:'Lead \u2192 SV %', pct:true },
    { key:'svToSalePct',   label:'SV \u2192 Sale %', pct:true },
    { key:'sale',          label:'Total Sale' }
];

export default class MgmtSourceMatrixDashboard extends LightningElement {

    @track period    = 'today';
    @track isLoading = false;
    @track loadError;

    @track weekFrom;
    @track weekTo;
    @track selMonth;
    @track selYear;

    @track windowFrom = '';
    @track windowTo   = '';
    @track asOf       = '';

    /* raw matrix payload from Apex: { sources:[], projects:[], grand:{} } */
    _matrix = { sources: [], projects: [], grand: null };

    /* Source-wise Matrix: projectName -> expanded? */
    @track psmExpanded = {};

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

    /* ── filters ─────────────────────────────────────────────────────── */
    get showGrandTotal() { return false; }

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

    /* ── data load ───────────────────────────────────────────────────── */

    async load() {
        this.isLoading = true;
        this.loadError = undefined;
        try {
            const r = JSON.parse(await getSourceMatrix(this._windowParams()));
            this._matrix = {
                sources:  r.sources  || [],
                projects: r.projects || [],
                grand:    r.grand    || null
            };
            this.windowFrom = r.windowFrom || '';
            this.windowTo   = r.windowTo   || '';
            this.asOf = new Date().toLocaleTimeString('en-IN', {
                hour: '2-digit', minute: '2-digit', timeZone: 'Asia/Kolkata'
            });
            if (r.errors && r.errors.length) {
                // eslint-disable-next-line no-console
                console.warn('Source matrix partial errors:', r.errors);
            }
        } catch (e) {
            this.loadError = e?.body?.message || e?.message || 'Unknown error';
            this._matrix = { sources: [], projects: [], grand: null };
        } finally {
            this.isLoading = false;
        }
    }

    /* ════════════════════════════════════════════════════════════════════
       SOURCE-WISE MATRIX — sources as rows, metrics as columns (+ Total)
       Transposed so the table extends downward as sub-sources grow, never
       sideways.  Mirrors AdminDashboard._psmCells / _psmBuild exactly.
       ════════════════════════════════════════════════════════════════════ */
    _psmCells(cell) {
        return PSM_METRICS.map(def => ({
            key:  def.key,
            show: def.pct ? (cell?.[def.key] || 0) + '%' : (cell?.[def.key] || 0),
            cls:  def.pct ? 'num psm-pct' : 'num'
        }));
    }
    _psmBuild(row) {
        const names = this._matrix.sources || [];
        const cells = row?.sources || [];
        const sourceRows = names.map((nm, i) => ({
            key:    nm,
            label:  nm,
            values: this._psmCells(cells[i])
        }));
        const totalRow = { key:'__total__', label:'Total', values: this._psmCells(row?.total) };
        return { sourceRows, totalRow };
    }

    get hasPsm()        { return (this._matrix.projects || []).length > 0; }
    get psmEmptyMsg() {
        return 'No leads with a Project in this period. Try the Monthly or Quarterly view, '
             + 'or check that leads have a Project populated.';
    }
    get psmHeaderCols() { return PSM_METRICS.map(m => ({ key:m.key, label:m.label })); }

    get psmGrand()         { return this._psmBuild(this._matrix.grand); }
    get psmGrandRows()     { return this.psmGrand.sourceRows; }
    get psmGrandTotalRow() { return this.psmGrand.totalRow; }

    get psmProjects() {
        return (this._matrix.projects || []).map((p, i) => {
            const exp = !!this.psmExpanded[p.projectName];
            const built = exp ? this._psmBuild(p) : { sourceRows: [], totalRow: null };
            return {
                uiKey:       p.projectName + '#' + i,   // unique render key (names may collide)
                projectName: p.projectName,             // stable toggle key
                leads:    p.total?.leads || 0,
                svDone:   p.total?.svDone || 0,
                sale:     p.total?.sale || 0,
                leadToSv: p.total?.leadToSvPct || 0,
                expanded: exp,
                chevron:  exp ? '\u25be' : '\u25b8',
                sourceRows: built.sourceRows,           // built only when open
                totalRow:   built.totalRow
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

    get windowLabel() {
        return this.windowFrom && this.windowTo
            ? `${this.windowFrom} → ${this.windowTo} (IST)` : '';
    }

    /* ── CSV download (Source-Wise Matrix) ─────────────────────────── */
    _psmCsvRows(sourceRows, totalRow) {
        const headers = ['Source', ...PSM_METRICS.map(m => m.label)];
        const rows = sourceRows.map(s => [s.label, ...s.values.map(v => v.show)]);
        if (totalRow) rows.push([totalRow.label, ...totalRow.values.map(v => v.show)]);
        return [headers, ...rows];
    }

    _downloadCsv(title, tableRows) {
        try {
            const esc = (val) => {
                const s = (val === null || val === undefined) ? '' : String(val);
                return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
            };
            const csvContent = tableRows.map(row => row.map(esc).join(',')).join('\r\n');
            const dataUri = 'data:text/csv;charset=utf-8,' + encodeURIComponent('\uFEFF' + csvContent);

            const safeTitle = (title || 'export').replace(/[^a-z0-9]+/gi, '_');
            const fileName  = `${safeTitle}_${this._iso(new Date())}.csv`;

            // anchor lives inside this component's own template — Lightning Web
            // Security blocks clicking detached elements from document.createElement()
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
        this._downloadCsv('All_Projects_Total', this._psmCsvRows(sourceRows, totalRow));
    }

    onDownloadProject(event) {
        event.stopPropagation(); // don't trigger the accordion toggle
        const projName = event.currentTarget.dataset.proj;
        const proj = (this._matrix.projects || []).find(p => p.projectName === projName);
        if (!proj) return;
        const built = this._psmBuild(proj);
        this._downloadCsv(projName, this._psmCsvRows(built.sourceRows, built.totalRow));
    }
}