import { LightningElement, api } from 'lwc';
import { CloseActionScreenEvent } from 'lightning/actions';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import getPhoneFields from '@salesforce/apex/mCubeController.getPhoneFields';
import clickToCallMultiple from '@salesforce/apex/mCubeController.clickToCallMultiple';
import getForm from '@salesforce/apex/LeadCallOutcomeService.getForm';
import getOpportunityForm from '@salesforce/apex/LeadCallOutcomeService.getOpportunityForm';
import saveOpportunityCall from '@salesforce/apex/LeadCallOutcomeService.saveOpportunityCallWithDetails';
import STAGE_WILL from '@salesforce/label/c.Call_Outcome_Stage_Will';
import STAGE_KEPT from '@salesforce/label/c.Call_Outcome_Stage_Kept';
import WILL_LOSE_OPP from '@salesforce/label/c.Call_Outcome_Will_Lose_Opp';
import saveCall from '@salesforce/apex/LeadCallOutcomeService.saveCallWithDetails';
import TITLE from '@salesforce/label/c.Call_Outcome_Title';
import PICK_NUMBER from '@salesforce/label/c.Call_Outcome_Pick_Number';
import CALL from '@salesforce/label/c.Call_Outcome_Call';
import CALLING from '@salesforce/label/c.Call_Outcome_Calling';
import CALL_PLACED from '@salesforce/label/c.Call_Outcome_Call_Placed';
import CALL_FAILED from '@salesforce/label/c.Call_Outcome_Call_Failed';
import NO_NUMBER from '@salesforce/label/c.Call_Outcome_No_Number';
import RESPONSE from '@salesforce/label/c.Call_Outcome_Response';
import DETAIL from '@salesforce/label/c.Call_Outcome_Detail';
import STATUS_WILL from '@salesforce/label/c.Call_Outcome_Status_Will';
import STATUS_KEPT from '@salesforce/label/c.Call_Outcome_Status_Kept';
import REMARKS from '@salesforce/label/c.Call_Outcome_Remarks';
import NEXT_FOLLOW_UP from '@salesforce/label/c.Call_Outcome_Next_Follow_Up';
import QUALIFICATION from '@salesforce/label/c.Call_Outcome_Qualification';
import SAVE from '@salesforce/label/c.Call_Outcome_Save';
import CANCEL from '@salesforce/label/c.Call_Outcome_Cancel';
import CALL_AGAIN from '@salesforce/label/c.Call_Outcome_Call_Again';
import SAVED from '@salesforce/label/c.Call_Outcome_Saved';
import PICK_RESPONSE from '@salesforce/label/c.Call_Outcome_Pick_Response';
import FOLLOW_UP_REQUIRED from '@salesforce/label/c.Call_Outcome_Follow_Up_Required';
import SITE_VISIT_DATE from '@salesforce/label/c.Call_Outcome_Site_Visit_Date';
import CALL_AND_UPDATE from '@salesforce/label/c.Call_Outcome_Call_And_Update';
import UPDATE_ONLY from '@salesforce/label/c.Call_Outcome_Update_Only';
import CHOOSE from '@salesforce/label/c.Call_Outcome_Choose';
import CALL_NOW from '@salesforce/label/c.Call_Outcome_Call_Now';
import FU_SUBJECT from '@salesforce/label/c.Call_Outcome_Follow_Up_Subject_Field';
import LOADING from '@salesforce/label/c.Call_Outcome_Loading';
import DATE_LBL from '@salesforce/label/c.Call_Outcome_Date';
import PROJECT_LBL from '@salesforce/label/c.Call_Outcome_Project';
import TIME_LBL from '@salesforce/label/c.Call_Outcome_Time';
import CALL_HELP from '@salesforce/label/c.Call_Outcome_Call_And_Update_Help';
import UPDATE_HELP from '@salesforce/label/c.Call_Outcome_Update_Only_Help';
import SITE_VISIT_REQUIRED from '@salesforce/label/c.Call_Outcome_Site_Visit_Required';
import SITE_VISIT_EXISTING from '@salesforce/label/c.Call_Outcome_Site_Visit_Existing';
import OPEN_VISIT from '@salesforce/label/c.Call_Outcome_Open_Visit';
import RESCHEDULE_DATE from '@salesforce/label/c.Call_Outcome_Reschedule_Date';
import VISIT_DATE_PASSED from '@salesforce/label/c.Call_Outcome_Visit_Date_Passed';
import POSTPONE_DATE from '@salesforce/label/c.Call_Outcome_Postpone_Date';
import POSTPONE_NEW_DATE from '@salesforce/label/c.Call_Outcome_Postpone_New_Date';
import WILL_CANCEL_FU from '@salesforce/label/c.Call_Outcome_Will_Cancel_Follow_Ups';
import WILL_CANCEL_VISIT from '@salesforce/label/c.Call_Outcome_Will_Cancel_Visit';
import WILL_CLOSE_OPP from '@salesforce/label/c.Call_Outcome_Will_Close_Opp';
import DIRECT_PURCHASE_INFO from '@salesforce/label/c.Call_Outcome_Direct_Purchase_Info';
import PROJECT_REQUIRED from '@salesforce/label/c.Call_Outcome_Project_Required';
import CLOSURE_DATE_FIELD from '@salesforce/schema/Lead.Lead_Closure_Date__c';
import CLOSURE_PAST from '@salesforce/label/c.Call_Outcome_Closure_Past';
import FOLLOW_UP_PAST from '@salesforce/label/c.Call_Outcome_Follow_Up_Past';
import OPEN_FOLLOW_UP from '@salesforce/label/c.Call_Outcome_Open_Follow_Up';
import CUSTOMER_ENQUIRY from '@salesforce/label/c.Call_Outcome_Customer_Enquiry';
import PREFERRED_TIME_FIELD from '@salesforce/schema/Lead.Preferred_time_call__c';
import DESCRIPTION_FIELD from '@salesforce/schema/Lead.Description';

