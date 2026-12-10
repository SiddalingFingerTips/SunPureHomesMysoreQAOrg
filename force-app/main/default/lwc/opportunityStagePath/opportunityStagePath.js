import { LightningElement, api, wire } from 'lwc';
import { getRecord, getFieldValue, updateRecord, notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getPath from '@salesforce/apex/OpportunityStagePathService.getPath';
import STAGE_FIELD from '@salesforce/schema/Opportunity.StageName';
// Users with this permission (Sales Managers) see the path but cannot change the stage by hand
import PATH_READ_ONLY from '@salesforce/customPermission/Opportunity_Stage_Path_Read_Only';
import MARK_COMPLETE from '@salesforce/label/c.Opp_Path_Mark_Complete';
import MARK_CURRENT from '@salesforce/label/c.Opp_Path_Mark_Current';
import UPDATED from '@salesforce/label/c.Opp_Path_Updated';
import LOST_TITLE from '@salesforce/label/c.Opp_Path_Lost_Title';
import SAVE from '@salesforce/label/c.Opp_Path_Save';
import CANCEL from '@salesforce/label/c.Opp_Path_Cancel';
import ERROR from '@salesforce/label/c.Opp_Path_Error';
import getTimeline from '@salesforce/apex/OpportunityStagePathService.getTimeline';
import TIP_ENTERED from '@salesforce/label/c.Lead_Timeline_Entered';
import TIP_BY from '@salesforce/label/c.Lead_Timeline_By';
import TIP_SPENT from '@salesforce/label/c.Lead_Timeline_Spent';
import TIP_SO_FAR from '@salesforce/label/c.Lead_Timeline_So_Far';
import TIP_VISITS from '@salesforce/label/c.Lead_Timeline_Visits';
import TIP_SKIPPED from '@salesforce/label/c.Lead_Timeline_Skipped';
import TIP_NOT_YET from '@salesforce/label/c.Lead_Timeline_Not_Yet';

/**
 * Opportunity stage path: open stages in Setup order, then Closed Won and Closed Lost
 * as their own steps (the standard path folds them into one "Closed" step).
 * Closing as Lost asks for the Lost/Unqualified Reason and remarks first.
 */
export default class OpportunityStagePath extends LightningElement {
    @api recordId;
    stages = [];
    currentStage;
    selected;
    isSaving = false;
    showLostForm = false;
    stageInfo = {};
    timelineStage;
    labels = { lostTitle: LOST_TITLE, save: SAVE, cancel: CANCEL };

    @wire(getRecord, { recordId: '$recordId', fields: [STAGE_FIELD] })
    wiredRecord({ data }) {
        if (!data) return;
        this.currentStage = getFieldValue(data, STAGE_FIELD);
        this.selected = this.currentStage;
        this.showLostForm = false;
        // first load or the stage changed: reload the stage history for the hover text
        if (this.timelineStage !== this.currentStage) {
            this.timelineStage = this.currentStage;
            this.loadStageInfo();
        }
    }

    async loadStageInfo() {
        try {
            // steps for this Opportunity (revisit steps only once it has a revisit)
            this.stages = await getPath({ opportunityId: this.recordId });
        } catch (e) {
            this.toast('error', this.message(e));
        }
        try {
            const timeline = await getTimeline({ opportunityId: this.recordId });
            const info = {};
            (timeline.stages || []).forEach((s) => { info[s.value] = s; });
            this.stageInfo = info;
        } catch (e) {
            this.stageInfo = {};   // hover falls back to the stage name
        }
    }

    /** Hover text: entered on / by / time in stage (or skipped / not reached). */
    tooltip(step, isCurrent) {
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

    get hasSteps() {
        return this.stages.length > 0;
    }

    get currentIndex() {
        return this.stages.findIndex((s) => s.value === this.currentStage);
    }

    get steps() {
        const ci = this.currentIndex;
        const current = this.stages[ci];
        return this.stages.map((s, i) => {
            let cls = 'slds-path__item ';
            const info = this.stageInfo[s.value];
            const visited = !!(info && info.visits > 0);
            if (i === ci) {
                cls += 'slds-is-current' + (current.closed ? (current.won ? ' opp-won' : ' opp-lost') : '');
            } else if (current && !current.closed && i < ci) {
                cls += 'slds-is-complete';                        // open: every stage before the current one
            } else if (current && current.closed && !s.closed && (current.won || visited)) {
                cls += 'slds-is-complete';                        // closed: the stages it went through
            } else {
                cls += 'slds-is-incomplete';
            }
            if (s.value === this.selected) cls += ' slds-is-active';
            return {
                value: s.value,
                label: s.label,
                itemClass: cls,
                tooltip: this.tooltip(s, i === ci),
                ariaSelected: s.value === this.selected ? 'true' : 'false'
            };
        });
    }

    /** Next open stage after the current one (none at the last open stage or when closed). */
    get nextOpenStage() {
        if (this.currentIndex < 0) return undefined;
        const next = this.stages[this.currentIndex + 1];
        return next && !next.closed ? next : undefined;
    }

    get selectedStep() {
        return this.stages.find((s) => s.value === this.selected);
    }

    get showButton() {
        if (PATH_READ_ONLY || this.showLostForm) return false;
        return this.selected !== this.currentStage || !!this.nextOpenStage;
    }

    get buttonLabel() {
        return this.selected === this.currentStage ? MARK_COMPLETE : MARK_CURRENT;
    }

    handleSelect(event) {
        if (PATH_READ_ONLY) return;
        this.selected = event.currentTarget.dataset.value;
        this.showLostForm = false;
    }

    handleButton() {
        const target = this.selected === this.currentStage ? this.nextOpenStage : this.selectedStep;
        if (!target) return;
        if (target.closed && !target.won) {
            this.selected = target.value;
            this.showLostForm = true;
            return;
        }
        this.save(target);
    }

    async save(target) {
        this.isSaving = true;
        try {
            await updateRecord({ fields: { Id: this.recordId, [STAGE_FIELD.fieldApiName]: target.value } });
            this.toast('success', UPDATED.replace('{0}', target.label));
            notifyRecordUpdateAvailable([{ recordId: this.recordId }]);
        } catch (e) {
            this.toast('error', this.message(e));
            this.selected = this.currentStage;
        } finally {
            this.isSaving = false;
        }
    }

    handleLostSubmit(event) {
        event.preventDefault();
        const fields = { ...event.detail.fields, [STAGE_FIELD.fieldApiName]: this.selectedStep.value };
        this.isSaving = true;
        this.template.querySelector('lightning-record-edit-form').submit(fields);
    }

    handleLostSuccess() {
        const label = this.selectedStep ? this.selectedStep.label : '';
        this.isSaving = false;
        this.showLostForm = false;
        this.toast('success', UPDATED.replace('{0}', label));
        notifyRecordUpdateAvailable([{ recordId: this.recordId }]);
    }

    handleLostError() {
        this.isSaving = false;
    }

    handleLostCancel() {
        this.showLostForm = false;
        this.selected = this.currentStage;
    }

    message(e) {
        const b = e && e.body;
        if (b) {
            if (b.output && b.output.errors && b.output.errors.length) {
                return b.output.errors.map((x) => x.message).join(' ');
            }
            if (b.output && b.output.fieldErrors) {
                const f = Object.values(b.output.fieldErrors).flat().map((x) => x.message);
                if (f.length) return f.join(' ');
            }
            if (b.message) return b.message;
        }
        return ERROR;
    }

    toast(variant, message) {
        this.dispatchEvent(new ShowToastEvent({ variant, message }));
    }
}