import { LightningElement, track } from 'lwc';
import getConversionData from '@salesforce/apex/MgmtConversionController.getConversionData';
import getDetailRecords from '@salesforce/apex/AdminDashboardController.getDetailRecords';
import getInventorySection from '@salesforce/apex/MgmtInventorySectionController.getInventorySection';
import getPerformanceData from '@salesforce/apex/MgmtConversionController.getPerformanceData';
import getPerformanceDetail from '@salesforce/apex/MgmtConversionController.getPerformanceDetail';
import getBookedUnitsForProject from '@salesforce/apex/MgmtInventorySectionController.getBookedUnitsForProject';

const PERIODS = [
    { value: 'today', label: 'Today' },
    { value: 'week', label: 'Weekly' },
    { value: 'month', label: 'Monthly' }
];
const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December'];
const MS_DAY = 86400000;

/* Avatar palette (drill rows) */
const AV_COLORS = [
    { bg: '#DBEAFE', c: '#1E40AF' }, { bg: '#DCFCE7', c: '#15803D' },
    { bg: '#FEF3C7', c: '#92400E' }, { bg: '#F3E8FF', c: '#6B21A8' },
    { bg: '#FEE2E2', c: '#991B1B' }, { bg: '#CCFBF1', c: '#0F766E' },
    { bg: '#FFE4E6', c: '#9F1239' }, { bg: '#E0E7FF', c: '#3730A3' }
];
const ini = n => (n || '').split(' ').map(w => w[0] || '').join('').substring(0, 2).toUpperCase() || '?';
const avS = i => { const c = AV_COLORS[i % AV_COLORS.length]; return `background:${c.bg};color:${c.c};`; };

export default class MgmtConversionDashboard extends LightningElement {

    @track period = 'today';
    @track isLoading = false;
    @track loadError;

    @track weekFrom;
    @track weekTo;
    @track selMonth;
    @track selYear;
    @track inventory = [];

    @track d = {
        totalLeads: 0, contactedLeads: 0, interestedLeads: 0,
        journey: {}, businessImpact: {}, conv: {}
    };

    @track windowFrom = '';
    @track windowTo = '';
    @track asOf = '';
    // window echoed from server so drills query the identical range
    _fromIso = null; _toIso = null; _dateFrom = null; _dateTo = null;

    /* drill modal */
    @track showDetail = false;
    @track detailLoading = false;
    @track detailRows = [];
    @track detailTitle = '';
    @track detailError = null;
    @track detailSearch = '';
    _detailType = '';

    /* Bookings Done drill */
    @track bookingsList = [];
    @track cancelledBookingsList = [];   // 👈 ADD

    @track drillOpen = false;
    @track drillSearch = '';
    @track drillRows = [];
    @track drillBase = [];      // 👈 ADD — currently active dataset (all or filtered)
    @track drillTitle = 'Booking Documentation Pending';   // 👈 ADD

    @track perf = {
        coordinatorSvDone: { total: 0, bars: [], hasData: false },
        managerSvDone: { total: 0, bars: [], hasData: false },
        managerVisitType: { total: 0, rows: [], hasData: false },

        managerBookingDone: { total: 0, bars: [], hasData: false },
        projectWiseBooking: { total: 0, bars: [], hasData: false },
        sourceWise: { total: 0, bars: [], hasData: false },
        leadTat15: { total: 0, segments: [], legend: [], hasData: false },
        leadTat30: { total: 0, segments: [], legend: [], hasData: false },
        leadTat60: { total: 0, segments: [], legend: [], hasData: false }
    };
    get showValueColumn() {
        return this.drillTitle === 'Booked' || this.drillTitle === 'Booking Cancellation';
    }

    get showUnitColumns() {
    return this.drillTitle.startsWith('Booked Units');
}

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

    get biOppOpen() { return this.d?.businessImpact?.oppOpen ?? 0; }
    get biOppQualify() { return this.d?.businessImpact?.oppQualify ?? 0; }
    get biOppPropose() { return this.d?.businessImpact?.oppPropose ?? 0; }
    get biOppClosedWon() { return this.d?.businessImpact?.oppClosedWon ?? 0; }
    get hasInventory() { return this.inventory.length > 0; }
    // get cancelledCount() {
    //     return (this.bookingsList || []).filter(b =>
    //         (b.stage || '').trim().toLowerCase() === 'cancelled'
    //     ).length;
    // }
    get cancelledCount() {
        return (this.cancelledBookingsList || []).length;
    }
    get biPendingDocs() { return this.d?.businessImpact?.pendingDocsCount ?? 0; }

