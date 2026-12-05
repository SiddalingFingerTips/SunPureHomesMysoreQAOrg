import { LightningElement, api } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getState from '@salesforce/apex/UnassignedLeadService.getStateFor';
import reassign from '@salesforce/apex/UnassignedLeadService.reassignFor';
import TITLE from '@salesforce/label/c.Unassigned_Leads_Title';
import COUNT from '@salesforce/label/c.Unassigned_Leads_Count';
import COORDINATOR from '@salesforce/label/c.Unassigned_Leads_Coordinator';
import CHOOSE from '@salesforce/label/c.Unassigned_Leads_Choose';
import REASSIGN from '@salesforce/label/c.Unassigned_Leads_Reassign';
import EMPTY from '@salesforce/label/c.Unassigned_Leads_Empty';
import DONE from '@salesforce/label/c.Unassigned_Leads_Done';
import AVAILABLE from '@salesforce/label/c.User_Availability_Available';
import UNAVAILABLE from '@salesforce/label/c.User_Availability_Unavailable';
import COL_NAME from '@salesforce/label/c.Unassigned_Leads_Col_Name';
import COL_PHONE from '@salesforce/label/c.Unassigned_Leads_Col_Phone';
import COL_SOURCE from '@salesforce/label/c.Unassigned_Leads_Col_Source';
import COL_PROJECT from '@salesforce/label/c.Unassigned_Leads_Col_Project';
import COL_CREATED from '@salesforce/label/c.Unassigned_Leads_Col_Created';
import INACTIVE_TITLE from '@salesforce/label/c.Inactive_Leads_Title';
import INACTIVE_EMPTY from '@salesforce/label/c.Inactive_Leads_Empty';
import COL_OWNER from '@salesforce/label/c.Inactive_Leads_Col_Owner';
import COL_STATUS from '@salesforce/label/c.Inactive_Leads_Col_Status';
import COL_OWNER_PROFILE from '@salesforce/label/c.Inactive_Leads_Col_Owner_Profile';
import COL_LAST from '@salesforce/label/c.Inactive_Leads_Col_Last_Activity';

/**
 * BRD 4: queue members / admins bulk-reassign leads to a Sales Coordinator.
 * mode UNASSIGNED (default): leads in the Unassigned bucket queue.
 * mode INACTIVE: open leads flagged Inactive (no activity / follow-up), with their current owner.
 */
const DATE_TIME = { day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' };

export default class UnassignedLeads extends LightningElement {
    @api mode = 'UNASSIGNED';
    get isInactive() { return this.mode === 'INACTIVE'; }
    get labels() {
        return { title: this.isInactive ? INACTIVE_TITLE : TITLE, coordinator: COORDINATOR, choose: CHOOSE,
                 empty: this.isInactive ? INACTIVE_EMPTY : EMPTY };
    }
    get columns() {
        return this.isInactive ? this.inactiveColumns : this.queueColumns;
    }
    inactiveColumns = [
        { label: COL_NAME, fieldName: 'url', type: 'url', typeAttributes: { label: { fieldName: 'name' }, target: '_self' } },
        { label: COL_OWNER, fieldName: 'owner' },
        { label: COL_OWNER_PROFILE, fieldName: 'ownerProfile' },
        { label: COL_STATUS, fieldName: 'status' },
        { label: COL_PHONE, fieldName: 'phone' },
        { label: COL_PROJECT, fieldName: 'project' },
        { label: COL_LAST, fieldName: 'lastActivity', type: 'date', typeAttributes: DATE_TIME }
    ];
    queueColumns = [
        { label: COL_NAME, fieldName: 'url', type: 'url', typeAttributes: { label: { fieldName: 'name' }, target: '_self' } },
        { label: COL_PHONE, fieldName: 'phone' },
        { label: COL_SOURCE, fieldName: 'source' },
        { label: COL_PROJECT, fieldName: 'project' },
        {
            label: COL_CREATED, fieldName: 'createdDate', type: 'date',
            typeAttributes: { day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' }
        }
    ];
    state = {};
    coordinatorId;
    selectedIds = [];
    saving = false;

    connectedCallback() {
        this.load();
    }

    async load() {
        try {
            this.state = await getState({ mode: this.mode });
        } catch (e) {
            this.state = {};
        }
        this.selectedIds = [];
    }

    get rows() {
        return (this.state.leads || []).map((l) => ({ ...l, url: '/' + l.id }));
    }
    get hasLeads() { return this.rows.length > 0; }
    get countText() { return COUNT.replace('{0}', this.rows.length); }
    get coordinatorOptions() {
        return (this.state.coordinators || []).map((c) => ({
            label: c.name + ' (' + (c.available ? AVAILABLE : UNAVAILABLE) + ')',
            value: c.userId
        }));
    }
    get reassignLabel() { return REASSIGN.replace('{0}', this.selectedIds.length); }
    get cannotReassign() { return this.saving || !this.coordinatorId || this.selectedIds.length === 0; }

    handleCoordinator(event) { this.coordinatorId = event.detail.value; }
    handleSelection(event) { this.selectedIds = event.detail.selectedRows.map((r) => r.id); }

    async handleReassign() {
        this.saving = true;
        try {
            const r = await reassign({ leadIds: this.selectedIds, coordinatorId: this.coordinatorId, mode: this.mode });
            const hasErrors = r.errors && r.errors.length;
            this.dispatchEvent(new ShowToastEvent({
                title: DONE.replace('{0}', r.assigned),
                message: hasErrors ? r.errors.join('\n') : '',
                variant: hasErrors ? 'warning' : 'success'
            }));
            await this.load();
        } catch (e) {
            this.dispatchEvent(new ShowToastEvent({
                title: (e && e.body && e.body.message) || String(e),
                variant: 'error'
            }));
        } finally {
            this.saving = false;
        }
    }
}