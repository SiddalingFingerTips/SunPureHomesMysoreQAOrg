import { LightningElement, api, wire } from 'lwc';
import { getRecord, getFieldValue, getFieldDisplayValue, getRecordNotifyChange } from 'lightning/uiRecordApi';
import { CloseActionScreenEvent } from 'lightning/actions';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import saveCancellation from '@salesforce/apex/BookingCancelCalculatorController.saveCancellation';

import NAME_FIELD from '@salesforce/schema/Booking__c.Name';
import TCV_FIELD from '@salesforce/schema/Booking__c.Total_MileStone_Amount__c';
import PAID_FIELD from '@salesforce/schema/Booking__c.Total_MileStone_Paid_Amount__c';
import PROJECT_NAME_FIELD from '@salesforce/schema/Booking__c.Project__r.Name';
import TOWER_FIELD from '@salesforce/schema/Booking__c.Block_Wing_Tower__c';
import FLOOR_FIELD from '@salesforce/schema/Booking__c.Floor__c';
import UNIT_NAME_FIELD from '@salesforce/schema/Booking__c.Unit__r.Name';
import AGREEMENT_DATE_FIELD from '@salesforce/schema/Booking__c.Agreement_Date__c';

const FIELDS = [
    NAME_FIELD,
    TCV_FIELD,
    PAID_FIELD,
    PROJECT_NAME_FIELD,
    TOWER_FIELD,
    FLOOR_FIELD,
    UNIT_NAME_FIELD,
    AGREEMENT_DATE_FIELD
];

const INR = new Intl.NumberFormat('en-IN', {
    style: 'currency',
    currency: 'INR',
    minimumFractionDigits: 2,
    maximumFractionDigits: 2
});

// Only used to seed the rows when the booking already has an agreement date.
const DEFAULT_EXTRAS = [
    { label: 'Stamp Duty', amount: 0, waived: false },
    { label: 'Broker Fee', amount: 0, waived: false },
    { label: 'Other Deductions', amount: 0, waived: false }
];

export default class BookingCancelCalculator extends LightningElement {
    @api recordId;

    booking;
    loadError;

    cancellationPct = 10;
    cancellationOverride = null;
    waiveCancellation = false;

    gstPct = 18;
    gstOverride = null;
    waiveGst = false;

    extras = [];
    rowSeq = 0;
    extrasInitialized = false;

    financeRemark = '';
    remarkTouched = false;
    saving = false;

    @wire(getRecord, { recordId: '$recordId', fields: FIELDS })
    wiredBooking({ data, error }) {
        if (data) {
            this.booking = data;
            this.loadError = undefined;

            // Seed the deduction rows once, the first time the record loads.
            // If an agreement date is already present, restore the original
            // auto-populated rows; otherwise start empty. Later refreshes of
            // the wired record (e.g. after save) must not reset user edits.
            if (!this.extrasInitialized) {
                const agreementDate = getFieldValue(this.booking, AGREEMENT_DATE_FIELD);
                const hasAgreementDate = !(agreementDate === null || agreementDate === undefined || agreementDate === '');

                if (hasAgreementDate) {
                    this.extras = DEFAULT_EXTRAS.map((r, i) => ({ ...r, id: `d-${i}` }));
                    this.rowSeq = DEFAULT_EXTRAS.length;
                } else {
                    this.extras = [];
                    this.rowSeq = 0;
                }
                this.extrasInitialized = true;
            }
        } else if (error) {
            this.loadError = error?.body?.message || 'Unable to load the booking record.';
        }
    }

    // ---------- source values ----------
    get isLoaded() { return !!this.booking; }
    get bookingName() { return this.disp(NAME_FIELD); }
    get projectName() { return this.disp(PROJECT_NAME_FIELD); }
    get towerName() { return this.disp(TOWER_FIELD); }
    get floorName() { return this.disp(FLOOR_FIELD); }
    get unitName() { return this.disp(UNIT_NAME_FIELD); }
    get tcv() { return this.num(getFieldValue(this.booking, TCV_FIELD)); }
    get amountPaid() { return this.num(getFieldValue(this.booking, PAID_FIELD)); }

