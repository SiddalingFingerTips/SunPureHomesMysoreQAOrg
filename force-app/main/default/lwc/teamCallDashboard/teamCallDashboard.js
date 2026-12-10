import { LightningElement, wire, track } from 'lwc';
import getTeamCallSummary from '@salesforce/apex/TeamCallDashboardController.getTeamCallSummary';
import getAgentCallDetails from '@salesforce/apex/TeamCallDashboardController.getAgentCallDetails';

const MAX_CHIPS = 4;

export default class TeamCallDashboard extends LightningElement {

    teamLead;
    coordinators = [];
    coordinatorSubtotal;
    grandTotal;
    error;

    @track showDetail    = false;
    @track detailLoading = false;
    @track detailRows    = [];
    @track detailTitle   = '';
    @track detailError;
    @track detailSearch  = '';

    @wire(getTeamCallSummary)
    wiredData({ data, error }) {
        if (data) {
            this.teamLead = this.decorateRow(data.teamLead, false);

            const coordinatorsWithCalls = data.coordinators.filter(r => r.summary.totalCalls > 0);

            let lowestConnectPct = null;
            if (coordinatorsWithCalls.length > 1) {
                const pctValues = coordinatorsWithCalls.map(r => r.summary.connectPercent);
                const minPct = Math.min(...pctValues);
                const maxPct = Math.max(...pctValues);
                lowestConnectPct = minPct < maxPct ? minPct : null;
            }

            this.coordinators = data.coordinators.map((row) => {
                const isLowest = row.summary.totalCalls > 0
                    && lowestConnectPct !== null
                    && row.summary.connectPercent === lowestConnectPct;
                return this.decorateRow(row, isLowest);
            });

            this.coordinatorSubtotal = data.coordinatorSubtotal;
            this.grandTotal = {
                ...data.grandTotal,
                barStyle: `width: ${data.grandTotal.connectPercent}%`
            };

            this.error = undefined;
        } else if (error) {
            this.error = error.body ? error.body.message : JSON.stringify(error);
            this.teamLead = undefined;
            this.coordinators = [];
            this.coordinatorSubtotal = undefined;
            this.grandTotal = undefined;
        }
    }

    decorateRow(row, isLowestConnect) {
        const initials = row.name
            ? row.name.split(' ').map(part => part[0]).slice(0, 2).join('').toUpperCase()
            : '?';

        const chips = (row.summary.statusCounts || [])
            .slice(0, MAX_CHIPS)
            .map((sc, idx) => ({
                key: `${row.userId}-${idx}`,
                label: `${this.toTitleCase(sc.status)} ${sc.count}`,
                cssClass: sc.isConnected ? 'chip chip-connected' : 'chip chip-missed'
            }));

        return {
            ...row,
            initials,
            isLowestConnect,
            rowClass: isLowestConnect ? 'table-row row-attention' : 'table-row',
            chips,
            barStyle: `width: ${row.summary.connectPercent}%`
        };
    }

    toTitleCase(str) {
        if (!str) {
            return '';
        }
        return str
            .split(' ')
            .map(w => w.charAt(0) + w.slice(1).toLowerCase())
            .join(' ');
    }

    async onRowClick(event) {
        const userId = event.currentTarget.dataset.userId;
        const name   = event.currentTarget.dataset.name;
        if (!userId) {
            return;
        }

        this.showDetail    = true;
        this.detailLoading = true;
        this.detailRows    = [];
        this.detailError   = undefined;
        this.detailSearch  = '';
        this.detailTitle   = name;

        try {
            const rows = await getAgentCallDetails({ userId });
            this.detailRows = rows || [];
        } catch (err) {
            this.detailError = err?.body?.message || err?.message || 'Failed to load call details';
        } finally {
            this.detailLoading = false;
        }
    }

    closeDetail() { this.showDetail = false; }
    stopProp(event) { event.stopPropagation(); }
    onDetailSearch(event) { this.detailSearch = (event.target.value || '').toLowerCase(); }

    get detailCount()    { return this.detailRows.length; }
    get hasDetailRows()  { return this.filteredDetailRows.length > 0; }
    get hasDetailError() { return !!this.detailError; }
    get noDetailRows()   { return !this.detailLoading && this.filteredDetailRows.length === 0 && !this.detailError; }

    get filteredDetailRows() {
        const q = this.detailSearch;
        const base = !q ? this.detailRows : this.detailRows.filter(r =>
            [r.name, r.phone, r.status, r.source, r.owner, r.response].some(v => (v || '').toLowerCase().includes(q)));
        return base.map((r) => ({
            ...r,
            statusCss:    r.isConnected ? 'chip chip-connected' : 'chip chip-missed',
            phoneShow:    r.phone    || '—',
            projectShow:  r.project  || '—',
            cityShow:     r.city     || '—',
            sourceShow:   r.source   || '—',
            responseShow: r.response || '—',
            ownerShow:    r.owner    || '—',
            dateShow:     r.dateShow || '—',
            durationShow: r.durationMinutes != null ? `${r.durationMinutes} min` : '—'
        }));
    }
}