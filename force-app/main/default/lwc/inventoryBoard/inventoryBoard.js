import { LightningElement, wire } from 'lwc';
import { refreshApex } from '@salesforce/apex';
import REFRESH from '@salesforce/label/c.Inventory_Refresh';
import UPDATED from '@salesforce/label/c.Inventory_Updated_At';
import ALL_TYPES from '@salesforce/label/c.Inventory_All_Types';
import { NavigationMixin } from 'lightning/navigation';
import getBoard from '@salesforce/apex/InventoryBoardController.getBoard';
import getUnits from '@salesforce/apex/InventoryBoardController.getUnits';

const ALL = '';
/** Live view: the board re-reads the inventory every minute while it is open (BRD 2.5 real-time). */
const AUTO_REFRESH_MS = 60000;
const slug = (v) => 'st-' + String(v || 'none').toLowerCase().replace(/[^a-z0-9]+/g, '-');
const natural = (a, b) => String(a || '').localeCompare(String(b || ''), undefined, { numeric: true, sensitivity: 'base' });

export default class InventoryBoard extends NavigationMixin(LightningElement) {
    board;
    error;
    loading = true;

    selectedProject;
    units = [];
    unitsLoading = false;

    filterBlock = ALL;
    filterFloor = ALL;
    filterStatus = ALL;
    searchText = '';
    /** Property type of the project cards shown (Villa / Plotted Development / Apartment...), ALL = every project. */
    filterType = ALL;

    refreshLabel = REFRESH;
    allTypesLabel = ALL_TYPES;
    updatedAt;
    wiredBoardResult;
    timer;

    connectedCallback() {
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this.timer = setInterval(() => this.refresh(), AUTO_REFRESH_MS);
    }

    disconnectedCallback() {
        clearInterval(this.timer);
    }

    get updatedText() {
        return this.updatedAt ? UPDATED.replace('{0}', this.updatedAt) : '';
    }

    stamp() {
        this.updatedAt = new Intl.DateTimeFormat(undefined, { hour: '2-digit', minute: '2-digit', second: '2-digit' }).format(new Date());
    }

    /** Re-reads the project counts and, when a project is open, its units (no cached data). */
    async refresh() {
        if (this.wiredBoardResult) await refreshApex(this.wiredBoardResult);
        if (this.selectedProject) {
            try {
                const rows = await getUnits({ projectId: this.selectedProject.id });
                this.units = [...rows].sort((a, b) => natural(a.block, b.block) || natural(a.floor, b.floor) || natural(a.name, b.name));
            } catch (e) {
                this.error = this.message(e);
            }
        }
        this.stamp();
    }

    handleRefresh() {
        this.refresh();
    }

    @wire(getBoard)
    wiredBoard(result) {
        this.wiredBoardResult = result;
        const { data, error } = result;
        if (data) {
            this.stamp();
            this.board = data;
            this.error = undefined;
        } else if (error) {
            this.error = this.message(error);
        }
        this.loading = false;
    }

    // ---------- project view
    get statuses() {
        return this.board ? this.board.statuses : [];
    }

    /** Projects of the selected property type. */
    get visibleProjects() {
        if (!this.board) return [];
        return this.filterType === ALL ? this.board.projects : this.board.projects.filter((p) => p.propertyType === this.filterType);
    }

    /** Buttons: All + every property type that has a project. */
    get typeOptions() {
        const types = [...new Set((this.board ? this.board.projects : []).map((p) => p.propertyType).filter((t) => t))].sort(natural);
        return [{ label: ALL_TYPES, value: ALL }, ...types.map((t) => ({ label: t, value: t }))];
    }

    get showTypeFilter() {
        return this.typeOptions.length > 2;
    }

    handleType(event) {
        this.filterType = event.detail.value;
    }

    get projectCards() {
        if (!this.board) return [];
        return this.visibleProjects.map((p) => {
            const pct = p.total ? Math.round((p.booked / p.total) * 10000) / 100 : 0;
            return {
                ...p,
                pctLabel: pct + '%',
                barStyle: `width:${Math.min(pct, 100)}%`,
                lines: this.statuses.map((s) => ({
                    key: s.value,
                    label: s.label,
                    count: (p.byStatus && p.byStatus[s.value]) || 0,
                    dotClass: 'dot ' + slug(s.value)
                }))
            };
        });
    }

    get hasProjects() {
        return this.projectCards.length > 0;
    }

    get totalProjects() {
        return this.visibleProjects.length;
    }

    get totalAvailable() {
        return this.visibleProjects.reduce((n, p) => n + p.available, 0);
    }

    get totalBooked() {
        return this.visibleProjects.reduce((n, p) => n + p.booked, 0);
    }

