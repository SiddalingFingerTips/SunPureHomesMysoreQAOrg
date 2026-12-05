import { LightningElement } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getState from '@salesforce/apex/UserAvailabilityService.getState';
import setAvailability from '@salesforce/apex/UserAvailabilityService.setAvailability';
import setWorking from '@salesforce/apex/UserAvailabilityService.setWorking';
import ADMIN_TITLE from '@salesforce/label/c.User_Availability_Admin_Title';
import AVAILABLE from '@salesforce/label/c.User_Availability_Available';
import OFFLINE from '@salesforce/label/c.User_Availability_Offline';
import WORKING from '@salesforce/label/c.User_Availability_Working';
import ON_LEAVE from '@salesforce/label/c.User_Availability_On_Leave';
import SAVED from '@salesforce/label/c.User_Availability_Saved';
import WORKING_SAVED from '@salesforce/label/c.User_Availability_Working_Saved';
import COL_WORKING from '@salesforce/label/c.User_Availability_Col_Working';
import STATUS from '@salesforce/label/c.User_Availability_Status';
import COL_NAME from '@salesforce/label/c.User_Availability_Col_Name';
import COL_USERNAME from '@salesforce/label/c.User_Availability_Col_Username';
import COL_MANAGER from '@salesforce/label/c.User_Availability_Col_Manager';
import COL_PROFILE from '@salesforce/label/c.User_Availability_Col_Profile';
import COL_AVAILABILITY from '@salesforce/label/c.User_Availability_Col_Availability';
import FILTER_PROFILE from '@salesforce/label/c.User_Availability_Filter_Profile';
import ALL_PROFILES from '@salesforce/label/c.User_Availability_All_Profiles';
import FIRST from '@salesforce/label/c.User_Availability_First';
import PREVIOUS from '@salesforce/label/c.User_Availability_Previous';
import NEXT from '@salesforce/label/c.User_Availability_Next';
import LAST from '@salesforce/label/c.User_Availability_Last';
import PAGE from '@salesforce/label/c.User_Availability_Page';

const ALL = '__all__';

/**
 * BRD 4.1 User Availability.
 *  - Round Robin members: one status strip with the Working / On Leave and Available / Offline
 *    toggles and a green / red status icon.
 *  - Managers / admins: table of their team (all members for admins) with the same
 *    two toggles, profile filter and paging.
 *  On Leave switches the user Offline and locks the Availability toggle; Working again
 *  switches them back to Available.
 */
export default class UserAvailability extends LightningElement {
    labels = {
        status: STATUS, adminTitle: ADMIN_TITLE, available: AVAILABLE,
        offline: OFFLINE, working: WORKING, onLeave: ON_LEAVE,
        colName: COL_NAME, colUsername: COL_USERNAME, colManager: COL_MANAGER, colProfile: COL_PROFILE,
        colWorking: COL_WORKING, colAvailability: COL_AVAILABILITY, filterProfile: FILTER_PROFILE,
        first: FIRST, previous: PREVIOUS, next: NEXT, last: LAST
    };
    state;
    error;
    saving = false;
    profileFilter = ALL;
    page = 1;

    connectedCallback() {
        this.load();
    }

    // ---------------------------------------------------------------- own status strip

    get meOn() {
        return !!(this.state && this.state.me && this.state.me.available);
    }
    get meIconName() { return this.meOn ? 'utility:check' : 'utility:close'; }
    get meIconClass() { return 'status-icon ' + (this.meOn ? 'on' : 'off'); }
    get meWorking() {
        return !!(this.state && this.state.me && this.state.me.working);
    }
    /** Availability cannot be switched while on Leave. */
    get meAvailDisabled() { return this.saving || !this.meWorking; }

    // ---------------------------------------------------------------- admin table

    get profileOptions() {
        const names = [...new Set(((this.state && this.state.team) || []).map((m) => m.profile).filter((p) => p))].sort();
        return [{ label: ALL_PROFILES, value: ALL }, ...names.map((p) => ({ label: p, value: p }))];
    }

    get filteredRows() {
        const team = (this.state && this.state.team) || [];
        return this.profileFilter === ALL ? team : team.filter((m) => m.profile === this.profileFilter);
    }

    get pageSize() {
        return (this.state && this.state.pageSize) || this.filteredRows.length || 1;   // from Lead SLA Setting
    }

    get pageCount() {
        return Math.max(1, Math.ceil(this.filteredRows.length / this.pageSize));
    }

    get pageRows() {
        const start = (this.page - 1) * this.pageSize;
        return this.filteredRows.slice(start, start + this.pageSize).map((m) => ({
            ...m,
            rowClass: m.available ? 'row-on' : 'row-off',
            availDisabled: this.saving || !m.working
        }));
    }

    get pageText() {
        return PAGE.replace('{0}', this.page).replace('{1}', this.pageCount);
    }
    get onFirst() { return this.page <= 1; }
    get onLast() { return this.page >= this.pageCount; }

    handleFilter(event) {
        this.profileFilter = event.detail.value;
        this.page = 1;
    }
    firstPage() { this.page = 1; }
    prevPage() { if (this.page > 1) this.page -= 1; }
    nextPage() { if (this.page < this.pageCount) this.page += 1; }
    lastPage() { this.page = this.pageCount; }

    // ---------------------------------------------------------------- server

    async load() {
        try {
            this.state = await getState();
            this.error = undefined;
            if (this.page > this.pageCount) this.page = this.pageCount;
        } catch (e) {
            this.error = this.message(e);
        }
    }

    async handleToggle(event) {
        const userId = event.target.dataset.id;
        const value = event.target.checked;
        const isWorking = event.target.dataset.kind === 'working';
        this.saving = true;
        try {
            this.state = isWorking
                ? await setWorking({ userId, working: value })
                : await setAvailability({ userId, available: value });
            this.error = undefined;
            this.dispatchEvent(new ShowToastEvent({ title: isWorking ? WORKING_SAVED : SAVED, variant: 'success' }));
            // Availability follows a Working change in a deferred (future) update: pick it up.
            // eslint-disable-next-line @lwc/lwc/no-async-operation
            if (isWorking) setTimeout(() => this.load(), 1500);
        } catch (e) {
            this.error = this.message(e);
            await this.load();
        } finally {
            this.saving = false;
        }
    }

    message(e) {
        return (e && e.body && e.body.message) || (e && e.message) || String(e);
    }
}