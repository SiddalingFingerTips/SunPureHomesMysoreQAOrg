import { LightningElement, api } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { CloseActionScreenEvent } from 'lightning/actions';
import syncToSap from '@salesforce/apex/SAPCustomerSyncButtonController.syncToSap';

export default class SapCustomerSync extends LightningElement {
    _recordId;
    invoked = false;

    @api set recordId(value) {
        this._recordId = value;
        // Quick actions can fire renderedCallback before recordId arrives —
        // invoke only once, only when the Id is present.
        if (value && !this.invoked) {
            this.invoked = true;
            this.run();
        }
    }
    get recordId() { return this._recordId; }

    async run() {
        try {
            const msg = await syncToSap({ bookingId: this._recordId });
            this.dispatchEvent(new ShowToastEvent({
                title: 'SAP Sync',
                message: msg,
                variant: 'success'
            }));
        } catch (e) {
            this.dispatchEvent(new ShowToastEvent({
                title: 'SAP Sync failed',
                message: e?.body?.message || e?.message || 'Unknown error',
                variant: 'error'
            }));
        } finally {
            this.dispatchEvent(new CloseActionScreenEvent());
        }
    }
}