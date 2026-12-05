import { LightningElement, api, wire } from 'lwc';
import { CloseActionScreenEvent } from 'lightning/actions';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getSignerPreview from '@salesforce/apex/LeegalityESignService.getSignerPreview';
import sendForESign from '@salesforce/apex/LeegalityESignService.sendForESign';

export default class SendForEsign extends LightningElement {
    @api recordId;

    preview = {};
    loadError;
    isLoading = true;
    isSending = false;

    // Single source of truth — exactly ONE head signs:
    // true  -> Business Head (default)
    // false -> Finance Head
    includeBusinessHead = true;

    @wire(getSignerPreview, { bookingId: '$recordId' })
    wiredPreview({ error, data }) {
        this.isLoading = false;
        if (data) {
            this.preview = data;
            this.loadError = undefined;
        } else if (error) {
            this.loadError = this.reduceError(error);
        }
    }

    get includeFinanceHead() {
        return !this.includeBusinessHead;
    }

    // Owner (1) + exactly one head (2) -> applicants always start at 3
    get applicantRows() {
        return (this.preview.applicants || []).map((name, i) => ({
            key: 'app' + i,
            seq: i + 3,
            name
        }));
    }

    get businessHeadStep() {
        return this.includeBusinessHead ? '2' : '–';
    }

    get financeHeadStep() {
        return this.includeBusinessHead ? '–' : '2';
    }

    get businessHeadLabel() {
        return 'Business Head — ' + (this.preview.businessHeadName || 'Not configured');
    }

    get financeHeadLabel() {
        return 'Finance Head — ' + (this.preview.financeHeadName || 'Not configured');
    }

    get sendDisabled() {
        return this.isLoading || this.isSending || !!this.loadError;
    }

    // Both toggles drive the same flag, so checking one always unchecks the other
    handleBusinessHeadToggle(event) {
        this.includeBusinessHead = event.target.checked;
    }

    handleFinanceHeadToggle(event) {
        this.includeBusinessHead = !event.target.checked;
    }

    handleCancel() {
        this.dispatchEvent(new CloseActionScreenEvent());
    }

    async handleSend() {
        this.isSending = true;
        try {
            const documentId = await sendForESign({
                bookingId: this.recordId,
                includeBusinessHead: this.includeBusinessHead
            });
            this.dispatchEvent(new ShowToastEvent({
                title: 'eSign request sent',
                message: 'Leegality Document ID: ' + documentId,
                variant: 'success'
            }));
            this.dispatchEvent(new CloseActionScreenEvent());
        } catch (error) {
            this.dispatchEvent(new ShowToastEvent({
                title: 'eSign request failed',
                message: this.reduceError(error),
                variant: 'error',
                mode: 'sticky'
            }));
        } finally {
            this.isSending = false;
        }
    }

    reduceError(error) {
        if (error?.body?.message) return error.body.message;
        if (Array.isArray(error?.body)) return error.body.map(e => e.message).join(', ');
        return error?.message || 'Unknown error';
    }
}