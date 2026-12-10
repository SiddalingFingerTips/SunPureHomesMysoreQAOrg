import { LightningElement, track } from 'lwc';
import getSiteVisitData from '@salesforce/apex/MgmtSiteVisitController.getSiteVisitData';
import getDetailRecords from '@salesforce/apex/AdminDashboardController.getDetailRecords';

const PERIODS = [
    { value: 'today', label: 'Today'   },
    { value: 'week',  label: 'Weekly'  },
    { value: 'month', label: 'Monthly' }
];
const MONTHS = ['January','February','March','April','May','June',
                'July','August','September','October','November','December'];
const MS_DAY = 86400000;

const AV_COLORS = [
    {bg:'#DBEAFE',c:'#1E40AF'},{bg:'#DCFCE7',c:'#15803D'},{bg:'#FEF3C7',c:'#92400E'},
    {bg:'#F3E8FF',c:'#6B21A8'},{bg:'#FEE2E2',c:'#991B1B'},{bg:'#CCFBF1',c:'#0F766E'},
    {bg:'#FFE4E6',c:'#9F1239'},{bg:'#E0E7FF',c:'#3730A3'}
];
const ini = n => (n||'').split(' ').map(w=>w[0]||'').join('').substring(0,2).toUpperCase()||'?';
const avS = i => { const c = AV_COLORS[i % AV_COLORS.length]; return `background:${c.bg};color:${c.c};`; };
const convCss = p => p>=50?'conv-pct grn':p>=20?'conv-pct amber':'conv-pct red';
const STAGE_CHIP_STYLE = (lbl) => {
    const s = (lbl || '').toLowerCase();
    if (s.includes('won'))  return 'background:#DCFCE7;color:#166534;border:1px solid #BBF7D0';
    if (s.includes('lost')) return 'background:#FEE2E2;color:#991B1B;border:1px solid #FECACA';
    return 'background:#EEF2FF;color:#4338CA;border:1px solid #C7D2FE';
};

export default class MgmtOpportunityDashboard extends LightningElement {

    @track period    = 'today';
    @track isLoading = false;
    @track loadError;
    @track weekFrom; @track weekTo; @track selMonth; @track selYear;

    @track d = { oppSVByOwner:[], oppByOwner:[] };

    @track windowFrom = ''; @track windowTo = ''; @track asOf = '';
    _fromIso = null; _toIso = null;