    /* ── filters ── */
    get periodButtons() {
        return PERIODS.map(p => ({ ...p, cls: 'seg-btn' + (p.value === this.period ? ' seg-btn-active' : '') }));
    }
    get showWeekFilter() { return this.period === 'week'; }
    get showMonthFilter() { return this.period === 'month'; }
    get monthOptions() {
        return MONTHS.map((m, i) => ({ label: m, value: String(i + 1), selected: (i + 1) === Number(this.selMonth) }));
    }
    get yearOptions() {
        const y = new Date().getFullYear();
        return [y - 2, y - 1, y].map(v => ({ label: String(v), value: String(v), selected: v === Number(this.selYear) }));
    }
    handlePeriod(e) { const p = e.currentTarget.dataset.period; if (p && p !== this.period) { this.period = p; this.load(); } }
    handleWeekFrom(e) {
        this.weekFrom = e.target.value;
        if (this.weekFrom) { this.weekTo = this._iso(new Date(new Date(this.weekFrom).getTime() + 6 * MS_DAY)); this.load(); }
    }
    handleWeekTo(e) { this.weekTo = e.target.value; if (this.weekTo) this.load(); }
    handleMonth(e) { this.selMonth = Number(e.target.value); this.load(); }
    handleYear(e) { this.selYear = Number(e.target.value); this.load(); }
    handleRefresh() { this.load(); }
    openCancelledBookings() {
        this.drillSearch = '';
        this.drillTitle = 'Booking Cancellation';
        this.drillBase = this.cancelledBookingsList || [];
        this.drillRows = this.drillBase;
        this.drillOpen = true;
    }


async openInventoryBookedDrill(e) {
    const projectName = e.currentTarget.dataset.project;
    this.drillSearch = '';
    this.drillTitle = 'Booked Units — ' + projectName;
    this.drillOpen = true;
    this.drillRows = [];
    this.drillBase = [];

    try {
        const res = JSON.parse(await getBookedUnitsForProject({ projectName }));
        const rows = (res.rows || []).map((r, i) => ({
            key: i,
            unitName: r.unitName,
            projectName: r.projectName,
            customerName: r.customerName,
            source: r.source
        }));
        this.drillBase = rows;
        this.drillRows = rows;
    } catch (err) {
        console.error('Booked units drill failed:', err);
    }
}
    /* First Visit vs Revisit — side-by-side counts per manager */
    _buildVisitTypeRows(rawItems) {
        const items = rawItems || [];
        const total = items.reduce((s, i) => s + (i.count || 0) + (i.secondaryCount || 0), 0);
        const rows = items.map((it, idx) => ({
            key: it.name + '_' + idx,
            name: it.name,
            firstVisit: it.count || 0,
            revisit: it.secondaryCount || 0
        }));
        rows.sort((a, b) => (b.firstVisit + b.revisit) - (a.firstVisit + a.revisit));
        return { total, rows, hasData: rows.length > 0 };
    }

    /* Grouped bar chart matching reference image: gridlines, value labels on top of bars */
    _buildGroupedBars(onTimeItems, delayedItems, notCalledItems) {
        const onTime = onTimeItems || [];
        const delayed = delayedItems || [];
        const notCalled = notCalledItems || [];

        const map = new Map();
        const ensure = (nm) => {
            if (!map.has(nm)) map.set(nm, { name: nm, onTime: 0, late: 0, notCalled: 0 });
            return map.get(nm);
        };
        onTime.forEach(it => { ensure(it.name).onTime = it.count || 0; });
        delayed.forEach(it => { ensure(it.name).late = it.count || 0; });
        notCalled.forEach(it => { ensure(it.name).notCalled = it.count || 0; });

        const rows = Array.from(map.values());
        const rawMax = rows.reduce((m, r) => Math.max(m, r.onTime, r.late, r.notCalled), 0);
        const maxVal = this._niceMax(rawMax);

        const groups = rows.map((r, idx) => ({
            key: r.name + '_' + idx,
            name: r.name,
            onTime: r.onTime,
            late: r.late,
            notCalled: r.notCalled,
            onTimeHeight: `height:${maxVal > 0 ? Math.round((r.onTime / maxVal) * 100) : 0}%;`,
            lateHeight: `height:${maxVal > 0 ? Math.round((r.late / maxVal) * 100) : 0}%;`,
            notCalledHeight: `height:${maxVal > 0 ? Math.round((r.notCalled / maxVal) * 100) : 0}%;`
        }));

        const yAxisTicks = [4, 3, 2, 1, 0].map(i => Math.round((maxVal / 4) * i));

        return { groups, hasData: groups.length > 0, maxVal, yAxisTicks };
    }

