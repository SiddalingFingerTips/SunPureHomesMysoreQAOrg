// inventoryAppPage.js
import { LightningElement, wire, track ,api } from 'lwc';
import { CurrentPageReference } from 'lightning/navigation';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';


import getProjects from '@salesforce/apex/BookingSwapApproval.getProjects';
import getBlocks from '@salesforce/apex/BookingSwapApproval.getBlocks';
import getUnitsByBlock from '@salesforce/apex/BookingSwapApproval.getUnitsByBlock';
import getOpportunityProject from '@salesforce/apex/BookingSwapApproval.getOpportunityProject';
import assignUnitToBooking from '@salesforce/apex/BookingSwapApproval.assignUnitToBooking';

// ─── Status → CSS / icon map ───
const STATUS_CONFIG = {
    'Available': {
        cardClass: 'unit-card available',
        badgeClass: 'tt-badge badge-available',
        actionClass: 'tt-action action-available',
        actionLabel: 'Click to Select this Unit →',
        iconName: 'utility:home',
        ttStripClass: 'status-available',
        isClickable: true,
    },
    'Booked': {
        cardClass: 'unit-card booked',
        badgeClass: 'tt-badge badge-booked',
        actionClass: 'tt-action action-unavailable',
        actionLabel: 'Unit is Booked',
        iconName: 'utility:clock',
        ttStripClass: 'status-booked',
        isClickable: false,
    },
    'Blocked': {
        cardClass: 'unit-card blocked',
        badgeClass: 'tt-badge badge-blocked',
        actionClass: 'tt-action action-unavailable',
        actionLabel: 'Unit is Blocked',
        iconName: 'utility:ban',
        ttStripClass: 'status-blocked',
        isClickable: false,
    },
    'Not Open': {
        cardClass: 'unit-card notopen',
        badgeClass: 'tt-badge badge-notopen',
        actionClass: 'tt-action action-unavailable',
        actionLabel: 'Not Open for Sale',
        iconName: 'utility:lock',
        ttStripClass: 'status-notopen',
        isClickable: false,
    },
};

// ─── Helpers ───
function formatCost(value) {
    if (!value && value !== 0) return 'N/A';
    if (value >= 10000000) return '₹ ' + (value / 10000000).toFixed(2) + ' Cr';
    if (value >= 100000) return '₹ ' + (value / 100000).toFixed(2) + ' L';
    return '₹ ' + value.toLocaleString('en-IN');
}

function formatArea(value) {
    if (!value) return 'N/A';
    return value + ' sq.ft';
}

function padFloorNumber(name) {
    const match = (name || '').match(/\d+/);
    if (match) return String(match[0]).padStart(2, '0');
    return name ? name.substring(0, 2).toUpperCase() : '--';
}

/**
 * Picks the correct price field based on unit type:
 *   - Plot   → Total_Unit_Cost_plot__c
 *   - Villa  → Total_Value__c
 *   - Apartment (default) → Total_Value_ex_Registration_stamp_duty__c
 */
function resolveCostValue(unit) {
    const type = (unit.Unit_Type__c || '').toLowerCase();
    if (type.includes('plot')) return unit.Total_Unit_Cost_plot__c;
    if (type.includes('villa')) return unit.Total_Value__c;
    return unit.Total_Value_ex_Registration_stamp_duty__c;
}

export default class BookingSwapApproval extends NavigationMixin(LightningElement) {

     @api recordId;

    // ─── State ───
    opportunityId = '';
    opportunityProjectId = '';
    opportunityName = '';

    selectedProject = '';
    selectedBlock = '';
    selectedFloor = '';
    selectedUnitId = '';

    projectOptions = [];
    blockOptions = [];
    floorOptions = [];
    unitOptions = [];

    _allUnits = [];
    _allFloorsWithUnits = [];
    floorsWithUnits = [];

    selectedUnitData = null;
    selectedProjectName = '';
    selectedBlockName = '';

    showModal = false;
    showToast = false;
    toastMsg = '';
    _toastTimer;
    hideNotOpen = false;
    // NEW: Variable to track Swap Reason
    @track swapReason = '';

