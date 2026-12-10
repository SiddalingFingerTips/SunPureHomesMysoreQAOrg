import { LightningElement, track, wire } from 'lwc';
import { getRecord, getFieldValue }      from 'lightning/uiRecordApi';
import USER_ID    from '@salesforce/user/Id';
import NAME_FIELD from '@salesforce/schema/User.Name';
import getDashboardData from '@salesforce/apex/AdminDashboardController.getDashboardData';
import getSiteVisitSections from '@salesforce/apex/AdminDashboardController.getSiteVisitSections';
import getDetailRecords from '@salesforce/apex/AdminDashboardController.getDetailRecords';

/* ── IST cutoff: 5:30 PM ── */
const CUT_H = 17, CUT_M = 30;

/* ── Avatar colour palette ── */
const AV_COLORS = [
    {bg:'#DBEAFE',c:'#1E40AF'},{bg:'#DCFCE7',c:'#15803D'},
    {bg:'#FEF3C7',c:'#92400E'},{bg:'#F3E8FF',c:'#6B21A8'},
    {bg:'#FEE2E2',c:'#991B1B'},{bg:'#CCFBF1',c:'#0F766E'},
    {bg:'#FFE4E6',c:'#9F1239'},{bg:'#E0E7FF',c:'#3730A3'}
];
const DOT_COLORS = ['#639922','#378ADD','#7F77DD','#BA7517','#D85A30','#1D9E75'];
const BAR_COLORS = ['#3B82F6','#8B5CF6','#10B981','#F59E0B','#EC4899','#06B6D4','#84CC16','#EF4444'];

/* ── Donut geometry (viewBox 0 0 180 180, r=70, stroke 26) ── */
const DONUT_R = 70;
const DONUT_C = 2 * Math.PI * DONUT_R;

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

/* ── Maps donut legend labels → drill-down type (lead + site-visit charts) ── */
const LEAD_DONUT_TYPE = {
    'New':'new', 'Contacted':'contacted', 'Interested':'interested', 'Not Interested':'notInterested',
    // site-visit donut labels
    'Completed':'svDone', 'Scheduled':'svScheduled', 'Cancelled':'svCancelled',
    'Lost (NI)':'svLost', 'Missed':'svMissed', 'Rescheduled':'svAll', 'Revisit':'svAll'
};

/* ── Stage chip styling for the Opportunity-by-owner table ── */
const STAGE_CHIP_STYLE = (lbl) => {
    const s = (lbl || '').toLowerCase();
    if (s.includes('won'))  return 'background:#DCFCE7;color:#166534;border:1px solid #BBF7D0';
    if (s.includes('lost')) return 'background:#FEE2E2;color:#991B1B;border:1px solid #FECACA';
    return 'background:#EEF2FF;color:#4338CA;border:1px solid #C7D2FE';
};

/* ── Empty defaults to avoid null crashes ── */
const EMPTY_J = {
    newLeads:0,contacted:0,notCalled:0,missedCall:0,rnr:0,followUp:0,poor:0,
    interested:0,notInterested:0,notIntTask:0,interestedInSV:0,
    svScheduled:0,svDone:0,svCancelled:0,svLost:0,svRescheduled:0,svMissed:0,revisit:0
};
const EMPTY_C = {
    totalSVScheduled:0,totalSVDone:0,totalBookings:0,
    leadToContact:0,contactToInterest:0,interestToSV:0,
    leadToSV:0,svToDone:0,svToBooking:0,doneToBooking:0,
    overallConversion:0,totalBookingValue:0,formattedValue:'—',
    collectionValue:0,formattedCollection:'—'
};
const EMPTY_BI = {
    svScheduled:0,svCurrentlyScheduled:0,svCompleted:0,bookings:0,bookingValue:0,formattedBookingValue:'—',
    collectionValue:0,formattedCollection:'—',oppHot:0,oppWarm:0,oppCold:0,oppLost:0
};
const EMPTY = {
    totalLeads:0,newLeads:0,contactedLeads:0,interestedLeads:0,
    notInterested:0,notContacted:0,
    journey:{...EMPTY_J}, conv:{...EMPTY_C}, businessImpact:{...EMPTY_BI},
    sources:[],cities:[],scAssigned:[],svScheduled:[],
    svDoneThisMonth:[],svDoneOldMonth:[],svCancelled:[],
    projects:[],inventory:[],bookings:[],oppByOwner:[],
    projectSourceMatrix:{sources:[],projects:[],grand:null},
    opportunities:{hot:0,warm:0,cold:0,totalValue:0},
    sourceRnr:[],missedCalls:[],leadLostReport:[],svLostReport:[],leadLostByReason:[],svLostByReason:[],
    notContactedAlert:{totalCount:0,buckets:[],byOwner:[],topRecords:[]},
    followUpsAlert:   {totalCount:0,buckets:[],byOwner:[],topRecords:[]},
    overdueAlert:     {totalCount:0,buckets:[],byOwner:[],topRecords:[]},
    followUpsAlertMgr:{totalCount:0,buckets:[],byOwner:[],topRecords:[]},
    overdueAlertMgr:  {totalCount:0,buckets:[],byOwner:[],topRecords:[]},
    errors:[],debugInfo:''
};

/* ── Helpers ── */
const ini     = n => (n||'').split(' ').map(w=>w[0]||'').join('').substring(0,2).toUpperCase()||'?';
const avS     = i => { const c=AV_COLORS[i%AV_COLORS.length]; return `background:${c.bg};color:${c.c};`; };
const convCss = p => p>=50?'conv-pct grn':p>=20?'conv-pct amber':'conv-pct red';
const pctBadge= p => p>=50?'pct-badge g':p>=20?'pct-badge a':'pct-badge r';
const stageCss = stage => {
    if (!stage) return 'stage-tag stage-grey';
    const s = stage.toLowerCase();
    if (s.includes('booked')||s.includes('approved')) return 'stage-tag stage-green';
    if (s.includes('reject')||s.includes('cancel'))   return 'stage-tag stage-red';
    if (s.includes('swap'))                            return 'stage-tag stage-amber';
    if (s.includes('pre'))                             return 'stage-tag stage-blue';
    return 'stage-tag stage-grey';
};
const MONTHS_LONG  = ['January','February','March','April','May','June',
                      'July','August','September','October','November','December'];
const MONTHS_SHORT = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];

/* ══════════════════════════════════════════════════════════════════════════ */
export default class AdminDashboard extends LightningElement {

    userId = USER_ID;
    @wire(getRecord,{recordId:'$userId',fields:[NAME_FIELD]}) userRec;
    get currentUser() { return getFieldValue(this.userRec?.data, NAME_FIELD)||'Admin'; }

    /* ── State ── */
    @track period       = 'today';
    @track loading      = false;
    @track d            = JSON.parse(JSON.stringify(EMPTY));
    @track fromDate     = this._monday();
    @track toDate       = this._sunday();
    @track loadErr      = null;
    @track showDebug    = false;
    @track activeTeamTab  = 'coordinator';
    @track activeAlertTab = 'notContacted';
    @track attnRole       = 'coordinator';   // Attention: 'coordinator' | 'manager'
    @track tmRole         = 'coordinator';    // By Team Member: 'coordinator' | 'manager'
    @track svScope        = 'leadGen';        // Site Visit Analytics scope: 'leadGen' | 'activity'
    @track psmExpanded    = {};               // Source-wise Matrix: projectName -> expanded?

    // Month tab: month (0-based) + its own year
    @track selMonth   = new Date().getMonth();         // 0..11
    @track selMonthYr = new Date().getFullYear();

    // Quarter tab: quarter (1-4) + its own year
    @track selQuarter   = Math.floor(new Date().getMonth() / 3) + 1;  // 1..4
    @track selQuarterYr = new Date().getFullYear();

    // Year tab
    @track selYearVal = new Date().getFullYear();

    /* ── Drill-down detail modal ── */
    @track showDetail    = false;
    @track detailLoading = false;
    @track detailRows    = [];
    @track detailTitle   = '';
    @track detailError   = null;
    @track detailSearch  = '';
    @track expandedMap   = {};   // owner-name -> expanded? (SV Performance row expand)
    @track infoTitle     = '';   // Lead Overview tile explainer (click ⓘ)
    @track infoText      = '';
    @track lastLoadedLabel = '…';  // "data as of HH:MM" stamp

    connectedCallback() {
        this._load();
        // Gentle background refresh so the snapshot never goes stale. Skips while
        // a drill modal is open or a load is already running, and runs silently
        // (no full-page spinner) to avoid flicker.
        this._timer = setInterval(() => {
            if (!this.showDetail && !this.loading) this._load(true);
        }, 60000);
    }
    disconnectedCallback() {
        if (this._timer) { clearInterval(this._timer); this._timer = null; }
    }

    /* SV-Performance row click: owner row toggles its project breakdown;
       a project sub-row drills into that owner's site visits. */
    onSvRowClick(event) {
        const ds = event.currentTarget?.dataset || {};
        if (ds.kind === 'owner') {
            const o = ds.owner; if (!o) return;
            this.expandedMap = { ...this.expandedMap, [o]: !this.expandedMap[o] };
        } else {
            this.onDrill(event);
        }
    }

    /* ── Error / Debug ── */
    get hasLoadErr()     { return !!this.loadErr; }
    get hasErrors()      { return (this.d?.errors||[]).length > 0; }
    get errorList()      { return (this.d?.errors||[]).map((e,i)=>({id:i,msg:e})); }
    get debugInfo()      { return this.d?.debugInfo||''; }
    get debugToggleLbl() { return this.showDebug?'Hide debug':'Show debug'; }
    toggleDebug()        { this.showDebug = !this.showDebug; }