    _niceMax(val) {
        if (val <= 0) return 4;
        const magnitude = Math.pow(10, Math.floor(Math.log10(val)));
        const residual = val / magnitude;
        let niceResidual;
        if (residual <= 1) niceResidual = 1;
        else if (residual <= 2) niceResidual = 2;
        else if (residual <= 5) niceResidual = 5;
        else niceResidual = 10;
        return niceResidual * magnitude;
    }
    _buildBars(rawItems) {
        const items = rawItems || [];
        const total = items.reduce((s, i) => s + (i.count || 0), 0);
        const max = items.reduce((m, i) => Math.max(m, i.count || 0), 0);
        const n = items.length;

        const bars = items.map((it, idx) => {
            const pct = it.pct != null ? it.pct : (total > 0 ? Math.round((it.count / total) * 100) : 0);
            const widthPct = max > 0 ? Math.round((it.count / max) * 100) : 0;
            const color = this._perfColor(idx, n);   // 👈 FIX — always gradient, ignore Apex-supplied color
            const countLabel = (it.secondaryCount && it.secondaryCount > 0)
                ? `${it.count}/${it.secondaryCount} · ${pct}%`
                : `${it.count} · ${pct}%`;
            return {
                key: it.name + '_' + idx,
                name: it.name,
                count: it.count,
                pct,
                countLabel,
                rank: idx + 1,
                barStyle: `width:${widthPct}%; background:${color};`,
                dotStyle: `background:${color};`
            };
        });

        return { total, bars, hasData: items.length > 0 };
    }

    _perfColor(idx, n) {
        if (n <= 1) return '#22C55E';
        const t = idx / (n - 1);
        if (t <= 0.5) return this._lerpColor([34, 197, 94], [245, 158, 11], t / 0.5);
        return this._lerpColor([245, 158, 11], [239, 68, 68], (t - 0.5) / 0.5);
    }

    _lerpColor(a, b, t) {
        const rgb = a.map((v, i) => Math.round(v + (b[i] - v) * t));
        return `rgb(${rgb[0]},${rgb[1]},${rgb[2]})`;
    }

    /* Merge On Time / Delayed / Not-Called lists into one stacked row per person */
    _buildStackedTat(onTimeItems, delayedItems, notCalledItems) {
        const onTime = onTimeItems || [];
        const delayed = delayedItems || [];
        const notCalled = notCalledItems || [];

        const map = new Map();
        const ensure = (nm) => {
            if (!map.has(nm)) map.set(nm, { name: nm, onTime: 0, late: 0, notCalled: 0, total: 0 });
            return map.get(nm);
        };

        onTime.forEach(it => {
            const row = ensure(it.name);
            row.onTime = it.count || 0;
            row.total = it.secondaryCount || row.total;
        });
        delayed.forEach(it => {
            const row = ensure(it.name);
            row.late = it.count || 0;
            row.total = it.secondaryCount || row.total;
        });
        notCalled.forEach(it => {
            const row = ensure(it.name);
            row.notCalled = it.count || 0;
            row.total = it.secondaryCount || row.total;
        });

        const rows = Array.from(map.values())
            .filter(r => r.total > 0)
            .sort((a, b) => (b.onTime / (b.total || 1)) - (a.onTime / (a.total || 1))); // best on-time% first

        const stacked = rows.map((r, idx) => {
            const onTimePct = r.total > 0 ? Math.round((r.onTime / r.total) * 100) : 0;
            const latePct = r.total > 0 ? Math.round((r.late / r.total) * 100) : 0;
            const notCalledPct = r.total > 0 ? Math.max(0, 100 - onTimePct - latePct) : 0;
            return {
                key: r.name + '_' + idx,
                name: r.name,
                total: r.total,
                onTime: r.onTime,
                late: r.late,
                notCalled: r.notCalled,
                onTimePct,
                latePct,
                notCalledPct,
                onTimeStyle: `width:${onTimePct}%;`,
                lateStyle: `width:${latePct}%;`,
                notCalledStyle: `width:${notCalledPct}%;`
            };
        });

        return { rows: stacked, hasData: stacked.length > 0 };
    }
    _buildRing(rawItems) {
        const items = rawItems || [];
        const total = items.reduce((s, i) => s + (i.count || 0), 0);
        const r = 50;
        const C = 2 * Math.PI * r;
        let cum = 0;
        const segments = items.map((it, idx) => {
            const color = this._ringColor(idx);   // 👈 FIX — distinct color per person
            const frac = total > 0 ? it.count / total : 0;
            const len = frac * C;
            const style = `stroke-dasharray:${len} ${C - len}; stroke-dashoffset:${-cum}; stroke:${color};`;
            cum += len;
            return { key: it.name + '_' + idx, style };
        });
        const legend = items.map((it, idx) => ({
            key: it.name + '_lg_' + idx,
            name: it.name,
            count: it.count,
            pct: it.pct,
            swatchStyle: `background:${this._ringColor(idx)};`   // 👈 FIX — same distinct palette
        }));
        return { total, segments, legend, hasData: items.length > 0 };
    }