    // Flag to track if we've loaded opportunity data
    _opportunityDataLoaded = false;

   
    @wire(getOpportunityProject, { opportunityId: '$recordId' })
   wiredOpportunityProject({ error, data }) {
    console.log('wiredOpportunityProject recordId:', this.recordId);

    if (data) {
        console.log('Opportunity project result:', data);

        this.opportunityName = data.Name;
        this._opportunityDataLoaded = true;

        if (data.Project__c) {
            this.opportunityProjectId = data.Project__c;
            this.selectedProject = data.Project__c;
            this.selectedProjectName = data.Project__r?.Name || '';

            console.log('Setting opportunityProjectId:', this.opportunityProjectId);
            console.log('Selected project name:', this.selectedProjectName);

            this.loadProjects();
        }
    } else if (error) {
        console.error('Error loading opportunity project:', error);
        this._opportunityDataLoaded = true;
        this.handleError('Error loading opportunity project', error);
    }
}

    connectedCallback() {
        this._injectFonts();
    }
    
  
    _injectFonts() {
        if (document.getElementById('inv-gf')) return;
        const l = document.createElement('link');
        l.id = 'inv-gf';
        l.rel = 'stylesheet';
        l.href = 'https://fonts.googleapis.com/css2?family=Playfair+Display:wght@400;600;700&family=DM+Sans:wght@300;400;500;600;700&family=DM+Mono:wght@400;500&display=swap';
        document.head.appendChild(l);
    }

    // NEW: Handler for input change
    handleReasonChange(event) {
        this.swapReason = event.target.value;
    }

    // ══════════════════════════════════════════
    // DATA LOADING
    // ══════════════════════════════════════════

    loadOpportunityProject() {
        console.log('loadOpportunityProject called with ID:', this.recordId);

       // if (!this.recordId) return;

        getOpportunityProject({ opportunityId: this.recordId })
            .then(result => {
                console.log('Opportunity project result:', result);

                if (result) {
                    this.opportunityName = result.Name;

                    if (result.Project__c) {
                        this.opportunityProjectId = result.Project__c;
                        this.selectedProjectName = result.Project__r?.Name || '';

                        console.log('Setting opportunityProjectId:', this.opportunityProjectId);
                        console.log('Selected project name:', this.selectedProjectName);

                        return this.loadProjects();
                    }
                }
                this._opportunityDataLoaded = true;
                return Promise.resolve();
            })
            .catch(err => {
                console.error('Error loading opportunity project:', err);
                this._opportunityDataLoaded = true;
            });
    }

/*handleToggleNotOpen(event) {
    this.hideNotOpen = event.target.checked;
    this.applyFilters();
} */

handleToggleNotOpen(event) {
    this.hideNotOpen = event.target.checked;
    console.log('Toggle changed:', this.hideNotOpen);
    console.log('All floors before filter:', JSON.stringify(this._allFloorsWithUnits.map(f => ({
        floor: f.floorName,
        unitStatuses: f.units.map(u => u.Booking_Status__c)
    }))));
    this.applyFilters();
    console.log('Floors after filter:', this.floorsWithUnits.length);
}

    loadProjects() {
        console.log('loadProjects called');

        return getProjects()
            .then(data => {
                console.log('Projects loaded:', data);

                this.projectOptions = data.map(p => ({
                    label: p.Name,
                    value: p.Id,
                    selected: p.Id === this.opportunityProjectId
                }));

                console.log('Project options:', JSON.stringify(this.projectOptions));

                if (this.opportunityProjectId) {
                    const matchingProject = this.projectOptions.find(
                        p => p.value === this.opportunityProjectId
                    );

                    if (matchingProject) {
                        console.log('Found matching project:', matchingProject);
                        this.selectedProject = this.opportunityProjectId;
                        this.selectedProjectName = matchingProject.label;
                        this.loadBlocks();
                    } else {
                        console.log('No matching project found for ID:', this.opportunityProjectId);
                    }
                }

                this._opportunityDataLoaded = true;
                return data;
            })
            .catch(err => {
                console.error('Error loading projects:', err);
                this.handleError('Error loading projects', err);
                this._opportunityDataLoaded = true;
            });
    }