    /* ── Period tab CSS ── */
    get css() {
        const p = this.period;
        return { per:{
            today  :`p-btn${p==='today'  ?' on':''}`,
            week   :`p-btn${p==='week'   ?' on':''}`,
            month  :`p-btn${p==='month'  ?' on':''}`,
            quarter:`p-btn${p==='quarter'?' on':''}`,
            year   :`p-btn${p==='year'   ?' on':''}`
        }};
    }

    /* ── Period visibility flags (single definition) ── */
    get isToday()   { return this.period === 'today'; }
    get isWeek()    { return this.period === 'week'; }
    get isMonth()   { return this.period === 'month'; }
    get isQuarter() { return this.period === 'quarter'; }
    get isYear()    { return this.period === 'year'; }

    /* ════════════════════════════════════════════════════════════════════════
       PICKLIST OPTIONS (split month + quarter + year)
       ════════════════════════════════════════════════════════════════════════ */
    get yearOptions() {
        const cy = new Date().getFullYear();
        const opts = [];
        for (let y = cy - 4; y <= cy + 1; y++) opts.push({ label:String(y), value:String(y) });
        return opts;
    }
    get monthOnlyOptions() {
        return MONTHS_LONG.map((m,i)=>({ label:m, value:String(i) }));
    }
    get quarterOnlyOptions() {
        return [
            { label:'Q1 (Jan – Mar)', value:'1' },
            { label:'Q2 (Apr – Jun)', value:'2' },
            { label:'Q3 (Jul – Sep)', value:'3' },
            { label:'Q4 (Oct – Dec)', value:'4' }
        ];
    }
    // bound values (lightning-select needs strings)
    get monthSelValue()    { return String(this.selMonth); }
    get monthYrSelValue()  { return String(this.selMonthYr); }
    get quarterSelValue()  { return String(this.selQuarter); }
    get quarterYrSelValue(){ return String(this.selQuarterYr); }
    get yearSelValue()     { return String(this.selYearVal); }

    // display labels
    get monthDisplayLabel()   { return `${MONTHS_SHORT[this.selMonth]} ${this.selMonthYr}`; }
    get quarterDisplayLabel() { return `Q${this.selQuarter} ${this.selQuarterYr}`; }
    get yearDisplayLabel()    { return `${this.selYearVal}`; }
    get periodTag() {
        switch (this.period) {
            case 'today':   return 'today';
            case 'week':    return 'this week';
            case 'month':   return this.monthDisplayLabel;
            case 'quarter': return this.quarterDisplayLabel;
            case 'year':    return this.yearDisplayLabel;
            default:        return this.period;
        }
    }

    /* ── Range label for header ── */
    get rangeLabel() {
        const fmts = d => d.toLocaleDateString('en-IN', {day:'numeric', month:'short', timeZone:'Asia/Kolkata'});
        const fmt  = d => d.toLocaleDateString('en-IN', {day:'numeric', month:'short', year:'numeric', timeZone:'Asia/Kolkata'});
        const {from, to} = this._range();
        switch (this.period) {
            case 'today':   return `${fmts(from)} 12:00 AM → now`;
            case 'week':    return `${fmts(from)} → ${fmts(to)}`;
            case 'month':   return `${this.monthDisplayLabel}  (${fmts(from)} → ${fmts(to)})`;
            case 'quarter': return `${this.quarterDisplayLabel}  (${fmt(from)} → ${fmt(to)})`;
            case 'year':    return `${this.yearDisplayLabel}  (${fmt(from)} → ${fmt(to)})`;
            default:        return `${fmt(from)} → ${fmt(to)}`;
        }
    }

    /* ── Team tabs ── */
    get isCoordTab()   { return this.activeTeamTab === 'coordinator'; }
    get isManagerTab() { return this.activeTeamTab === 'manager'; }
    get coordTabCss()  { return `team-tab${this.isCoordTab?' on':''}`; }
    get mgrTabCss()    { return `team-tab${this.isManagerTab?' on':''}`; }
    onCoordTab()       { this.activeTeamTab = 'coordinator'; }
    onManagerTab()     { this.activeTeamTab = 'manager'; }

    /* ── Site Visit Analytics scope toggle ── */
    get isSvLeadGen()  { return this.svScope === 'leadGen'; }
    get isSvActivity() { return this.svScope === 'activity'; }
    get svLeadGenCss() { return `team-tab${this.isSvLeadGen?' on':''}`; }
    get svActivityCss(){ return `team-tab${this.isSvActivity?' on':''}`; }
    // Period-aware labels so the toggle reads correctly for week / quarter / year
    // (not just "month"). Cohort = leads generated in the selected period.
    get svLeadGenLabel() {
        switch (this.period) {
            case 'week':    return "This week's leads";
            case 'quarter': return "This quarter's leads";
            case 'year':    return "This year's leads";
            case 'month':   return "This month's leads";
            default:        return "This period's leads";
        }
    }
    get svActivityLabel() {
        switch (this.period) {
            case 'week':    return 'Activity this week';
            case 'quarter': return 'Activity this quarter';
            case 'year':    return 'Activity this year';
            case 'month':   return 'Activity this month';
            default:        return 'Activity in period';
        }
    }
    onSvLeadGen()  { if (this.svScope !== 'leadGen')  { this.svScope = 'leadGen';  this._loadSvSections(); } }
    onSvActivity() { if (this.svScope !== 'activity') { this.svScope = 'activity'; this._loadSvSections(); } }

    /* Scope-toggle reload: fetch ONLY the four Site-Visit sections and patch them
       into this.d. No this.loading flip → no full-screen spinner, no page blank,
       no scroll reset; only the SV tables re-render. A request token guards
       against out-of-order responses if the user toggles quickly. */
    _svReqToken = 0;
    async _loadSvSections() {
        const token = ++this._svReqToken;
        try {
            const {from,to} = this._range();
            const cal = this._calDates();
            const p = {
                period   : this.period,
                fromDate : from.toISOString(),
                toDate   : to.toISOString(),
                svScope  : this.svScope
            };
            if (cal.dateFrom) p.dateFrom = cal.dateFrom;
            if (cal.dateTo)   p.dateTo   = cal.dateTo;
            const raw  = await getSiteVisitSections({ params: p });
            if (token !== this._svReqToken) return;     // a newer toggle superseded this one
            const part = JSON.parse(raw);
            this.d = {
                ...this.d,
                svByOwner        : part.svByOwner        || [],
                svByOwnerProject : part.svByOwnerProject || [],
                svDoneThisMonth  : part.svDoneThisMonth  || [],
                svDoneOldMonth   : part.svDoneOldMonth   || []
            };
        } catch(e) {
            console.error('SV scope reload error:', e);
        }
    }

    /* ── Alert tabs ── */
    get isAlertNC()    { return this.activeAlertTab === 'notContacted'; }
    get isAlertFU()    { return this.activeAlertTab === 'followup'; }
    get isAlertOD()    { return this.activeAlertTab === 'overdue'; }
    get isAlertMC()    { return this.activeAlertTab === 'missedCalls'; }
    get alertNCCss()   { return `al-tab${this.isAlertNC?' on':''}`; }
    get alertFUCss()   { return `al-tab${this.isAlertFU?' on':''}`; }
    get alertODCss()   { return `al-tab${this.isAlertOD?' on':''}`; }
    get alertMCCss()   { return `al-tab${this.isAlertMC?' on':''}`; }
    onAlertNC()        { this.activeAlertTab = 'notContacted'; }
    onAlertFU()        { this.activeAlertTab = 'followup'; }
    onAlertOD()        { this.activeAlertTab = 'overdue'; }
    onAlertMC()        { this.activeAlertTab = 'missedCalls'; }
    /* Attention role tabs (Coordinators / Managers) */
    get isAttnCoord()  { return this.attnRole === 'coordinator'; }
    get isAttnMgr()    { return this.attnRole === 'manager'; }
    get attnCoordCss() { return `team-tab${this.isAttnCoord?' on':''}`; }
    get attnMgrCss()   { return `team-tab${this.isAttnMgr?' on':''}`; }
    onAttnCoord()      { this.attnRole = 'coordinator'; }
    onAttnMgr()        {
        this.attnRole = 'manager';
        // Not Contacted / Calls Missed are coordinator-only; jump to a manager tab.
        if (this.isAlertNC || this.isAlertMC) this.activeAlertTab = 'followup';
    }

    /* By Team Member — Sales Coordinator / Sales Manager tabs */
    get isTmCoord()  { return this.tmRole === 'coordinator'; }
    get isTmMgr()    { return this.tmRole === 'manager'; }
    get tmCoordCss() { return `team-tab${this.isTmCoord?' on':''}`; }
    get tmMgrCss()   { return `team-tab${this.isTmMgr?' on':''}`; }
    get tmRoleLabel(){ return this.isTmMgr ? 'Sales Manager' : 'Sales Coordinator'; }
    onTmCoord()      { this.tmRole = 'coordinator'; }
    onTmMgr()        { this.tmRole = 'manager'; }

    /* ════════════════════════════════════════════════════════════════════════
       JOURNEY GETTERS  (Lead Overview — what happened to leads in the window)
       ════════════════════════════════════════════════════════════════════════ */
    get jNew()       { return this.d?.journey?.newLeads       ?? 0; }
    get jContacted() { return this.d?.journey?.contacted      ?? 0; }
    get jNotCalled() { return this.d?.journey?.notCalled      ?? 0; }
    get jMissed()    { return this.d?.journey?.missedCall     ?? 0; }
    get jRnr()       { return this.d?.journey?.rnr            ?? 0; }
    get jFollowUp()  { return this.d?.journey?.followUp       ?? 0; }
    get jPoor()      { return this.d?.journey?.poor           ?? 0; }
    get jInt()       { return this.d?.journey?.interested     ?? 0; }
    get jIntSV()     { return this.d?.journey?.interestedInSV ?? 0; }
    get jNi()        { return this.d?.journey?.notInterested  ?? 0; }
    get jNiTask()    { return this.d?.journey?.notIntTask     ?? 0; }
    get jSvSched()   { return this.d?.journey?.svScheduled    ?? 0; }
    get jSvDone()    { return this.d?.journey?.svDone         ?? 0; }
    get jSvCancel()  { return this.d?.journey?.svCancelled    ?? 0; }
    get jSvLost()    { return this.d?.journey?.svLost         ?? 0; }
    get jSvResch()   { return this.d?.journey?.svRescheduled  ?? 0; }
    get jSvMissed()  { return this.d?.journey?.svMissed       ?? 0; }
    get jRevisit()   { return this.d?.journey?.revisit        ?? 0; }

