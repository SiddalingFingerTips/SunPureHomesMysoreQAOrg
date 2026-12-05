import { LightningElement, api, wire } from 'lwc';
import { getRecord } from 'lightning/uiRecordApi';
import { getObjectInfo, getPicklistValues } from 'lightning/uiObjectInfoApi';
import UNIT_OBJECT from '@salesforce/schema/Unit__c';
import STATUS_FIELD from '@salesforce/schema/Unit__c.Booking_Status__c';
import getTimeline from '@salesforce/apex/UnitStageTimelineService.getTimeline';
import TIP_ENTERED from '@salesforce/label/c.Lead_Timeline_Entered';
import TIP_BY from '@salesforce/label/c.Lead_Timeline_By';
import TIP_SPENT from '@salesforce/label/c.Lead_Timeline_Spent';
import TIP_SO_FAR from '@salesforce/label/c.Lead_Timeline_So_Far';
import TIP_VISITS from '@salesforce/label/c.Lead_Timeline_Visits';
import TIP_SKIPPED from '@salesforce/label/c.Lead_Timeline_Skipped';
import TIP_NOT_YET from '@salesforce/label/c.Lead_Timeline_Not_Yet';

/**
 * Booking Status path on the Unit page, same look as the Lead / Opportunity paths (SLDS Path markup).
 * Steps = active Booking Status values in Setup order (nothing hard-coded). Read-only: the status is
 * set by the booking process (block, book, agreement ...); admins change it on the field itself.
 */
export default class UnitStatusPath extends LightningElement {
    @api recordId;

    record;
    picklistValues;
    recordTypeId;
    errorMessage;
    // Status history for the hover text (UnitStageTimelineService): value -> stage info
    stageInfo = {};
    timelineStatus;

    @wire(getObjectInfo, { objectApiName: UNIT_OBJECT })
    wiredObjectInfo({ data, error }) {
        if (data) {
            if (!this.recordTypeId) this.recordTypeId = data.defaultRecordTypeId;
        } else if (error) {
            this.errorMessage = this.reduceError(error);
        }
    }

    @wire(getRecord, { recordId: '$recordId', fields: [STATUS_FIELD] })
    wiredRecord({ data, error }) {
        if (data) {
            this.record = data;
            if (data.recordTypeId) this.recordTypeId = data.recordTypeId;
            if (this.timelineStatus !== this.currentValue) {
                this.timelineStatus = this.currentValue;
                this.loadStageInfo();
            }
        } else if (error) {
            this.errorMessage = this.reduceError(error);
        }
    }

    @wire(getPicklistValues, { recordTypeId: '$recordTypeId', fieldApiName: STATUS_FIELD })
    wiredPicklist({ data, error }) {
        if (data) {
            this.picklistValues = data.values || [];
        } else if (error) {
            this.errorMessage = this.reduceError(error);
        }
    }

    get currentValue() {
        const f = this.record && this.record.fields && this.record.fields.Booking_Status__c;
        return f ? f.value : null;
    }

    get stepValues() {
        const values = (this.picklistValues || []).map((v) => ({ value: v.value, label: v.label }));
        const current = this.currentValue;
        if (current && !values.some((v) => v.value === current)) {
            values.unshift({ value: current, label: current + ' (inactive)' });
        }
        return values;
    }

    get hasSteps() {
        return Boolean(this.record) && this.stepValues.length > 0;
    }

    get steps() {
        const currentIndex = this.stepValues.findIndex((v) => v.value === this.currentValue);
        return this.stepValues.map((v, index) => {
            let state = 'slds-is-incomplete';
            if (index === currentIndex) state = 'slds-is-current slds-is-active';
            else if (currentIndex >= 0 && index < currentIndex) state = 'slds-is-complete';
            return {
                value: v.value,
                label: v.label,
                tooltip: this.stageTooltip(v, index === currentIndex),
                itemClass: 'slds-path__item ' + state,
                ariaSelected: index === currentIndex ? 'true' : 'false',
                tabIndex: index === currentIndex ? '0' : '-1'
            };
        });
    }

    async loadStageInfo() {
        if (!this.recordId) return;
        try {
            const timeline = await getTimeline({ unitId: this.recordId });
            const info = {};
            (timeline.stages || []).forEach((s) => { info[s.value] = s; });
            this.stageInfo = info;
        } catch (e) {
            this.stageInfo = {};   // hover falls back to the status name
        }
    }

    /** Hover text: entered on / by / time in status (or skipped / not reached) - same as the Lead path. */
    stageTooltip(step, isCurrent) {
        const s = this.stageInfo[step.value];
        if (!s) return step.label;
        const lines = [step.label];
        if (s.firstEntered) {
            lines.push(this.fill(TIP_ENTERED, [this.fmtDate(s.firstEntered)]));
            if (s.enteredBy) lines.push(this.fill(TIP_BY, [s.enteredBy]));
            let time = this.fill(isCurrent ? TIP_SO_FAR : TIP_SPENT, [this.fmtDuration(s.minutesSpent)]);
            if (s.visits > 1) time += ' (' + this.fill(TIP_VISITS, [s.visits]) + ')';
            lines.push(time);
        } else {
            lines.push(s.state === 'skipped' ? TIP_SKIPPED : TIP_NOT_YET);
        }
        return lines.join('\n');
    }

    fmtDate(value) {
        return new Intl.DateTimeFormat(undefined, {
            day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit'
        }).format(new Date(value));
    }

    fmtDuration(minutes) {
        const m = Number(minutes || 0);
        const d = Math.floor(m / 1440);
        const h = Math.floor((m % 1440) / 60);
        const min = m % 60;
        if (d > 0) return d + 'd ' + h + 'h';
        if (h > 0) return h + 'h ' + min + 'm';
        return min + 'm';
    }

    fill(label, values) {
        return values.reduce((txt, v, i) => txt.split('{' + i + '}').join(v == null ? '' : v), label);
    }

    reduceError(error) {
        const body = error && error.body;
        if (!body) return (error && error.message) || 'Unknown error';
        if (Array.isArray(body)) return body.map((e) => e.message).join(' ');
        return body.message || 'Unknown error';
    }
}