import { LightningElement, wire } from 'lwc';

import getMyCallSummary
from '@salesforce/apex/UserCallDashboardController.getMyCallSummary';

import getMyCallSummaryMonthly
from '@salesforce/apex/UserCallDashboardController.getMyCallSummaryMonthly';

import getMyCallSummaryYearly
from '@salesforce/apex/UserCallDashboardController.getMyCallSummaryYearly';

import getMyCallDetailsByPeriod
from '@salesforce/apex/UserCallDashboardController.getMyCallDetailsByPeriod';

export default class UserCallDashboard extends LightningElement {

    todaySummary;
    monthSummary;
    yearSummary;
    error;

    activeTab = 'today';

    showDetail = false;
    detailLoading = false;
    allRows = [];
    detailError = null;
    searchTerm = '';
    rangeLabel = '';

    @wire(getMyCallSummary)
    wiredToday({ data, error }) {
        if (data) {
            this.todaySummary = data;
            this.error = undefined;
        } else if (error) {
            this.error = error.body ? error.body.message : JSON.stringify(error);
        }
    }

    @wire(getMyCallSummaryMonthly)
    wiredMonth({ data, error }) {
        if (data) {
            this.monthSummary = data;
            this.error = undefined;
        } else if (error) {
            this.error = error.body ? error.body.message : JSON.stringify(error);
        }
    }

    @wire(getMyCallSummaryYearly)
    wiredYear({ data, error }) {
        if (data) {
            this.yearSummary = data;
            this.error = undefined;
        } else if (error) {
            this.error = error.body ? error.body.message : JSON.stringify(error);
        }
    }

    get summary() {
        if (this.isToday) return this.todaySummary;
        if (this.isMonth) return this.monthSummary;
        return this.yearSummary;
    }

    get isToday() { return this.activeTab === 'today'; }
    get isMonth() { return this.activeTab === 'month'; }
    get isYear()  { return this.activeTab === 'year'; }

    get todayTabClass() { return `tab-btn${this.isToday ? ' tab-on' : ''}`; }
    get monthTabClass() { return `tab-btn${this.isMonth ? ' tab-on' : ''}`; }
    get yearTabClass()  { return `tab-btn${this.isYear ? ' tab-on' : ''}`; }

    get totalCallsLabel() {
        if (this.isToday) return 'Today Total Calls';
        if (this.isMonth) return 'Monthly Total Calls';
        return 'Yearly Total Calls';
    }

    onTodayTab() {
        this.activeTab = 'today';
    }

    onMonthTab() {
        this.activeTab = 'month';
    }

    onYearTab() {
        this.activeTab = 'year';
    }

    get detailRows() {
        const q = this.searchTerm;
        const base = !q ? this.allRows : this.allRows.filter(r =>
            [r.name, r.phone, r.source, r.status, r.owner]
                .some(v => (v || '').toLowerCase().includes(q)));
        return base.map(r => ({
            ...r,
            phoneShow:         r.phone  || '—',
            sourceShow:        r.source || '—',
            statusShow:        r.status || '—',
            ownerShow:         r.owner  || '—',
            dateShow:          r.dateShow || '—',
            durationShow:      r.durationMinutes != null ? `${r.durationMinutes} min` : '—',
            siteVisitTypeShow: r.siteVisitType || '—'
        }));
    }

    get totalCount()     { return this.allRows.length; }
    get filteredCount()  { return this.detailRows.length; }
    get hasDetailRows()  { return this.detailRows.length > 0; }
    get hasDetailError() { return !!this.detailError; }
    get noDetailRows()   { return !this.detailLoading && this.detailRows.length === 0 && !this.detailError; }

    async openDetail() {
        this.showDetail = true;
        this.detailLoading = true;
        this.detailError = null;
        this.searchTerm = '';
        try {
            const res = await getMyCallDetailsByPeriod({ period: this.activeTab });
            this.allRows = res.rows || [];
            this.rangeLabel = `${res.fromLabel} → ${res.toLabel}`;
        } catch (err) {
            this.detailError = err?.body?.message || err?.message || 'Failed to load call details';
        } finally {
            this.detailLoading = false;
        }
    }

    onSearch(e) {
        this.searchTerm = (e.target.value || '').toLowerCase();
    }

    closeDetail() {
        this.showDetail = false;
    }

    stopProp(e) {
        e.stopPropagation();
    }
}