import { LightningElement } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import getFollowUps from '@salesforce/apex/FollowUpTabService.getFollowUps';
import LeadCallModal from 'c/leadCallModal';
import CALL from '@salesforce/label/c.Call_Outcome_Title';   // same name as the Lead / Opportunity button
import TITLE from '@salesforce/label/c.FUT_Title';
import HINT from '@salesforce/label/c.FUT_Hint';
import PERIOD from '@salesforce/label/c.FUT_Period';
import STATUS from '@salesforce/label/c.FUT_Status';
import TODAY from '@salesforce/label/c.FUT_Today';
import TOMORROW from '@salesforce/label/c.FUT_Tomorrow';
import THIS_WEEK from '@salesforce/label/c.FUT_This_Week';
import NEXT_WEEK from '@salesforce/label/c.FUT_Next_Week';
import OVERDUE from '@salesforce/label/c.FUT_Overdue';
import CUSTOM from '@salesforce/label/c.FUT_Custom';
import FROM_DATE from '@salesforce/label/c.FUT_From';
import TO_DATE from '@salesforce/label/c.FUT_To';
import OPEN from '@salesforce/label/c.FUT_Open';
import COMPLETED from '@salesforce/label/c.FUT_Completed';
import ALL from '@salesforce/label/c.FUT_All';
import EMPTY from '@salesforce/label/c.FUT_Empty';
import OVERDUE_COUNT from '@salesforce/label/c.FUT_Overdue_Count';
import COUNT from '@salesforce/label/c.FUT_Count';
import COL_FOLLOW_UP from '@salesforce/label/c.FUT_Col_Follow_Up';
import COL_LEAD from '@salesforce/label/c.FUT_Col_Lead';
import COL_LEAD_ID from '@salesforce/label/c.FUT_Col_Lead_Id';
import COL_PHONE from '@salesforce/label/c.FUT_Col_Phone';
import COL_SUBJECT from '@salesforce/label/c.FUT_Col_Subject';
import COL_TYPE from '@salesforce/label/c.FUT_Col_Type';
import COL_SCHEDULED from '@salesforce/label/c.FUT_Col_Scheduled';
import COL_STATUS from '@salesforce/label/c.FUT_Col_Status';
import COL_RESPONSE from '@salesforce/label/c.FUT_Col_Response';
import COL_OWNER from '@salesforce/label/c.FUT_Col_Owner';
import ESCALATED from '@salesforce/label/c.FUT_Escalated';

const DATE_TIME = { day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' };

/**
 * Home > Follow Up tab: the logged-in user's follow-ups (admins: everyone's) for
 * Today / Tomorrow / This Week / Next Week / Overdue / a custom date range (FollowUpTabService).
 */
export default class FollowUpTab extends NavigationMixin(LightningElement) {
    labels = { title: TITLE, hint: HINT, period: PERIOD, status: STATUS, from: FROM_DATE, to: TO_DATE, empty: EMPTY };
    period = 'TODAY';
    status = 'OPEN';
    fromDate;
    toDate;
    rows = [];
    overdueCount = 0;
    showOwner = false;
    loading = false;
    error;

    get periodOptions() {
        return [
            { label: TODAY, value: 'TODAY' }, { label: TOMORROW, value: 'TOMORROW' },
            { label: THIS_WEEK, value: 'THIS_WEEK' }, { label: NEXT_WEEK, value: 'NEXT_WEEK' },
            { label: OVERDUE, value: 'OVERDUE' }, { label: CUSTOM, value: 'CUSTOM' }
        ];
    }
    get statusOptions() {
        return [{ label: OPEN, value: 'OPEN' }, { label: COMPLETED, value: 'COMPLETED' }, { label: ALL, value: 'ALL' }];
    }
    get isCustom() { return this.period === 'CUSTOM'; }
    get statusDisabled() { return this.period === 'OVERDUE'; }
    get hasRows() { return this.rows.length > 0; }
    get countText() { return COUNT.replace('{0}', this.rows.length); }
    get overdueText() { return OVERDUE_COUNT.replace('{0}', this.overdueCount); }
    get hasOverdue() { return this.overdueCount > 0; }

    get columns() {
        const cols = [
            { type: 'button', initialWidth: 140, typeAttributes: { label: CALL, name: 'call', iconName: 'utility:call',
              variant: 'brand', disabled: { fieldName: 'noLead' } } },
            { label: COL_FOLLOW_UP, fieldName: 'url', type: 'url', initialWidth: 110,
              typeAttributes: { label: { fieldName: 'name' }, target: '_self' }, cellAttributes: { class: { fieldName: 'rowClass' } } },
            { label: COL_LEAD_ID, fieldName: 'leadUrl', type: 'url', initialWidth: 100, typeAttributes: { label: { fieldName: 'leadNumber' }, target: '_self' } },
            { label: COL_LEAD, fieldName: 'leadUrl', type: 'url', typeAttributes: { label: { fieldName: 'leadName' }, target: '_self' } },
            { label: COL_PHONE, fieldName: 'phone', type: 'phone' },
            { label: COL_SUBJECT, fieldName: 'subjectText', wrapText: true },
            { label: COL_TYPE, fieldName: 'type', initialWidth: 100 },
            { label: COL_SCHEDULED, fieldName: 'scheduled', type: 'date', typeAttributes: DATE_TIME,
              cellAttributes: { class: { fieldName: 'rowClass' } } },
            { label: COL_STATUS, fieldName: 'status', initialWidth: 110 },
            { label: COL_RESPONSE, fieldName: 'response' }
        ];
        if (this.showOwner) cols.push({ label: COL_OWNER, fieldName: 'owner' });
        return cols;
    }

    connectedCallback() { this.load(); }

    handlePeriod(e) {
        this.period = e.detail.value;
        if (!this.isCustom || (this.fromDate && this.toDate)) this.load();
    }
    handleStatus(e) { this.status = e.detail.value; this.load(); }
    handleFrom(e) { this.fromDate = e.detail.value; if (this.fromDate && this.toDate) this.load(); }
    handleTo(e) { this.toDate = e.detail.value; if (this.fromDate && this.toDate) this.load(); }
    handleOverdue() { this.period = 'OVERDUE'; this.load(); }
    /** Call button: the Lead's Call Customer popup, then the list and reports refresh. */
    async handleRowAction(e) {
        const row = e.detail.row;
        if (e.detail.action.name !== 'call' || !row.leadId) return;
        const result = await LeadCallModal.open({ size: 'large', description: 'Call Customer', leadId: row.leadId });
        if (result && result.saved) this.handleRefresh();
    }

    handleRefresh() {
        this.load();
        const reports = this.template.querySelector('c-follow-up-reports');
        if (reports) reports.refresh();
    }

    async load() {
        this.loading = true;
        try {
            const res = await getFollowUps({
                period: this.period, status: this.status,
                fromDate: this.isCustom ? this.fromDate : null, toDate: this.isCustom ? this.toDate : null
            });
            this.showOwner = res.showOwner;
            this.overdueCount = res.overdueCount || 0;
            this.rows = (res.rows || []).map((r) => ({
                ...r,
                url: '/' + r.id,
                leadUrl: r.leadId ? '/' + r.leadId : null,
                noLead: !r.leadId,
                subjectText: (r.escalated ? ESCALATED + ' ' : '') + (r.subject || ''),
                rowClass: r.overdue ? 'slds-text-color_error' : ''
            }));
            this.error = undefined;
        } catch (e) {
            this.error = (e && e.body && e.body.message) || 'Error';
            this.rows = [];
        } finally {
            this.loading = false;
        }
    }
}