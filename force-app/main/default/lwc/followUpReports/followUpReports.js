import { LightningElement, api } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import getData from '@salesforce/apex/FollowUpReportService.getData';
import TITLE from '@salesforce/label/c.FUR_Title';
import NOW from '@salesforce/label/c.PSR_Now';
import OPEN_REPORT from '@salesforce/label/c.LIR_Open_Report';
import NO_DATA from '@salesforce/label/c.LIR_No_Data';
import BLANK from '@salesforce/label/c.LIR_Blank';
import FUR_dailyCalls from '@salesforce/label/c.FUR_dailyCalls';
import FUR_productivity from '@salesforce/label/c.FUR_productivity';
import FUR_qualified from '@salesforce/label/c.FUR_qualified';
import FUR_interested from '@salesforce/label/c.FUR_interested';
import FUR_pending from '@salesforce/label/c.FUR_pending';
import FUR_overdue from '@salesforce/label/c.FUR_overdue';
import FUR_withoutActivity from '@salesforce/label/c.FUR_withoutActivity';
import FUR_ageing from '@salesforce/label/c.FUR_ageing';
import FUR_lost from '@salesforce/label/c.FUR_lost';

const TITLES = { dailyCalls: FUR_dailyCalls, productivity: FUR_productivity, qualified: FUR_qualified, interested: FUR_interested, pending: FUR_pending, overdue: FUR_overdue, withoutActivity: FUR_withoutActivity, ageing: FUR_ageing, lost: FUR_lost };

/** BRD 5.7 tele-calling reports for the logged-in user (FollowUpReportService), below the follow-up list. */
export default class FollowUpReports extends NavigationMixin(LightningElement) {
    labels = { title: TITLE, open: OPEN_REPORT, noData: NO_DATA };
    _period = 'TODAY';
    _from;
    _to;
    sections = [];
    loading = false;
    error;
    connected = false;

    @api get period() { return this._period; }
    set period(v) { this._period = v; this.reload(); }
    @api get fromDate() { return this._from; }
    set fromDate(v) { this._from = v; this.reload(); }
    @api get toDate() { return this._to; }
    set toDate(v) { this._to = v; this.reload(); }

    connectedCallback() { this.connected = true; this.load(); }

    reload() {
        if (!this.connected) return;
        if (this._period === 'CUSTOM' && !(this._from && this._to)) return;
        this.load();
    }

    @api refresh() { this.load(); }

    async load() {
        this.loading = true;
        const p = this._period === 'OVERDUE' ? 'THIS_WEEK' : this._period;
        try {
            const res = await getData({ periodIn: p, fromDate: p === 'CUSTOM' ? this._from : null, toDate: p === 'CUSTOM' ? this._to : null });
            this.sections = (res.sections || []).map((s) => {
                const rows = s.rows || [];
                const max = Math.max(1, ...rows.map((r) => r.count));
                return {
                    ...s,
                    title: TITLES[s.key] || s.key,
                    isDaily: s.kind === 'daily',
                    nowTag: s.snapshot ? NOW : null,
                    hasRows: rows.length > 0,
                    rows: rows.map((r, i) => ({
                        ...r, key: s.key + i, label: r.label || BLANK,
                        style: 'width:' + Math.max(4, Math.round((r.count / max) * 100)) + '%',
                        colStyle: 'height:' + Math.max(4, Math.round((r.count / max) * 100)) + '%'
                    }))
                };
            });
            this.error = undefined;
        } catch (e) {
            this.error = (e && e.body && e.body.message) || 'Error';
        } finally {
            this.loading = false;
        }
    }

    openReport(e) {
        const id = e.currentTarget.dataset.id;
        if (id) this[NavigationMixin.Navigate]({ type: 'standard__recordPage', attributes: { recordId: id, objectApiName: 'Report', actionName: 'view' } });
    }
}