    _ringColor(idx) {
        const palette = [
            '#6366F1', '#10B981', '#F59E0B', '#EF4444', '#06B6D4',
            '#8B5CF6', '#EC4899', '#84CC16', '#F97316', '#0EA5E9'
        ];
        return palette[idx % palette.length];
    }
    async onPerfDrill(e) {
        const el = e.currentTarget;
        const dim = el.dataset.dim;
        const value = el.dataset.value;
        const label = el.dataset.label || value;
        if (!dim || !value) return;

        this.showDetail = true;
        this.detailLoading = true;
        this.detailRows = [];
        this.detailError = null;
        this.detailSearch = '';
        this.detailTitle = label;

        try {
            const res = JSON.parse(await getPerformanceDetail({
                dimension: dim,
                value: value,
                ...this._windowParams()
            }));
            if (res.error) this.detailError = res.error;
            this.detailRows = (res.rows || []).map(r => ({
                id: r.id,
                name: r.name,
                phone: r.phone,
                project: r.project,
                city: r.city,
                source: r.source,
                status: r.status,
                custResponse: r.custResponse,
                owner: r.owner,
                createdDate: r.createdDate
            }));
        } catch (err) {
            this.detailError = err?.body?.message || err?.message || 'Failed to load details';
        } finally {
            this.detailLoading = false;
        }
    }
    /* ── load ── */
    async load() {
        this.isLoading = true;
        this.loadError = undefined;
        try {
            const r = JSON.parse(await getConversionData(this._windowParams()));
            this.d = {
                totalLeads: r.totalLeads || 0,
                contactedLeads: r.contactedLeads || 0,
                interestedLeads: r.interestedLeads || 0,
                journey: r.journey || {},
                businessImpact: r.businessImpact || {},
                conv: r.conv || {}
            };
            this._fromIso = r.fromIso || null;
            this._toIso = r.toIso || null;
            this._dateFrom = r.dateFrom || null;
            this._dateTo = r.dateTo || null;
            this.windowFrom = r.windowFrom || '';
            this.windowTo = r.windowTo || '';
            this.asOf = new Date().toLocaleTimeString('en-IN', { hour: '2-digit', minute: '2-digit', timeZone: 'Asia/Kolkata' });
            this.bookingsList = (r.bookings || []).map((b, i) => ({
                ...b,
                key: b.id + '_' + i,
                openUrl: '/lightning/r/Booking__c/' + b.id + '/view'
            }));
            this.cancelledBookingsList = (r.cancelledBookings || []).map((b, i) => ({   // 👈 ADD
                ...b,
                key: 'cancel_' + b.id + '_' + i,
                openUrl: '/lightning/r/Booking__c/' + b.id + '/view'
            }));
            if (r.errors && r.errors.length) {
                // eslint-disable-next-line no-console
                console.warn('Conversion dashboard partial errors:', r.errors);
            }

            // ── Project-wise Inventory (live, not period filtered) ──
            try {
                const inv = JSON.parse(await getInventorySection(this._windowParams()));
                this.inventory = this._groupInventoryByProject(inv.inventory || []);
            } catch (invErr) {
                // eslint-disable-next-line no-console
                console.warn('Inventory fetch failed:', invErr);
            }

            // ── Performance (donut cards) ──
            try {
                const perfRes = JSON.parse(await getPerformanceData(this._windowParams()));
                this.perf = {
                    coordinatorSvDone: this._buildBars(perfRes.coordinatorSvDone),
                    managerSvDone: this._buildBars(perfRes.managerSvDone),
                    managerVisitType: this._buildVisitTypeRows(perfRes.managerVisitType),

                    managerBookingDone: this._buildBars(perfRes.managerBookingDone),
                    projectWiseBooking: this._buildBars(perfRes.projectWiseBooking),
                    sourceWise: this._buildBars(perfRes.sourceWise),
                    leadTat15: this._buildRing(perfRes.leadTat15),   // On Time — user-wise ring
                    leadTat30: this._buildRing(perfRes.leadTat30),   // Delayed — user-wise ring
                    leadTat60: this._buildRing(perfRes.leadTat60)    // Not Called — user-wise ring
                }
            } catch (perfErr) {
                // eslint-disable-next-line no-console
                console.warn('Performance fetch failed:', perfErr);
            }
        } catch (e) {
            this.loadError = e?.body?.message || e?.message || 'Unknown error';
        } finally {
            this.isLoading = false;
        }
    }
    /* merges duplicate project rows (e.g. "The Curve" appearing twice) into one */
   _groupInventoryByProject(rows) {
    const EXCLUDED_PROJECTS = ['RUDRAM', 'Kaivalyum'];   // 👈 ADD

    const map = new Map();
    rows.forEach(v => {
        const name = (v.projectName || 'Unknown').trim();
        if (EXCLUDED_PROJECTS.some(ex => ex.toLowerCase() === name.toLowerCase())) return;   // 👈 ADD — skip these projects

        if (!map.has(name)) {
            map.set(name, { projectName: name, total: 0, available: 0, booked: 0, blocked: 0 });
        }
        const agg = map.get(name);
        agg.total += v.total || 0;
        agg.available += v.available || 0;
        agg.booked += v.booked || 0;
        agg.blocked += v.blocked || 0;
    });
    return Array.from(map.values()).map((v, i) => {
        const availablePct = v.total > 0 ? Math.round((v.available / v.total) * 100) : 0;
        return {
            ...v,
            key: v.projectName + '_' + i,
            availablePct,
            barStyle: `width:${availablePct}%;`
        };
    });
}
    get windowLabel() {
        return this.windowFrom && this.windowTo ? `${this.windowFrom} → ${this.windowTo} (IST)` : '';
    }
    get isToday() { return this.period === 'today'; }
    get isNotToday() { return this.period !== 'today'; }