    /* drill modal */
    @track showDetail = false;
    @track detailLoading = false;
    @track detailRows = [];
    @track detailTitle = '';
    @track detailError = null;
    @track detailSearch = '';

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
            selYear:  this.period === 'month' ? this.selYear  : null,
            svScope:  'leadGen'
        };
    }

    /* ── filters ── */
    get periodButtons() { return PERIODS.map(p => ({ ...p, cls: 'seg-btn' + (p.value === this.period ? ' seg-btn-active' : '') })); }
    get showWeekFilter()  { return this.period === 'week'; }
    get showMonthFilter() { return this.period === 'month'; }
    get monthOptions() { return MONTHS.map((m,i) => ({ label:m, value:String(i+1), selected:(i+1)===Number(this.selMonth) })); }
    get yearOptions() { const y=new Date().getFullYear(); return [y-2,y-1,y].map(v=>({label:String(v),value:String(v),selected:v===Number(this.selYear)})); }
    handlePeriod(e){ const p=e.currentTarget.dataset.period; if(p&&p!==this.period){ this.period=p; this.load(); } }
    handleWeekFrom(e){ this.weekFrom=e.target.value; if(this.weekFrom){ this.weekTo=this._iso(new Date(new Date(this.weekFrom).getTime()+6*MS_DAY)); this.load(); } }
    handleWeekTo(e){ this.weekTo=e.target.value; if(this.weekTo) this.load(); }
    handleMonth(e){ this.selMonth=Number(e.target.value); this.load(); }
    handleYear(e){ this.selYear=Number(e.target.value); this.load(); }
    handleRefresh(){ this.load(); }

    get windowLabel() { return this.windowFrom && this.windowTo ? `${this.windowFrom} → ${this.windowTo} (IST)` : ''; }

    /* ── load ── */
    async load() {
        this.isLoading = true; this.loadError = undefined;
        try {
            const r = JSON.parse(await getSiteVisitData(this._windowParams()));
            this.d = {
                oppSVByOwner: r.oppSVByOwner || [],
                oppByOwner:   r.oppByOwner   || []
            };
            this._fromIso = r.fromIso || null;
            this._toIso   = r.toIso   || null;
            this.windowFrom = r.windowFrom || '';
            this.windowTo   = r.windowTo   || '';
            this.asOf = new Date().toLocaleTimeString('en-IN', { hour:'2-digit', minute:'2-digit', timeZone:'Asia/Kolkata' });
        } catch (e) {
            this.loadError = e?.body?.message || e?.message || 'Unknown error';
        } finally {
            this.isLoading = false;
        }
    }

    /* ════════ OPP BY OWNER — RATINGS & STAGES ════════ */
    get oppByOwnerRows() {
        return (this.d?.oppByOwner||[]).map((r,i)=>({
            ...r, initials:ini(r.name), avStyle:avS(i),
            stageChips: (r.stages||[]).slice().sort((a,b)=>(b.count||0)-(a.count||0)).map(s=>({
                key:s.label, label:s.label, count:s.count, style:STAGE_CHIP_STYLE(s.label)
            }))
        }));
    }
    get hasOppByOwner() { return (this.d?.oppByOwner||[]).length > 0; }
    get oppByOwnerEmpty() { return !this.hasOppByOwner; }
 get oppOwnerTotals() {
    const rows = this.d?.oppByOwner || [];
    const sum = k => rows.reduce((a,r)=>a+(r[k]||0),0);
    return { total:sum('total'), hot:sum('hot'), warm:sum('warm'), cold:sum('cold'),
             ratingOpen:sum('ratingOpen'), ratingLost:sum('ratingLost'), won:sum('won'), count:rows.length };
}
    /* ════════ OPP SV OWNER-WISE ════════ */
    get oppSVRows() {
        return (this.d?.oppSVByOwner||[]).map((r,i)=>({
            ...r, initials:ini(r.name), avStyle:avS(i),
            barStyle:`width:${Math.min(r.convPct||0,100)}%;`, convCss:convCss(r.convPct||0)
        }));
    }
    get hasOppSV() { return (this.d?.oppSVByOwner||[]).length > 0; }
    get oppSVEmpty() { return !this.hasOppSV; }

    /* ════════ DRILL ════════ */
    async onDrill(e) {
        const el = e.currentTarget;
        const type = el.dataset.type;
        if (!type) return;
        const value = el.dataset.value || null;
        const label = el.dataset.label || type;
        this.showDetail = true; this.detailLoading = true; this.detailRows = [];
        this.detailError = null; this.detailSearch = ''; this.detailTitle = label;
        try {
            const res = JSON.parse(await getDetailRecords({
                params: { type, value, period:this.period, fromDate:this._fromIso, toDate:this._toIso, svScope:'leadGen' }
            }));
            if (res.error) this.detailError = res.error;
            this.detailRows = res.rows || [];
        } catch (err) {
            this.detailError = err?.body?.message || err?.message || 'Failed to load details';
        } finally {
            this.detailLoading = false;
        }
    }
    closeDetail(){ this.showDetail = false; }
    stopProp(e){ e.stopPropagation(); }
    onDetailSearch(e){ this.detailSearch = (e.target.value||'').toLowerCase(); }

    handleDownload() {
        try {
            const rows = this.filteredDetailRows;
            if (!rows || !rows.length) return;

            const headers = ['Name','Phone','Project','Status','Owner','Date'];
            const csvRows = rows.map(r => [
                r.name, r.phoneShow, r.projectShow, r.statusShow, r.ownerShow, r.dateShow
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

            const anchor = this.template.querySelector('.dd-hidden-anchor');
            if (!anchor) { console.error('Download anchor not found'); return; }
            anchor.href = dataUri;
            anchor.download = fileName;
            anchor.click();
        } catch (err) {
            console.error('CSV download failed:', err);
        }
    }

    get detailCount(){ return this.detailRows.length; }
    get filteredCount(){ return this.filteredDetailRows.length; }
    get hasDetailRows(){ return this.detailRows.length>0; }
    get hasDetailError(){ return !!this.detailError; }
    get noDetailRows(){ return !this.detailLoading && this.detailRows.length===0 && !this.detailError; }
    get filteredDetailRows() {
        const q = this.detailSearch;
        const base = !q ? this.detailRows : this.detailRows.filter(r =>
            [r.name,r.phone,r.source,r.owner,r.project,r.status].some(v=>(v||'').toLowerCase().includes(q)));
        return base.map(r=>({
            ...r, recordUrl: r.id ? `/lightning/r/${r.id}/view` : null,
            phoneShow:r.phone||'—', sourceShow:r.source||'—', projectShow:r.project||'—',
            statusShow:r.status||'—', ownerShow:r.owner||'—', dateShow:r.createdDate||'—', extraShow:r.extra||''
        }));
    }
}