    get availableLabel() {
        return this.labelOf(this.board && this.board.availableStatus);
    }

    get bookedLabel() {
        return this.labelOf(this.board && this.board.bookedStatus);
    }

    labelOf(value) {
        const s = this.statuses.find((x) => x.value === value);
        return s ? s.label : value;
    }

    get showProjects() {
        return !this.selectedProject;
    }

    async handleViewUnits(event) {
        const id = event.currentTarget.dataset.id;
        this.selectedProject = this.board.projects.find((p) => p.id === id);
        this.filterBlock = ALL;
        this.filterFloor = ALL;
        this.filterStatus = ALL;
        this.searchText = '';
        this.units = [];
        this.unitsLoading = true;
        try {
            const rows = await getUnits({ projectId: id });
            this.units = [...rows].sort((a, b) => natural(a.block, b.block) || natural(a.floor, b.floor) || natural(a.name, b.name));
        } catch (e) {
            this.error = this.message(e);
        }
        this.unitsLoading = false;
    }

    handleBack() {
        this.selectedProject = undefined;
        this.units = [];
    }

    // ---------- unit view
    get blockOptions() {
        return this.options([...new Set(this.units.map((u) => u.block).filter(Boolean))].sort(natural), 'All Blocks');
    }

    get floorOptions() {
        const pool = this.units.filter((u) => !this.filterBlock || u.block === this.filterBlock);
        return this.options([...new Set(pool.map((u) => u.floor).filter(Boolean))].sort(natural), 'All Floors');
    }

    get statusOptions() {
        return [{ label: 'All Statuses', value: ALL }, ...this.statuses.map((s) => ({ label: s.label, value: s.value }))];
    }

    get showBlockFilter() {
        return this.blockOptions.length > 2;
    }

    get showFloorFilter() {
        return this.floorOptions.length > 2;
    }

    options(values, allLabel) {
        return [{ label: allLabel, value: ALL }, ...values.map((v) => ({ label: v, value: v }))];
    }

    get filteredUnits() {
        const term = this.searchText.trim().toLowerCase();
        const code = this.board ? this.board.currencyCode : undefined;
        return this.units
            .filter((u) => !this.filterBlock || u.block === this.filterBlock)
            .filter((u) => !this.filterFloor || u.floor === this.filterFloor)
            .filter((u) => !this.filterStatus || u.status === this.filterStatus)
            .filter((u) => !term || String(u.name).toLowerCase().includes(term))
            .map((u) => ({
                ...u,
                cardClass: 'unit ' + slug(u.status),
                statusLabel: this.labelOf(u.status) || '—',
                place: [u.block, u.floor].filter(Boolean).join(' · '),
                lines: u.details.map((d, i) => ({
                    key: u.id + '-' + i,
                    lineClass: d.isPrice ? 'unit-line price' : 'unit-line',
                    label: d.label,
                    value: d.value,
                    isCurrency: d.type === 'currency',
                    isNumber: d.type === 'double' || d.type === 'integer' || d.type === 'percent',
                    isText: !['currency', 'double', 'integer', 'percent'].includes(d.type),
                    currencyCode: code
                }))
            }));
    }

    get legend() {
        return this.statuses.map((s) => ({
            key: s.value,
            label: s.label,
            count: this.units.filter((u) => u.status === s.value).length,
            boxClass: 'box ' + slug(s.value),
            chipClass: 'legend-chip' + (this.filterStatus === s.value ? ' active' : '')
        }));
    }

    get unitCountLabel() {
        const shown = this.filteredUnits.length;
        return shown === this.units.length ? `${shown} units` : `${shown} of ${this.units.length} units`;
    }

    get noUnits() {
        return !this.unitsLoading && this.filteredUnits.length === 0;
    }

    handleBlock(e) {
        this.filterBlock = e.detail.value;
        this.filterFloor = ALL;
    }

    handleFloor(e) {
        this.filterFloor = e.detail.value;
    }

    handleStatus(e) {
        this.filterStatus = e.detail.value;
    }

    handleLegend(e) {
        const v = e.currentTarget.dataset.value;
        this.filterStatus = this.filterStatus === v ? ALL : v;
    }

    handleSearch(e) {
        this.searchText = e.target.value || '';
    }

    handleOpenUnit(e) {
        this[NavigationMixin.Navigate]({
            type: 'standard__recordPage',
            attributes: { recordId: e.currentTarget.dataset.id, objectApiName: 'Unit__c', actionName: 'view' }
        });
    }

    message(e) {
        return (e && e.body && e.body.message) || (e && e.message) || 'Something went wrong';
    }
}