    /* ════════════════════════════════════════════════════════════════════════
       KPI GETTERS  (Lead Overview — current status of leads in the window)
       ════════════════════════════════════════════════════════════════════════ */
    get kTotal()   { return this.d?.totalLeads      ?? 0; }
    get kNew()     { return this.d?.newLeads        ?? 0; }
    get kContact() { return this.d?.contactedLeads  ?? 0; }
    get kInt()     { return this.d?.interestedLeads ?? 0; }
    get kNI()      { return this.d?.journey?.notInterested ?? this.d?.notInterested ?? 0; }  // lead-status Not Interested
    get kNotCon()  { return this.d?.notContacted    ?? 0; }

    /* ════════════════════════════════════════════════════════════════════════
       BUSINESS IMPACT GETTERS  (activity-based — NOT scoped to today's leads)
       ════════════════════════════════════════════════════════════════════════ */
    get biBookings()          { return this.d?.businessImpact?.bookings              ?? 0; }
    get biBookingValue()      { return this.d?.businessImpact?.formattedBookingValue || '—'; }
    get biCollection()        { return this.d?.businessImpact?.formattedCollection   || '—'; }
    get biSvScheduled()       { return this.d?.businessImpact?.svScheduled           ?? 0; }
    get biCurrentlyScheduled(){ return this.d?.businessImpact?.svCurrentlyScheduled  ?? 0; }
    get biSvCompleted()       { return this.d?.businessImpact?.svCompleted           ?? 0; }
    get biOppHot()            { return this.d?.businessImpact?.oppHot                ?? 0; }
    get biOppWarm()           { return this.d?.businessImpact?.oppWarm               ?? 0; }
    get biOppCold()           { return this.d?.businessImpact?.oppCold               ?? 0; }
    get biOppLost()           { return this.d?.businessImpact?.oppLost               ?? 0; }

    /* ════════════════════════════════════════════════════════════════════════
       CONVERSION + COST GETTERS
       ════════════════════════════════════════════════════════════════════════ */
    get cLeadToContact()     { return this.d?.conv?.leadToContact     ?? 0; }
    get cContactToInterest() { return this.d?.conv?.contactToInterest ?? 0; }
    get cInterestToSV()      { return this.d?.conv?.interestToSV      ?? 0; }
    get cLeadToSV()          { return this.d?.conv?.leadToSV          ?? 0; }
    get cSvToDone()          { return this.d?.conv?.svToDone          ?? 0; }
    get cSvToBooking()       { return this.d?.conv?.svToBooking       ?? 0; }
    get cDoneToBooking()     { return this.d?.conv?.doneToBooking     ?? 0; }
    get cOverall()           { return this.d?.conv?.overallConversion ?? 0; }
    get cTotalSVScheduled()  { return this.d?.conv?.totalSVScheduled  ?? 0; }
    get cTotalSVDone()       { return this.d?.conv?.totalSVDone       ?? 0; }
    get cTotalBookings()     { return this.d?.conv?.totalBookings     ?? 0; }
    get cBookingValue()      { return this.d?.conv?.formattedValue    || '—'; }
    get cCollectionValue()   { return this.d?.conv?.formattedCollection || '—'; }

    /* Ring styles */
    _ringStyle(pct) {
        const c = 2*Math.PI*50;
        return `stroke-dasharray:${c};stroke-dashoffset:${c - (pct/100)*c};`;
    }
    get overallRingStyle()       { return this._ringStyle(this.cOverall); }
    get leadToContactRingStyle() { return this._ringStyle(this.cLeadToContact); }
    get leadToSVRingStyle()      { return this._ringStyle(this.cLeadToSV); }
    get svToBookingRingStyle()   { return this._ringStyle(this.cSvToBooking); }

    /* Progress bar styles for mini funnel */
    get cLeadToContactStyle()     { return `width:${Math.min(this.cLeadToContact,100)}%;`; }
    get cContactToInterestStyle() { return `width:${Math.min(this.cContactToInterest,100)}%;`; }
    get cInterestToSVStyle()      { return `width:${Math.min(this.cInterestToSV,100)}%;`; }
    get cSvToDoneStyle()          { return `width:${Math.min(this.cSvToDone,100)}%;`; }
    get cDoneToBookingStyle()     { return `width:${Math.min(this.cDoneToBooking,100)}%;`; }

    /* ════════════════════════════════════════════════════════════════════════
       DONUT CHARTS (client-side SVG)
       ════════════════════════════════════════════════════════════════════════ */
    _buildDonut(data) {
        const items = data.filter(d => (d.value||0) > 0);
        const total = items.reduce((a,d)=>a+(d.value||0),0);
        if (total === 0) return { segments:[], legend:[], total:0 };
        let offset = 0;
        const segments = items.map(d=>{
            const frac = d.value/total;
            const dash = frac*DONUT_C;
            const seg = {
                key: d.label,
                color: d.color,
                style: `stroke:${d.color};stroke-dasharray:${dash.toFixed(2)} ${(DONUT_C-dash).toFixed(2)};stroke-dashoffset:${(-offset).toFixed(2)};`
            };
            offset += dash;
            return seg;
        });
        const legend = items.map(d=>({
            key: d.label,
            label: d.label,
            value: d.value,
            pct: Math.round(d.value/total*100),
            swatchStyle: `background:${d.color};`,
            drillType: LEAD_DONUT_TYPE[d.label] || ''
        }));
        return { segments, legend, total };
    }

    /* Site-visit grouping donut */
    get svDonut() {
        return this._buildDonut([
            {label:'Completed',   value:this.jSvDone,    color:'#10B981'},
            {label:'Scheduled',   value:this.jSvSched,   color:'#3B82F6'},
            {label:'Rescheduled', value:this.jSvResch,   color:'#EAB308'},
            {label:'Revisit',     value:this.jRevisit,   color:'#8B5CF6'},
            {label:'Cancelled',   value:this.jSvCancel,  color:'#F97316'},
            {label:'Lost (NI)',   value:this.jSvLost,    color:'#DC2626'},
            {label:'Missed',      value:this.jSvMissed,  color:'#94A3B8'}
        ]);
    }
    get svDonutSegments() { return this.svDonut.segments; }
    get svDonutLegend()   { return this.svDonut.legend; }
    get svDonutTotal()    { return this.svDonut.total; }
    get hasSvDonut()      { return this.svDonut.total > 0; }

    /* Lead-status donut */
    get leadDonut() {
        return this._buildDonut([
            {label:'New',            value:this.kNew,     color:'#3B82F6'},
            {label:'Contacted',      value:this.kContact, color:'#10B981'},
            {label:'Interested',     value:this.kInt,     color:'#8B5CF6'},
            {label:'Not Interested', value:this.kNI,      color:'#EF4444'}
        ]);
    }
    get leadDonutSegments() { return this.leadDonut.segments; }
    get leadDonutLegend()   { return this.leadDonut.legend; }
    get leadDonutTotal()    { return this.leadDonut.total; }
    get hasLeadDonut()      { return this.leadDonut.total > 0; }

    /* Source donut (top sources) */
    get sourceDonut() {
        const arr = (this.d?.sources||[]).slice(0,8);
        return this._buildDonut(arr.map((s,i)=>({
            label: s.source || 'Unknown',
            value: s.count || 0,
            color: BAR_COLORS[i%BAR_COLORS.length]
        })));
    }
    get sourceDonutSegments() { return this.sourceDonut.segments; }
    get sourceDonutLegend()   { return this.sourceDonut.legend; }
    get hasSourceDonut()      { return this.sourceDonut.total > 0; }

    /* City donut (all cities) */
    get cityDonut() {
        const arr = (this.d?.cities||[]);
        return this._buildDonut(arr.map((c,i)=>({
            label: c.city || 'Unknown',
            value: c.count || 0,
            color: BAR_COLORS[i%BAR_COLORS.length]
        })));
    }
    get cityDonutSegments() { return this.cityDonut.segments; }
    get cityDonutLegend()   { return this.cityDonut.legend; }
    get cityDonutTotal()    { return this.cityDonut.total; }
    get hasCityDonut()      { return this.cityDonut.total > 0; }

    /* ════════════════════════════════════════════════════════════════════════
       OPPORTUNITIES
       ════════════════════════════════════════════════════════════════════════ */
    get oppHot()  { return this.d?.opportunities?.hot  ?? 0; }
    get oppWarm() { return this.d?.opportunities?.warm ?? 0; }
    get oppCold() { return this.d?.opportunities?.cold ?? 0; }

    /* ── Opportunity by Owner — ratings + stage breakdown (created this period) ── */
    get oppByOwnerRows() {
        return (this.d?.oppByOwner || []).map((r,i)=>({
            ...r, initials: ini(r.name), avStyle: avS(i),
            stageChips: (r.stages || []).slice().sort((a,b)=>(b.count||0)-(a.count||0)).map(s=>({
                key: s.label, label: s.label, count: s.count, style: STAGE_CHIP_STYLE(s.label)
            }))
        }));
    }
    get hasOppByOwner() { return (this.d?.oppByOwner || []).length > 0; }
    get oppOwnerTotals() {
        const rows = this.d?.oppByOwner || [];
        const sum = k => rows.reduce((a,r)=>a+(r[k]||0),0);
        return { total:sum('total'), hot:sum('hot'), warm:sum('warm'), cold:sum('cold'),
                 open:sum('open'), won:sum('won'), lost:sum('lost'), count:rows.length };
    }

