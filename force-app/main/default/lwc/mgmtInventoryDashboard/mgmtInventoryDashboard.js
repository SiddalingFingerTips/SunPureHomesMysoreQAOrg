import { LightningElement, track } from 'lwc';
import getInventorySection from '@salesforce/apex/MgmtInventorySectionController.getInventorySection';
import getProjectLeadDetails from '@salesforce/apex/MgmtInventorySectionController.getProjectLeadDetails';

const PERIODS = [
    { value: 'today', label: 'Today' },
    { value: 'week', label: 'Weekly' },
    { value: 'month', label: 'Monthly' }
];
const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December'];
const MS_DAY = 86400000;

export default class MgmtInventoryDashboard extends LightningElement {

    @track period = 'today';
    @track isLoading = false;
    @track loadError;

    @track weekFrom;
    @track weekTo;
    @track selMonth;
    @track selYear;

    @track totalBookings = 0;
    @track formattedTotalValue = '—';
    @track leadToBookingPct = 0;
    @track svToBookingPct = 0;
    @track projects = [];
    @track projTotal = {};
    @track inventory = [];

    _bookingsAll = [];

    @track windowFrom = '';
    @track windowTo = '';
    @track asOf = '';

    // bookings drill modal
    @track drillOpen = false;
    @track drillSearch = '';
    @track drillRows = [];

    // project leads drill modal
    @track leadsDrillOpen = false;
    @track leadsDrillLoading = false;
    @track leadsDrillTitle = '';
    @track leadsDrillSearch = '';
    @track leadsDrillError;
    _leadsAll = [];