/**
 * Lead "Call Customer" action (BRD 5). One number -> dialled straight away through MCUBE;
 * several -> pick one first. Connected or not, the popup then asks for the call outcome
 * (Customer Response + detail -> Lead Status, remarks, next follow-up, qualification fields)
 * and saves it with LeadCallOutcomeService. Direct Purchase (option that qualifies the Lead) asks
 * for the project instead of a follow-up: the Lead is qualified and its Opportunity created.
 */
export default class LeadCallCustomer extends LightningElement {
    labels = {
        title: TITLE, pickNumber: PICK_NUMBER, call: CALL, calling: CALLING, noNumber: NO_NUMBER, response: RESPONSE,
        detail: DETAIL, remarks: REMARKS, nextFollowUp: NEXT_FOLLOW_UP, qualification: QUALIFICATION, save: SAVE,
        cancel: CANCEL, callAgain: CALL_AGAIN, siteVisitDate: SITE_VISIT_DATE, openVisit: OPEN_VISIT
    };
    _recordId;
    /** Opened from a modal (e.g. Home > Follow Up tab) instead of the Lead quick action. */
    @api inModal = false;
    /** Opened from an Opportunity: Opportunity call options, response and stage saved on it. */
    @api opportunityId;
    loaded = false;
    step = 'loading';          // loading | choose | outcome
    followUpSubject = '';
    fuSubjectLabel = FU_SUBJECT;
    choiceLabels = { callAndUpdate: CALL_AND_UPDATE, updateOnly: UPDATE_ONLY, choose: CHOOSE, callNow: CALL_NOW,
        callHelp: CALL_HELP, updateHelp: UPDATE_HELP, date: DATE_LBL, time: TIME_LBL, project: PROJECT_LBL };
    fuProject;
    /** Follow-up shown in the date / time / subject (the project's open one). */
    prefilledFrom;
    visitProject;
    fuDate;
    fuTime;
    dialing = false;
    numbers = [];
    selectedNumber;
    calledNumber;
    calledAt;
    callOk = false;
    callMessage;
    form;
    response;
    optionKey;
    remarks = '';
    siteVisitAt;
    busy = false;
    /** Error with no field of its own (load / unexpected save errors). */
    error;
    /** Field key (data-field: popup input or Lead field API name) -> message shown under that field. */
    fieldErrors = {};

