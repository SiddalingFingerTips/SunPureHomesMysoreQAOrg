import { LightningElement, wire } from 'lwc';
import { refreshApex } from '@salesforce/apex';
import getReceiptMatrix from '@salesforce/apex/ReceiptMatrixController.getReceiptMatrix';

const MONTH_OPTIONS = [
    { label: 'January', value: '1' },
    { label: 'February', value: '2' },
    { label: 'March', value: '3' },
    { label: 'April', value: '4' },
    { label: 'May', value: '5' },
    { label: 'June', value: '6' },
    { label: 'July', value: '7' },
    { label: 'August', value: '8' },
    { label: 'September', value: '9' },
    { label: 'October', value: '10' },
    { label: 'November', value: '11' },
    { label: 'December', value: '12' }
];

const PAGE_SIZE = 10;

export default class receiptMatrix extends LightningElement {
    monthOptions = MONTH_OPTIONS;

    selectedMonth = new Date().getMonth() + 1;
    selectedYear = new Date().getFullYear();

    isLoading = false;
    error;
    wiredResult;

    dayHeaders = [];
    allRows = [];
    currentPage = 1;

    get selectedMonthStr() {
        return String(this.selectedMonth);
    }
    get selectedYearStr() {
        return String(this.selectedYear);
    }

    get yearOptions() {
        const current = new Date().getFullYear();
        const years = [];
        for (let y = current + 2; y >= current - 5; y--) {
            years.push({ label: String(y), value: String(y) });
        }
        return years;
    }

    @wire(getReceiptMatrix, { monthNumber: '$selectedMonth', yearNumber: '$selectedYear' })
    wiredMatrix(value) {
        this.wiredResult = value;
        const { data, error } = value;
        this.isLoading = false;

        if (data) {
            this.dayHeaders = data.days.map((isoDate) => ({
                key: isoDate,
                label: this.formatDayLabel(isoDate)
            }));

            this.allRows = data.rows.map((row) => ({
                key: row.bookingId,
                project: row.project,
                sr: row.sr,
                unitNo: row.unitNo,
                customerName: row.customerName,
                totalDisplay: this.formatAmount(row.receivedTotal),
                cells: row.dailyAmounts.map((amt, idx) => ({
                    key: `${row.bookingId}-${data.days[idx]}`,
                    display: amt ? this.formatAmount(amt) : ''
                }))
            }));
            this.error = undefined;
            this.currentPage = 1;
        } else if (error) {
            this.error = error;
            this.dayHeaders = [];
            this.allRows = [];
        }
    }

    formatDayLabel(isoDate) {
        const parts = isoDate.split('-');
        return `${parts[1]}/${parts[2]}`;
    }

    formatAmount(value) {
        if (!value) {
            return '-';
        }
        return Number(value).toLocaleString('en-IN', {
            minimumFractionDigits: 2,
            maximumFractionDigits: 2
        });
    }

    handleMonthChange(event) {
        this.selectedMonth = Number(event.detail.value);
    }

    handleYearChange(event) {
        this.selectedYear = Number(event.detail.value);
    }

    handleRefresh() {
        const now = new Date();
        const nowMonth = now.getMonth() + 1;
        const nowYear = now.getFullYear();

        const alreadyOnCurrentMonth = this.selectedMonth === nowMonth && this.selectedYear === nowYear;
        this.selectedMonth = nowMonth;
        this.selectedYear = nowYear;

        this.isLoading = true;
        if (alreadyOnCurrentMonth) {
            refreshApex(this.wiredResult).finally(() => {
                this.isLoading = false;
            });
        }
    }

    // ---- Pagination ----
    get totalPages() {
        return Math.max(1, Math.ceil(this.allRows.length / PAGE_SIZE));
    }

    get rows() {
        const start = (this.currentPage - 1) * PAGE_SIZE;
        return this.allRows.slice(start, start + PAGE_SIZE);
    }

    get isFirstPage() {
        return this.currentPage <= 1;
    }

    get isLastPage() {
        return this.currentPage >= this.totalPages;
    }

    get paginationLabel() {
        if (this.allRows.length === 0) {
            return '';
        }
        const start = (this.currentPage - 1) * PAGE_SIZE + 1;
        const end = Math.min(this.currentPage * PAGE_SIZE, this.allRows.length);
        return `${start}-${end} of ${this.allRows.length}`;
    }

    handlePrevPage() {
        if (!this.isFirstPage) {
            this.currentPage -= 1;
        }
    }

    handleNextPage() {
        if (!this.isLastPage) {
            this.currentPage += 1;
        }
    }

    get hasRows() {
        return this.rows && this.rows.length > 0;
    }

    get monthLabel() {
        const found = MONTH_OPTIONS.find((mo) => Number(mo.value) === Number(this.selectedMonth));
        const name = found ? found.label : '';
        return `RECEIPT DETAILS (${name.toUpperCase()} ${this.selectedYear})`;
    }

    get rowCountLabel() {
        return this.allRows.length === 1 ? '1 booking' : `${this.allRows.length} bookings`;
    }
}