    /* ════════ CONVERSION RATIOS ════════ */
    get cLeadToContact() { return this.d?.conv?.leadToContact ?? 0; }
    get cContactToInterest() { return this.d?.conv?.contactToInterest ?? 0; }
    get cLeadToSV() { return this.d?.conv?.leadToSV ?? 0; }
    get cSvToDone() { return this.d?.conv?.svToDone ?? 0; }
    get cSvToBooking() { return this.d?.conv?.svToBooking ?? 0; }
    get cDoneToBooking() { return this.d?.conv?.doneToBooking ?? 0; }
    get cOverall() { return this.d?.conv?.overallConversion ?? 0; }
    get cTotalSVScheduled() { return this.d?.conv?.totalSVScheduled ?? 0; }
    get cTotalSVDone() { return this.d?.conv?.totalSVDone ?? 0; }
    get cTotalBookings() { return this.d?.conv?.totalBookings ?? 0; }
    get cBookingValue() { return this.d?.conv?.formattedValue || '—'; }
    get kTotal() { return this.d?.totalLeads ?? 0; }

    _ringStyle(pct) {
        const c = 2 * Math.PI * 50;
        return `stroke-dasharray:${c};stroke-dashoffset:${c - (pct / 100) * c};`;
    }
    get overallRingStyle() { return this._ringStyle(this.cOverall); }
    get leadToSVRingStyle() { return this._ringStyle(this.cLeadToSV); }
    get svToBookingRingStyle() { return this._ringStyle(this.cSvToBooking); }
    get cLeadToContactStyle() { return `width:${Math.min(this.cLeadToContact, 100)}%;`; }
    get cContactToInterestStyle() { return `width:${Math.min(this.cContactToInterest, 100)}%;`; }
    get cSvToDoneStyle() { return `width:${Math.min(this.cSvToDone, 100)}%;`; }
    get cDoneToBookingStyle() { return `width:${Math.min(this.cDoneToBooking, 100)}%;`; }