    /* ════════════════════════════════════════════════════════════════════════
       SOURCE-WISE MATRIX — project wise (+ all-projects total)
       ════════════════════════════════════════════════════════════════════════ */
    /* Transposed: one row per SOURCE, one column per (fixed 10) METRIC, plus a
       Total row. Keeps the table a fixed width as sub-sources grow — it extends
       downward instead of sideways. */
    _psmCells(cell) {
        return PSM_METRICS.map(def => ({
            key:  def.key,
            show: def.pct ? (cell?.[def.key] || 0) + '%' : (cell?.[def.key] || 0),
            cls:  def.pct ? 'num psm-pct' : 'num'
        }));
    }
    _psmBuild(row) {
        const names = this.d?.projectSourceMatrix?.sources || [];
        const cells = row?.sources || [];
        const sourceRows = names.map((nm, i) => ({
            key:    nm,
            label:  nm,
            values: this._psmCells(cells[i])
        }));
        const totalRow = { key:'__total__', label:'Total', values: this._psmCells(row?.total) };
        return { sourceRows, totalRow };
    }
    get hasPsm()        { return (this.d?.projectSourceMatrix?.projects || []).length > 0; }
    get psmErrText() {
        return (this.d?.errors || []).find(e => String(e).startsWith('projectSourceMatrix')) || '';
    }
    get psmHasError() { return !!this.psmErrText; }
    get psmEmptyMsg() {
        return this.psmHasError
            ? 'Could not build the matrix: ' + this.psmErrText
            : 'No leads with a Project in this period. Try the Monthly or Quarterly view, or check that leads have a Project populated.';
    }
    get psmHeaderCols() { return PSM_METRICS.map(m => ({ key:m.key, label:m.label })); }
    get psmGrand()         { return this._psmBuild(this.d?.projectSourceMatrix?.grand); }
    get psmGrandRows()     { return this.psmGrand.sourceRows; }
    get psmGrandTotalRow() { return this.psmGrand.totalRow; }
    get psmProjects() {
        return (this.d?.projectSourceMatrix?.projects || []).map((p, i) => {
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
                chevron:  exp ? '▾' : '▸',
                sourceRows: built.sourceRows,   // built only when open
                totalRow:   built.totalRow
            };
        });
    }
    get psmAllExpanded() {
        const ps = this.d?.projectSourceMatrix?.projects || [];
        return ps.length > 0 && ps.every(p => this.psmExpanded[p.projectName]);
    }
    get psmExpandAllLabel() { return this.psmAllExpanded ? 'Collapse all' : 'Expand all'; }
    onPsmToggle(e) {
        const k = e.currentTarget.dataset.proj;
        this.psmExpanded = { ...this.psmExpanded, [k]: !this.psmExpanded[k] };
    }
    onPsmExpandAll() {
        const open = !this.psmAllExpanded, map = {};
        (this.d?.projectSourceMatrix?.projects || []).forEach(p => { map[p.projectName] = open; });
        this.psmExpanded = map;
    }

    /* ════════════════════════════════════════════════════════════════════════
       BOOLEAN GUARDS
       ════════════════════════════════════════════════════════════════════════ */
    get hasSources()      { return (this.d?.sources         ||[]).length>0; }
    get hasCities()       { return (this.d?.cities          ||[]).length>0; }
    get hasSC()           { return (this.d?.scAssigned      ||[]).length>0; }
    get hasSVSched()      { return (this.d?.svScheduled     ||[]).length>0; }
    get hasSVDoneNew()    { return (this.d?.svDoneThisMonth ||[]).length>0; }
    get hasSVDoneOld()    { return (this.d?.svDoneOldMonth  ||[]).length>0; }
    get hasSVCancel()     { return (this.d?.svCancelled     ||[]).length>0; }
    get hasProjects()     { return (this.d?.projects        ||[]).length>0; }
    get hasInventory()    { return (this.d?.inventory       ||[]).length>0; }
    get hasBookings()     { return (this.d?.bookings        ||[]).length>0; }
    get hasSourceRnr()    { return (this.d?.sourceRnr       ||[]).length>0; }
    get hasMissedCalls()  { return (this.d?.missedCalls     ||[]).length>0; }
    get hasLeadLost()     { return (this.d?.leadLostReport  ||[]).length>0; }
    get hasSVLost()       { return (this.d?.svLostReport    ||[]).length>0; }
    get bookingCount()    { return (this.d?.bookings        ||[]).length; }

    /* ════════════════════════════════════════════════════════════════════════
       ROW COUNTS
       ════════════════════════════════════════════════════════════════════════ */
    get scCount()        { return (this.d?.scAssigned     ||[]).length; }
    get svSchedCount()   { return (this.d?.svScheduled    ||[]).length; }
    get svDoneNewCount() { return (this.d?.svDoneThisMonth||[]).length; }
    get svDoneOldCount() { return (this.d?.svDoneOldMonth ||[]).length; }
    get svCancelCount()  { return (this.d?.svCancelled    ||[]).length; }
    get projCount()      { return (this.d?.projects       ||[]).length; }

    /* ════════════════════════════════════════════════════════════════════════
       TABLE TOTALS
       ════════════════════════════════════════════════════════════════════════ */
    get scTotalAssigned()  { return (this.d?.scAssigned||[]).reduce((a,r)=>a+(r.assigned||0),0); }
    get scTotalContacted() { return (this.d?.scAssigned||[]).reduce((a,r)=>a+(r.contacted||0),0); }
    get scTotalInterested(){ return (this.d?.scAssigned||[]).reduce((a,r)=>a+(r.interested||0),0); }
    get scTotalSVDone()    { return (this.d?.scAssigned||[]).reduce((a,r)=>a+(r.svDone||0),0); }
    get scTotalPending()   { return (this.d?.scAssigned||[]).reduce((a,r)=>a+(r.pending||0),0); }
    get scTotalNotContacted(){ return (this.d?.scAssigned||[]).reduce((a,r)=>a+(r.notContacted||0),0); }
    get scTotalRnr()       { return (this.d?.scAssigned||[]).reduce((a,r)=>a+(r.rnr||0),0); }
    get scTotalNotInt()    { return (this.d?.scAssigned||[]).reduce((a,r)=>a+(r.notInterested||0),0); }
    get scTotalSvSched()   { return (this.d?.scAssigned||[]).reduce((a,r)=>a+(r.svScheduled||0),0); }
    get scTotalConv()      { return this.scTotalAssigned>0?Math.round(this.scTotalSVDone/this.scTotalAssigned*100):0; }
    get scTotalConvStyle() { return `width:${Math.min(this.scTotalConv,100)}%;`; }
    get scTotalConvCss()   { return convCss(this.scTotalConv); }

    /* Sales Manager performance totals */
    get mgrTotalScheduled(){ return (this.d?.managerPerf||[]).reduce((a,r)=>a+(r.scheduled||0),0); }
    get mgrTotalDone()     { return (this.d?.managerPerf||[]).reduce((a,r)=>a+(r.svDone||0),0); }
    get mgrTotalLost()     { return (this.d?.managerPerf||[]).reduce((a,r)=>a+(r.lost||0),0); }
    get mgrTotalCancelled(){ return (this.d?.managerPerf||[]).reduce((a,r)=>a+(r.cancelled||0),0); }
    get mgrTotalBookings() { return (this.d?.managerPerf||[]).reduce((a,r)=>a+(r.bookings||0),0); }
    get mgrCount()         { return (this.d?.managerPerf||[]).length; }
    get mgrTotalConv()     { return this.mgrTotalDone>0?Math.round(this.mgrTotalBookings/this.mgrTotalDone*100):0; }
    get mgrTotalConvStyle(){ return `width:${Math.min(this.mgrTotalConv,100)}%;`; }
    get mgrTotalConvCss()  { return convCss(this.mgrTotalConv); }

    get svSchedTotalScheduled() { return (this.d?.svScheduled||[]).reduce((a,r)=>a+(r.scheduled||0),0); }
    get svSchedTotalConfirmed() { return (this.d?.svScheduled||[]).reduce((a,r)=>a+(r.confirmed||0),0); }
    get svSchedTotalConv()      { return this.svSchedTotalScheduled>0?Math.round(this.svSchedTotalConfirmed/this.svSchedTotalScheduled*100):0; }
    get svSchedTotalConvStyle() { return `width:${Math.min(this.svSchedTotalConv,100)}%;`; }
    get svSchedTotalConvCss()   { return convCss(this.svSchedTotalConv); }

    get svDoneNewTotal() { return (this.d?.svDoneThisMonth||[]).reduce((a,r)=>a+(r.done||0),0); }
    get svDoneOldTotal() { return (this.d?.svDoneOldMonth ||[]).reduce((a,r)=>a+(r.done||0),0); }

    get svCancelTotalCancelled() { return (this.d?.svCancelled||[]).reduce((a,r)=>a+(r.cancelled||0),0); }
    get svCancelTotalLost()      { return (this.d?.svCancelled||[]).reduce((a,r)=>a+(r.lost||0),0); }
    get svCancelTotalMissed()    { return (this.d?.svCancelled||[]).reduce((a,r)=>a+(r.missed||0),0); }

    get projTotalLeads()     { return (this.d?.projects||[]).reduce((a,r)=>a+(r.leads||0),0); }
    get projTotalSched()     { return (this.d?.projects||[]).reduce((a,r)=>a+(r.svScheduled||0),0); }
    get projTotalDone()      { return (this.d?.projects||[]).reduce((a,r)=>a+(r.svDone||0),0); }
    get projTotalBookings()  { return (this.d?.projects||[]).reduce((a,r)=>a+(r.bookings||0),0); }
    get projTotalConv()      { return this.projTotalLeads>0?Math.round(this.projTotalBookings/this.projTotalLeads*100):0; }
    get projTotalConvStyle() { return `width:${Math.min(this.projTotalConv,100)}%;`; }
    get projTotalConvCss()   { return convCss(this.projTotalConv); }
    get projTotalRnr()      { return (this.d?.projects||[]).reduce((a,r)=>a+(r.rnr||0),0); }
    get projTotalFollowUp() { return (this.d?.projects||[]).reduce((a,r)=>a+(r.followUp||0),0); }
    get projTotalNotInt()   { return (this.d?.projects||[]).reduce((a,r)=>a+(r.notInterested||0),0); }
    get projTotalPoor()     { return (this.d?.projects||[]).reduce((a,r)=>a+(r.poor||0),0); }

    /* ════════════════════════════════════════════════════════════════════════
       ENRICHED ROW GETTERS
       ════════════════════════════════════════════════════════════════════════ */
    get scRows() {
        const rows = (this.d?.scAssigned||[]);
        // Rank by conversion % (desc), tie-break by volume assigned (desc)
        const ranked = rows.map((r,idx)=>({idx, conv:r.convPct||0, assigned:r.assigned||0}))
                           .sort((a,b)=> (b.conv-a.conv) || (b.assigned-a.assigned));
        const topIdx = new Set(ranked.slice(0,2).map(x=>x.idx));
        const botIdx = new Set(ranked.slice(-2).map(x=>x.idx));
        return rows.map((r,i)=>{
            let perf = '';
            if (rows.length >= 4) {
                if (topIdx.has(i))      perf = 'perf-top';
                else if (botIdx.has(i)) perf = 'perf-bottom';
            }
            return {
                ...r, initials: ini(r.name), avStyle: avS(i),
                barStyle: `width:${Math.min(r.convPct||0,100)}%;`, convCss : convCss(r.convPct||0),
                rowCls: ('dd-clickable ' + perf).trim(),
                leaderCls: ('leader-row dd-clickable ' + perf).trim()
            };
        });
    }
    get svSchedRows() {
        return (this.d?.svScheduled||[]).map((r,i)=>({
            ...r, initials: ini(r.name), avStyle: avS(i),
            barStyle: `width:${Math.min(r.convPct||0,100)}%;`, convCss : convCss(r.convPct||0)
        }));
    }
    get svDoneNewRows() { return this._withAv(this.d?.svDoneThisMonth||[]); }
    get svDoneOldRows() { return this._withAv(this.d?.svDoneOldMonth ||[]); }
    get svCancelRows()  { return this._withAv(this.d?.svCancelled    ||[]); }

    /* ── Unified Site-Visit performance (one row per owner) ──────────────── */
    get svPerfRows() {
        const rows = (this.d?.svByOwner || []);
        // GREEN: owner with the most Done
        let maxDone = -1, maxDoneIdx = -1;
        rows.forEach((r,i)=>{ if ((r.done||0) > maxDone) { maxDone = r.done||0; maxDoneIdx = i; } });
        // RED: most Lost if any losses exist; otherwise the weakest owner
        //      (lowest Conv %, tie-break = fewest Done). Skipped when everyone is
        //      equal or the weakest row is also the top performer.
        let redIdx = -1;
        const anyLost = rows.some(r=>(r.lost||0) > 0);
        if (anyLost) {
            let maxLost = -1;
            rows.forEach((r,i)=>{ if ((r.lost||0) > maxLost) { maxLost = r.lost||0; redIdx = i; } });
        } else if (rows.length >= 2) {
            let worstConv = Infinity, worstDone = Infinity;
            rows.forEach((r,i)=>{
                const c = r.convPct||0, d = r.done||0;
                if (c < worstConv || (c === worstConv && d < worstDone)) { worstConv = c; worstDone = d; redIdx = i; }
            });
            const convs = rows.map(r=>r.convPct||0);
            if (Math.min(...convs) === Math.max(...convs)) redIdx = -1; // all equal → nothing to flag
            if (redIdx === maxDoneIdx) redIdx = -1;                     // don't flag the top performer
        }
        return rows.map((r,i)=>{
            let perf = '';
            if (i === redIdx)                             perf = 'perf-bottom';  // weakest → red
            else if (i === maxDoneIdx && (r.done||0) > 0) perf = 'perf-top';     // most done → green
            return {
                ...r, initials: ini(r.name), avStyle: avS(i),
                barStyle: `width:${Math.min(r.convPct||0,100)}%;`,
                convCss : convCss(r.convPct||0),
                rowCls  : perf
            };
        });
    }
    get svPerfHasRows()  { return (this.d?.svByOwner||[]).length > 0; }

    /* Flat render list: each owner row, followed (when expanded) by that owner's
       project sub-rows. Lets the owner-wise table expand into a project report. */
    get svPerfDisplayRows() {
        const byOP = this.d?.svByOwnerProject || [];
        const out  = [];
        this.svPerfRows.forEach(o=>{
            const expanded = !!this.expandedMap[o.name];
            out.push({
                key:'own-'+o.name, isOwner:true,
                name:o.name, initials:o.initials, avStyle:o.avStyle,
                scheduled:o.scheduled, done:o.done, rescheduled:o.rescheduled,
                lost:o.lost, cancelled:o.cancelled, total:o.total, convPct:o.convPct,
                barStyle:o.barStyle, convCss:o.convCss,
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
                            key:'own-'+o.name+'-prj-'+pi, isOwner:false, owner:o.name,
                            project:p.project, scheduled:p.scheduled||0, done:p.done||0,
                            rescheduled:p.rescheduled||0, lost:p.lost||0, cancelled:p.cancelled||0,
                            total:p.total||0, convPct:conv,
                            barStyle:`width:${Math.min(conv,100)}%;`, convCss:convCss(conv),
                            trClass:'sv-sub-row sv-clickable',
                            rowKind:'proj', rowOwner:o.name,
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

    /* ── Project-wise Site Visit + conversion (rolled up from owner×project,
          so it carries the full status split like the owner-wise table) ───── */
    get svProjectRows() {
        const m = {};
        (this.d?.svByOwnerProject||[]).forEach(r=>{
            const k = r.project || 'No project';
            if (!m[k]) m[k] = {projectName:k, scheduled:0, done:0, rescheduled:0, lost:0, cancelled:0, total:0};
            m[k].scheduled  += r.scheduled||0;
            m[k].done       += r.done||0;
            m[k].rescheduled+= r.rescheduled||0;
            m[k].lost       += r.lost||0;
            m[k].cancelled  += r.cancelled||0;
            m[k].total      += r.total||0;
        });
        return Object.values(m)
            .map(p=>{
                const conv = p.total ? Math.round(p.done*100/p.total) : 0;
                return {...p, convPct:conv,
                        barStyle:`width:${Math.min(conv,100)}%;`, convCss:convCss(conv)};
            })
            .filter(p=> p.total > 0)
            .sort((a,b)=> b.total - a.total);
    }
    get svProjectHasRows(){ return this.svProjectRows.length > 0; }

    /* ── Owner × Project Site-Visit detail (full status split) ──────────── */
    get svOwnerProjectRows() {
        const rows = (this.d?.svByOwnerProject || []);
        return rows
            .map((r,i)=>({
                owner:r.owner, project:r.project,
                scheduled:r.scheduled||0, done:r.done||0,
                rescheduled:r.rescheduled||0, lost:r.lost||0, cancelled:r.cancelled||0,
                total:r.total||0, convPct:r.convPct||0,
                initials: ini(r.owner), avStyle: avS(i),
                barStyle:`width:${Math.min(r.convPct||0,100)}%;`,
                convCss: convCss(r.convPct||0),
                key: (r.owner||'')+'|'+(r.project||'')
            }))
            .sort((a,b)=> a.owner.localeCompare(b.owner) || (b.total-a.total));
    }
    get svOwnerProjectHasRows(){ return (this.d?.svByOwnerProject||[]).length > 0; }

    get enrichedProjects() {
        return (this.d?.projects||[]).map(p=>{
            const pct = p.convPct??0;
            return {...p, barStyle:`width:${Math.min(pct,100)}%;`, convCss:convCss(pct), convBadge:pctBadge(pct),
                    leadToSv:(p.leadToSvPct??0), svToBooking:(p.svToBookingPct??0)};
        });
    }
    get enrichedInventory() {
        return (this.d?.inventory||[]).map(r=>{
            const avPct = r.total>0?Math.round(r.available/r.total*100):0;
            return {...r, availPct:avPct, avStyle:`width:${avPct}%;`};
        });
    }
    get enrichedBookings() {
        return (this.d?.bookings||[]).map((b,i)=>({
            ...b, dotStyle: `background:${DOT_COLORS[i%DOT_COLORS.length]};`, stageCss: stageCss(b.stage)
        }));
    }
    get sources() {
        const arr = this.d?.sources||[];
        const total = arr.reduce((a,s)=>a+(s.count||0),0)||1;
        const max   = arr.reduce((m,s)=>Math.max(m,s.count||0),1);
        return arr.map((s,i)=>({
            ...s, pct: Math.round((s.count||0)/total*100),
            barStyle: `width:${Math.round((s.count||0)/max*100)}%;background:${BAR_COLORS[i%BAR_COLORS.length]};`
        }));
    }
    get cities() {
        const arr   = this.d?.cities||[];
        const total = arr.reduce((a,c)=>a+(c.count||0),0)||1;
        return arr.map(c=>({...c,pct:Math.round((c.count||0)/total*100)}));
    }
    get callAgents() {
        const arr = (this.d?.callAgents||[]);
        const maxNC = arr.reduce((m,r)=>Math.max(m, r.notConnected||0), 0);
        const CONNECTED = new Set(['ANSWER','ANSWERED','CONNECTED','CALL COMPLETE','COMPLETED']);
        const connStyle = 'background:#DCFCE7;color:#166534;border:1px solid #BBF7D0';
        const missStyle = 'background:#FEE2E2;color:#991B1B;border:1px solid #FECACA';
        return arr.map((r,i)=>({
            ...r, initials: ini(r.name), avStyle: avS(i),
            barStyle: `width:${Math.min(r.connectPct||0,100)}%;`,
            connCss: convCss(r.connectPct||0),
            minsShow: r.minutes ? Math.round(r.minutes) : 0,
            rnrPct: r.total ? Math.round((r.notConnected||0)/r.total*100) : 0,
            worstRnr: (maxNC>0 && (r.notConnected||0)===maxNC),
            rowCls: (maxNC>0 && (r.notConnected||0)===maxNC) ? 'dd-clickable perf-bottom' : 'dd-clickable',
            chips: (r.statusBreakdown||[])
                .map(s=>{
                    const isConn = CONNECTED.has((s.label||'').toUpperCase());
                    return { key: s.label, label: s.label, count: s.count, conn: isConn,
                             style: isConn ? connStyle : missStyle };
                })
                .sort((a,b)=> (a.conn===b.conn) ? (b.count-a.count) : (a.conn?-1:1))  // connected first
                .slice(0,8)
        }));
    }
    get hasCallAgents() { return (this.d?.callAgents||[]).length > 0; }
    get callAgentGroups() {
        const rows = this.callAgents;   // decorated rows (with role from Apex)
        const sum = (rs,k)=>rs.reduce((a,r)=>a+(r[k]||0),0);
        const defs = [['coord','Sales Coordinators'],['mgr','Sales Managers'],['other','Other / Unassigned']];
        return defs.map(([key,label])=>{
            const rs = rows.filter(r=>(r.role||'other')===key);
            return { key, label, rows: rs, hasRows: rs.length>0,
                tTotal:sum(rs,'total'), tInbound:sum(rs,'inbound'), tInMissed:sum(rs,'inboundMissed'),
                tOutbound:sum(rs,'outbound'), tOutConn:sum(rs,'outboundConnected'),
                tOutMissed:sum(rs,'outboundMissed'), tMins:sum(rs,'minsShow') };
        }).filter(g=>g.hasRows);
    }
    // Call split — Lead (Coordinator) vs Opportunity (Manager)
    get csCoordTotal()  { return this.d?.callSplit?.coordTotal        ?? 0; }
    get csCoordConn()   { return this.d?.callSplit?.coordConnected    ?? 0; }
    get csCoordMissed() { return this.d?.callSplit?.coordNotConnected ?? 0; }
    get csMgrTotal()    { return this.d?.callSplit?.mgrTotal          ?? 0; }
    get csMgrConn()     { return this.d?.callSplit?.mgrConnected      ?? 0; }
    get csMgrMissed()   { return this.d?.callSplit?.mgrNotConnected   ?? 0; }
    get csOther()       { return this.d?.callSplit?.otherTotal        ?? 0; }
    get hasCallSplit()  { return (this.csCoordTotal + this.csMgrTotal + this.csOther) > 0; }
    get callTotalCalls()    { return (this.d?.callAgents||[]).reduce((a,r)=>a+(r.total||0),0); }
    get callTotalAnswered() { return (this.d?.callAgents||[]).reduce((a,r)=>a+(r.answered||0),0); }
    get callTotalInbound()  { return (this.d?.callAgents||[]).reduce((a,r)=>a+(r.inbound||0),0); }
    get callTotalInMissed() { return (this.d?.callAgents||[]).reduce((a,r)=>a+(r.inboundMissed||0),0); }
    get callTotalOutbound() { return (this.d?.callAgents||[]).reduce((a,r)=>a+(r.outbound||0),0); }
    get callTotalOutConnected() { return (this.d?.callAgents||[]).reduce((a,r)=>a+(r.outboundConnected||0),0); }
    get callTotalOutMissed() { return (this.d?.callAgents||[]).reduce((a,r)=>a+(r.outboundMissed||0),0); }
    get callTotalConnect()  { return this.callTotalCalls>0?Math.round(this.callTotalAnswered/this.callTotalCalls*100):0; }
    get callTotalConnectStyle() { return `width:${Math.min(this.callTotalConnect,100)}%;`; }
    get callTotalConnectCss()   { return convCss(this.callTotalConnect); }

    /* Site Visits — Lead vs Opportunity split + First/Revisit (this month) */
    get svSplit() {
        return this.d?.svSplit || {
            leadScheduled:0, leadDone:0, leadFirst:0, leadRevisit:0, leadTotal:0,
            oppScheduled:0,  oppDone:0,  oppFirst:0,  oppRevisit:0,  oppTotal:0
        };
    }
    get oppSVRows() {
        return (this.d?.oppSVByOwner||[]).map((r,i)=>({
            ...r, initials: ini(r.name), avStyle: avS(i),
            barStyle: `width:${Math.min(r.convPct||0,100)}%;`,
            convCss: convCss(r.convPct||0)
        }));
    }
    get hasOppSV() { return (this.d?.oppSVByOwner||[]).length > 0; }

    /* Manager performance — Bookings ÷ SV Done */
    get managerRows() {
        const rows = (this.d?.managerPerf||[]);
        const ranked = rows.map((r,idx)=>({idx, c:r.convPct||0, b:r.bookings||0}))
                           .sort((a,b)=> (b.c-a.c)||(b.b-a.b));
        const topIdx = new Set(ranked.slice(0,2).map(x=>x.idx));
        const botIdx = new Set(ranked.slice(-2).map(x=>x.idx));
        return rows.map((r,i)=>{
            let perf='';
            if (rows.length>=4){ if(topIdx.has(i)) perf='perf-top'; else if(botIdx.has(i)) perf='perf-bottom'; }
            return {...r, initials: ini(r.name), avStyle: avS(i),
                barStyle:`width:${Math.min(r.convPct||0,100)}%;`, convCss: convCss(r.convPct||0),
                leaderCls: ('leader-row dd-clickable '+perf).trim()};
        });
    }
    get hasManagers() { return (this.d?.managerPerf||[]).length>0; }

    /* Lost-reason aggregation (industry-standard loss analysis) */
    _reasonAgg(arr) {
        const m = {};
        (arr||[]).forEach(r=>{ const k=(r.reason&&r.reason.trim())?r.reason.trim():'Not specified'; m[k]=(m[k]||0)+1; });
        const total = Object.values(m).reduce((a,b)=>a+b,0)||1;
        const max   = Object.values(m).reduce((a,b)=>Math.max(a,b),1);
        return Object.keys(m).map(k=>({key:k,label:k,count:m[k],pct:Math.round(m[k]/total*100),
                     barStyle:`width:${Math.round(m[k]/max*100)}%;`}))
                     .sort((a,b)=>b.count-a.count).slice(0,6);
    }
    get leadLostReasons() { return this._reasonAgg(this.d?.leadLostReport); }
    get svLostReasons()   { return this._reasonAgg(this.d?.svLostReport); }
    get leadLostCount()   { return (this.d?.leadLostReport||[]).length; }
    get svLostCount()     { return (this.d?.svLostReport||[]).length; }

    /* Bucket free-text loss reasons into business categories (Budget, Location…)
       so the analysis answers "how many did we lose budget-wise / location-wise". */
    _lossCategory(reason) {
        const s = (reason||'').toLowerCase();
        if (!s.trim()) return 'Not specified';
        if (/budget|price|pricing|cost|expensive|afford|finance|loan|emi|payment|costly|high\s*rate/.test(s)) return 'Budget / Price';
        if (/location|area|distance|far|connectiv|locality|too\s*far|reach/.test(s))                          return 'Location';
        if (/amenit|facilit|club|gym|pool|garden|feature/.test(s))                                            return 'Amenities';
        if (/competitor|other\s*builder|booked\s*else|another\s*project|elsewhere/.test(s))                    return 'Competitor';
        if (/layout|design|size|carpet|vastu|floor\s*plan|configuration|bhk|plan\s*not/.test(s))               return 'Layout / Size';
        if (/no\s*response|not\s*respond|unreachable|not\s*pick|rnr|no\s*answer|switched\s*off|busy/.test(s))   return 'No response';
        if (/drop|postpone|not\s*interested|not\s*buying|plan\s*chang|on\s*hold|later|delay|cancel/.test(s))    return 'Plan dropped';
        return 'Other';
    }
    _categoryAgg(arr) {
        const m = {};
        (arr||[]).forEach(r=>{ const c=this._lossCategory(r.reason); m[c]=(m[c]||0)+1; });
        const total = Object.values(m).reduce((a,b)=>a+b,0)||1;
        const max   = Object.values(m).reduce((a,b)=>Math.max(a,b),1);
        return Object.keys(m).map(k=>({key:k,label:k,count:m[k],pct:Math.round(m[k]/total*100),
                     barStyle:`width:${Math.round(m[k]/max*100)}%;`}))
                     .sort((a,b)=>b.count-a.count);
    }
    get leadLostCategories() { return this._categoryAgg(this.d?.leadLostReport); }
    get svLostCategories()   { return this._categoryAgg(this.d?.svLostReport); }
    get hasLeadLostCats()    { return this.leadLostCategories.length > 0; }
    get hasSvLostCats()      { return this.svLostCategories.length > 0; }

    /* loss rate = lost ÷ relevant pipeline */
    get leadLostRate() { const n=this.kTotal||0; return n? Math.round(this.leadLostCount/n*100):0; }
    get svLostRate()   { const n=this.cTotalSVScheduled||0; return n? Math.round(this.svLostCount/n*100):0; }

    /* concentration: which rep / source-or-project drives the most loss */
    _topBy(arr, field) {
        const m={}; (arr||[]).forEach(r=>{ const k=(r[field]&&String(r[field]).trim())||'—'; m[k]=(m[k]||0)+1; });
        const e=Object.entries(m).sort((a,b)=>b[1]-a[1])[0];
        return e ? {name:e[0], count:e[1]} : null;
    }
    get leadLossTopOwner()  { return this._topBy(this.d?.leadLostReport,'owner'); }
    get leadLossTopSource() { return this._topBy(this.d?.leadLostReport,'source'); }
    get svLossTopOwner()    { return this._topBy(this.d?.svLostReport,'owner'); }
    get svLossTopProject()  { return this._topBy(this.d?.svLostReport,'projectName'); }
    get hasLeadLossOwner()  { return !!this.leadLossTopOwner; }
    get hasLeadLossSource() { return !!this.leadLossTopSource; }
    get hasSvLossOwner()    { return !!this.svLossTopOwner; }
    get hasSvLossProject()  { return !!this.svLossTopProject; }
    get enrichedMissedCalls() { return this.d?.missedCalls||[]; }
    get enrichedLeadLost()    { return this.d?.leadLostReport||[]; }
    get enrichedSVLost()      { return this.d?.svLostReport||[]; }
    get enrichedSourceRnr()   {
        return (this.d?.sourceRnr||[]).map(r => ({
            ...r,
            rnrPctCss: (r.rnrPct||0) >= 50 ? 'rnr-pct' : 'src-n',
            rnrLabel:  `${r.source} — RnR (dispositioned today)`,
            llLabel:   `${r.source} — Lead Lost today (Not Interested)`,
            svlLabel:  `${r.source} — SV Lost today`
        }));
    }
    /* Lead Lost Analysis — exact reason-wise counts for today (server-side). */
    get enrichedLeadLostReasons() {
        const arr = this.d?.leadLostByReason || [];
        const max = arr.reduce((a,r)=>Math.max(a, r.count||0), 1);
        return arr.map(r => ({
            reason:    r.reason,
            count:     r.count,
            pct:       r.pct,
            barStyle:  `width:${Math.round((r.count||0)/max*100)}%;`,
            drillLabel:`Lead Lost — ${r.reason}`
        }));
    }
    get hasLeadLostReasons() { return (this.d?.leadLostByReason||[]).length > 0; }
    get leadLostReasonTotal(){ return (this.d?.leadLostByReason||[]).reduce((a,r)=>a+(r.count||0),0); }
    /* Site Visit Lost Analysis — exact reason-wise counts for today (server-side). */
    get enrichedSVLostReasons() {
        const arr = this.d?.svLostByReason || [];
        const max = arr.reduce((a,r)=>Math.max(a, r.count||0), 1);
        return arr.map(r => ({
            reason:    r.reason,
            count:     r.count,
            pct:       r.pct,
            barStyle:  `width:${Math.round((r.count||0)/max*100)}%;`,
            drillLabel:`SV Lost — ${r.reason}`
        }));
    }
    get hasSVLostReasons()  { return (this.d?.svLostByReason||[]).length > 0; }
    _teamRows(list) { return (list||[]).map(o => ({ ...o, cntCss: o.critical ? 'rnr-pct' : 'src-n' })); }
    get _tmRnrSrc()    { return this.isTmMgr ? this.d?.rnrByOwnerMgr    : this.d?.rnrByOwner; }
    get _tmNotIntSrc() { return this.isTmMgr ? this.d?.notIntByOwnerMgr : this.d?.notIntByOwner; }
    get teamRnr()      { return this._teamRows(this._tmRnrSrc); }
    get teamNotInt()   { return this._teamRows(this._tmNotIntSrc); }
    get teamSvLost()   { return this._teamRows(this.d?.svLostByOwner); }
    get hasTeamRnr()    { return (this._tmRnrSrc    ||[]).length>0; }
    get hasTeamNotInt() { return (this._tmNotIntSrc ||[]).length>0; }
    get hasTeamSvLost() { return (this.d?.svLostByOwner ||[]).length>0; }

    /* ════════════════════════════════════════════════════════════════════════
       ALERT GETTERS
       ════════════════════════════════════════════════════════════════════════ */
    get ncAlert()      { return this.d?.notContactedAlert||{}; }
    get fuAlert()      { return (this.isAttnMgr ? this.d?.followUpsAlertMgr : this.d?.followUpsAlert) ||{}; }
    get odAlert()      { return (this.isAttnMgr ? this.d?.overdueAlertMgr   : this.d?.overdueAlert)   ||{}; }
    get mcAlert()      { return this.d?.missedCallsAlert ||{}; }

    get activeAlertData() {
        if (this.isAlertNC) return this.ncAlert;
        if (this.isAlertFU) return this.fuAlert;
        if (this.isAlertMC) return this.mcAlert;
        return this.odAlert;
    }
    get alertTitle() {
        if (this.isAlertNC) return 'Leads not contacted';
        if (this.isAlertFU) return 'Follow-up due today';
        if (this.isAlertMC) return 'Inbound calls missed today';
        return 'Overdue follow-ups';
    }
    get alertOwnerTitle() { return this.isAlertMC ? 'By Agent' : (this.isAttnMgr ? 'By Sales Manager' : 'By Sales Coordinator'); }
    get alertOkLabel()    { return this.isAlertMC ? 'No missed inbound calls ✓' : 'All clear ✓'; }
    get alertTotal()   { return this.activeAlertData?.totalCount ?? 0; }
    get alertBuckets() { return this._enrichBuckets(this.activeAlertData?.buckets); }
    get alertOwners()  { return this._sortByOwner(this.activeAlertData?.byOwner); }
    get alertRecords() { return this._enrichRecords(this.activeAlertData?.topRecords); }
    get hasAlertBuckets() { return (this.activeAlertData?.buckets||[]).length>0; }
    get hasAlertOwners()  { return (this.activeAlertData?.byOwner||[]).length>0; }
    get hasAlertRecords() { return (this.activeAlertData?.topRecords||[]).length>0; }

    get ncTotal()      { return this.ncAlert?.totalCount ?? 0; }
    get fuTotal()      { return this.fuAlert?.totalCount ?? 0; }
    get odTotal()      { return this.odAlert?.totalCount ?? 0; }
    get mcTotal()      { return this.mcAlert?.totalCount ?? 0; }

    /* View-all drill for the active Attention tab */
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

    /* ════════════════════════════════════════════════════════════════════════
       DRILL-DOWN DETAIL MODAL
       ════════════════════════════════════════════════════════════════════════ */
    /* ── Lead Overview tile explainer (click ⓘ to see derivation) ── */
    onTileInfo(e) {
        e.stopPropagation();                 // don't trigger the tile's drill-down
        this.infoTitle = e.currentTarget.dataset.title || '';
        this.infoText  = e.currentTarget.dataset.info  || '';
    }
    closeInfo() { this.infoTitle = ''; this.infoText = ''; }
    get showTileInfo() { return !!this.infoText; }

    async onDrill(e) {
        const el   = e.currentTarget;
        const type = el.dataset.type;
        if (!type) return;
        const value = el.dataset.value || null;   // null (not '') => no owner filter on View-all/funnel
        const label = el.dataset.label || type;

        this.showDetail    = true;
        this.detailLoading = true;
        this.detailRows    = [];
        this.detailError   = null;
        this.detailSearch  = '';
        this.detailTitle   = label;
        this._detailType   = type;

        try {
            const r = this._range();
            const from = this._loadFrom || r.from.toISOString();   // match the tiles' window exactly
            const to   = this._loadTo   || r.to.toISOString();
            const cal  = this._calDates();                          // calendar dates for DATE-only fields
            const dp   = { type, value, period: this.period, fromDate: from, toDate: to, svScope: this.svScope };
            if (cal.dateFrom) dp.dateFrom = cal.dateFrom;
            if (cal.dateTo)   dp.dateTo   = cal.dateTo;
            const raw = await getDetailRecords({ params: dp });
            const res = JSON.parse(raw);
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

    get detailCount()    { return this.detailRows.length; }
    get hasDetailRows()  { return this.detailRows.length > 0; }
    get hasDetailError() { return !!this.detailError; }
    get noDetailRows()   { return !this.detailLoading && this.detailRows.length === 0 && !this.detailError; }
    get detailEmptyMsg() {
        // A genuinely-empty bucket is normal — explain it calmly instead of looking broken.
        if (this._detailType === 'svDoneOld')
            return 'No prior-month leads in this period — every completed site visit here belongs to a lead generated within the selected month.';
        if (this._detailType === 'svDoneCur')
            return 'No completed site visits yet for leads generated in this period.';
        return 'No records found for this metric.';
    }
    get filteredCount()  { return this.filteredDetailRows.length; }
    get filteredDetailRows() {
        const q = this.detailSearch;
        const base = !q ? this.detailRows : this.detailRows.filter(r =>
            [r.name,r.phone,r.email,r.source,r.owner,r.project,r.city,r.status]
                .some(v => (v||'').toLowerCase().includes(q)));
        return base.map((r,i)=>({
            ...r,
            initials   : ini(r.name),
            avStyle    : avS(i),
            recordUrl  : r.id ? `/lightning/r/${r.id}/view` : null,
            phoneShow  : r.phone   || '—',
            emailShow  : r.email   || '—',
            sourceShow : r.source  || '—',
            projectShow: r.project || '—',
            cityShow   : r.city    || '—',
            statusShow : r.status  || '—',
            responseShow: r.custResponse || '—',
            ownerShow  : r.owner   || '—',
            dateShow   : r.createdDate || '—',
            recUrl     : r.recUrl || null
        }));
    }

    /* ════════════════════════════════════════════════════════════════════════
       EVENT HANDLERS
       ════════════════════════════════════════════════════════════════════════ */
    onPeriod(e) {
        this.period = e.currentTarget.dataset.id;
        if (this.period === 'week') {
            this.fromDate = this._monday();
            this.toDate   = this._sunday();
        }
        this._load();
    }
    onFromDate(e) { this.fromDate = e.detail.value; this._load(); }
    onToDate(e)   { this.toDate   = e.detail.value; this._load(); }

    onMonthSelect(e)     { this.selMonth     = parseInt(e.detail.value,10); this._load(); }
    onMonthYearSelect(e) { this.selMonthYr   = parseInt(e.detail.value,10); this._load(); }
    onQuarterSelect(e)   { this.selQuarter   = parseInt(e.detail.value,10); this._load(); }
    onQuarterYearSelect(e){ this.selQuarterYr= parseInt(e.detail.value,10); this._load(); }
    onYearSelect(e)      { this.selYearVal   = parseInt(e.detail.value,10); this._load(); }

    /* ════════════════════════════════════════════════════════════════════════
       DATA LOAD
       ════════════════════════════════════════════════════════════════════════ */
    async _load(silent) {
        if (!silent) this.loading = true;
        this.loadErr = null;
        try {
            const {from,to} = this._range();
            this._loadFrom = from.toISOString();   // remember the window the tiles were built from
            this._loadTo   = to.toISOString();      // so drills query the identical window
            const cal = this._calDates();           // calendar dates for DATE-only fields (non-today)
            const p = {
                section  : 'presales',
                period   : this.period,
                fromDate : this._loadFrom,
                toDate   : this._loadTo,
                svScope  : this.svScope            // Site Visit Analytics scope toggle
            };
            if (cal.dateFrom) p.dateFrom = cal.dateFrom;
            if (cal.dateTo)   p.dateTo   = cal.dateTo;
            const raw = await getDashboardData({ params: p });
            const data = JSON.parse(raw);
            if (!data.journey)        data.journey        = {...EMPTY_J};
            if (!data.conv)           data.conv           = {...EMPTY_C};
            if (!data.businessImpact) data.businessImpact = {...EMPTY_BI};
            if (!data.opportunities)  data.opportunities  = {hot:0,warm:0,cold:0,totalValue:0};
            if (!data.projectSourceMatrix) data.projectSourceMatrix = {sources:[],projects:[],grand:null};
            if (!data.errors)         data.errors         = [];
            ['sources','cities','scAssigned','svScheduled','svDoneThisMonth','svDoneOldMonth',
             'svCancelled','projects','inventory','bookings','oppByOwner','sourceRnr','missedCalls',
             'leadLostReport','svLostReport','leadLostByReason','svLostByReason'
            ].forEach(k=>{ if(!data[k]) data[k]=[]; });
            ['notContactedAlert','followUpsAlert','overdueAlert','followUpsAlertMgr','overdueAlertMgr'].forEach(k=>{
                if(!data[k]) data[k]={totalCount:0,buckets:[],byOwner:[],topRecords:[]};
            });
            this.d = data;
            this.lastLoadedLabel = this._fmtNow();
        } catch(e) {
            const msg = e?.body?.message || e?.message || JSON.stringify(e);
            console.error('AdminDashboard load error:', e);
            this.loadErr = msg;
            this.d = JSON.parse(JSON.stringify(EMPTY));
        } finally {
            this.loading = false;
        }
    }

    _fmtNow() {
        try {
            return new Date().toLocaleTimeString('en-IN', { hour: 'numeric', minute: '2-digit', timeZone: 'Asia/Kolkata' });
        } catch (e) { return 'just now'; }
    }
    refresh() { this._load(); }

    /* ════════════════════════════════════════════════════════════════════════
       DATE RANGE  —  5:30 PM IST cutoff = business day boundary
       "today" = yesterday 5:30 PM → today 5:30 PM (capped at now)
       ════════════════════════════════════════════════════════════════════════ */
    _cutoff(dateObj) {
        // 5:30 PM IST as an absolute instant, independent of the viewer's browser
        // timezone. IST = UTC+5:30 (no DST), so we build CUT_H:CUT_M on the IST
        // calendar day of dateObj and express it in UTC.
        const IST_MIN = 330;                                   // UTC+5:30
        const ist = new Date(dateObj.getTime() + IST_MIN * 60000);   // shift into IST wall-clock
        return new Date(Date.UTC(ist.getUTCFullYear(), ist.getUTCMonth(), ist.getUTCDate(),
                                 0, CUT_H * 60 + CUT_M - IST_MIN, 0, 0));
    }
    _lastDay(year, month0based) { return new Date(year, month0based + 1, 0); }

// 00:00:00 IST for a given calendar date, as an absolute UTC instant.
_istMidnight(year, month0, day) {
    const IST_MIN = 330;   // UTC+5:30
    return new Date(Date.UTC(year, month0, day, 0, 0, 0) - IST_MIN * 60000);
}
        _range() {
        const now = new Date();

        switch (this.period) {

            case 'today': {
                // Today = current IST calendar date, 00:00 → now (capped, live day).
                const IST_MIN = 330;
                const ist = new Date(now.getTime() + IST_MIN * 60000);
                const from = this._istMidnight(ist.getUTCFullYear(), ist.getUTCMonth(), ist.getUTCDate());
                return { from, to: now };
            }

            case 'week': {
                // Selected from-date 00:00 IST → selected to-date 23:59:59.999 IST
                const fd = new Date(this.fromDate);
                const td = new Date(this.toDate);
                const from = this._istMidnight(fd.getUTCFullYear(), fd.getUTCMonth(), fd.getUTCDate());
                const nextDay = this._istMidnight(td.getUTCFullYear(), td.getUTCMonth(), td.getUTCDate() + 1);
                const toCandidate = new Date(nextDay.getTime() - 1);
                const to = toCandidate > now ? now : toCandidate;
                return { from, to };
            }

            case 'month': {
                const from = this._istMidnight(this.selMonthYr, this.selMonth, 1);
                const nextMonth0 = this.selMonth === 11 ? 0 : this.selMonth + 1;
                const nextYear   = this.selMonth === 11 ? this.selMonthYr + 1 : this.selMonthYr;
                const to = new Date(this._istMidnight(nextYear, nextMonth0, 1).getTime() - 1);
                return { from, to };
            }

            case 'quarter': {
                const qStart0 = (this.selQuarter - 1) * 3;
                const from = this._istMidnight(this.selQuarterYr, qStart0, 1);
                const nextQStart0 = qStart0 + 3;
                const nextMonth0  = nextQStart0 === 12 ? 0 : nextQStart0;
                const nextYear    = nextQStart0 === 12 ? this.selQuarterYr + 1 : this.selQuarterYr;
                const to = new Date(this._istMidnight(nextYear, nextMonth0, 1).getTime() - 1);
                return { from, to };
            }

            case 'year': {
                const from = this._istMidnight(this.selYearVal, 0, 1);
                const to = new Date(this._istMidnight(this.selYearVal + 1, 0, 1).getTime() - 1);
                return { from, to };
            }

            default: {
                const IST_MIN = 330;
                const ist = new Date(now.getTime() + IST_MIN * 60000);
                const from = this._istMidnight(ist.getUTCFullYear(), ist.getUTCMonth(), ist.getUTCDate());
                return { from, to: now };
            }
        }
    }

    /* Calendar dates (YYYY-MM-DD) for DATE-only fields. Null for 'today' so the
       server keeps its original dateGmt() logic there. Week → selected days;
       month → 1st..last; quarter → qStart 1st .. qEnd last; year → Jan1..Dec31. */
    _pad2(n) { return String(n).padStart(2,'0'); }
    _ymd(y, m0, d) { return `${y}-${this._pad2(m0+1)}-${this._pad2(d)}`; }
    _calDates() {
        switch (this.period) {
            case 'week':
                return { dateFrom: this.fromDate, dateTo: this.toDate };
            case 'month': {
                const last = new Date(this.selMonthYr, this.selMonth + 1, 0).getDate();
                return { dateFrom: this._ymd(this.selMonthYr, this.selMonth, 1),
                         dateTo:   this._ymd(this.selMonthYr, this.selMonth, last) };
            }
            case 'quarter': {
                const qs = (this.selQuarter - 1) * 3, qe = qs + 2;
                const last = new Date(this.selQuarterYr, qe + 1, 0).getDate();
                return { dateFrom: this._ymd(this.selQuarterYr, qs, 1),
                         dateTo:   this._ymd(this.selQuarterYr, qe, last) };
            }
            case 'year':
                return { dateFrom: `${this.selYearVal}-01-01`, dateTo: `${this.selYearVal}-12-31` };
            default:
                return { dateFrom: null, dateTo: null };
        }
    }

    /* ════════════════════════════════════════════════════════════════════════
       PRIVATE HELPERS
       ════════════════════════════════════════════════════════════════════════ */
    _withAv(arr) {
        return (arr||[]).map((r,i)=>({...r, initials:ini(r.name), avStyle:avS(i)}));
    }
    _enrichBuckets(arr) {
        return (arr||[]).map(b=>({
            ...b, chipClass:`bkt-chip bkt-chip-${b.severity||'grey'}${!b.count?' bkt-chip-empty':''}`
        }));
    }
    _sortByOwner(arr) {
        return (arr||[]).slice().sort((a,b)=>(b.count||0)-(a.count||0)).map((r,i)=>({
            ...r, initials: ini(r.name), avStyle: avS(i),
            rowClass : r.critical?'own-row own-critical':'own-row',
            badgeClass: r.critical?'own-badge own-badge-red':'own-badge'
        }));
    }
    _enrichRecords(arr) {
        return (arr||[]).map(r=>({
            ...r, dotClass:`rec-dot rec-${r.severity||'grey'}`, ageClass:`rec-age rec-age-${r.severity||'grey'}`
        }));
    }
    _monday() {
        const d = new Date();
        const day = d.getDay();
        const diff = day === 0 ? -6 : 1 - day;
        d.setDate(d.getDate() + diff);
        return d.toISOString().split('T')[0];
    }
    _sunday() {
        const d = new Date();
        const day = d.getDay();
        const diff = day === 0 ? 0 : 7 - day;
        d.setDate(d.getDate() + diff);
        return d.toISOString().split('T')[0];
    }
}