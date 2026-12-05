import { api } from 'lwc';
import LightningModal from 'lightning/modal';

/** The Lead "Call Customer" popup (c/leadCallCustomer) in a modal, for a lead given by Id. */
export default class LeadCallModal extends LightningModal {
    @api leadId;

    handleClose(e) {
        this.close({ saved: Boolean(e.detail && e.detail.saved) });
    }
}