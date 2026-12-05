import { LightningElement, api } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import sendWelcomeEmail from '@salesforce/apex/SendWelcomeEmailController.sendWelcomeEmail';

export default class SendWelcomeEmail extends LightningElement {
    @api recordId;
    isLoading = false;

    @api invoke() {
        this.handleSendEmail();
    }

    handleSendEmail() {
        this.isLoading = true;
        sendWelcomeEmail({ bookingId: this.recordId })
            .then(() => {
                this.dispatchEvent(new ShowToastEvent({
                    title: 'Success',
                    message: 'Welcome email sent successfully!',
                    variant: 'success'
                }));
            })
            .catch(err => {
                this.dispatchEvent(new ShowToastEvent({
                    title: 'Error',
                    message: err?.body?.message || 'Email send failed',
                    variant: 'error'
                }));
            })
            .finally(() => { this.isLoading = false; });
    }
}