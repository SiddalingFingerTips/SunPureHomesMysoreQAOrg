import { LightningElement } from 'lwc';
import getClosuresData from '@salesforce/apex/FinanceDashboardController.getClosuresData';
import getCollectionsBookingDetails from '@salesforce/apex/FinanceDashboardController.getCollectionsBookingDetails';

const QUARTER_OPTIONS = [
    { label: 'Q1 (Jan-Mar)', value: '1', startMonth: 0 },
    { label: 'Q2 (Apr-Jun)', value: '2', startMonth: 3 },
    { label: 'Q3 (Jul-Sep)', value: '3', startMonth: 6 },
    { label: 'Q4 (Oct-Dec)', value: '4', startMonth: 9 }
];

const PAGE_SIZE = 10;

export default class FinanceDashboard extends LightningElement {
    filterMode = 'month'; // 'month' or 'quarter'

    monthInputValue;      // "YYYY-MM", bound to <input type="month">
    quarterYear;          // e.g. 2026, bound to the quarter year number input
    quarterValue = '1';   // '1'..'4', bound to the quarter <select>
    quarterOptions = QUARTER_OPTIONS;

    selectedMonth;   // "YYYY-MM-01" - period start sent to Apex
    periodMonths = 1; // 1 for month, 3 for quarter

    closureData = [];
    isLoading = false;
    errorMessage;
    lastUpdated;

    connectedCallback() {
        const today = new Date();
        const year = today.getFullYear();
        const month = String(today.getMonth() + 1).padStart(2, '0');
        this.monthInputValue = `${year}-${month}`;
        this.quarterYear = year;
        this.quarterValue = String(Math.floor(today.getMonth() / 3) + 1);
        this.selectedMonth = `${year}-${month}-01`;
        this.periodMonths = 1;
        this.loadData();
    }

    get isMonthMode() {
        return this.filterMode === 'month';
    }

    get isQuarterMode() {
        return this.filterMode === 'quarter';
    }

    get monthToggleClass() {
        return this.isMonthMode ? 'toggle-btn active' : 'toggle-btn';
    }

    get quarterToggleClass() {
        return this.isQuarterMode ? 'toggle-btn active' : 'toggle-btn';
    }

    handleModeChange(event) {
        this.filterMode = event.currentTarget.dataset.mode;
        this.applyPeriod();
    }

    handleMonthChange(event) {
        const value = event.target.value; // "YYYY-MM"
        if (!value) {
            return;
        }
        this.monthInputValue = value;
        this.applyPeriod();
    }

    handleQuarterYearChange(event) {
        this.quarterYear = event.target.value;
        this.applyPeriod();
    }

    handleQuarterValueChange(event) {
        this.quarterValue = event.target.value;
        this.applyPeriod();
    }

    applyPeriod() {
        if (this.isQuarterMode) {
            const q = QUARTER_OPTIONS.find((opt) => opt.value === this.quarterValue) || QUARTER_OPTIONS[0];
            const year = Number(this.quarterYear);
            const monthNum = String(q.startMonth + 1).padStart(2, '0');
            this.selectedMonth = `${year}-${monthNum}-01`;
            this.periodMonths = 3;
        } else {
            if (!this.monthInputValue) {
                return;
            }
            this.selectedMonth = `${this.monthInputValue}-01`;
            this.periodMonths = 1;
        }
        this.loadData();
    }

    handleRefresh() {
        const today = new Date();
        const year = today.getFullYear();
        const month = String(today.getMonth() + 1).padStart(2, '0');
        this.filterMode = 'month';
        this.monthInputValue = `${year}-${month}`;
        this.quarterYear = year;
        this.quarterValue = String(Math.floor(today.getMonth() / 3) + 1);
        this.selectedMonth = `${year}-${month}-01`;
        this.periodMonths = 1;
        this.loadData();
    }

    get refreshLabel() {
        return this.isLoading ? 'Refreshing…' : 'Refresh';
    }

    get refreshIconClass() {
        return this.isLoading ? 'refresh-icon spinning' : 'refresh-icon';
    }

    // ---- Row shape helper: every row gets expand/detail/pagination bookkeeping ----
    decorateRow(row) {
        return {
            ...row,
            expanded: false,
            chevron: '\u25b8', // ▸ collapsed / ▾ expanded (flipped in toggleClosureRow)
            detailRows: [],
            pagedDetailRows: [],
            detailLoading: false,
            detailError: undefined,
            detailLoaded: false,
            diffValClass: (row.diffValue >= 0) ? 'cls-kpi-val amber' : 'cls-kpi-val red',
            detailPage: 1,
            detailTotalPages: 1,
            detailIsFirstPage: true,
            detailIsLastPage: true,
            detailPaginationLabel: '',
            detailShowPagination: false
        };
    }

