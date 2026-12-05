import { LightningElement, api, track } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import getData from '@salesforce/apex/LeadIntakeReportService.getData';
import LIR_TITLE from '@salesforce/label/c.LIR_Title';
import LIR_PERIOD from '@salesforce/label/c.LIR_Period';
import LIR_TODAY from '@salesforce/label/c.LIR_Today';
import LIR_THIS_WEEK from '@salesforce/label/c.LIR_This_Week';
import LIR_THIS_MONTH from '@salesforce/label/c.LIR_This_Month';
import LIR_LAST_30_DAYS from '@salesforce/label/c.LIR_Last_30_Days';
import LIR_DAILY from '@salesforce/label/c.LIR_Daily';
import LIR_SOURCE from '@salesforce/label/c.LIR_Source';
import LIR_PROJECT from '@salesforce/label/c.LIR_Project';
import LIR_CITY from '@salesforce/label/c.LIR_City';
import LIR_CAMPAIGN from '@salesforce/label/c.LIR_Campaign';
import LIR_DUPLICATES from '@salesforce/label/c.LIR_Duplicates';
import LIR_REPEAT from '@salesforce/label/c.LIR_Repeat';
import LIR_INTEGRATION from '@salesforce/label/c.LIR_Integration';
import LIR_AWAITING from '@salesforce/label/c.LIR_Awaiting';
import LIR_OPEN_REPORT from '@salesforce/label/c.LIR_Open_Report';
import LIR_NO_DATA from '@salesforce/label/c.LIR_No_Data';
import LIR_BLANK from '@salesforce/label/c.LIR_Blank';
import LIR_HINT from '@salesforce/label/c.LIR_Hint';
import LIR_CUSTOM from '@salesforce/label/c.LIR_Custom';
import LIR_FROM from '@salesforce/label/c.LIR_From';
import LIR_TO from '@salesforce/label/c.LIR_To';
import getPreSales from '@salesforce/apex/PreSalesReportService.getData';
import PSR_allocation from '@salesforce/label/c.PSR_allocation';
import PSR_awaitingFirst from '@salesforce/label/c.PSR_awaitingFirst';
import PSR_avgResponse from '@salesforce/label/c.PSR_avgResponse';
import PSR_withinSla from '@salesforce/label/c.PSR_withinSla';
import PSR_exceedingSla from '@salesforce/label/c.PSR_exceedingSla';
import PSR_reassignment from '@salesforce/label/c.PSR_reassignment';
import PSR_unattended from '@salesforce/label/c.PSR_unattended';
import PSR_statusBreakup from '@salesforce/label/c.PSR_statusBreakup';
import PSR_activitiesMissed from '@salesforce/label/c.PSR_activitiesMissed';
import PSR_dayCalls from '@salesforce/label/c.PSR_dayCalls';
import PSR_customerResponse from '@salesforce/label/c.PSR_customerResponse';
import PSR_rating from '@salesforce/label/c.PSR_rating';
import PSR_withoutActivity from '@salesforce/label/c.PSR_withoutActivity';
import PSR_ageing from '@salesforce/label/c.PSR_ageing';
import PSR_lost from '@salesforce/label/c.PSR_lost';
import PSR_svScheduled from '@salesforce/label/c.PSR_svScheduled';
import PSR_svCompleted from '@salesforce/label/c.PSR_svCompleted';
import PSR_svCancelled from '@salesforce/label/c.PSR_svCancelled';
import PSR_svRescheduled from '@salesforce/label/c.PSR_svRescheduled';
import PSR_slaExec from '@salesforce/label/c.PSR_slaExec';
import PSR_slaSource from '@salesforce/label/c.PSR_slaSource';
import PSR_unattendedAlerts from '@salesforce/label/c.PSR_unattendedAlerts';
import PSR_inactive2 from '@salesforce/label/c.PSR_inactive2';
import PSR_breachEsc from '@salesforce/label/c.PSR_breachEsc';
import PSR_slaSummary from '@salesforce/label/c.PSR_slaSummary';
import PSR_Group_Intake from '@salesforce/label/c.PSR_Group_Intake';
import PSR_Group_Presales from '@salesforce/label/c.PSR_Group_Presales';
import PSR_Group_Visits from '@salesforce/label/c.PSR_Group_Visits';
import PSR_Group_SLA from '@salesforce/label/c.PSR_Group_SLA';
import PSR_Now from '@salesforce/label/c.PSR_Now';
import PSR_Unit_Min from '@salesforce/label/c.PSR_Unit_Min';