    /* ════════ BUSINESS IMPACT ════════ */
    get biBookings() { return this.d?.businessImpact?.bookings ?? 0; }
    get biBookingValue() { return this.d?.businessImpact?.formattedBookingValue || '—'; }
    get biCollection() { return this.d?.businessImpact?.formattedCollection || '—'; }
    get biSvScheduled() { return this.d?.businessImpact?.svScheduled ?? 0; }
    get biCurrentlyScheduled() { return this.d?.businessImpact?.svCurrentlyScheduled ?? 0; }
    get biSvCompleted() { return this.d?.businessImpact?.svCompleted ?? 0; }
    get biOppHot() { return this.d?.businessImpact?.oppHot ?? 0; }
    get biOppWarm() { return this.d?.businessImpact?.oppWarm ?? 0; }
    get biOppCold() { return this.d?.businessImpact?.oppCold ?? 0; }
    get biOppLost() { return this.d?.businessImpact?.oppLost ?? 0; }

    /* ════════ JOURNEY (funnel) ════════ */
    get jNew() { return this.d?.journey?.newLeads ?? 0; }
    get jContacted() { return this.d?.journey?.contacted ?? 0; }
    get jNotCalled() { return this.d?.journey?.notCalled ?? 0; }
    get jMissed() { return this.d?.journey?.missedCall ?? 0; }
    get jRnr() { return this.d?.journey?.rnr ?? 0; }
    get jFollowUp() { return this.d?.journey?.followUp ?? 0; }
    get jPoor() { return this.d?.journey?.poor ?? 0; }
    get jIntSV() { return this.d?.journey?.interestedInSV ?? 0; }
    get jInt() { return this.d?.journey?.interested ?? 0; }
    get jNi() { return this.d?.journey?.notInterested ?? 0; }
    get jSvSched() { return this.d?.journey?.svScheduled ?? 0; }
    get jSvDone() { return this.d?.journey?.svDone ?? 0; }
    get jSvCancel() { return this.d?.journey?.svCancelled ?? 0; }
    get jSvLost() { return this.d?.journey?.svLost ?? 0; }
    get jSvResch() { return this.d?.journey?.svRescheduled ?? 0; }
    get jRevisit() { return this.d?.journey?.revisit ?? 0; }
    get jSvMissed() { return this.d?.journey?.svMissed ?? 0; }