    get agreementDate() { return getFieldValue(this.booking, AGREEMENT_DATE_FIELD); }
    get hasAgreement() {
        const d = this.agreementDate;
        return !(d === null || d === undefined || d === '');
    }
    get fAgreementDate() { return this.disp(AGREEMENT_DATE_FIELD); }

    // Informational notice only — no longer used to hide the deduction rows/button.
    get showNoAgreementNotice() { return !this.hasAgreement; }

    // ---------- row 1: cancellation charge ----------
    get cancellationAmount() {
        if (this.cancellationOverride !== null) return this.cancellationOverride;
        return this.round(this.tcv * (this.num(this.cancellationPct) / 100));
    }
    get cancellationFinal() { return this.waiveCancellation ? 0 : this.cancellationAmount; }
    get cancellationRowClass() { return this.waiveCancellation ? 'row-waived' : ''; }

    // ---------- row 2: GST on the cancellation charge ----------
    get gstAmount() {
        if (this.gstOverride !== null) return this.gstOverride;
        return this.round(this.cancellationFinal * (this.num(this.gstPct) / 100));
    }
    get gstFinal() { return this.waiveGst ? 0 : this.gstAmount; }
    get gstRowClass() { return this.waiveGst ? 'row-waived' : ''; }
    get refundStatusLabel() { return this.refundable > 0 ? 'Pending' : 'Not Applicable'; }

    // ---------- deduction rows (now shown regardless of agreement date) ----------
    get extraRows() {
        return this.extras.map((r) => {
            const finalAmount = r.waived ? 0 : this.round(this.num(r.amount));
            return {
                ...r,
                finalAmount,
                formattedFinal: INR.format(finalAmount),
                rowClass: r.waived ? 'row-waived' : ''
            };
        });
    }
    get extrasTotal() {
        return this.round(this.extras.reduce((s, r) => s + (r.waived ? 0 : this.num(r.amount)), 0));
    }

    // ---------- totals ----------
    get totalCharges() { return this.round(this.cancellationFinal + this.gstFinal + this.extrasTotal); }
    get refundable() { return Math.max(0, this.round(this.amountPaid - this.totalCharges)); }
    get shortfall() { return Math.max(0, this.round(this.totalCharges - this.amountPaid)); }
    get isCapped() { return this.shortfall > 0; }

    get anyWaiver() {
        return this.waiveCancellation || this.waiveGst || this.extras.some((r) => r.waived);
    }
    get remarkMissing() { return !this.financeRemark.trim(); }
    get remarkError() { return this.remarkTouched && this.remarkMissing ? 'Finance remark is required.' : ''; }
    get saveDisabled() { return this.saving || !this.isLoaded || this.remarkMissing; }

    // ---------- display ----------
    get fTcv() { return INR.format(this.tcv); }
    get fPaid() { return INR.format(this.amountPaid); }
    get fCancellationFinal() { return INR.format(this.cancellationFinal); }
    get fGstFinal() { return INR.format(this.gstFinal); }
    get fTotalCharges() { return INR.format(this.totalCharges); }
    get fRefundable() { return INR.format(this.refundable); }
    get fShortfall() { return INR.format(this.shortfall); }
    get effectivePct() { return this.tcv ? this.round4((this.cancellationAmount / this.tcv) * 100) : 0; }

    // ---------- handlers: charge rows ----------
    handleCancellationPct(event) {
        this.cancellationPct = this.num(event.detail.value);
        this.cancellationOverride = null;
        this.gstOverride = null;
    }
    handleCancellationAmount(event) {
        this.cancellationOverride = this.round(this.num(event.detail.value));
        this.cancellationPct = this.effectivePct;
        this.gstOverride = null;
    }
    handleGstPct(event) {
        this.gstPct = this.num(event.detail.value);
        this.gstOverride = null;
    }
    handleGstAmount(event) {
        this.gstOverride = this.round(this.num(event.detail.value));
        this.gstPct = this.cancellationFinal
            ? this.round4((this.gstOverride / this.cancellationFinal) * 100)
            : 0;
    }
    handleWaiveCancellation(event) {
        this.waiveCancellation = event.detail.checked;
        this.gstOverride = null;
    }
    handleWaiveGst(event) { this.waiveGst = event.detail.checked; }