    connected = false;

    @api
    get recordId() { return this._recordId; }

    /** Customer Enquiry (read-only): preferred time to call and the website message / intent. Lead calls only. */
    enquiryLabel = CUSTOMER_ENQUIRY;
    enquiryFields = { time: PREFERRED_TIME_FIELD.fieldApiName, message: DESCRIPTION_FIELD.fieldApiName };
    get showEnquiry() { return !this.opportunityId && Boolean(this._recordId); }
    set recordId(value) {
        this._recordId = value;
        this.tryInit();
    }

    // Load once the component is connected: by then every attribute set by a parent
    // (record-id AND opportunity-id) is in place, whatever order they were set in.
    connectedCallback() {
        this.connected = true;
        this.tryInit();
    }

    tryInit() {
        if (this.connected && this._recordId && !this.loaded) {
            this.loaded = true;
            this.init();
        }
    }

    async init() {
        try {
            const [nums, form] = await Promise.all([
                getPhoneFields({ recordId: this._recordId }),
                this.opportunityId ? getOpportunityForm({ opportunityId: this.opportunityId }) : getForm({ leadId: this._recordId })
            ]);
            this.form = form;
            this.fuProject = form.defaultProjectId;
            this.visitProject = form.defaultProjectId;
            this.prefillFollowUp();
            this.numbers = (nums || []).map((n) => ({ label: n.label + ' - ' + n.value, value: n.value }));
            if (this.numbers.length > 0) {
                // first ask: call the customer and update, or only update (no call)
                this.selectedNumber = this.numbers[0].value;
                this.step = 'choose';
            } else {
                this.callMessage = NO_NUMBER;
                this.step = 'outcome';
            }
        } catch (e) {
            this.error = this.reduce(e);
            this.step = 'outcome';
        }
    }

    // ---------------------------------------------------------------- call

    get isLoading() { return this.step === 'loading'; }
    get isChoose() { return this.step === 'choose'; }
    get loadingText() { return this.dialing ? this.labels.calling : LOADING; }
    /** Update Only chosen: a number is there but no call was placed yet. */
    get canCallNow() { return this.isOutcome && !this.callMessage && Boolean(this.selectedNumber); }

    handleUpdateOnly() { this.step = 'outcome'; }
    get isOutcome() { return this.step === 'outcome'; }
    get hasManyNumbers() { return this.numbers.length > 1; }

    handleNumber(e) { this.selectedNumber = e.detail.value; }

    async handleCall() { await this.dial(); }

    async dial() {
        this.busy = true;
        this.dialing = true;
        this.step = this.step === 'outcome' ? 'outcome' : 'loading';
        try {
            const res = await clickToCallMultiple({ recordId: this._recordId, numbers: [this.selectedNumber] });
            const r = (res || [])[0] || {};
            this.callOk = r.success === true;
            this.calledNumber = this.selectedNumber;
            this.calledAt = new Date().toISOString();
            this.callMessage = this.callOk
                ? CALL_PLACED.replace('{0}', this.selectedNumber)
                : CALL_FAILED.replace('{0}', this.selectedNumber).replace('{1}', r.message || '');
        } catch (e) {
            this.callOk = false;
            this.calledNumber = this.selectedNumber;
            this.calledAt = new Date().toISOString();
            this.callMessage = CALL_FAILED.replace('{0}', this.selectedNumber).replace('{1}', this.reduce(e));
        } finally {
            this.busy = false;
            this.dialing = false;
            this.step = 'outcome';
        }
    }

    get callBannerClass() {
        return 'banner ' + (this.callOk ? 'ok' : 'warn');
    }

    // ---------------------------------------------------------------- outcome

    get responseOptions() {
        const seen = new Set();
        const out = [];
        ((this.form && this.form.options) || []).forEach((o) => {
            if (!seen.has(o.response)) { seen.add(o.response); out.push({ label: o.responseLabel || o.response, value: o.response }); }
        });
        return out;
    }