    loadBlocks() {
        console.log('loadBlocks called for project:', this.selectedProject);

        if (!this.selectedProject) {
            return Promise.resolve();
        }

        return getBlocks({ projectId: this.selectedProject })
            .then(data => {
                console.log('Blocks loaded:', data);
                this.blockOptions = data.map(b => ({ label: b.Name, value: b.Id }));
                return data;
            })
            .catch(err => this.handleError('Error loading blocks', err));
    }

    loadUnitsByBlock() {
        console.log('loadUnitsByBlock called for block:', this.selectedBlock);

        if (!this.selectedBlock) return;

        getUnitsByBlock({ blockId: this.selectedBlock })
            .then(data => {
                console.log('Units loaded:', data.length);
                this._allUnits = data;
                this.processUnitData(data);
            })
            .catch(err => this.handleError('Error loading units', err));
    }

    // ══════════════════════════════════════════
    // RENDER UPDATED CALLBACK
    // ══════════════════════════════════════════

    renderedCallback() {
        if (this.selectedProject) {
            console.log('renderedCallback - setting project select to:', this.selectedProject);

            setTimeout(() => {
                const projectSelect = this.template.querySelector('select[onchange="handleProjectChange"]');
                if (projectSelect) {
                    console.log('Found project select, current value:', projectSelect.value);
                    console.log('Setting to:', this.selectedProject);
                    projectSelect.value = this.selectedProject;

                    const event = new Event('change', { bubbles: true });
                    projectSelect.dispatchEvent(event);
                } else {
                    console.log('Project select not found in DOM');
                }
            }, 100);
        }
    }

    // ══════════════════════════════════════════
    // DATA PROCESSING
    // ══════════════════════════════════════════

    processUnitData(units) {
        const floorMap = new Map();
        const floorOpts = [];
        const floorSeen = new Set();
        const unitOpts = [];

        units.forEach(u => {
            const cfg = STATUS_CONFIG[u.Booking_Status__c] || STATUS_CONFIG['Not Open'];

            // ── Type-aware cost resolution ──
            const costValue = resolveCostValue(u);

            const enriched = {
                ...u,
                cardClass: cfg.cardClass,
                badgeClass: cfg.badgeClass,
                actionClass: cfg.actionClass,
                actionLabel: cfg.actionLabel,
                iconName: cfg.iconName,
                ttStripClass: cfg.ttStripClass,
                isClickable: cfg.isClickable,
                costDisplay: formatCost(costValue),
                siteAreaDisplay: formatArea(u.Site_Area__c),
                floorName: u.Floor__r?.Name || '',
                Unit_Type__c: u.Unit_Type__c || 'N/A',
                Facing__c: u.Facing__c || 'N/A',
            };

            // Floor grouping
            if (!floorMap.has(u.Floor__c)) {
                floorMap.set(u.Floor__c, {
                    floorId: u.Floor__c,
                    floorName: u.Floor__r?.Name || '',
                    floorNumber: padFloorNumber(u.Floor__r?.Name || ''),
                    units: [],
                });
            }
            floorMap.get(u.Floor__c).units.push(enriched);

            // Floor options (unique)
            if (!floorSeen.has(u.Floor__c)) {
                floorSeen.add(u.Floor__c);
                floorOpts.push({ label: u.Floor__r?.Name || u.Floor__c, value: u.Floor__c });
            }

            unitOpts.push({ label: u.Name, value: u.Id });
        });

        // Compute per-floor availability
        const floors = Array.from(floorMap.values()).map(f => {
            const avail = f.units.filter(u => u.Booking_Status__c === 'Available').length;
            const total = f.units.length;
            const pct = total ? Math.round((avail / total) * 100) : 0;
            return {
                ...f,
                availableCount: avail,
                availPct: pct,
                vBarStyle: `height:${pct}%;`,
            };
        });

        this.floorOptions = floorOpts;
        this.unitOptions = unitOpts;
        this._allFloorsWithUnits = floors;
        this.applyFilters();
    }

    // ══════════════════════════════════════════
    // FILTER HANDLERS
    // ══════════════════════════════════════════

