import { api } from 'lwc';
import LightningModal from 'lightning/modal';
import getDefaults from '@salesforce/apex/LeadOpportunityService.getDefaults';
import createOpportunity from '@salesforce/apex/LeadOpportunityService.createOpportunity';

/**
 * Qualified window: sections built from field-set pairs (see LeadOpportunityService):
 * editable Opportunity fields (pre-filled) first, then read-only greyed Lead fields;
 * the section titles are the Lead field set labels (Lead Details, Other Information);
 * values come from LeadOpportunityService (Custom Metadata mapping).
 * Save creates the Opportunity and qualifies the Lead in one transaction;
 * the window closes with { opportunityId }. Cancel closes with nothing.
 */
export default class LeadToOpportunityModal extends LightningModal {
    @api leadId;

    fields = [];
    sections = [];
    customerName;
    leadNumber;
    existingOpportunityId;
    existingOpportunityName;
    // Save re-opens the Lead's lost Opportunity instead of creating one
    reopen = false;
    // Open or booked Opportunity: the Lead cannot be qualified now
    blockedMessage;
    errorMessage;
    /** Save error of one field: shown under that field. */
    fieldError;
    isLoading = true;
    isSaving = false;

    connectedCallback() {
        this.loadDefaults();
    }

    async loadDefaults() {
        try {
            const result = await getDefaults({ leadId: this.leadId });
            this.fields = (result.fields || []).map((f) => ({ name: f.name, value: f.value }));
            this.sections = (result.sections || []).map((section, index) => ({
                key: 'section-' + index,
                label: section.label,
                fields: (section.fields || []).map((f) => ({
                    key: f.objectApiName + '.' + f.name,
                    objectApiName: f.objectApiName,
                    name: f.name,
                    value: f.value,
                    readOnly: f.readOnly === true
                }))
            }));
            this.existingOpportunityId = result.existingOpportunityId;
            this.existingOpportunityName = result.existingOpportunityName;
            this.reopen = result.reopen === true;
            this.blockedMessage = result.blockedMessage;
            this.customerName = result.customerName;
            this.leadNumber = result.leadNumber;
        } catch (error) {
            this.errorMessage = this.reduceError(error);
        } finally {
            this.isLoading = false;
        }
    }

    /** Sections with the field error (editable field first, else the greyed Lead field of that name). */
    get viewSections() {
        const fe = this.fieldError;
        let target;
        if (fe) {
            const all = this.sections.flatMap((s) => s.fields);
            target = all.find((f) => f.name === fe.field && !f.readOnly) || all.find((f) => f.name === fe.field);
        }
        return this.sections.map((s) => ({
            ...s,
            fields: s.fields.map((f) => ({
                ...f,
                error: f === target ? fe.message : null,
                cls: 'slds-col slds-size_1-of-1 slds-medium-size_1-of-2 slds-p-horizontal_x-small' + (f === target ? ' slds-has-error' : '')
            }))
        }));
    }

    handleFieldChange() {
        if (this.fieldError) this.fieldError = undefined;
    }

    get isBusy() {
        return this.isLoading || this.isSaving;
    }

    /** "Ms. Name Surname · Lead Id L-0001" under the window title. */
    get headerTagline() {
        const parts = [];
        if (this.customerName) parts.push(this.customerName);
        if (this.leadNumber) parts.push('Lead Id ' + this.leadNumber);
        return parts.join(' · ');
    }

    get showForm() {
        return !this.isLoading && !this.blockedMessage && this.fields.length > 0;
    }

    get headerLabel() {
        return this.reopen ? 'Qualify Lead – Re-open Opportunity' : 'Qualify Lead – New Opportunity';
    }

    get showReopenNote() {
        return this.showForm && this.reopen;
    }

    handleCancel() {
        this.close();
    }

    // Footer Save: check required / format on every field, then save
    handleSave() {
        // Only the Opportunity fields (the greyed Lead fields are not sent)
        const inputs = [...this.template.querySelectorAll('lightning-input-field.opportunity-field')];
        const valid = inputs.reduce((ok, input) => input.reportValidity() && ok, true);
        if (!valid) return;
        const fields = {};
        inputs.forEach((input) => {
            fields[input.fieldName] = input.value;
        });
        this.save(fields);
    }

    // Enter key inside a field: same checks and save as the footer Save,
    // never the standard record create
    handleSubmit(event) {
        event.preventDefault();
        this.handleSave();
    }

    async save(fields) {
        if (this.isSaving) return;
        this.errorMessage = undefined;
        this.fieldError = undefined;
        this.isSaving = true;
        try {
            const opportunityId = await createOpportunity({
                leadId: this.leadId,
                fieldsJson: JSON.stringify(fields)
            });
            this.close({ opportunityId, reopened: this.reopen });
        } catch (error) {
            this.showSaveError(this.reduceError(error));
        } finally {
            this.isSaving = false;
        }
    }

    /** {"field","message"} from the server: under that field when it is in the window, else the banner. */
    showSaveError(msg) {
        let parsed;
        try { parsed = JSON.parse(msg); } catch (e) { parsed = undefined; }
        if (!parsed || !parsed.message) { this.errorMessage = msg; return; }
        const onForm = this.sections.some((s) => s.fields.some((f) => f.name === parsed.field));
        if (!onForm) { this.errorMessage = parsed.message; return; }
        this.fieldError = { field: parsed.field, message: parsed.message };
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        requestAnimationFrame(() => {
            const el = this.template.querySelector('.slds-has-error');
            if (el) el.scrollIntoView({ block: 'center', behavior: 'smooth' });
        });
    }

    reduceError(error) {
        const body = error && error.body;
        if (body && body.message) return body.message;
        if (Array.isArray(body)) return body.map((e) => e.message).join(' ');
        return (error && error.message) || 'Something went wrong. Please try again.';
    }
}