import { LightningElement, api } from 'lwc';
import { CloseActionScreenEvent } from 'lightning/actions';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import getPhoneFields from '@salesforce/apex/mCubeController.getPhoneFields';
import clickToCallMultiple from '@salesforce/apex/mCubeController.clickToCallMultiple';
import getForm from '@salesforce/apex/LeadCallOutcomeService.getForm';
import getOpportunityForm from '@salesforce/apex/LeadCallOutcomeService.getOpportunityForm';
import saveOpportunityCall from '@salesforce/apex/LeadCallOutcomeService.saveOpportunityCall';
import STAGE_WILL from '@salesforce/label/c.Call_Outcome_Stage_Will';
import STAGE_KEPT from '@salesforce/label/c.Call_Outcome_Stage_Kept';
import WILL_LOSE_OPP from '@salesforce/label/c.Call_Outcome_Will_Lose_Opp';
import saveCall from '@salesforce/apex/LeadCallOutcomeService.saveCall';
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
    visitProject;
    fuDate;
    fuTime;
    dialing = false;
    numbers = [];
    selectedNumber;
    calledNumber;
    callOk = false;
    callMessage;
    form;
    response;
    optionKey;
    remarks = '';
    siteVisitAt;
    busy = false;
    error;

    connected = false;

    @api
    get recordId() { return this._recordId; }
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
            this.callMessage = this.callOk
                ? CALL_PLACED.replace('{0}', this.selectedNumber)
                : CALL_FAILED.replace('{0}', this.selectedNumber).replace('{1}', r.message || '');
        } catch (e) {
            this.callOk = false;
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
            if (!seen.has(o.response)) { seen.add(o.response); out.push({ label: o.response, value: o.response }); }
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
    get hasOpenVisit() { return Boolean(this.form && this.form.openVisitId); }
    /** Postpone option (Visit Condition = Open Visit): a new date is required. */
    get isPostpone() { const o = this.selectedOption; return Boolean(o && o.visitCondition === 'Open Visit'); }
    get siteVisitLabel() {
        if (this.isPostpone) return POSTPONE_DATE;
        return this.hasOpenVisit ? RESCHEDULE_DATE : this.labels.siteVisitDate;
    }
    get openVisitPassed() {
        return this.hasOpenVisit && this.form.openVisitAt && new Date(this.form.openVisitAt) < new Date();
    }
    get visitDateRequired() { return !this.hasOpenVisit || this.openVisitPassed || this.isPostpone; }
    sameMinute(a, b) {
        return Boolean(a && b) && Math.abs(new Date(a).getTime() - new Date(b).getTime()) < 60000;
    }
    get openVisitText() {
        if (!this.schedulesVisit || !this.form || !this.form.openVisitId) return null;
        const when = this.form.openVisitAt ? new Intl.DateTimeFormat(undefined, {
            day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' }).format(new Date(this.form.openVisitAt)) : '';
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
    get openVisitUrl() { return this.form && this.form.openVisitId ? '/' + this.form.openVisitId : null; }
    get minVisitDate() { return new Date().toISOString(); }

    /**
     * Next follow-up: required when the response needs one (Needs Follow-Up); optional for the
     * other open responses (e.g. RnR); hidden for closing responses and visit responses.
     */
    get showFollowUp() {
        const opts = ((this.form && this.form.options) || []).filter((o) => o.response === this.response);
        const o = this.selectedOption;
        // Direct Purchase: the Lead goes to the Sales Manager, no follow-up for the executive
        if (o) return !o.createsOpportunity && (o.needsFollowUp || (!o.cancelsPlans && !o.schedulesVisit));
        return opts.some((x) => !x.createsOpportunity && (x.needsFollowUp || (!x.cancelsPlans && !x.schedulesVisit)));
    }

    get fields() { return (this.form && this.form.fields) || []; }
    get hasFields() { return this.fields.length > 0; }

    handleResponse(e) {
        this.response = e.detail.value;
        this.optionKey = undefined;
        if (!this.showFollowUp) { this.fuDate = undefined; this.fuTime = undefined; }
    }
    handleDetail(e) {
        this.optionKey = e.detail.value;
        if (!this.askSiteVisit) this.siteVisitAt = undefined;
        else if (this.isPostpone) this.siteVisitAt = undefined;   // postpone: pick the new date
        else if (this.hasOpenVisit && !this.siteVisitAt && !this.openVisitPassed) this.siteVisitAt = this.form.openVisitAt;
    }
    handleSiteVisit(e) { this.siteVisitAt = e.detail.value; }
    handleRemarks(e) { this.remarks = e.detail.value; }
    handleFuDate(e) { this.fuDate = e.detail.value; }
    handleFuProject(e) { this.fuProject = e.detail.value; }
    handleVisitProject(e) { this.visitProject = e.detail.value; }
    get projectOptions() { return (this.form && this.form.projects) || []; }
    get projectLocked() { return Boolean(this.form && this.form.projectLocked); }
    handleFuTime(e) { this.fuTime = e.detail.value; }
    handleFollowUpSubject(e) { this.followUpSubject = e.detail.value; }

    async handleSave() {
        this.error = undefined;
        if (!this.optionKey) { this.error = PICK_RESPONSE; return; }
        if ((this.followUpRequired && !this.nextFollowUp) || (this.showFollowUp && this.followUpHalf)) {
            this.error = FOLLOW_UP_REQUIRED; return;
        }
        if (this.askSiteVisit && this.visitDateRequired && !this.siteVisitAt) {
            this.error = this.hasOpenVisit ? VISIT_DATE_PASSED : SITE_VISIT_REQUIRED; return;
        }
        if (this.isPostpone && this.sameMinute(this.siteVisitAt, this.form.openVisitAt)) {
            this.error = POSTPONE_NEW_DATE; return;
        }
        if (this.askSiteVisit && this.openVisitPassed && this.sameMinute(this.siteVisitAt, this.form.openVisitAt)) {
            this.error = VISIT_DATE_PASSED; return;
        }
        if (this.createsOpportunity && !this.visitProject) { this.error = PROJECT_REQUIRED; return; }
        const values = {};
        this.template.querySelectorAll('lightning-input-field').forEach((f) => { values[f.fieldName] = f.value; });
        this.busy = true;
        try {
            const common = {
                optionKey: this.optionKey, remarks: this.remarks,
                nextFollowUp: (this.showFollowUp && this.nextFollowUp) || null,
                siteVisitAt: (this.askSiteVisit && this.siteVisitAt) || null,
                fieldsJson: JSON.stringify(values),
                followUpSubject: (this.showFollowUp && this.nextFollowUp && this.followUpSubject) || null,
                followUpProject: (this.showFollowUp && this.nextFollowUp && this.fuProject) || null,
                visitProject: ((this.askSiteVisit || this.createsOpportunity) && this.visitProject) || null
            };
            if (this.opportunityId) await saveOpportunityCall({ opportunityId: this.opportunityId, ...common });
            else await saveCall({ leadId: this._recordId, ...common });
            this.dispatchEvent(new ShowToastEvent({ title: SAVED, variant: 'success' }));
            // close at once; the page refreshes in the background (not waited for)
            const ids = [{ recordId: this._recordId }].concat(this.opportunityId ? [{ recordId: this.opportunityId }] : []);
            this.closePopup(true);
            notifyRecordUpdateAvailable(ids).catch(() => {});
        } catch (e) {
            this.error = this.reduce(e);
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

    reduce(e) {
        const b = e && e.body;
        if (b && b.message) return b.message;
        if (b && b.output && b.output.errors && b.output.errors.length) return b.output.errors.map((x) => x.message).join(' ');
        return (e && e.message) || 'Error';
    }
}