const TITLES = {
    daily: LIR_DAILY, source: LIR_SOURCE, project: LIR_PROJECT, city: LIR_CITY, campaign: LIR_CAMPAIGN,
    duplicates: LIR_DUPLICATES, repeat: LIR_REPEAT, integration: LIR_INTEGRATION, awaiting: LIR_AWAITING,
    allocation: PSR_allocation,
    awaitingFirst: PSR_awaitingFirst,
    avgResponse: PSR_avgResponse,
    withinSla: PSR_withinSla,
    exceedingSla: PSR_exceedingSla,
    reassignment: PSR_reassignment,
    unattended: PSR_unattended,
    statusBreakup: PSR_statusBreakup,
    activitiesMissed: PSR_activitiesMissed,
    dayCalls: PSR_dayCalls,
    customerResponse: PSR_customerResponse,
    rating: PSR_rating,
    withoutActivity: PSR_withoutActivity,
    ageing: PSR_ageing,
    lost: PSR_lost,
    svScheduled: PSR_svScheduled,
    svCompleted: PSR_svCompleted,
    svCancelled: PSR_svCancelled,
    svRescheduled: PSR_svRescheduled,
    slaExec: PSR_slaExec,
    slaSource: PSR_slaSource,
    unattendedAlerts: PSR_unattendedAlerts,
    inactive2: PSR_inactive2,
    breachEsc: PSR_breachEsc,
    slaSummary: PSR_slaSummary
};

const GROUPS = [
    { key: 'intake', title: PSR_Group_Intake },
    { key: 'presales', title: PSR_Group_Presales },
    { key: 'visits', title: PSR_Group_Visits },
    { key: 'sla', title: PSR_Group_SLA }
];

/**
 * Home > Lead tab: BRD lead intake numbers (LeadIntakeReportService) and BRD 4.3 pre-sales,
 * site visit and SLA reports (PreSalesReportService) for the logged-in user. Both services
 * run with sharing: each user sees only their own records (admins all).
 */
export default class LeadIntakeReports extends NavigationMixin(LightningElement) {
    /** Report groups to show, comma separated (intake, presales, visits, sla); blank = all. */
    @api groups;
    /** Card title; blank = the Lead reports title. */
    @api heading;
    labels = { title: LIR_TITLE, period: LIR_PERIOD, open: LIR_OPEN_REPORT, noData: LIR_NO_DATA, hint: LIR_HINT, from: LIR_FROM, to: LIR_TO };
    period = 'THIS_MONTH';
    fromDate;
    toDate;
    @track groupList = [];
    error;
    loading = false;

    get periodOptions() {
        return [
            { label: LIR_TODAY, value: 'TODAY' },
            { label: LIR_THIS_WEEK, value: 'THIS_WEEK' },
            { label: LIR_THIS_MONTH, value: 'THIS_MONTH' },
            { label: LIR_LAST_30_DAYS, value: 'LAST_30_DAYS' },
            { label: LIR_CUSTOM, value: 'CUSTOM' }
        ];
    }

    connectedCallback() { this.load(); }

    get wanted() {
        const list = (this.groups || '').split(',').map((x) => x.trim()).filter((x) => x);
        return new Set(list.length ? list : GROUPS.map((g) => g.key));
    }

    get titleText() { return this.heading || this.labels.title; }

    get isCustom() { return this.period === 'CUSTOM'; }

    handlePeriod(e) {
        this.period = e.detail.value;
        if (!this.isCustom) this.load();
        else if (this.fromDate && this.toDate) this.load();
    }

