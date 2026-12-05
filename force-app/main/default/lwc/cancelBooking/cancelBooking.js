import { LightningElement, api, track } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { CloseActionScreenEvent } from 'lightning/actions';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import getPreview from '@salesforce/apex/CancelBookingController.getPreview';
import submitCancellation from '@salesforce/apex/CancelBookingController.submitCancellation';
import tagEvidenceFiles from '@salesforce/apex/CancelBookingController.tagEvidenceFiles';

const REASON_MAX = 255;

const ACCEPTED_FORMATS = [
    '.png', '.jpg', '.jpeg', '.gif', '.webp',
    '.pdf', '.msg', '.eml', '.doc', '.docx'
];

export default class CancelBooking extends NavigationMixin(LightningElement) {

    _recordId;
    _loadRequested = false;
    _guardChecked = false;

    @api
    get recordId() {
        return this._recordId;
    }

    set recordId(value) {
        this._recordId = value;
        this.maybeLoad();
    }

    @track preview;
    @track loading = true;
    @track saving = false;
    @track errorMessage;
    @track uploadedFiles = [];

    reason;

    acceptedFormats = ACCEPTED_FORMATS;

    connectedCallback() {
        this.maybeLoad();
    }

    disconnectedCallback() {
        this._loadRequested = false;
        this._guardChecked = false;
    }

    renderedCallback() {
        if (this._guardChecked) {
            return;
        }

        this._guardChecked = true;

        if (!this._recordId) {
            this.loading = false;
            this.errorMessage =
                'This action did not receive a Booking record. Open a Booking record and ' +
                'launch it from there - it cannot run from a list view or the global ' +
                'actions menu.';
        }
    }

    maybeLoad() {
        if (this._loadRequested || !this._recordId) {
            return;
        }

        this._loadRequested = true;
        this.load();
    }

    // -----------------------------------------------------------------------
    // Load
    // -----------------------------------------------------------------------

    load() {
        if (!this._recordId) {
            return;
        }

        this.loading = true;
        this.errorMessage = undefined;

        getPreview({ bookingId: this._recordId })
            .then((result) => {
                this.preview = result;

                if (result.existingReason && !this.reason) {
                    this.reason = result.existingReason;
                }
            })
            .catch((error) => {
                this.preview = undefined;
                this.errorMessage = this.readError(error);
            })
            .finally(() => {
                this.loading = false;
            });
    }

    readError(error) {
        if (!error) {
            return 'Unknown error.';
        }

        if (error.body && error.body.message) {
            return error.body.message;
        }

        if (error.body && Array.isArray(error.body)) {
            return error.body.map((e) => e.message).join(', ');
        }

        return error.message || JSON.stringify(error);
    }

    // -----------------------------------------------------------------------
    // View state
    // -----------------------------------------------------------------------

    get hasPreview() {
        return !this.loading && !this.errorMessage && !!this.preview;
    }

    get isSaved() {
        return this.preview && this.preview.saved === true;
    }

    get isLocked() {
        return this.preview && this.preview.alreadySubmitted === true && !this.isSaved;
    }

    get showEntry() {
        return this.hasPreview && !this.isSaved && !this.isLocked;
    }

    get reasonIsPicklist() {
        return this.preview && this.preview.reasonFieldType === 'picklist';
    }

    get reasonIsText() {
        return this.preview && this.preview.reasonFieldType === 'text';
    }

    get reasonLength() {
        return this.reason ? this.reason.length : 0;
    }

    get reasonCounter() {
        return `${this.reasonLength} / ${REASON_MAX}`;
    }

    get counterClass() {
        return this.reasonLength > REASON_MAX - 30
            ? 'field__counter field__counter--near'
            : 'field__counter';
    }

    get hasUploads() {
        return this.uploadedFiles.length > 0;
    }

    get uploadCountLabel() {
        const n = this.uploadedFiles.length;
        return n === 1 ? '1 file attached' : `${n} files attached`;
    }

    get submitDisabled() {
        return (
            this.saving ||
            this.loading ||
            !this.reason
        );
    }

    // -----------------------------------------------------------------------
    // Handlers
    // -----------------------------------------------------------------------

    handleReasonChange(event) {
        this.reason = event.target.value;
    }

    handleUploadFinished(event) {
        const files = event.detail.files || [];

        if (!files.length) {
            return;
        }

        this.uploadedFiles = [
            ...this.uploadedFiles,
            ...files.map((f) => ({
                key: f.documentId,
                name: f.name
            }))
        ];

        tagEvidenceFiles({
            bookingId: this._recordId,
            contentDocumentIds: files.map((f) => f.documentId)
        })
            .then((tagged) => {
                const titles = new Map(
                    tagged.map((t) => [t.documentId, t.title])
                );

                this.uploadedFiles = this.uploadedFiles.map((f) =>
                    titles.has(f.key)
                        ? { key: f.key, name: titles.get(f.key) }
                        : f
                );

                this.toast(
                    'Evidence attached',
                    `${files.length} file${files.length === 1 ? '' : 's'} attached and tagged.`,
                    'success'
                );
            })
            .catch((error) => {
                this.toast(
                    'Attached, but not renamed',
                    this.readError(error),
                    'warning',
                    'sticky'
                );
            });
    }

    // -----------------------------------------------------------------------
    // Submit
    // -----------------------------------------------------------------------

    handleSubmit() {
        this.saving = true;
        this.errorMessage = undefined;

        submitCancellation({
            bookingId: this._recordId,
            reason: this.reason
        })
            .then(() => {
                this.toast(
                    'Success',
                    'Booking cancellation request submitted successfully.',
                    'success'
                );

                return notifyRecordUpdateAvailable([{ recordId: this._recordId }]);
            })
            .then(() => {
                // Redirect to current Booking record
                this[NavigationMixin.Navigate]({
                    type: 'standard__recordPage',
                    attributes: {
                        recordId: this._recordId,
                        objectApiName: 'Booking__c',
                        actionName: 'view'
                    }
                });
            })
            .catch((error) => {
                this.errorMessage = this.readError(error);

                this.toast('Not saved', this.errorMessage, 'error', 'sticky');
            })
            .finally(() => {
                this.saving = false;
            });
    }

    toast(title, message, variant, mode) {
        this.dispatchEvent(
            new ShowToastEvent({
                title,
                message,
                variant,
                mode: mode || 'dismissable'
            })
        );
    }

    handleClose() {
        this.dispatchEvent(new CloseActionScreenEvent());
    }
}