    get detailOptions() {
        return ((this.form && this.form.options) || [])
            .filter((o) => o.response === this.response)
            .map((o) => ({ label: o.detail, value: o.key }));
    }

    get selectedOption() {
        return ((this.form && this.form.options) || []).find((o) => o.key === this.optionKey);
    }

    get noResponse() { return !this.response; }

    /** Next follow-up from the separate date and time inputs (local time). */
    get nextFollowUp() {
        if (!this.fuDate || !this.fuTime) return undefined;
        const d = new Date(this.fuDate + 'T' + this.fuTime);
        return isNaN(d.getTime()) ? undefined : d.toISOString();
    }
    get followUpHalf() { return Boolean(this.fuDate) !== Boolean(this.fuTime); }
    get minFollowUpDate() { return new Date().toISOString().slice(0, 10); }

    /** Status preview chip: change (blue), no change (grey), closing (red). */
    get statusChipClass() {
        const o = this.selectedOption;
        if (!o || !this.form) return 'chip';
        if (o.cancelsPlans) return 'chip chip-close';
        return (this.form.forwardStages || []).includes(o.leadStatus) ? 'chip chip-move' : 'chip chip-keep';
    }
    get statusIcon() {
        const o = this.selectedOption;
        if (o && o.cancelsPlans) return 'utility:close';
        return this.statusChipClass.includes('chip-move') ? 'utility:forward' : 'utility:lock';
    }

    get statusText() {
        const o = this.selectedOption;
        if (!o || !o.leadStatus || !this.form) return null;
        // Opportunity: the stage only moves forward, so an earlier stage keeps the current one
        // Lead and Opportunity: only statuses / stages the save really sets (no moving back)
        const willChange = (this.form.forwardStages || []).includes(o.leadStatus);
        return willChange
            ? (this.form.isOpportunity ? STAGE_WILL : STATUS_WILL).replace('{0}', this.form.currentStatus).replace('{1}', o.leadStatus)
            : (this.form.isOpportunity ? STAGE_KEPT : STATUS_KEPT).replace('{0}', this.form.currentStatus);
    }

    get followUpRequired() {
        const o = this.selectedOption;
        return Boolean(o && o.needsFollowUp);
    }