    handleProjectChange(event) {
        console.log('handleProjectChange called with value:', event.target.value);

        this.selectedProject = event.target.value;
        this.selectedProjectName = this.projectOptions.find(o => o.value === this.selectedProject)?.label || '';
        this.resetFrom('project');

        if (this.selectedProject) {
            this.loadBlocks();
        }
    }

    handleBlockChange(event) {
        console.log('handleBlockChange called with value:', event.target.value);

        this.selectedBlock = event.target.value;
        this.selectedBlockName = this.blockOptions.find(o => o.value === this.selectedBlock)?.label || '';
        this.resetFrom('block');

        if (this.selectedBlock) {
            this.loadUnitsByBlock();
        }
    }

    handleFloorChange(event) {
        this.selectedFloor = event.target.value;
        this.selectedUnitId = '';
        this.rebuildUnitOptions();
        this.applyFilters();
    }

    handleUnitChange(event) {
        this.selectedUnitId = event.target.value;
        this.applyFilters();
    }

    resetFrom(level) {
        if (level === 'project') {
            this.selectedBlock = '';
            this.selectedFloor = '';
            this.selectedUnitId = '';
            this.blockOptions = [];
            this.floorOptions = [];
            this.unitOptions = [];
            this._allUnits = [];
            this._allFloorsWithUnits = [];
            this.floorsWithUnits = [];
        } else if (level === 'block') {
            this.selectedFloor = '';
            this.selectedUnitId = '';
            this.floorOptions = [];
            this.unitOptions = [];
            this._allUnits = [];
            this._allFloorsWithUnits = [];
            this.floorsWithUnits = [];
        }
    }

    rebuildUnitOptions() {
        let pool = this._allUnits;
        if (this.selectedFloor) {
            pool = pool.filter(u => u.Floor__c === this.selectedFloor);
        }
        this.unitOptions = pool.map(u => ({ label: u.Name, value: u.Id }));
    }

    applyFilters() {
    let floors = [...this._allFloorsWithUnits];

    // Step 1: Hide Not Open units if toggle is ON
    if (this.hideNotOpen) {
        floors = floors
            .map(f => {
                    const filteredUnits = f.units.filter(u => 
                    u.Booking_Status__c !== 'Not Open' && u.Booking_Status__c != null
                    );
                const avail = filteredUnits.filter(u => u.Booking_Status__c === 'Available').length;
                const total = filteredUnits.length;
                const pct = total ? Math.round((avail / total) * 100) : 0;
                return {
                    ...f,
                    units: filteredUnits,
                    availableCount: avail,
                    availPct: pct,
                    vBarStyle: `height:${pct}%;`,
                };
            })
            .filter(f => f.units.length > 0);
    }

    // Step 2: Floor filter
    if (this.selectedFloor) {
        floors = floors.filter(f => f.floorId === this.selectedFloor);
    }

    // Step 3: Unit filter
    if (this.selectedUnitId) {
        floors = floors
            .map(f => ({ ...f, units: f.units.filter(u => u.Id === this.selectedUnitId) }))
            .filter(f => f.units.length > 0);
    }

    this.floorsWithUnits = floors;
}

    // ══════════════════════════════════════════
    // COMPUTED GETTERS
    // ══════════════════════════════════════════

    get isBlockDisabled() { return !this.selectedProject; }
    get isFloorDisabled() { return !this.selectedBlock; }
    get isUnitDisabled() { return !this.selectedBlock; }

    get hasUnits() { return this._allUnits.length > 0; }

    get showEmptyState() {
        return this.floorsWithUnits.length === 0;
    }

    get emptyTitle() {
        if (!this.selectedProject) return 'Select a Project';
        if (!this.selectedBlock) return 'Select a Block';
        return 'No Units Found';
    }

    get emptySub() {
        if (!this.selectedProject) return 'Choose a project from the filter above to begin exploring live inventory.';
        if (!this.selectedBlock) return 'Select a block to load unit availability across all floors.';
        return 'No units match the current filter selection. Try adjusting your filters.';
    }

