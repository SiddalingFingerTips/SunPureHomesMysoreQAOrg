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
        this.isSaving = true;
        try {
            const opportunityId = await createOpportunity({
                leadId: this.leadId,
                fieldsJson: JSON.stringify(fields)
            });
            this.close({ opportunityId, reopened: this.reopen });
        } catch (error) {
            this.errorMessage = this.reduceError(error);
        } finally {
            this.isSaving = false;
        }
    }

    reduceError(error) {
        const body = error && error.body;
        if (body && body.message) return body.message;
        if (Array.isArray(body)) return body.map((e) => e.message).join(' ');
        return (error && error.message) || 'Something went wrong. Please try again.';
    }
}