import { LightningElement, api, wire } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { CloseActionScreenEvent } from 'lightning/actions';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getContext from '@salesforce/apex/BookingCreateController.getContext';
import createBooking from '@salesforce/apex/BookingCreateController.createBooking';

export default class BookingCreate extends NavigationMixin(LightningElement) {
    @api recordId;

    ctx;
    error;
    saving = false;

    bookingDate = BookingCreate.today();
    amountPaid;
    paymentMode;
    bankName;
    branch;
    challanNo;
    ddChequeNo;
    contentDocumentIds = [];
    uploadedFileNames = [];

    // Today's date in the user's local time, as yyyy-mm-dd for the date input.
    static today() {
        const d = new Date();
        const month = String(d.getMonth() + 1).padStart(2, '0');
        const day = String(d.getDate()).padStart(2, '0');
        return `${d.getFullYear()}-${month}-${day}`;
    }

    @wire(getContext, { quoteId: '$recordId' })
    wiredContext({ data, error }) {
        if (data) {
            this.ctx = data;
            // Project master booking amount is the default; the user can raise it.
            if ((this.amountPaid === undefined || this.amountPaid === null || this.amountPaid === '') && data.minBookingAmount > 0) {
                this.amountPaid = data.minBookingAmount;
            }
            this.error = undefined;
        } else if (error) {
            this.error = error;
            this.ctx = undefined;
        }
    }

    get isReady() {
        return this.ctx && this.ctx.isApproved && !this.ctx.isBooked;
    }

    get blockMessage() {
        if (!this.ctx) {
            return '';
        }
        if (!this.ctx.isApproved) {
            return 'A Booking can be created only after the Quote is Approved.';
        }
        if (this.ctx.isBooked) {
            return 'A Booking has already been created for this Quote.';
        }
        return '';
    }

    get paymentModeOptions() {
        return (this.ctx?.paymentModes || []).map((v) => ({ label: v, value: v }));
    }

    get bankNameOptions() {
        return (this.ctx?.bankNames || []).map((v) => ({ label: v, value: v }));
    }

    get projectMinAmount() {
        return this.ctx?.minBookingAmount > 0 ? this.ctx.minBookingAmount : null;
    }

    get minAmount() {
        return this.projectMinAmount || 0.01;
    }

    get minAmountMessage() {
        return this.projectMinAmount
            ? `Booking Amount Paid cannot be less than the project booking amount of ${this.projectMinAmount}.`
            : 'Booking Amount Paid must be greater than 0.';
    }

    get today() {
        return BookingCreate.today();
    }

    get errorMessage() {
        if (!this.error) {
            return '';
        }
        return this.error.body?.message || this.error.message || 'Something went wrong.';
    }

    handleChange(event) {
        this[event.target.dataset.field] = event.detail.value;
    }

    handleUpload(event) {
        const files = event.detail.files || [];
        this.contentDocumentIds = files.map((f) => f.documentId);
        this.uploadedFileNames = files.map((f) => f.name);
    }

    get hasUploadedFiles() {
        return this.uploadedFileNames.length > 0;
    }

    get uploadedFileList() {
        return this.uploadedFileNames.join(', ');
    }

    handleCancel() {
        this.dispatchEvent(new CloseActionScreenEvent());
    }

    validate() {
        const required = [
            ['bookingDate', 'Booking Date'],
            ['amountPaid', 'Booking Amount Paid'],
            ['paymentMode', 'Mode of Payment'],
            ['ddChequeNo', 'DD / Cheque / Transfer No']
        ];
        for (const [field, label] of required) {
            if (this[field] === undefined || this[field] === null || this[field] === '') {
                return `${label} is required.`;
            }
        }
        if (this.bookingDate > BookingCreate.today()) {
            return 'Booking Date cannot be a future date.';
        }
        if (!(Number(this.amountPaid) > 0) || (this.projectMinAmount && Number(this.amountPaid) < this.projectMinAmount)) {
            return this.minAmountMessage;
        }
        if (this.contentDocumentIds.length === 0) {
            return 'Please upload the proof of payment.';
        }
        return '';
    }

    async handleSave() {
        const problem = this.validate();
        if (problem) {
            this.dispatchEvent(new ShowToastEvent({ title: 'Check the form', message: problem, variant: 'error' }));
            return;
        }
        this.saving = true;
        try {
            const bookingId = await createBooking({
                quoteId: this.recordId,
                bookingDate: this.bookingDate,
                amountPaid: this.amountPaid,
                paymentMode: this.paymentMode,
                ddChequeNo: this.ddChequeNo,
                challanNo: this.challanNo,
                bankName: this.bankName,
                branch: this.branch,
                contentDocumentIds: this.contentDocumentIds
            });
            this.dispatchEvent(new ShowToastEvent({ title: 'Booking created', message: 'Receipt sent to Finance for approval.', variant: 'success' }));
            this.dispatchEvent(new CloseActionScreenEvent());
            this[NavigationMixin.Navigate]({
                type: 'standard__recordPage',
                attributes: { recordId: bookingId, objectApiName: 'Booking__c', actionName: 'view' }
            });
        } catch (e) {
            const message = e.body?.message || e.message || 'Could not create the booking.';
            this.dispatchEvent(new ShowToastEvent({ title: 'Booking not created', message, variant: 'error' }));
        } finally {
            this.saving = false;
        }
    }
}