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

export default class MgmtSiteVisitDashboard extends LightningElement {

    @track period    = 'today';
    @track isLoading = false;
    @track loadError;
    @track weekFrom; @track weekTo; @track selMonth; @track selYear;

    @track d = { svByOwner:[], svByOwnerProject:[], svDoneThisMonth:[], svDoneOldMonth:[],
                 svSplit:{}, oppSVByOwner:[], oppByOwner:[] };

    @track windowFrom = ''; @track windowTo = ''; @track asOf = '';
    _fromIso = null; _toIso = null;

    @track svScope = 'leadGen';
    @track expandedMap = {};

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
            svScope:  this.svScope
        };
    }

    /* ── filters ── */
    get periodButtons() { return PERIODS.map(p => ({ ...p, cls: 'seg-btn' + (p.value === this.period ? ' seg-btn-active' : '') })); }
    get showWeekFilter()  { return this.period === 'week'; }
    get showMonthFilter() { return this.period === 'month'; }
    get monthOptions() { return MONTHS.map((m,i) => ({ label:m, value:String(i+1), selected:(i+1)===Number(this.selMonth) })); }
    get yearOptions() { const y=new Date().getFullYear(); return [y-2,y-1,y].map(v=>({label:String(v),value:String(v),selected:v===Number(this.selYear)})); }
    handlePeriod(e){ const p=e.currentTarget.dataset.period; if(p&&p!==this.period){ this.period=p; this.expandedMap={}; this.load(); } }
    handleWeekFrom(e){ this.weekFrom=e.target.value; if(this.weekFrom){ this.weekTo=this._iso(new Date(new Date(this.weekFrom).getTime()+6*MS_DAY)); this.load(); } }
    handleWeekTo(e){ this.weekTo=e.target.value; if(this.weekTo) this.load(); }
    handleMonth(e){ this.selMonth=Number(e.target.value); this.load(); }
    handleYear(e){ this.selYear=Number(e.target.value); this.load(); }
    handleRefresh(){ this.load(); }

    get isToday()  { return this.period === 'today'; }
    get showScopeToggle() { return this.period !== 'today'; }
    get svPerfEmpty()   { return !this.svPerfHasRows; }
    get svProjectEmpty(){ return !this.svProjectHasRows; }
    get svDoneNewEmpty(){ return !this.hasSVDoneNew; }
    get svDoneOldEmpty(){ return !this.hasSVDoneOld; }
    get oppSVEmpty()    { return !this.hasOppSV; }
    get oppByOwnerEmpty(){ return !this.hasOppByOwner; }
    get windowLabel() { return this.windowFrom && this.windowTo ? `${this.windowFrom} → ${this.windowTo} (IST)` : ''; }

    /* ── scope toggle ── */
    get isSvLeadGen()  { return this.svScope === 'leadGen'; }
    get isSvActivity() { return this.svScope === 'activity'; }
    get svLeadGenCss() { return `team-tab${this.isSvLeadGen?' on':''}`; }
    get svActivityCss(){ return `team-tab${this.isSvActivity?' on':''}`; }
    get svLeadGenLabel() {
        switch (this.period) {
            case 'week':  return "This week's leads";
            case 'month': return "This month's leads";
            default:      return "This period's leads";
        }
    }
    get svActivityLabel() {
        switch (this.period) {
            case 'week':  return 'Activity this week';
            case 'month': return 'Activity this month';
            default:      return 'Activity this period';
        }
    }
    onSvLeadGen()  { if (this.svScope !== 'leadGen')  { this.svScope = 'leadGen';  this.expandedMap = {}; this.load(); } }
    onSvActivity() { if (this.svScope !== 'activity') { this.svScope = 'activity'; this.expandedMap = {}; this.load(); } }

    /* ── load ── */
    async load() {
        this.isLoading = true; this.loadError = undefined;
        try {
            const r = JSON.parse(await getSiteVisitData(this._windowParams()));
            this.d = {
                svByOwner:        r.svByOwner        || [],
                svByOwnerProject: r.svByOwnerProject || [],
                svDoneThisMonth:  r.svDoneThisMonth  || [],
                svDoneOldMonth:   r.svDoneOldMonth   || [],
                svSplit:          r.svSplit          || {},
                oppSVByOwner:     r.oppSVByOwner     || [],
                oppByOwner:       r.oppByOwner       || []
            };
            this._fromIso = r.fromIso || null;
            this._toIso   = r.toIso   || null;
            this.windowFrom = r.windowFrom || '';
            this.windowTo   = r.windowTo   || '';
            this.asOf = new Date().toLocaleTimeString('en-IN', { hour:'2-digit', minute:'2-digit', timeZone:'Asia/Kolkata' });
            if (r.errors && r.errors.length) { /* eslint-disable-next-line no-console */ console.warn('SV analytics partial errors:', r.errors); }
        } catch (e) {
            this.loadError = e?.body?.message || e?.message || 'Unknown error';
        } finally {
            this.isLoading = false;
        }
    }

    /* ════════ OWNER-WISE SV PERFORMANCE (+ expand) ════════ */
    get svPerfHasRows() { return (this.d?.svByOwner || []).length > 0; }
    get svPerfRows() {
        const rows = (this.d?.svByOwner || []);
        let maxDone=-1, maxDoneIdx=-1;
        rows.forEach((r,i)=>{ if((r.done||0)>maxDone){ maxDone=r.done||0; maxDoneIdx=i; } });
        let redIdx=-1;
        const anyLost = rows.some(r=>(r.lost||0)>0);
        if (anyLost) {
            let maxLost=-1;
            rows.forEach((r,i)=>{ if((r.lost||0)>maxLost){ maxLost=r.lost||0; redIdx=i; } });
        } else if (rows.length>=2) {
            let worstConv=Infinity, worstDone=Infinity;
            rows.forEach((r,i)=>{ const c=r.convPct||0, dn=r.done||0;
                if (c<worstConv || (c===worstConv && dn<worstDone)) { worstConv=c; worstDone=dn; redIdx=i; } });
            const convs = rows.map(r=>r.convPct||0);
            if (Math.min(...convs)===Math.max(...convs)) redIdx=-1;
            if (redIdx===maxDoneIdx) redIdx=-1;
        }
        return rows.map((r,i)=>{
            let perf='';
            if (i===redIdx) perf='perf-bottom';
            else if (i===maxDoneIdx && (r.done||0)>0) perf='perf-top';
            return { ...r, initials:ini(r.name), avStyle:avS(i),
                barStyle:`width:${Math.min(r.convPct||0,100)}%;`, convCss:convCss(r.convPct||0), rowCls:perf };
        });
    }
    get svPerfDisplayRows() {
        const byOP = this.d?.svByOwnerProject || [];
        const out = [];
        this.svPerfRows.forEach(o=>{
            const expanded = !!this.expandedMap[o.name];
            out.push({
                key:'own-'+o.name, isOwner:true, isProj:false, name:o.name, initials:o.initials, avStyle:o.avStyle,
                scheduled:o.scheduled, done:o.done, rescheduled:o.rescheduled, lost:o.lost,
                cancelled:o.cancelled, total:o.total, convPct:o.convPct, barStyle:o.barStyle, convCss:o.convCss,
                trClass:('sv-own-row sv-clickable '+(o.rowCls||'')).trim(),
                expanded, chevron: expanded ? '▾' : '▸',
                rowKind:'owner', rowOwner:o.name, drillType:'', drillValue:'', drillLabel:''
            });
            if (expanded) {
                byOP.filter(p=>(p.owner||'Unassigned')===o.name)
                    .slice().sort((a,b)=>(b.total||0)-(a.total||0))
                    .forEach((p,pi)=>{
                        const conv = p.convPct||0;
                        out.push({
                            key:'own-'+o.name+'-prj-'+pi, isOwner:false, isProj:true, owner:o.name, project:p.project,
                            scheduled:p.scheduled||0, done:p.done||0, rescheduled:p.rescheduled||0,
                            lost:p.lost||0, cancelled:p.cancelled||0, total:p.total||0, convPct:conv,
                            barStyle:`width:${Math.min(conv,100)}%;`, convCss:convCss(conv),
                            trClass:'sv-sub-row sv-clickable', rowKind:'proj', rowOwner:o.name,
                            drillType:'svAll', drillValue:o.name, drillLabel:o.name
                        });
                    });
            }
        });
        return out;
    }
    get svPerfTScheduled(){ return (this.d?.svByOwner||[]).reduce((a,r)=>a+(r.scheduled||0),0); }
    get svPerfTDone()     { return (this.d?.svByOwner||[]).reduce((a,r)=>a+(r.done||0),0); }
    get svPerfTResched()  { return (this.d?.svByOwner||[]).reduce((a,r)=>a+(r.rescheduled||0),0); }
    get svPerfTLost()     { return (this.d?.svByOwner||[]).reduce((a,r)=>a+(r.lost||0),0); }
    get svPerfTCancelled(){ return (this.d?.svByOwner||[]).reduce((a,r)=>a+(r.cancelled||0),0); }
    get svPerfTTotal()    { return (this.d?.svByOwner||[]).reduce((a,r)=>a+(r.total||0),0); }
    get svPerfTConv()     { const t=this.svPerfTTotal; return t? Math.round(this.svPerfTDone*100/t):0; }
    get svPerfTConvBar()  { return `width:${Math.min(this.svPerfTConv,100)}%;`; }
    get svPerfTConvCss()  { return convCss(this.svPerfTConv); }

    onSvRowClick(event) {
        const ds = event.currentTarget?.dataset || {};
        if (ds.kind === 'owner') {
            const o = ds.owner; if (!o) return;
            this.expandedMap = { ...this.expandedMap, [o]: !this.expandedMap[o] };
        } else {
            this.onDrill(event);
        }
    }

    /* ════════ PROJECT-WISE SV ════════ */
    get svProjectRows() {
        const m = {};
        (this.d?.svByOwnerProject||[]).forEach(r=>{
            const k = r.project || 'No project';
            if (!m[k]) m[k] = {projectName:k, scheduled:0, done:0, rescheduled:0, lost:0, cancelled:0, total:0};
            m[k].scheduled += r.scheduled||0; m[k].done += r.done||0; m[k].rescheduled += r.rescheduled||0;
            m[k].lost += r.lost||0; m[k].cancelled += r.cancelled||0; m[k].total += r.total||0;
        });
        return Object.values(m).map(p=>{
            const conv = p.total ? Math.round(p.done*100/p.total) : 0;
            return {...p, convPct:conv, barStyle:`width:${Math.min(conv,100)}%;`, convCss:convCss(conv)};
        }).filter(p=>p.total>0).sort((a,b)=>b.total-a.total);
    }
    get svProjectHasRows(){ return this.svProjectRows.length > 0; }

    /* ════════ SV DONE cur/old ════════ */
    _withAv(arr){ return (arr||[]).map((r,i)=>({...r, initials:ini(r.name), avStyle:avS(i)})); }
    get svDoneNewRows(){ return this._withAv(this.d?.svDoneThisMonth||[]); }
    get svDoneOldRows(){ return this._withAv(this.d?.svDoneOldMonth ||[]); }
    get hasSVDoneNew(){ return (this.d?.svDoneThisMonth||[]).length>0; }
    get hasSVDoneOld(){ return (this.d?.svDoneOldMonth ||[]).length>0; }
    get svDoneNewCount(){ return (this.d?.svDoneThisMonth||[]).length; }
    get svDoneOldCount(){ return (this.d?.svDoneOldMonth ||[]).length; }
    get svDoneNewTotal(){ return (this.d?.svDoneThisMonth||[]).reduce((a,r)=>a+(r.done||0),0); }
    get svDoneOldTotal(){ return (this.d?.svDoneOldMonth ||[]).reduce((a,r)=>a+(r.done||0),0); }

    /* ════════ LEAD vs OPP SPLIT ════════ */
    get svSplit() {
        return this.d?.svSplit || {
            leadScheduled:0, leadDone:0, leadFirst:0, leadRevisit:0, leadTotal:0,
            oppScheduled:0, oppDone:0, oppFirst:0, oppRevisit:0, oppTotal:0
        };
    }

    /* ════════ OPP SV OWNER-WISE ════════ */
    get oppSVRows() {
        return (this.d?.oppSVByOwner||[]).map((r,i)=>({
            ...r, initials:ini(r.name), avStyle:avS(i),
            barStyle:`width:${Math.min(r.convPct||0,100)}%;`, convCss:convCss(r.convPct||0)
        }));
    }
    get hasOppSV() { return (this.d?.oppSVByOwner||[]).length > 0; }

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
   get oppOwnerTotals() {
    const rows = this.d?.oppByOwner || [];
    const sum = k => rows.reduce((a,r)=>a+(r[k]||0),0);
    return { total:sum('total'), hot:sum('hot'), warm:sum('warm'), cold:sum('cold'),
             ratingOpen:sum('ratingOpen'), ratingLost:sum('ratingLost'), won:sum('won'), count:rows.length };
}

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
                params: { type, value, period:this.period, fromDate:this._fromIso, toDate:this._toIso, svScope:this.svScope }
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