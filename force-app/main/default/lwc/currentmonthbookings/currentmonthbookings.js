import { LightningElement, wire, track } from 'lwc';
import { refreshApex } from '@salesforce/apex';
import getPreBookingsForMonth from '@salesforce/apex/CurrentMonthBookingCtrl.getPreBookingsForMonth';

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

export default class CurrentMonthBookings extends LightningElement {
    @track bookings = [];
    error;
    isLoading = false;

    // defaults to the current month/year on load
    selectedMonth = new Date().getMonth() + 1;
    selectedYear = new Date().getFullYear();

    wiredResult; // keeps the raw @wire response so refreshApex() can reload it

    monthOptions = MONTH_OPTIONS;

    // lightning-combobox works with string values, so expose string
    // versions for binding while keeping the numeric fields for Apex.
    get selectedMonthStr() {
        return String(this.selectedMonth);
    }
    get selectedYearStr() {
        return String(this.selectedYear);
    }

    // 5 years back / 2 years forward, latest first
    get yearOptions() {
        const current = new Date().getFullYear();
        const years = [];
        for (let y = current + 2; y >= current - 5; y--) {
            years.push({ label: String(y), value: String(y) });
        }
        return years;
    }

    @wire(getPreBookingsForMonth, { monthNumber: '$selectedMonth', yearNumber: '$selectedYear' })
    wiredBookings(value) {
        this.wiredResult = value;
        const { data, error } = value;
        this.isLoading = false;
        if (data) {
            this.bookings = data.map((row) => ({
                ...row,
                kycReceivedClass: this.chkClass(row.kycReceived),
                bookingFormReceivedClass: this.chkClass(row.bookingFormReceived),
                bookingAmountReceivedClass: this.chkClass(row.bookingAmountReceived),
                saAmountReceivedClass: this.chkClass(row.saAmountReceived),
                agreementPreparedClass: this.chkClass(row.agreementPrepared),
                agreementSentClass: this.chkClass(row.agreementSent),
                agreementSignedClass: this.chkClass(row.agreementSigned)
            }));
            this.error = undefined;
        } else if (error) {
            this.error = error;
            this.bookings = [];
        }
    }

    chkClass(isChecked) {
        return isChecked ? 'chk chk-yes' : 'chk chk-no';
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

        // Snap back to the current month whenever Refresh is clicked.
        const alreadyOnCurrentMonth = this.selectedMonth === nowMonth && this.selectedYear === nowYear;
        this.selectedMonth = nowMonth;
        this.selectedYear = nowYear;

        this.isLoading = true;
        if (alreadyOnCurrentMonth) {
            // params didn't change, so the wire won't auto-refire -
            // force a fresh (non-cached) read instead.
            refreshApex(this.wiredResult).finally(() => {
                this.isLoading = false;
            });
        }
        // if params DID change, changing selectedMonth/selectedYear above
        // already re-triggers the reactive @wire, and wiredBookings()
        // will flip isLoading back to false once data arrives.
    }

    get recordCount() {
        return this.bookings.length;
    }

    get recordCountLabel() {
        return this.recordCount === 1 ? '1 booking' : `${this.recordCount} bookings`;
    }

    get hasBookings() {
        return this.bookings && this.bookings.length > 0;
    }

    get monthLabel() {
        const found = MONTH_OPTIONS.find((m) => Number(m.value) === Number(this.selectedMonth));
        const monthName = found ? found.label : '';
        return `NEW BOOKINGS OF THE MONTH (${monthName.toUpperCase()} ${this.selectedYear})`;
    }

    // ---- Totals row -------------------------------------------------
    get totalValue() {
        return this.sum('value');
    }
    get totalReceivableOnBooking() {
        return this.sum('receivableOnBooking');
    }
    get totalReceivableOnSA() {
        return this.sum('receivableOnSA');
    }
    get totalReceivedOnBooking() {
        return this.sum('receivedOnBooking');
    }
    get totalReceivedOnSA() {
        return this.sum('receivedOnSA');
    }
    get totalBalanceOnBooking() {
        return this.sum('balanceOnBooking');
    }
    get totalBalanceOnSA() {
        return this.sum('balanceOnSA');
    }

    sum(field) {
        return this.bookings.reduce((acc, row) => acc + (Number(row[field]) || 0), 0);
    }
}