    // Recompute the paged slice + pagination labels for one row, from its full detailRows + detailPage
    paginateRow(row) {
        const totalPages = Math.max(1, Math.ceil(row.detailRows.length / PAGE_SIZE));
        const page = Math.min(row.detailPage || 1, totalPages);
        const start = (page - 1) * PAGE_SIZE;
        const pagedDetailRows = row.detailRows.slice(start, start + PAGE_SIZE);
        const pageStart = row.detailRows.length === 0 ? 0 : start + 1;
        const pageEnd = Math.min(page * PAGE_SIZE, row.detailRows.length);

        return {
            ...row,
            detailPage: page,
            pagedDetailRows,
            detailTotalPages: totalPages,
            detailIsFirstPage: page <= 1,
            detailIsLastPage: page >= totalPages,
            detailPaginationLabel: row.detailRows.length ? `${pageStart}-${pageEnd} of ${row.detailRows.length}` : '',
            detailShowPagination: totalPages > 1
        };
    }

    loadData() {
        if (!this.selectedMonth) {
            return;
        }
        this.isLoading = true;
        this.errorMessage = undefined;

        getClosuresData({ monthStart: this.selectedMonth, periodMonths: this.periodMonths })
            .then((closures) => {
                this.closureData = closures.map((r) => this.decorateRow(r));
                this.lastUpdated = new Date().toLocaleTimeString();
            })
            .catch((error) => {
                this.errorMessage = (error && error.body && error.body.message)
                    ? error.body.message
                    : 'Something went wrong while loading the dashboard.';
            })
            .finally(() => {
                this.isLoading = false;
            });
    }

    get hasError() {
        return !!this.errorMessage;
    }

    // ============================================================
    // Closures: expand/collapse + drill-down (booking-wise)
    // ============================================================
    toggleClosureRow(event) {
        const ownerId = event.currentTarget.dataset.id;
        const idx = this.closureData.findIndex((r) => r.ownerId === ownerId);
        if (idx === -1) {
            return;
        }
        const willExpand = !this.closureData[idx].expanded;

        this.closureData = this.closureData.map((r) =>
            r.ownerId === ownerId
                ? { ...r, expanded: willExpand, chevron: willExpand ? '\u25be' : '\u25b8' }
                : r
        );

        if (willExpand && !this.closureData[idx].detailLoaded) {
            this.loadClosureDetail(ownerId);
        }
    }
    loadClosureDetail(ownerId) {
        this.closureData = this.closureData.map((r) =>
            r.ownerId === ownerId ? { ...r, detailLoading: true, detailError: undefined } : r
        );

        getCollectionsBookingDetails({ monthStart: this.selectedMonth, ownerId, periodMonths: this.periodMonths })
            .then((result) => {
                this.closureData = this.closureData.map((r) => {
                    if (r.ownerId !== ownerId) {
                        return r;
                    }
                    const updated = { ...r, detailRows: result, detailLoading: false, detailLoaded: true, detailPage: 1 };
                    return this.paginateRow(updated);
                });
            })
            .catch((error) => {
                const msg = (error && error.body && error.body.message)
                    ? error.body.message
                    : 'Could not load booking details.';
                this.closureData = this.closureData.map((r) =>
                    r.ownerId === ownerId ? { ...r, detailError: msg, detailLoading: false } : r
                );
            });
    }

    // ---- Per-row (per Sales Rep) pagination for the detail table ----
    handleDetailPrevPage(event) {
        event.stopPropagation();
        const ownerId = event.currentTarget.dataset.id;
        this.closureData = this.closureData.map((r) => {
            if (r.ownerId !== ownerId) {
                return r;
            }
            if (r.detailPage <= 1) {
                return r;
            }
            return this.paginateRow({ ...r, detailPage: r.detailPage - 1 });
        });
    }

    handleDetailNextPage(event) {
        event.stopPropagation();
        const ownerId = event.currentTarget.dataset.id;
        this.closureData = this.closureData.map((r) => {
            if (r.ownerId !== ownerId) {
                return r;
            }
            if (r.detailPage >= r.detailTotalPages) {
                return r;
            }
            return this.paginateRow({ ...r, detailPage: r.detailPage + 1 });
        });
    }

    // ---- Closures summary tiles ----
    get closureTotals() {
        return this.closureData.reduce(
            (acc, row) => {
                acc.targetCount += row.targetCount || 0;
                acc.targetValue += row.targetValue || 0;
                acc.actualCount += row.actualCount || 0;
                acc.actualValue += row.actualValue || 0;
                return acc;
            },
            { targetCount: 0, targetValue: 0, actualCount: 0, actualValue: 0 }
        );
    }

    get closureDiffCount() {
        return this.closureTotals.targetCount - this.closureTotals.actualCount;
    }

    get closureDiffValue() {
        return this.closureTotals.targetValue - this.closureTotals.actualValue;
    }

    get closureDiffValueClass() {
        return this.closureDiffValue >= 0 ? 'kpi-value positive' : 'kpi-value negative';
    }

        get allExpanded() {
        return this.closureData.length > 0 && this.closureData.every((r) => r.expanded);
    }

    get expandAllLabel() {
        return this.allExpanded ? 'Collapse all' : 'Expand all';
    }

    onExpandAllToggle() {
        const shouldExpand = !this.allExpanded;

        this.closureData = this.closureData.map((r) => ({
            ...r,
            expanded: shouldExpand,
            chevron: shouldExpand ? '\u25be' : '\u25b8'
        }));

        if (shouldExpand) {
            // load details only for rows that haven't been loaded yet
            this.closureData
                .filter((r) => !r.detailLoaded && !r.detailLoading)
                .forEach((r) => this.loadClosureDetail(r.ownerId));
        }
    }
}