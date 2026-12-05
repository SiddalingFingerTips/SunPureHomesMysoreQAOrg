import { LightningElement, api, wire } from 'lwc';
import { getRecord, getFieldValue } from 'lightning/uiRecordApi';
import STATUS_FIELD from '@salesforce/schema/Site_Visit__c.Status__c';
import getTimeline from '@salesforce/apex/SiteVisitTimelineService.getTimeline';
import TIP_ENTERED from '@salesforce/label/c.Lead_Timeline_Entered';
import TIP_BY from '@salesforce/label/c.Lead_Timeline_By';
import TIP_SPENT from '@salesforce/label/c.Lead_Timeline_Spent';
import TIP_SO_FAR from '@salesforce/label/c.Lead_Timeline_So_Far';
import TIP_VISITS from '@salesforce/label/c.Lead_Timeline_Visits';
import TIP_NOT_YET from '@salesforce/label/c.Lead_Timeline_Not_Yet';
import NOT_USED from '@salesforce/label/c.SV_Path_Not_Used';

/**
 * Site Visit status path (read-only): completed steps show their name, steps the
 * visit never went through are greyed "Not used", and hovering a step shows when /
 * by whom / how long, plus the visit details of that step (SiteVisitTimelineService).
 * Status is changed with the page actions (Re-schedule, Mark Completed, Cancel).
 */
export default class SiteVisitStatusPath extends LightningElement {
    @api recordId;
    timeline;
    errorMessage;
    loadedFor;

    @wire(getRecord, { recordId: '$recordId', fields: [STATUS_FIELD] })
    wiredRecord({ data }) {
        if (!data) return;
        const status = getFieldValue(data, STATUS_FIELD);
        // first load, or the status was changed by a page action -> reload the history
        if (this.loadedFor !== status) {
            this.loadedFor = status;
            this.load();
        }
    }

    async load() {
        try {
            this.timeline = await getTimeline({ visitId: this.recordId });
            this.errorMessage = undefined;
        } catch (e) {
            this.errorMessage = (e && e.body && e.body.message) || 'Could not load the visit status history.';
        }
    }

    get hasSteps() {
        return this.timeline && this.timeline.stages && this.timeline.stages.length > 0;
    }

    get steps() {
        const notes = (this.timeline && this.timeline.notes) || {};
        const stages = (this.timeline && this.timeline.stages) || [];
        const currentIndex = stages.findIndex((s) => s.state === 'current');
        return stages.map((s, i) => {
            let cls = 'slds-path__item ';
            let title = s.label;
            if (s.state === 'current') cls += 'slds-is-current slds-is-active';
            else if (s.state === 'done') cls += 'slds-is-complete';
            else if (s.state === 'skipped' || (currentIndex >= 0 && i < currentIndex)) {
                cls += 'slds-is-incomplete sv-not-used';
                title = s.label + ' - ' + NOT_USED;
            } else cls += 'slds-is-incomplete';
            return {
                value: s.value,
                label: s.label,
                title,
                itemClass: cls,
                ariaSelected: s.state === 'current' ? 'true' : 'false',
                tooltip: this.tooltip(s, notes[s.value])
            };
        });
    }

    /** Hover text: step, entered on / by / time in it, then the visit details of that step. */
    tooltip(s, extra) {
        const lines = [s.label];
        if (s.firstEntered) {
            lines.push(this.fill(TIP_ENTERED, [this.fmtDate(s.firstEntered)]));
            if (s.enteredBy) lines.push(this.fill(TIP_BY, [s.enteredBy]));
            let time = this.fill(s.state === 'current' ? TIP_SO_FAR : TIP_SPENT, [this.fmtDuration(s.minutesSpent)]);
            if (s.visits > 1) time += ' (' + this.fill(TIP_VISITS, [s.visits]) + ')';
            lines.push(time);
        } else {
            lines.push(s.state === 'upcoming' ? TIP_NOT_YET : NOT_USED);
        }
        (extra || []).forEach((l) => lines.push(l));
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
}