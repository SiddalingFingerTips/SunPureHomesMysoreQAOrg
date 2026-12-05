import { LightningElement, api } from 'lwc';
import { CloseActionScreenEvent } from 'lightning/actions';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import getCredit from '@salesforce/apex/SalesCreditService.getCredit';
import correctCredit from '@salesforce/apex/SalesCreditService.correctCredit';
import NOT_ALLOWED from '@salesforce/label/c.Credit_Change_Not_Allowed';

const ROLES = ['Sales Co-ordinator', 'Sales Manager'];

export default class CreditCorrection extends LightningElement {
    _recordId;
    info;
    loading = true;
    saving = false;
    error;
    userId;
    role;
    reason = '';
    labels = { notAllowed: NOT_ALLOWED };
    activeUsers = { criteria: [{ fieldPath: 'IsActive', operator: 'eq', value: true }] };

    @api
    get recordId() { return this._recordId; }
    set recordId(value) {
        this._recordId = value;
        if (value) this.load();
    }

    async load() {
        this.loading = true;
        try {
            this.info = await getCredit({ recordId: this._recordId });
        } catch (e) {
            this.error = this.message(e);
        } finally {
            this.loading = false;
        }
    }

    get notAllowed() { return !this.loading && this.info && !this.info.allowed; }
    get showForm() { return !this.loading && this.info && this.info.allowed; }
    get roleOptions() { return ROLES.map((r) => ({ label: r, value: r })); }
    get currentCredit() {
        if (!this.info) return '';
        const who = this.info.creditToName || 'Nobody';
        return this.info.role ? `${who} (${this.info.role})` : who;
    }
    get currentReason() { return (this.info && this.info.reason) || '—'; }

    handleUser(event) { this.userId = event.detail.recordId; }
    handleRole(event) { this.role = event.detail.value; }
    handleReason(event) { this.reason = event.target.value; }

    async save() {
        const inputs = [...this.template.querySelectorAll('lightning-record-picker, lightning-combobox, lightning-textarea')];
        const valid = inputs.reduce((ok, el) => el.reportValidity() && ok, true);
        if (!valid || this.saving) return;
        this.saving = true;
        this.error = undefined;
        try {
            await correctCredit({ recordId: this._recordId, userId: this.userId, role: this.role, reason: this.reason });
            await notifyRecordUpdateAvailable([{ recordId: this._recordId }]);
            this.dispatchEvent(new ShowToastEvent({ title: 'Credit corrected', message: 'The change was saved and logged.', variant: 'success' }));
            this.close();
        } catch (e) {
            this.error = this.message(e);
        } finally {
            this.saving = false;
        }
    }

    close() { this.dispatchEvent(new CloseActionScreenEvent()); }

    message(e) {
        if (!e) return 'Unknown error';
        if (e.body && e.body.message) return e.body.message;
        return e.message || 'Unknown error';
    }
}