    handleFrom(e) { this.fromDate = e.detail.value; if (this.fromDate && this.toDate) this.load(); }

    handleTo(e) { this.toDate = e.detail.value; if (this.fromDate && this.toDate) this.load(); }

    async load() {
        this.loading = true;
        const args = { fromDate: this.isCustom ? this.fromDate : null, toDate: this.isCustom ? this.toDate : null };
        try {
            const wanted = this.wanted;
            // intake numbers are only fetched when that group is shown
            const [intake, presales] = await Promise.all([
                wanted.has('intake') ? getData({ period: this.period, ...args }) : Promise.resolve({ sections: [] }),
                getPreSales({ periodIn: this.period, ...args })
            ]);
            const intakeSections = (intake.sections || [])
                .filter((s) => s.key !== 'integration' || intake.showIntegration)
                .map((s) => ({ ...s, grp: 'intake', kind: s.key === 'daily' ? 'daily' : 'bars' }));
            const all = intakeSections.concat(presales.sections || []).map((s) => this.shape(s));
            this.groupList = GROUPS.filter((g) => wanted.has(g.key))
                .map((g) => ({ ...g, sections: all.filter((s) => s.grp === g.key) }))
                .filter((g) => g.sections.length);
            this.error = undefined;
        } catch (e) {
            this.error = (e && e.body && e.body.message) || 'Error';
        } finally {
            this.loading = false;
        }
    }

    /** Card view model: title, unit, "now" tag, bar widths. */
    shape(s) {
        const rows = s.rows || [];
        const max = Math.max(1, ...rows.map((r) => r.count));
        const unit = (u) => (u === 'min' ? ' ' + PSR_Unit_Min : u === '%' ? '%' : '');
        return {
            ...s,
            title: TITLES[s.key] || s.key,
            isDaily: s.kind === 'daily',
            isKpi: s.kind === 'kpi',
            nowTag: s.snapshot ? PSR_Now : null,
            // period cards open their report with the same period (report filters 1-2 = from / to)
            periodReport: s.snapshot || s.key === 'awaiting' ? null : 'yes',
            totalText: s.kind === 'kpi' ? '' : s.total + unit(s.unit),
            hasRows: rows.length > 0,
            rows: rows.map((r, i) => ({
                ...r,
                key: s.key + i,
                label: r.label || LIR_BLANK,
                countText: r.count + unit(r.unit || s.unit),
                style: 'width:' + Math.max(4, Math.round((r.count / max) * 100)) + '%',
                colStyle: 'height:' + Math.max(4, Math.round((r.count / max) * 100)) + '%'
            }))
        };
    }

    /**
     * Opens the card's report. A period card passes its period into the report's first two filters
     * (from / to, on the same date the card counts), so the report shows the same records as the card.
     */
    openReport(e) {
        const id = e.currentTarget.dataset.id;
        if (!id) return;
        if (!e.currentTarget.dataset.period) {
            this[NavigationMixin.Navigate]({ type: 'standard__recordPage', attributes: { recordId: id, objectApiName: 'Report', actionName: 'view' } });
            return;
        }
        const range = this.reportRange();
        const url = '/lightning/r/Report/' + id + '/view?fv0=' + encodeURIComponent(range[0]) + '&fv1=' + encodeURIComponent(range[1]);
        this[NavigationMixin.Navigate]({ type: 'standard__webPage', attributes: { url } });
    }

    /** [from, to] in report filter values: the same date literal the cards use, or the custom dates. */
    reportRange() {
        if (this.isCustom && this.fromDate && this.toDate) return [this.fromDate, this.toDate];
        if (this.period === 'LAST_30_DAYS') return ['LAST_N_DAYS:30', 'TODAY'];
        const p = ['TODAY', 'THIS_WEEK', 'THIS_MONTH'].includes(this.period) ? this.period : 'THIS_MONTH';
        return [p, p];
    }

    openRecord(e) {
        const id = e.currentTarget.dataset.id;
        if (!id) return;
        this[NavigationMixin.Navigate]({ type: 'standard__recordPage', attributes: { recordId: id, actionName: 'view' } });
    }
}