    connectedCallback() {
        const now = new Date();
        this.weekFrom = this._iso(now);
        this.weekTo = this._iso(new Date(now.getTime() + 6 * MS_DAY));
        this.selMonth = now.getMonth() + 1;
        this.selYear = now.getFullYear();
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
    _downloadCsvViaAnchor(anchorSelector, title, csvContent) {
        try {
            const dataUri = 'data:text/csv;charset=utf-8,' + encodeURIComponent('\uFEFF' + csvContent);
            const safeTitle = (title || 'export').replace(/[^a-z0-9]+/gi, '_');
            const fileName = `${safeTitle}_${this._iso(new Date())}.csv`;

            // anchor lives inside this component's own template — Lightning Web
            // Security blocks clicking detached elements from document.createElement()
            const anchor = this.template.querySelector(anchorSelector);
            if (!anchor) { console.error('Download anchor not found:', anchorSelector); return; }
            anchor.href = dataUri;
            anchor.download = fileName;
            anchor.click();
        } catch (err) {
            console.error('CSV download failed:', err);
        }
    }

    _windowParams() {
        return {
            period: this.period,
            weekFrom: this.period === 'week' ? this.weekFrom : null,
            weekTo: this.period === 'week' ? this.weekTo : null,
            selMonth: this.period === 'month' ? this.selMonth : null,
            selYear: this.period === 'month' ? this.selYear : null
        };
    }

    /* ── filters ─────────────────────────────────────────────────────── */

    get periodButtons() {
        return PERIODS.map(p => ({
            ...p, cls: 'seg-btn' + (p.value === this.period ? ' seg-btn-active' : '')
        }));
    }
    get showWeekFilter() { return this.period === 'week'; }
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
    handleMonth(event) { this.selMonth = Number(event.target.value); this.load(); }
    handleYear(event) { this.selYear = Number(event.target.value); this.load(); }
    handleRefresh() { this.load(); }

    /* ── data load ───────────────────────────────────────────────────── */

    async load() {
        this.isLoading = true;
        this.loadError = undefined;
        try {
            const r = JSON.parse(await getInventorySection(this._windowParams()));

            this.totalBookings = r.totalBookings || 0;
            this.formattedTotalValue = r.formattedTotalValue || '—';
            this.leadToBookingPct = r.leadToBookingPct || 0;
            this.svToBookingPct = r.svToBookingPct || 0;

            this._bookingsAll = (r.bookings || []).map((b, i) => ({
                ...b,
                key: b.id + '_' + i,
                openUrl: '/lightning/r/Booking__c/' + b.id + '/view'
            }));

            this.projects = (r.projects || []).map((p, i) => ({
                ...p,
                key: p.projectName + '_' + i,
                barStyle: `width:${p.convPct}%;`
            }));
            this.projTotal = this._projTotals(r.projects || []);

            this.inventory = (r.inventory || []).map((v, i) => ({
                ...v,
                key: v.projectName + '_' + i,
                barStyle: `width:${v.availablePct}%;`
            }));

            this.windowFrom = r.windowFrom || '';
            this.windowTo = r.windowTo || '';
            this.asOf = new Date().toLocaleTimeString('en-IN', {
                hour: '2-digit', minute: '2-digit', timeZone: 'Asia/Kolkata'
            });

            if (r.errors && r.errors.length) {
                // eslint-disable-next-line no-console
                console.warn('Inventory section partial errors:', r.errors);
            }
        } catch (e) {
            this.loadError = e?.body?.message || e?.message || 'Unknown error';
        } finally {
            this.isLoading = false;
        }
    }

    _projTotals(rows) {
        const t = {
            leads: 0, svScheduled: 0, svDone: 0, bookings: 0,
            rnr: 0, followUp: 0, notInterested: 0, poor: 0
        };
        rows.forEach(p => {
            t.leads += p.leads || 0;
            t.svScheduled += p.svScheduled || 0;
            t.svDone += p.svDone || 0;
            t.bookings += p.bookings || 0;
            t.rnr += p.rnr || 0;
            t.followUp += p.followUp || 0;
            t.notInterested += p.notInterested || 0;
            t.poor += p.poor || 0;
        });
        t.count = rows.length;
        t.convPct = t.leads > 0 ? Math.round(100 * t.bookings / t.leads) : 0;
        t.leadToSvPct = t.leads > 0 ? Math.round(100 * t.svDone / t.leads) : 0;
        t.svToBookingPct = t.svDone > 0 ? Math.round(100 * t.bookings / t.svDone) : 0;
        t.barStyle = `width:${t.convPct}%;`;
        return t;
    }

    /* ── bookings drill ──────────────────────────────────────────────── */

    openBookings() {
        this.drillSearch = '';
        this.drillRows = this._bookingsAll;
        this.drillOpen = true;
    }
    closeDrill() { this.drillOpen = false; this.drillRows = []; this.drillSearch = ''; }
    stopProp(e) { e.stopPropagation(); }

    handleDrillSearch(event) {
        this.drillSearch = (event.target.value || '').toLowerCase();
        if (!this.drillSearch) { this.drillRows = this._bookingsAll; return; }
        const q = this.drillSearch;
        this.drillRows = this._bookingsAll.filter(b =>
            (b.bookingName && b.bookingName.toLowerCase().includes(q)) ||
            (b.leadName && b.leadName.toLowerCase().includes(q)) ||
            (b.projectName && b.projectName.toLowerCase().includes(q)) ||
            (b.salesManager && b.salesManager.toLowerCase().includes(q)) ||
            (b.stage && b.stage.toLowerCase().includes(q)) ||
            (b.blockWingTower && b.blockWingTower.toLowerCase().includes(q))
        );
    }
    handleBookingsDownload() {
        const rows = this.drillRows;
        if (!rows || !rows.length) return;
        const headers = ['Booking', 'Lead', 'Project', 'Block/Wing', 'Floor', 'Stage', 'Source', 'Manager', 'Date', 'Value'];
        const csvRows = rows.map(b => [
            b.bookingName, b.leadName, b.projectName, b.blockWingTower, b.floor,
            b.stage, b.source, b.salesManager, b.bookingDate, b.formattedValue
        ]);
        this._downloadCsvViaAnchor('.drill-hidden-anchor', 'Bookings_Done', this._toCsv(headers, csvRows));
    }

    get drillCountLabel() {
        return this.drillRows.length + ' of ' + this._bookingsAll.length + ' records';
    }
    get drillWindowLabel() { return this.windowFrom + ' → ' + this.windowTo; }
    get drillEmpty() { return this.drillRows.length === 0; }
    get hasBookings() { return this.totalBookings > 0; }
    get hasProjects() { return this.projects.length > 0; }
    get hasInventory() { return this.inventory.length > 0; }

    get windowLabel() {
        return this.windowFrom && this.windowTo
            ? `${this.windowFrom} → ${this.windowTo} (IST)` : '';
    }

    /* ── project-wise "View all" leads drill ─────────────────────────── */

    async openProjectLeads(event) {
        const projId = event?.currentTarget?.dataset?.proj || null;
        const label = event?.currentTarget?.dataset?.label || 'All Leads — by Project';
        this.leadsDrillOpen = true;
        this.leadsDrillLoading = true;
        this.leadsDrillTitle = label;
        this.leadsDrillSearch = '';
        this.leadsDrillError = undefined;
        this._leadsAll = [];
        try {
            const res = JSON.parse(await getProjectLeadDetails({
                ...this._windowParams(),
                projectId: projId
            }));
            if (res.error) this.leadsDrillError = res.error;
            this._leadsAll = (res.rows || []).map((r, i) => ({
                ...r,
                key: (r.id || 'row') + '_' + i,
                openUrl: r.id ? '/lightning/r/Lead/' + r.id + '/view' : null,
                phoneShow: r.phone || '—',
                sourceShow: r.source || '—',
                statusShow: r.status || '—',
                responseShow: r.custResponse || '—',
                ownerShow: r.owner || '—',
                cityShow: r.city || '—',
                projectShow: r.project || '—',
                dateShow: r.createdDate || '—'
            }));
        } catch (e) {
            this.leadsDrillError = e?.body?.message || e?.message || 'Failed to load';
        } finally {
            this.leadsDrillLoading = false;
        }
    }
    closeLeadsDrill() { this.leadsDrillOpen = false; this._leadsAll = []; this.leadsDrillSearch = ''; }
    handleLeadsSearch(e) { this.leadsDrillSearch = (e.target.value || '').toLowerCase(); }
    handleLeadsDownload() {
        const rows = this.leadsDrillRows;
        if (!rows || !rows.length) return;
        const headers = ['Name', 'Phone', 'Project', 'City', 'Source', 'Status', 'Response', 'Owner', 'Date'];
        const csvRows = rows.map(r => [
            r.name, r.phoneShow, r.projectShow, r.cityShow,
            r.sourceShow, r.statusShow, r.responseShow, r.ownerShow, r.dateShow
        ]);
        this._downloadCsvViaAnchor('.leads-drill-hidden-anchor', this.leadsDrillTitle, this._toCsv(headers, csvRows));
    }

    get leadsDrillRows() {
        const q = this.leadsDrillSearch;
        if (!q) return this._leadsAll;
        return this._leadsAll.filter(r =>
            [r.name, r.phone, r.email, r.source, r.owner, r.project, r.city, r.status]
                .some(v => (v || '').toLowerCase().includes(q)));
    }
    get leadsDrillEmpty() { return !this.leadsDrillLoading && this.leadsDrillRows.length === 0 && !this.leadsDrillError; }
    get leadsDrillCountLabel() { return this.leadsDrillRows.length + ' of ' + this._leadsAll.length + ' records'; }
}