    /** Site visit date for options that schedule a visit, unless the lead already has an open visit. */
    get schedulesVisit() {
        const o = this.selectedOption;
        return Boolean(o && o.schedulesVisit);
    }
    /** Visit date: always for visit options; with an open visit it shows that visit's date (change it to re-schedule). */
    get askSiteVisit() { return this.schedulesVisit; }
    /** Open site visit of the chosen project (one open visit per Lead + Project): its date is moved on save. */
    get openVisit() {
        const list = (this.form && this.form.openVisits) || [];
        return list.find((v) => (v.projectId || null) === (this.visitProject || null));
    }
    get openVisitAt() { return this.openVisit ? this.openVisit.scheduledAt : undefined; }
    get hasOpenVisit() { return Boolean(this.openVisit); }
    /** Postpone option (Visit Condition = Open Visit): a new date is required. */
    get isPostpone() { const o = this.selectedOption; return Boolean(o && o.visitCondition === 'Open Visit'); }
    get siteVisitLabel() {
        if (this.isPostpone) return POSTPONE_DATE;
        return this.hasOpenVisit ? RESCHEDULE_DATE : this.labels.siteVisitDate;
    }
    get openVisitPassed() {
        return this.hasOpenVisit && this.openVisitAt && new Date(this.openVisitAt) < new Date();
    }
    get visitDateRequired() { return !this.hasOpenVisit || this.openVisitPassed || this.isPostpone; }
    sameMinute(a, b) {
        return Boolean(a && b) && Math.abs(new Date(a).getTime() - new Date(b).getTime()) < 60000;
    }
    get openVisitText() {
        if (!this.schedulesVisit || !this.hasOpenVisit) return null;
        const when = this.openVisitAt ? new Intl.DateTimeFormat(undefined, {
            day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' }).format(new Date(this.openVisitAt)) : '';
        return SITE_VISIT_EXISTING.replace('{0}', when);
    }
    /** Direct Purchase: the Lead is qualified and its Opportunity created (project required). */
    get createsOpportunity() {
        const o = this.selectedOption;
        return Boolean(o && o.createsOpportunity);
    }
    get directPurchaseText() {
        const o = this.selectedOption;
        return o && o.createsOpportunity ? DIRECT_PURCHASE_INFO.replace('{0}', o.opportunityStage || '') : null;
    }

    /** Closing response: what will be cancelled. */
    get cancelText() {
        const o = this.selectedOption;
        if (!o || !o.cancelsPlans || !this.form) return null;
        const parts = [];
        if (this.form.openFollowUps > 0) parts.push(WILL_CANCEL_FU.replace('{0}', this.form.openFollowUps));
        if (this.form.openVisitId) parts.push(WILL_CANCEL_VISIT.replace('{0}', this.fmt(this.form.openVisitAt)));
        if (this.form.openOpportunity) {
            // Opportunity mode closes it as Lost (the option's stage); Lead mode leaves it to the Sales Manager
            parts.push((this.form.isOpportunity ? WILL_LOSE_OPP : WILL_CLOSE_OPP).replace('{0}', this.form.openOpportunity));
        }
        return parts.length ? parts.join(' ') : null;
    }
    fmt(v) {
        return v ? new Intl.DateTimeFormat(undefined, { day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' }).format(new Date(v)) : '';
    }
    get openVisitUrl() { return this.openVisit ? '/' + this.openVisit.id : null; }
    get minVisitDate() { return new Date().toISOString(); }

    /**
     * Next follow-up: required when the response needs one (Needs Follow-Up, RnR included); optional
     * for the other open responses; hidden for closing responses and visit responses.
     */
    get showFollowUp() {
        const opts = ((this.form && this.form.options) || []).filter((o) => o.response === this.response);
        const o = this.selectedOption;
        // Direct Purchase: the Lead goes to the Sales Manager, no follow-up for the executive
        if (o) return !o.createsOpportunity && (o.needsFollowUp || (!o.cancelsPlans && !o.schedulesVisit));
        return opts.some((x) => !x.createsOpportunity && (x.needsFollowUp || (!x.cancelsPlans && !x.schedulesVisit)));
    }

    get fields() { return (this.form && this.form.fields) || []; }
    /** Customer Requirement fields with their own error line. */
    get fieldItems() {
        return this.fields.map((f) => {
            const error = this.fieldErrors[f];
            return { name: f, error, cls: error ? 'fld slds-has-error' : 'fld' };
        });
    }
    get hasFields() { return this.fields.length > 0; }

    handleResponse(e) {
        this.clearError('response', 'detail');
        this.response = e.detail.value;
        this.optionKey = undefined;
        if (!this.showFollowUp) { this.fuDate = undefined; this.fuTime = undefined; this.prefilledFrom = undefined; }
        else if (!this.fuDate && !this.fuTime) this.prefillFollowUp();
    }
    handleDetail(e) {
        this.clearError('detail', 'visitAt', 'fuDate', 'fuTime');
        this.optionKey = e.detail.value;
        if (!this.askSiteVisit) this.siteVisitAt = undefined;
        else if (this.isPostpone) this.siteVisitAt = undefined;   // postpone: pick the new date
        else if (this.hasOpenVisit && !this.siteVisitAt && !this.openVisitPassed) this.siteVisitAt = this.openVisitAt;
    }
    handleSiteVisit(e) { this.clearError('visitAt'); this.siteVisitAt = e.detail.value; }
    handleRemarks(e) { this.remarks = e.detail.value; }
    handleFuDate(e) { this.clearError('fuDate', 'fuTime'); this.fuDate = e.detail.value; }
    handleFuProject(e) {
        this.fuProject = e.detail.value;
        this.prefillFollowUp();
    }

    /** Open follow-up (not due yet) of the chosen project: one per Lead + Project, moved on save. */
    get plannedFollowUp() {
        const list = (this.form && this.form.plannedFollowUps) || [];
        return list.find((f) => (f.projectId || null) === (this.fuProject || null));
    }
    get plannedFollowUpText() {
        const f = this.plannedFollowUp;
        return f ? OPEN_FOLLOW_UP.replace('{0}', f.name).replace('{1}', this.fmt(f.scheduledAt)) : null;
    }
    get plannedFollowUpUrl() { return this.plannedFollowUp ? '/' + this.plannedFollowUp.id : null; }

    /** Shows the project's open follow-up in the date / time / subject (the executive changes the date to re-schedule it). */
    prefillFollowUp() {
        const f = this.plannedFollowUp;
        if (f && f.scheduledAt) {
            const d = new Date(f.scheduledAt);
            const pad = (n) => String(n).padStart(2, '0');
            this.fuDate = `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
            this.fuTime = `${pad(d.getHours())}:${pad(d.getMinutes())}:00.000`;
            this.followUpSubject = f.subject || '';
            this.prefilledFrom = f.id;
        } else if (this.prefilledFrom) {
            this.fuDate = undefined;
            this.fuTime = undefined;
            this.followUpSubject = '';
            this.prefilledFrom = undefined;
        }
    }
    handleVisitProject(e) {
        this.clearError('visitProject', 'visitAt');
        this.visitProject = e.detail.value;
        // the chosen project's open visit: its date is shown (change it to re-schedule); none: pick a date
        if (this.askSiteVisit && !this.isPostpone) this.siteVisitAt = this.hasOpenVisit && !this.openVisitPassed ? this.openVisitAt : undefined;
    }
    get projectOptions() { return (this.form && this.form.projects) || []; }
    get projectLocked() { return Boolean(this.form && this.form.projectLocked); }
    /** Follow-up project: an Opportunity's follow-ups stay on its own project. */
    get fuProjectLocked() { return this.projectLocked || Boolean(this.opportunityId); }
    handleFuTime(e) { this.clearError('fuDate', 'fuTime'); this.fuTime = e.detail.value; }
    handleFieldChange(e) { this.clearError(e.target.dataset.field); }
    handleFollowUpSubject(e) { this.followUpSubject = e.detail.value; }

    /** Every check of the popup, each message under its own field (all shown at once). */
    validate(values) {
        const errs = {};
        if (!this.response) errs.response = PICK_RESPONSE;
        else if (!this.optionKey) errs.detail = PICK_RESPONSE;
        if (!this.optionKey) return errs;
        if ((this.followUpRequired && !this.nextFollowUp) || (this.showFollowUp && this.followUpHalf)) {
            if (!this.fuDate) errs.fuDate = FOLLOW_UP_REQUIRED;
            if (!this.fuTime) errs.fuTime = FOLLOW_UP_REQUIRED;
        } else if (this.showFollowUp && this.nextFollowUp && new Date(this.nextFollowUp) < new Date()) {
            errs.fuTime = FOLLOW_UP_PAST;
        }
        if (this.askSiteVisit && this.visitDateRequired && !this.siteVisitAt) {
            errs.visitAt = this.hasOpenVisit ? VISIT_DATE_PASSED : SITE_VISIT_REQUIRED;
        } else if (this.isPostpone && this.sameMinute(this.siteVisitAt, this.openVisitAt)) {
            errs.visitAt = POSTPONE_NEW_DATE;
        } else if (this.askSiteVisit && this.openVisitPassed && this.sameMinute(this.siteVisitAt, this.openVisitAt)) {
            errs.visitAt = VISIT_DATE_PASSED;
        }
        if (this.createsOpportunity && !this.visitProject) errs.visitProject = PROJECT_REQUIRED;
        // Lead Closure Date + Closure Reason (Customer Requirement): optional at every stage; a date
        // that is entered cannot be in the past (follow-up responses, not RnR / Closure Optional)
        const closureField = CLOSURE_DATE_FIELD.fieldApiName;
        if (this.followUpRequired && !this.selectedOption.closureOptional && this.nextFollowUp && closureField in values) {
            const closureDate = values[closureField];
            if (closureDate && closureDate < this.minFollowUpDate) errs[closureField] = CLOSURE_PAST;
        }
        return errs;
    }

    async handleSave() {
        this.error = undefined;
        const values = {};
        this.template.querySelectorAll('lightning-input-field').forEach((f) => { values[f.fieldName] = f.value; });
        const errs = this.validate(values);
        if (Object.keys(errs).length) { this.showFieldErrors(errs); return; }
        this.showFieldErrors({});
        this.busy = true;
        try {
            const common = {
                optionKey: this.optionKey, remarks: this.remarks,
                nextFollowUp: (this.showFollowUp && this.nextFollowUp) || null,
                siteVisitAt: (this.askSiteVisit && this.siteVisitAt) || null,
                fieldsJson: JSON.stringify(values),
                followUpSubject: (this.showFollowUp && this.nextFollowUp && this.followUpSubject) || null,
                followUpProject: (this.showFollowUp && this.nextFollowUp && this.fuProject) || null,
                visitProject: ((this.askSiteVisit || this.createsOpportunity) && this.visitProject) || null,
                // shown on the Call activity: number, time, placed or not
                callJson: JSON.stringify({
                    dialed: Boolean(this.calledAt), connected: this.callOk, calledNumber: this.calledNumber || null,
                    calledAt: this.calledAt || null, message: this.calledAt && !this.callOk ? this.callMessage : null
                })
            };
            if (this.opportunityId) await saveOpportunityCall({ opportunityId: this.opportunityId, ...common });
            else await saveCall({ leadId: this._recordId, ...common });
            this.dispatchEvent(new ShowToastEvent({ title: SAVED, variant: 'success' }));
            // close at once; the page refreshes in the background (not waited for)
            const ids = [{ recordId: this._recordId }].concat(this.opportunityId ? [{ recordId: this.opportunityId }] : []);
            this.closePopup(true);
            notifyRecordUpdateAvailable(ids).catch(() => {});
        } catch (e) {
            this.showServerError(e);
        } finally {
            this.busy = false;
        }
    }

    handleCancel() { this.closePopup(false); }

    /** Quick action: close the action screen; in a modal: tell the modal (saved or not). */
    closePopup(saved) {
        if (this.inModal) this.dispatchEvent(new CustomEvent('close', { detail: { saved } }));
        else this.dispatchEvent(new CloseActionScreenEvent());
    }

    /** Puts each message under its field (popup inputs: custom validity; Lead fields: error line) and scrolls to the first. */
    showFieldErrors(errs) {
        const before = this.fieldErrors;
        this.fieldErrors = errs;
        this.template.querySelectorAll('[data-field]').forEach((el) => {
            const key = el.dataset.field;
            if (el.tagName === 'LIGHTNING-INPUT-FIELD' || typeof el.setCustomValidity !== 'function') return;
            if (errs[key] || before[key]) {
                el.setCustomValidity(errs[key] || '');
                el.reportValidity();
            }
        });
        const first = Object.keys(errs)[0];
        if (first) {
            // eslint-disable-next-line @lwc/lwc/no-async-operation
            requestAnimationFrame(() => {
                const el = this.template.querySelector(`[data-field="${first}"]`);
                if (el) { el.scrollIntoView({ block: 'center', behavior: 'smooth' }); if (el.focus) el.focus(); }
            });
        }
    }

    clearError(...keys) {
        const left = { ...this.fieldErrors };
        let changed = false;
        keys.forEach((k) => { if (k && left[k]) { delete left[k]; changed = true; } });
        if (changed) this.showFieldErrors(left);
    }

    /** Save errors from the server: {"field","message"} goes under that field when it is on the popup, else the banner. */
    showServerError(e) {
        const msg = this.reduce(e);
        let parsed;
        try { parsed = JSON.parse(msg); } catch (x) { parsed = undefined; }
        if (parsed && parsed.message) {
            if (parsed.field && this.template.querySelector(`[data-field="${parsed.field}"]`)) {
                this.showFieldErrors({ [parsed.field]: parsed.message });
            } else {
                this.error = parsed.message;
            }
            return;
        }
        this.error = msg;
    }

    reduce(e) {
        const b = e && e.body;
        if (b && b.message) return b.message;
        if (b && b.output && b.output.errors && b.output.errors.length) return b.output.errors.map((x) => x.message).join(' ');
        return (e && e.message) || 'Error';
    }
}