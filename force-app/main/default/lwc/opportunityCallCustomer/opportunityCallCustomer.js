import { LightningElement, api, wire } from 'lwc';
import { getRecord, getFieldValue } from 'lightning/uiRecordApi';
import { CloseActionScreenEvent } from 'lightning/actions';
import LEAD_FIELD from '@salesforce/schema/Opportunity.Lead__c';
import NO_LEAD from '@salesforce/label/c.Call_Outcome_No_Lead';
import TITLE from '@salesforce/label/c.Call_Outcome_Title';

/** Opportunity "Call Customer": the call popup (c/leadCallCustomer) in Opportunity mode - Opportunity call options, stage moves. */
export default class OpportunityCallCustomer extends LightningElement {
    @api recordId;
    labels = { noLead: NO_LEAD, title: TITLE };
    leadId;
    loaded = false;

    @wire(getRecord, { recordId: '$recordId', fields: [LEAD_FIELD] })
    wired({ data, error }) {
        if (data) this.leadId = getFieldValue(data, LEAD_FIELD);
        if (data || error) this.loaded = true;
    }

    get noLead() { return this.loaded && !this.leadId; }

    /** The inner popup can not close the action window itself (it is not the action's root): close it here. */
    handleClose() {
        this.dispatchEvent(new CloseActionScreenEvent());
    }
}