import { LightningElement, api } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import sendLink from '@salesforce/apex/BookingFormLinkSender.sendLink';

// Headless quick action on Booking: creates a one-time Booking Form link and emails it.
export default class SendBookingFormLink extends LightningElement {
    @api recordId;
    isRunning = false;

    @api
    async invoke() {
        if (this.isRunning) {
            return;
        }
        this.isRunning = true;
        try {
            await sendLink({ bookingId: this.recordId });
            this.dispatchEvent(
                new ShowToastEvent({
                    title: 'Booking Form link sent',
                    message: 'The customer has been emailed a one-time link.',
                    variant: 'success'
                })
            );
        } catch (e) {
            this.dispatchEvent(
                new ShowToastEvent({
                    title: 'Link not sent',
                    message: e && e.body && e.body.message ? e.body.message : 'Something went wrong.',
                    variant: 'error',
                    mode: 'sticky'
                })
            );
        } finally {
            this.isRunning = false;
        }
    }
}