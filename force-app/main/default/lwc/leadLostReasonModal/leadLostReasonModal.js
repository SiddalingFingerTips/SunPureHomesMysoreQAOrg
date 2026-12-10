import { api } from 'lwc';
import LightningModal from 'lightning/modal';
import LEAD_OBJECT from '@salesforce/schema/Lead';
import STATUS_FIELD from '@salesforce/schema/Lead.Status';
import REASON_FIELD from '@salesforce/schema/Lead.Lost_Unqualified_Reason__c';
import REMARKS_FIELD from '@salesforce/schema/Lead.Not_Interested_Reason__c';

/**
 * Lead path -> Lost / Unqualified: asks for the Lost/Unqualified Reason
 * (required) and Remarks and saves them together with the Status through
 * Lightning Data Service, so validation rules, triggers and flows apply.
 * Closes with { saved: true } after a successful save; Cancel closes with nothing.
 */
export default class LeadLostReasonModal extends LightningModal {
    @api recordId;
    @api status;
    @api statusLabel;

    leadObjectApiName = LEAD_OBJECT.objectApiName;
    reasonField = REASON_FIELD.fieldApiName;
    remarksField = REMARKS_FIELD.fieldApiName;
    isSaving = false;
    errorMessage;

    get headerLabel() {
        return 'Mark as ' + (this.statusLabel || this.status);
    }

    handleCancel() {
        this.close();
    }

    handleSave() {
        const inputs = [...this.template.querySelectorAll('lightning-input-field')];
        const valid = inputs.reduce((ok, input) => input.reportValidity() && ok, true);
        if (!valid) return;
        const fields = {};
        inputs.forEach((input) => {
            fields[input.fieldName] = input.value;
        });
        this.submit(fields);
    }

    // Enter key inside a field: same checks as Save
    handleSubmit(event) {
        event.preventDefault();
        this.handleSave();
    }

    submit(fields) {
        if (this.isSaving) return;
        this.errorMessage = undefined;
        this.isSaving = true;
        const form = this.template.querySelector('lightning-record-edit-form');
        form.submit({ ...fields, [STATUS_FIELD.fieldApiName]: this.status });
    }

    handleSuccess() {
        this.isSaving = false;
        this.close({ saved: true });
    }

    // Validation rule, access, ... : shown in the window, which stays open
    handleError(event) {
        this.isSaving = false;
        const detail = event.detail || {};
        const output = detail.output || {};
        const messages = [];
        (output.errors || []).forEach((e) => messages.push(e.message));
        // field errors of the window's own fields show under those fields (record edit form);
        // only errors of other fields go to the banner
        const onForm = new Set([...this.template.querySelectorAll('lightning-input-field')].map((f) => f.fieldName));
        const fieldErrors = output.fieldErrors || {};
        Object.keys(fieldErrors).forEach((name) => {
            if (!onForm.has(name)) fieldErrors[name].forEach((e) => messages.push(e.message));
        });
        const hasFieldError = Object.keys(fieldErrors).some((name) => onForm.has(name));
        this.errorMessage = messages.length
            ? messages.join(' ')
            : hasFieldError ? undefined : detail.detail || detail.message || 'The status could not be saved. Please try again.';
    }
}