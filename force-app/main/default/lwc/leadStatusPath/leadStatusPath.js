import { LightningElement, api, wire } from 'lwc';
import { getRecord, updateRecord, notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import { getObjectInfo, getPicklistValues } from 'lightning/uiObjectInfoApi';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { NavigationMixin } from 'lightning/navigation';
import { refreshApex } from '@salesforce/apex';
import getQualificationInfo from '@salesforce/apex/LeadOpportunityService.getQualificationInfo';
import getTimeline from '@salesforce/apex/LeadStageTimelineService.getTimeline';
import TIP_ENTERED from '@salesforce/label/c.Lead_Timeline_Entered';
import TIP_BY from '@salesforce/label/c.Lead_Timeline_By';
import TIP_SPENT from '@salesforce/label/c.Lead_Timeline_Spent';
import TIP_SO_FAR from '@salesforce/label/c.Lead_Timeline_So_Far';
import TIP_VISITS from '@salesforce/label/c.Lead_Timeline_Visits';
import TIP_SKIPPED from '@salesforce/label/c.Lead_Timeline_Skipped';
import TIP_NOT_YET from '@salesforce/label/c.Lead_Timeline_Not_Yet';
import getDefaults from '@salesforce/apex/LeadOpportunityService.getDefaults';
import createOpportunity from '@salesforce/apex/LeadOpportunityService.createOpportunity';
import LeadLostReasonModal from 'c/leadLostReasonModal';
import OPPORTUNITY_OBJECT from '@salesforce/schema/Opportunity';
import LEAD_OBJECT from '@salesforce/schema/Lead';
import STATUS_FIELD from '@salesforce/schema/Lead.Status';
import IS_CONVERTED_FIELD from '@salesforce/schema/Lead.IsConverted';
// Users with this permission (Sales Coordinators) see the path but cannot change the status by hand
import PATH_READ_ONLY from '@salesforce/customPermission/Lead_Status_Path_Read_Only';

const MARK_COMPLETE = 'Mark Status as Complete';
const MARK_CURRENT = 'Mark as Current Status';

/**
 * Lead Status path that looks like the standard path (SLDS Path markup) but
 * is built only from the Status picklist:
 *  - active values, in Setup order, for the record's record type
 *    (getPicklistValues) - nothing is hard-coded;
 *  - the value flagged "Converted" in Setup (Qualified) is a normal step; moving
 *    to it qualifies the Lead directly (no window): the Opportunity created at
 *    the site visit is used (or one is created from the Lead's values) in one
 *    transaction (LeadOpportunityService.createOpportunity);
 *  - once the Lead has an Opportunity the path is read-only and links to it;
 *  - a record still holding a deactivated value shows it as an extra step.
 * Other saves use Lightning Data Service (updateRecord), so field security,
 * sharing, validation rules, triggers and flows apply as for any edit.
 */
export default class LeadStatusPath extends NavigationMixin(LightningElement) {
    @api recordId;

    record;
    picklistValues;
    defaultRecordTypeId;
    // Record type used for the picklist values (record's own, else default)
    recordTypeId;
    canEditStatus = false;
    selectedValue;
    isSaving = false;
    errorMessage;
    // Opportunity already created from this Lead (LeadOpportunityService)
    opportunityId;
    opportunityName;
    opportunityUrl;
    wiredQualification;
    // NONE / OPEN / LOST / WON (LeadOpportunityService)
    opportunityState;
    // Statuses that need the Lost/Unqualified Reason (Custom Label Lead_Inactive_Statuses)
    reasonStatuses = [];
    qualificationLoaded = false;
    // Stage history for the hover tooltips (LeadStageTimelineService): value -> stage info
    stageInfo = {};
    timelineStatus;

    // ---------------- Data ----------------

    @wire(getObjectInfo, { objectApiName: LEAD_OBJECT })
    wiredObjectInfo({ data, error }) {
        if (data) {
            const status = data.fields && data.fields.Status;
            this.canEditStatus = Boolean(status && status.updateable);
            this.defaultRecordTypeId = data.defaultRecordTypeId;
            if (!this.recordTypeId) this.recordTypeId = data.defaultRecordTypeId;
        } else if (error) {
            this.errorMessage = this.reduceError(error);
        }
    }

    @wire(getRecord, { recordId: '$recordId', fields: [STATUS_FIELD, IS_CONVERTED_FIELD] })
    wiredRecord({ data, error }) {
        if (data) {
            this.record = data;
            this.errorMessage = undefined;
            this.recordTypeId = data.recordTypeId || this.defaultRecordTypeId;
            // A save from elsewhere (Edit, inline edit, flow) refreshes the path
            if (this.selectedValue === this.currentValue) this.selectedValue = undefined;
            // Status changed (or first load): reload the stage history for the tooltips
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

    @wire(getQualificationInfo, { leadId: '$recordId' })
    wiredQualificationInfo(result) {
        this.wiredQualification = result;
        const { data, error } = result;
        if (data || error) this.qualificationLoaded = true;
        if (data) {
            this.opportunityState = data.opportunityState;
            this.reasonStatuses = (data.reasonStatuses || []).map((s) => String(s).toLowerCase());
            this.setOpportunity(data.existingOpportunityId, data.existingOpportunityName);
        } else if (error) {
            this.errorMessage = this.reduceError(error);
        }
    }

    // ---------------- State ----------------

    get isLoading() {
        return !this.errorMessage && (!this.record || !this.picklistValues || !this.qualificationLoaded);
    }

    get currentValue() {
        const field = this.record && this.record.fields && this.record.fields.Status;
        return field ? field.value : null;
    }

    get isConvertedLead() {
        const field = this.record && this.record.fields && this.record.fields.IsConverted;
        return Boolean(field && field.value);
    }

    get readOnly() {
        return PATH_READ_ONLY || !this.canEditStatus || this.isConvertedLead || this.showOpportunityLink;
    }

    /** Current status is the qualified (Converted-flagged) one. */
    get currentIsQualified() {
        const step = this.stepValues.find((v) => v.value === this.currentValue);
        return Boolean(step && step.isQualify);
    }

    /**
     * Qualified Lead with an open / booked Opportunity: path read-only, link shown.
     * An Opportunity created at the site visit leaves the path editable until qualified.
     */
    get showOpportunityLink() {
        return this.hasOpportunity && this.currentIsQualified;
    }

    /** Open or booked Opportunity: the Lead follows it, the path is read-only. */
    get hasOpportunity() {
        return Boolean(this.opportunityId) && this.opportunityState !== 'LOST';
    }

    get opportunityLabel() {
        return this.opportunityName || 'View Opportunity';
    }

    get pathClass() {
        return this.readOnly ? 'slds-path read-only' : 'slds-path';
    }

    /** Active values in Setup order (+ an inactive current value). */
    get stepValues() {
        const values = (this.picklistValues || []).map((v) => ({
            value: v.value,
            label: v.label,
            // Value flagged "Converted" in Setup: reached only through the Qualified window
            isQualify: Boolean(v.attributes && v.attributes.converted === true)
        }));
        const current = this.currentValue;
        if (current && !values.some((v) => v.value === current)) {
            // Deactivated / deleted value still on the record: keep it visible
            values.unshift({ value: current, label: current + ' (inactive)', isQualify: false });
        }
        return values;
    }

    get hasSteps() {
        return this.stepValues.length > 0;
    }

    get currentIndex() {
        return this.stepValues.findIndex((v) => v.value === this.currentValue);
    }

    get steps() {
        const currentIndex = this.currentIndex;
        const selected = this.selectedValue;
        return this.stepValues.map((v, index) => {
            let state;
            if (index === currentIndex) state = 'slds-is-current';
            else if (currentIndex >= 0 && index < currentIndex) state = 'slds-is-complete';
            else state = 'slds-is-incomplete';

            const isActive = selected ? v.value === selected : index === currentIndex;
            return {
                value: v.value,
                label: v.label,
                tooltip: this.stageTooltip(v, index === currentIndex),
                itemClass: 'slds-path__item ' + state + (isActive ? ' slds-is-active' : ''),
                ariaSelected: isActive ? 'true' : 'false',
                tabIndex: isActive ? '0' : '-1'
            };
        });
    }

    /** Value the button would save. */
    get targetValue() {
        if (this.selectedValue && this.selectedValue !== this.currentValue) {
            return this.selectedValue;
        }
        const values = this.stepValues;
        const next = values[this.currentIndex + 1];
        return next ? next.value : null;
    }

    get isMarkComplete() {
        return !this.selectedValue || this.selectedValue === this.currentValue;
    }

    get buttonLabel() {
        return this.isMarkComplete ? MARK_COMPLETE : MARK_CURRENT;
    }

    get showButton() {
        return !this.readOnly && Boolean(this.targetValue);
    }

    // ---------------- Events ----------------

    handleStepClick(event) {
        event.preventDefault();
        if (this.readOnly || this.isSaving) return;
        const value = event.currentTarget.dataset.value;
        this.selectedValue = value === this.currentValue ? undefined : value;
    }

    handleButtonClick() {
        const value = this.targetValue;
        if (!value || value === this.currentValue || this.isSaving || this.readOnly) return;
        const step = this.stepValues.find((v) => v.value === value);
        if (step && step.isQualify) {
            this.qualify();
        } else if (this.reasonStatuses.includes(String(value).toLowerCase())) {
            this.openReasonWindow(value, step ? step.label : value);
        } else {
            this.saveStatus(value);
        }
    }

    handleOpportunityClick(event) {
        event.preventDefault();
        this[NavigationMixin.Navigate](this.opportunityPageRef(this.opportunityId));
    }

    /**
     * Qualified: no window. The Opportunity values pre-filled from the Lead (same as
     * the former window) are saved as they are; the site visit's Opportunity is used
     * when there is one, a lost one is re-opened, else a new one is created.
     */
    async qualify() {
        this.isSaving = true;
        let opportunityId;
        let reopened = false;
        try {
            const defaults = await getDefaults({ leadId: this.recordId });
            reopened = Boolean(defaults.reopen);
            const fields = {};
            (defaults.fields || []).forEach((f) => {
                if (f.value !== undefined && f.value !== null && f.value !== '') fields[f.name] = f.value;
            });
            opportunityId = await createOpportunity({ leadId: this.recordId, fieldsJson: JSON.stringify(fields) });
        } catch (error) {
            this.toast('Lead not qualified', this.reduceError(error), 'error');
            return;
        } finally {
            this.isSaving = false;
        }

        this.selectedValue = undefined;
        this.opportunityState = 'OPEN';
        await this.setOpportunity(opportunityId, null);
        this.toast(
            'Success',
            reopened ? 'Lead qualified and Opportunity re-opened.' : 'Lead qualified.',
            'success'
        );
        // Status and related lists on the page, and the Opportunity name for the link
        await Promise.all([
            notifyRecordUpdateAvailable([{ recordId: this.recordId }]),
            this.wiredQualification ? refreshApex(this.wiredQualification) : Promise.resolve()
        ]);
    }

    /** Lost / Unqualified: the reason (required) and remarks are saved with the Status. */
    async openReasonWindow(value, label) {
        const result = await LeadLostReasonModal.open({
            size: 'small',
            description: 'Reason for the Lead status',
            recordId: this.recordId,
            status: value,
            statusLabel: label
        });
        if (!result || !result.saved) return;
        this.selectedValue = undefined;
        this.toast('Success', 'Status changed successfully.', 'success');
    }

    async saveStatus(value) {
        this.isSaving = true;
        try {
            await updateRecord({ fields: { Id: this.recordId, Status: value } });
            this.selectedValue = undefined;
            this.toast('Success', 'Status changed successfully.', 'success');
        } catch (error) {
            this.toast('Status not changed', this.reduceError(error), 'error');
        } finally {
            this.isSaving = false;
        }
    }

    // ---------------- Stage tooltips ----------------

    async loadStageInfo() {
        if (!this.recordId) return;
        try {
            const timeline = await getTimeline({ leadId: this.recordId });
            const info = {};
            (timeline.stages || []).forEach((s) => { info[s.value] = s; });
            this.stageInfo = info;
        } catch (e) {
            this.stageInfo = {};   // tooltips fall back to the stage name
        }
    }

    /** Hover text: entered on / by / time in stage (or skipped / not reached). */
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

    // ---------------- Helpers ----------------

    opportunityPageRef(opportunityId) {
        return {
            type: 'standard__recordPage',
            attributes: { recordId: opportunityId, objectApiName: OPPORTUNITY_OBJECT.objectApiName, actionName: 'view' }
        };
    }

    async setOpportunity(opportunityId, opportunityName) {
        this.opportunityId = opportunityId || undefined;
        if (opportunityName) this.opportunityName = opportunityName;
        if (!opportunityId) {
            this.opportunityUrl = undefined;
            return;
        }
        try {
            this.opportunityUrl = await this[NavigationMixin.GenerateUrl](this.opportunityPageRef(opportunityId));
        } catch (e) {
            this.opportunityUrl = undefined;
        }
    }

    toast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    /** Readable message from an LDS / UI API error (validation rule, access, ...). */
    reduceError(error) {
        const body = error && error.body;
        if (!body) return (error && error.message) || 'Unknown error';
        const output = body.output;
        if (output) {
            const messages = [];
            (output.errors || []).forEach((e) => messages.push(e.message));
            Object.values(output.fieldErrors || {}).forEach((list) =>
                list.forEach((e) => messages.push(e.message))
            );
            if (messages.length) return messages.join(' ');
        }
        if (Array.isArray(body)) return body.map((e) => e.message).join(' ');
        return body.message || 'Unknown error';
    }
}