    // ---------- handlers: deduction rows ----------
    handleExtraLabel(event) { this.updateExtra(event, 'label', event.detail.value); }
    handleExtraAmount(event) { this.updateExtra(event, 'amount', this.num(event.detail.value)); }
    handleExtraWaiver(event) { this.updateExtra(event, 'waived', event.detail.checked); }
    updateExtra(event, key, value) {
        const id = event.currentTarget.dataset.id;
        this.extras = this.extras.map((r) => (r.id === id ? { ...r, [key]: value } : r));
    }
    handleDeleteRow(event) {
        const id = event.currentTarget.dataset.id;
        this.extras = this.extras.filter((r) => r.id !== id);
    }
    handleAddRow() {
        this.extras = [...this.extras, { id: `d-${this.rowSeq++}`, label: '', amount: 0, waived: false }];
    }

    handleRemark(event) {
        this.financeRemark = event.detail.value;
        this.remarkTouched = true;
    }
    handleRemarkBlur() { this.remarkTouched = true; }
    handleClose() { this.dispatchEvent(new CloseActionScreenEvent()); }

    // ---------- line items for persistence ----------
    get lineItems() {
        const lines = [
            {
                lineType: 'Cancellation Charge',
                particulars: 'Cancellation Charge',
                baseAmount: this.cancellationAmount,
                ratePercent: this.num(this.cancellationPct),
                waived: this.waiveCancellation,
                finalDeduction: this.cancellationFinal
            },
            {
                lineType: 'GST Adjustment',
                particulars: 'GST Adjustment',
                baseAmount: this.gstAmount,
                ratePercent: this.num(this.gstPct),
                waived: this.waiveGst,
                finalDeduction: this.gstFinal
            }
        ];

        this.extras.forEach((r) => {
            if (!r.label || !r.label.trim()) return;
            const amt = this.round(this.num(r.amount));
            lines.push({
                lineType: 'Other Deduction',
                particulars: r.label.trim(),
                baseAmount: amt,
                ratePercent: null,
                waived: r.waived,
                finalDeduction: r.waived ? 0 : amt
            });
        });

        return lines;
    }

    // ---------- save ----------
    async handleSave() {
        this.remarkTouched = true;
        if (this.remarkMissing) {
            this.template.querySelector('lightning-textarea')?.focus();
            return;
        }

        this.saving = true;
        try {
            await saveCancellation({
                payload: {
                    bookingId: this.recordId,
                    totalCancellationCharges: this.totalCharges,
                    refundableAmount: this.refundable,
                    financeRemark: this.financeRemark.trim(),
                    lines: this.lineItems
                }
            });

            getRecordNotifyChange([{ recordId: this.recordId }]);

            this.dispatchEvent(
                new ShowToastEvent({
                    title: 'Cancellation saved',
                    message: `Charges ${this.fTotalCharges} · refundable ${this.fRefundable}.`,
                    variant: 'success'
                })
            );
            this.dispatchEvent(new CloseActionScreenEvent());
        } catch (error) {
            this.dispatchEvent(
                new ShowToastEvent({
                    title: 'Save failed',
                    message: `Charges ${this.fTotalCharges} · refund ${this.fRefundable} · status ${this.refundStatusLabel}.`,
                    variant: 'error',
                    mode: 'sticky'
                })
            );
        } finally {
            this.saving = false;
        }
    }

    // ---------- utils ----------
    disp(field) {
        const v = getFieldDisplayValue(this.booking, field) ?? getFieldValue(this.booking, field);
        return v === null || v === undefined || v === '' ? '—' : v;
    }
    num(v) { const n = parseFloat(v); return isNaN(n) ? 0 : n; }
    round(v) { return Math.round((v + Number.EPSILON) * 100) / 100; }
    round4(v) { return Math.round((v + Number.EPSILON) * 10000) / 10000; }
}