    get stats() {
        const all = this._allUnits;
        const total = all.length;
        const available = all.filter(u => u.Booking_Status__c === 'Available').length;
        const booked = all.filter(u => u.Booking_Status__c === 'Booked').length;
        const blocked = all.filter(u => u.Booking_Status__c === 'Blocked').length;
        const notopen = all.filter(u => !['Available', 'Booked', 'Blocked'].includes(u.Booking_Status__c)).length;
        const availPct = total ? Math.round((available / total) * 100) : 0;
        return { total, available, booked, blocked, notopen, availPct };
    }

    get availBarStyle() {
        return `width:${this.stats.availPct}%;`;
    }

    get selectedUnit() {
        return this.selectedUnitData;
    }

    /**
     * Dynamic label for the cost row in the confirm modal,
     * reflecting which price field is actually being shown.
     */
    get modalCostLabel() {
        const type = (this.selectedUnitData?.Unit_Type__c || '').toLowerCase();
        if (type.includes('plot')) return 'Total Plot Cost';
        if (type.includes('villa')) return 'Total Villa Value';
        return 'Total Value (ex. Reg & Stamp Duty)';
    }

    // ══════════════════════════════════════════
    // UNIT INTERACTION
    // ══════════════════════════════════════════

    handleUnitClick(event) {
        const unitId = event.currentTarget.dataset.id;
        const unitData = this.findUnit(unitId);
        if (!unitData || !unitData.isClickable) return;
        if (!this.recordId) {
            this.showToastMessage('No Booking linked. Please open this page from an Booking record.');
            return;
        }
        this.selectedUnitData = unitData;
        this.showModal = true;
    }

    findUnit(unitId) {
        for (const floor of this.floorsWithUnits) {
            const u = floor.units.find(u => u.Id === unitId);
            if (u) return u;
        }
        return null;
    }

    // ══════════════════════════════════════════
    // MODAL
    // ══════════════════════════════════════════

    handleOverlayClick(event) {
        if (event.target === event.currentTarget) this.closeModal();
    }

    closeModal() {
        this.showModal = false;
        this.selectedUnitData = null;
    }
     //Tost
     showToastfunction(title, message, variant) {
        const evt = new ShowToastEvent({
            title: title,
            message: message,
            variant: variant,
        });
        this.dispatchEvent(evt);
    }

    confirmAssign() {
        // NEW: Validation for Swap Reason
        if (!this.swapReason || this.swapReason.trim() === '') {
            this.showToastfunction('Error', 'Swap Reason is mandatory before saving.', 'error');
            return; // Stop execution if blank
        }
        const unit = this.selectedUnitData;
        if (!unit) return;

        assignUnitToBooking({
            oppId: this.recordId,
            projectId: this.selectedProject,
            blockId: this.selectedBlock,
            floorId: unit.Floor__c,
            unitId: unit.Id,
            swapReason: this.swapReason,
        })
            .then(() => {
           let title = 'Success!!';
            let message =`${unit.Name} successfully assigned to Booking.`;

            this.showToastfunction(title, message, 'success');
               // this.showToastMessage(`${unit.Name} successfully assigned to Booking.`);
                  this.closeModal();

              // setTimeout(() => {
        this[NavigationMixin.Navigate](
            {
                type: 'standard__recordPage',
                attributes: {
                    recordId: this.recordId,
                    objectApiName: 'Booking__c',
                    actionName: 'view',
                },
            },
            true
        );
    //}, 1000); // Wait 1 second so the user can see the toast
            })
            .catch(err => {
                this.closeModal();
                this.handleError('Failed to assign unit', err);
            });
    }

   

    // ══════════════════════════════════════════
    // TOAST
    // ══════════════════════════════════════════

    showToastMessage(msg) {
        clearTimeout(this._toastTimer);
        this.toastMsg = msg;
        this.showToast = true;
        this._toastTimer = setTimeout(() => { this.showToast = false; }, 4000);
    }

    // ══════════════════════════════════════════
    // ERROR
    // ══════════════════════════════════════════

    handleError(context, err) {
        const msg = err?.body?.message || err?.message || 'Unknown error';
        console.error(`[InventoryAppPage] ${context}:`, msg);
        this.showToastMessage(`${context}: ${msg}`);
    }
}