    /* ════════ DRILL — reuses AdminDashboardController.getDetailRecords ════════ */
    async onDrill(e) {
        const el = e.currentTarget;
        const type = el.dataset.type;
        if (!type) return;
        const value = el.dataset.value || null;
        const label = el.dataset.label || type;

        this.showDetail = true;
        this.detailLoading = true;
        this.detailRows = [];
        this.detailError = null;
        this.detailSearch = '';
        this.detailTitle = label;
        this._detailType = type;

        try {
            const dp = {
                type, value,
                period: this.period,
                fromDate: this._fromIso,
                toDate: this._toIso,
                svScope: 'leadGen'
            };
            if (this._dateFrom) dp.dateFrom = this._dateFrom;
            if (this._dateTo) dp.dateTo = this._dateTo;
            const res = JSON.parse(await getDetailRecords({ params: dp }));
            if (res.error) this.detailError = res.error;
            this.detailRows = res.rows || [];
        } catch (err) {
            this.detailError = err?.body?.message || err?.message || 'Failed to load details';
        } finally {
            this.detailLoading = false;
        }
    }
    closeDetail() { this.showDetail = false; }
    stopProp(e) { e.stopPropagation(); }
    onDetailSearch(e) { this.detailSearch = (e.target.value || '').toLowerCase(); }
    handleDownload() {
        try {
            const rows = this.filteredDetailRows;
            if (!rows || !rows.length) return;

            const headers = ['Name', 'Phone', 'Project', 'City', 'Source', 'Status', 'Response', 'Owner/Rep', 'Date'];
            const csvRows = rows.map(r => [
                r.name, r.phoneShow, r.projectShow, r.cityShow,
                r.sourceShow, r.statusShow, r.responseShow, r.ownerShow, r.dateShow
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

            const safeTitle = (this.detailTitle || 'export').replace(/[^a-z0-9]+/gi, '_');
            const fileName = `${safeTitle}_${this._iso(new Date())}.csv`;

            // IMPORTANT: use the anchor that lives INSIDE this component's own
            // template/shadow DOM — Lightning Web Security blocks clicking
            // elements created with document.createElement() and never attached
            // to the component tree. Querying our own template is allowed.
            const anchor = this.template.querySelector('.dd-hidden-anchor');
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
    get detailCount() { return this.detailRows.length; }
    get hasDetailRows() { return this.detailRows.length > 0; }
    get hasDetailError() { return !!this.detailError; }
    get noDetailRows() { return !this.detailLoading && this.detailRows.length === 0 && !this.detailError; }
    get detailEmptyMsg() { return 'No records found for this metric.'; }
    get filteredCount() { return this.filteredDetailRows.length; }
    get filteredDetailRows() {
        const q = this.detailSearch;
        const base = !q ? this.detailRows : this.detailRows.filter(r =>
            [r.name, r.phone, r.email, r.source, r.owner, r.project, r.city, r.status]
                .some(v => (v || '').toLowerCase().includes(q)));
        return base.map((r, i) => ({
            ...r,
            initials: ini(r.name),
            avStyle: avS(i),
            recordUrl: r.id ? `/lightning/r/${r.id}/view` : null,
            phoneShow: r.phone || '—',
            sourceShow: r.source || '—',
            projectShow: r.project || '—',
            cityShow: r.city || '—',
            statusShow: r.status || '—',
            responseShow: r.custResponse || '—',
            ownerShow: r.owner || '—',
            dateShow: r.createdDate || '—',
            recUrl: r.recUrl || null
        }));

    }

    get bookedCount() {
        return (this.bookingsList || []).filter(b =>
            (b.stage || '').trim().toLowerCase() === 'booked'
        ).length;
    }


    async onGroupedBarClick(e) {
        const dim = e.currentTarget.dataset.dim;
        const name = e.currentTarget.dataset.value;
        if (!dim || !name) return;

        this.showDetail = true;
        this.detailLoading = true;
        this.detailRows = [];
        this.detailError = null;
        this.detailSearch = '';
        this.detailTitle = name + ' — ' + (dim === 'leadTat15' ? 'On Time' : dim === 'leadTat30' ? 'Delayed' : 'Not Called');

        try {
            const res = JSON.parse(await getPerformanceDetail({
                dimension: dim,
                value: name,
                ...this._windowParams()
            }));
            if (res.error) this.detailError = res.error;
            this.detailRows = (res.rows || []).map(r => ({
                id: r.id, name: r.name, phone: r.phone, project: r.project,
                city: r.city, source: r.source, status: r.status,
                custResponse: r.custResponse, owner: r.owner, createdDate: r.createdDate
            }));
        } catch (err) {
            this.detailError = err?.body?.message || err?.message || 'Failed to load details';
        } finally {
            this.detailLoading = false;
        }
    }


    async onVisitTypeClick(e) {
        const name = e.currentTarget.dataset.value;
        const visitType = e.currentTarget.dataset.visitType;
        if (!name) return;

        this.showDetail = true;
        this.detailLoading = true;
        this.detailRows = [];
        this.detailError = null;
        this.detailSearch = '';
        this.detailTitle = name + (visitType ? ' — ' + visitType : ' — All Visits');

        try {
            const res = JSON.parse(await getPerformanceDetail({
                dimension: 'managerVisitType',
                value: name,
                ...this._windowParams()
            }));
            if (res.error) this.detailError = res.error;
            this.detailRows = (res.rows || []).map(r => ({
                id: r.id, name: r.name, phone: r.phone, project: r.project,
                city: r.city, source: r.source, status: r.status,
                custResponse: r.custResponse, owner: r.owner, createdDate: r.createdDate
            }));
        } catch (err) {
            this.detailError = err?.body?.message || err?.message || 'Failed to load details';
        } finally {
            this.detailLoading = false;
        }
    }
    /* Build a CSS conic-gradient pie chart from a list of {name, count, color} items */
    _buildPie(rawItems) {
        const items = (rawItems || []).filter(i => (i.count || 0) > 0);
        const total = items.reduce((s, i) => s + (i.count || 0), 0);

        if (total === 0) {
            return { hasData: false, total: 0, slices: [], pieStyle: '' };
        }

        let cum = 0;
        const stops = [];
        const slices = items.map((it, idx) => {
            const pct = Math.round((it.count / total) * 100);
            const color = it.color || this._perfColor(idx, items.length);
            const startPct = cum;
            cum += pct;
            const endPct = idx === items.length - 1 ? 100 : cum; // last slice fills to 100%
            stops.push(`${color} ${startPct}% ${endPct}%`);
            return {
                key: it.name + '_' + idx,
                name: it.name,
                count: it.count,
                pct,
                color,
                swatchStyle: `background:${color};`
            };
        });

        const pieStyle = `background: conic-gradient(${stops.join(', ')});`;

        return { hasData: true, total, slices, pieStyle };
    }
    /* ════════ BOOKINGS DONE DRILL ════════ */
    openBookings() {
        this.drillSearch = '';
        this.drillTitle = 'Bookings Done';
        this.drillBase = this.bookingsList;
        this.drillRows = this.bookingsList;
        this.drillOpen = true;
    }

    openBookedBookings() {
        this.drillSearch = '';
        this.drillTitle = 'Booked';
        this.drillBase = (this.bookingsList || []).filter(b =>
            (b.stage || '').trim().toLowerCase() === 'booked'
        );
        this.drillRows = this.drillBase;
        this.drillOpen = true;
    }

    closeDrill() { this.drillOpen = false; this.drillRows = []; this.drillBase = []; this.drillSearch = ''; }

    handleDrillSearch(event) {
        this.drillSearch = (event.target.value || '').toLowerCase();
        const q = this.drillSearch;
        this.drillRows = !q ? this.drillBase : this.drillBase.filter(b =>
            (b.bookingName && b.bookingName.toLowerCase().includes(q)) ||
            (b.leadName && b.leadName.toLowerCase().includes(q)) ||
            (b.projectName && b.projectName.toLowerCase().includes(q)) ||
            (b.salesManager && b.salesManager.toLowerCase().includes(q)) ||
            (b.stage && b.stage.toLowerCase().includes(q)) ||
            (b.blockWingTower && b.blockWingTower.toLowerCase().includes(q))
        );
    }

    handleBookingsDownload() {
        try {
            const rows = this.drillRows;
            if (!rows || !rows.length) return;
            const headers = ['Booking', 'Lead', 'Project', 'Block/Wing', 'Floor', 'Stage', 'Source', 'Manager', 'Date', 'Value'];
            const csvRows = rows.map(b => [
                b.bookingName, b.leadName, b.projectName, b.blockWingTower, b.floor,
                b.stage, b.source, b.salesManager, b.bookingDate, b.formattedValue
            ]);
            const esc = (val) => {
                const s = (val === null || val === undefined) ? '' : String(val);
                return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
            };
            const csvContent = [headers, ...csvRows].map(r => r.map(esc).join(',')).join('\r\n');
            const dataUri = 'data:text/csv;charset=utf-8,' + encodeURIComponent('\uFEFF' + csvContent);
            const safeTitle = (this.drillTitle || 'Bookings').replace(/[^a-z0-9]+/gi, '_');
            const fileName = `${safeTitle}_${this._iso(new Date())}.csv`;

            const anchor = this.template.querySelector('.booking-drill-hidden-anchor');
            if (!anchor) { console.error('Download anchor not found'); return; }
            anchor.href = dataUri;
            anchor.download = fileName;
            anchor.click();
        } catch (err) {
            console.error('CSV download failed:', err);
        }
    }

    get drillCountLabel() { return this.drillRows.length + ' of ' + this.drillBase.length + ' records'; }
    get drillEmpty() { return this.drillRows.length === 0; }
}