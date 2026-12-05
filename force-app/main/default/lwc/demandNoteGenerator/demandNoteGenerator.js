import { LightningElement, api, wire, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { CloseActionScreenEvent } from 'lightning/actions';
import { refreshApex } from '@salesforce/apex';

import getEligibleMilestones from '@salesforce/apex/DemandNoteService.getEligibleMilestones';
import generateAndSendDemandNote from '@salesforce/apex/DemandNoteService.generateAndSendDemandNote';

const COLUMNS = [
    { label: 'Milestone',  fieldName: 'name',     type: 'text', wrapText: true },
    { label: 'Due Date',   fieldName: 'dueDate',  type: 'date-local',
        typeAttributes: { day: '2-digit', month: '2-digit', year: 'numeric' } },
    { label: 'Amount',     fieldName: 'amount',   type: 'currency',
        typeAttributes: { currencyCode: 'INR' }, cellAttributes: { alignment: 'right' } },
    { label: 'Interest',   fieldName: 'interest', type: 'currency',
        typeAttributes: { currencyCode: 'INR' }, cellAttributes: { alignment: 'right' } },
    { label: 'Status',     fieldName: 'status',   type: 'text' }
];

const PAGE_SIZE = 5;

export default class DemandNoteGenerator extends LightningElement {

    @api recordId;          // Booking__c Id (component invoked from Booking quick action)

    columns = COLUMNS;
    @track milestones = [];
    @track selectedIds = [];
    loading = false;
    loadingText = 'Loading milestones…';

    currentPage = 1;
    pageSize = PAGE_SIZE;

    wiredResult;

    // ---------- Wire ----------
    @wire(getEligibleMilestones, { bookingId: '$recordId' })
    wiredMilestones(result) {
        this.wiredResult = result;
        if (result.data) {
            this.milestones = result.data;
            // Reset to page 1 if data shrinks
            if (this.currentPage > this.totalPages) {
                this.currentPage = 1;
            }
        } else if (result.error) {
            this.showToast('Error', this.extractError(result.error), 'error');
        }
    }

    // ---------- Selection ----------
    handleRowSelection(event) {
        // Preserve selection across pages: merge currently-visible selection
        // with previously-selected IDs that are not on the current page.
        const visibleIds = this.pagedMilestones.map(m => m.id);
        const newlySelectedOnPage = event.detail.selectedRows.map(r => r.id);

        const preservedFromOtherPages = this.selectedIds.filter(id => !visibleIds.includes(id));
        this.selectedIds = [...preservedFromOtherPages, ...newlySelectedOnPage];
    }

    // ---------- Computed: visibility ----------
    get hasMilestones()  { return this.milestones && this.milestones.length > 0; }
    get noMilestones()   { return !this.loading && (!this.milestones || this.milestones.length === 0); }
    get selectedCount()  { return this.selectedIds.length; }
    get isSendDisabled() { return this.loading || this.selectedIds.length === 0; }

    // ---------- Computed: summary ----------
    get selectedTotalFormatted() {
        const total = this.milestones
            .filter(m => this.selectedIds.includes(m.id))
            .reduce((sum, m) => sum + (m.amount || 0) + (m.interest || 0), 0);
        return total.toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
    }

    get earliestDueFormatted() {
        const selected = this.milestones.filter(m => this.selectedIds.includes(m.id) && m.dueDate);
        if (selected.length === 0) return '—';
        const earliest = selected.reduce((min, m) => (m.dueDate < min ? m.dueDate : min), selected[0].dueDate);
        // dueDate comes through as 'YYYY-MM-DD' from date-local; format to dd/MM/yyyy
        const [y, mo, d] = earliest.split('-');
        return `${d}/${mo}/${y}`;
    }

    // ---------- Computed: pagination ----------
    get totalPages() {
        return Math.max(1, Math.ceil(this.milestones.length / this.pageSize));
    }

    get pagedMilestones() {
        const start = (this.currentPage - 1) * this.pageSize;
        return this.milestones.slice(start, start + this.pageSize);
    }

    get showPagination()  { return this.milestones.length > this.pageSize; }
    get isFirstPage()     { return this.currentPage <= 1; }
    get isLastPage()      { return this.currentPage >= this.totalPages; }
    get rangeStart()      { return (this.currentPage - 1) * this.pageSize + 1; }
    get rangeEnd() {
        const end = this.currentPage * this.pageSize;
        return end > this.milestones.length ? this.milestones.length : end;
    }

    handlePrev() { if (!this.isFirstPage) this.currentPage -= 1; }
    handleNext() { if (!this.isLastPage)  this.currentPage += 1; }

    // ---------- Actions ----------
    async handleGenerate() {
        if (this.selectedIds.length === 0) {
            this.showToast('Select milestones', 'Please select at least one milestone.', 'warning');
            return;
        }

        this.loading = true;
        this.loadingText = 'Generating PDF and sending email…';

        try {
            await generateAndSendDemandNote({
                bookingId:    this.recordId,
                milestoneIds: this.selectedIds
            });

            this.showToast(
                'Success',
                'Demand Note has been successfully shared with the customer.',
                'success'
            );

            // Refresh in case the user reopens the action shortly after, then close
            try { await refreshApex(this.wiredResult); } catch (e) { /* non-blocking */ }

            this.dispatchEvent(new CloseActionScreenEvent());

        } catch (err) {
            this.showToast('Error', this.extractError(err), 'error', 'sticky');
        } finally {
            this.loading = false;
        }
    }

    handleCancel() {
        this.dispatchEvent(new CloseActionScreenEvent());
    }

    // ---------- Helpers ----------
    extractError(err) {
        if (!err) return 'Unknown error';
        if (typeof err === 'string') return err;
        if (err.body) {
            if (err.body.message)        return err.body.message;
            if (Array.isArray(err.body)) return err.body.map(e => e.message).join(', ');
        }
        return err.message || 'Unknown error';
    }

    showToast(title, message, variant, mode) {
        this.dispatchEvent(new ShowToastEvent({
            title, message, variant, mode: mode || 'dismissable'
        }));
    }
}