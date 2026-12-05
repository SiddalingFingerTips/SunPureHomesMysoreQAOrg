import { LightningElement, api, wire } from 'lwc';
import { getRecord } from 'lightning/uiRecordApi';
import { NavigationMixin } from 'lightning/navigation';
import getActivities from '@salesforce/apex/OpportunityActivityService.getActivities';
import LAST_MODIFIED from '@salesforce/schema/Opportunity.LastModifiedDate';
import TITLE from '@salesforce/label/c.OAT_Title';
import UPCOMING from '@salesforce/label/c.OAT_Upcoming';
import NONE from '@salesforce/label/c.OAT_None';
import ALL from '@salesforce/label/c.OAT_All';
import CALLS from '@salesforce/label/c.OAT_Calls';
import EMAILS from '@salesforce/label/c.OAT_Emails';
import TASKS from '@salesforce/label/c.OAT_Tasks';
import REFRESH from '@salesforce/label/c.OAT_Refresh';
import OVERDUE from '@salesforce/label/c.OAT_Overdue';
import DUE from '@salesforce/label/c.OAT_Due';
import BY from '@salesforce/label/c.OAT_By';
import SHOW_MORE from '@salesforce/label/c.OAT_Show_Details';
import SHOW_LESS from '@salesforce/label/c.OAT_Hide_Details';
import ERROR from '@salesforce/label/c.OAT_Error';

const ICONS = { Call: 'standard:log_a_call', Email: 'standard:email', Task: 'standard:task', Event: 'standard:event' };

/**
 * Activity timeline on the Opportunity page: the Lead's calls, emails, tasks and events
 * plus anything logged on the Opportunity. Upcoming & Overdue first, then history by month.
 */
export default class OpportunityActivityTimeline extends NavigationMixin(LightningElement) {
    @api recordId;
    items = [];
    filter = 'All';
    expanded = {};
    isLoading = true;
    errorMessage;
    lastLoadedFor;
    labels = { refresh: REFRESH, none: NONE };

    // reload whenever the Opportunity is saved (call popup, path, edit)
    @wire(getRecord, { recordId: '$recordId', fields: [LAST_MODIFIED] })
    wiredRecord({ data }) {
        if (!data) return;
        const stamp = data.lastModifiedDate || JSON.stringify(data.fields);
        if (this.lastLoadedFor !== stamp) {
            this.lastLoadedFor = stamp;
            this.load();
        }
    }

    load = async () => {
        if (!this.recordId) return;
        try {
            this.items = await getActivities({ opportunityId: this.recordId, maxRows: 200 });
            this.errorMessage = undefined;
        } catch (e) {
            this.errorMessage = (e && e.body && e.body.message) || ERROR;
        } finally {
            this.isLoading = false;
        }
    };

    get titleText() {
        return TITLE + ' (' + this.filtered.length + ')';
    }

    get filterOptions() {
        return [
            { label: ALL, value: 'All' },
            { label: CALLS, value: 'Call' },
            { label: EMAILS, value: 'Email' },
            { label: TASKS, value: 'Task' }
        ];
    }

    get filtered() {
        if (this.filter === 'All') return this.items;
        if (this.filter === 'Task') return this.items.filter((i) => i.kind === 'Task' || i.kind === 'Event');
        return this.items.filter((i) => i.kind === this.filter);
    }

    get hasNothing() {
        return this.filtered.length === 0;
    }

    get sections() {
        const open = [];
        const past = [];
        this.filtered.forEach((i) => (i.isOpen ? open : past).push(i));
        open.sort((a, b) => this.sortKey(a) - this.sortKey(b));
        past.sort((a, b) => new Date(b.at) - new Date(a.at));
        const out = [];
        if (open.length) out.push({ key: 'open', title: UPCOMING, items: open.map((i) => this.row(i)) });
        const byMonth = new Map();
        past.forEach((i) => {
            const d = new Date(i.at);
            const key = d.getFullYear() + '-' + d.getMonth();
            if (!byMonth.has(key)) {
                byMonth.set(key, {
                    key,
                    title: new Intl.DateTimeFormat(undefined, { month: 'long', year: 'numeric' }).format(d),
                    items: []
                });
            }
            byMonth.get(key).items.push(this.row(i));
        });
        return out.concat([...byMonth.values()]);
    }

    sortKey(i) {
        return i.dueDate ? new Date(i.dueDate).getTime() : new Date(i.at).getTime();
    }

    row(i) {
        const expanded = !!this.expanded[i.id];
        let dateText;
        if (i.isOpen && i.kind !== 'Event') {
            dateText = i.overdue ? OVERDUE + ' ' + this.fmtDay(i.dueDate)
                : (i.dueDate ? DUE + ' ' + this.fmtDay(i.dueDate) : '');
        } else {
            dateText = this.fmtDateTime(i.at);
        }
        const meta = [i.kind, i.status, i.ownerName ? BY.replace('{0}', i.ownerName) : null]
            .filter((x) => x).join(' • ');
        return {
            ...i,
            icon: ICONS[i.kind] || ICONS.Task,
            dateText,
            dateClass: 'slds-text-body_small slds-m-left_small slds-no-flex' + (i.overdue ? ' oat-overdue' : ''),
            meta,
            expanded,
            toggleText: expanded ? SHOW_LESS : SHOW_MORE
        };
    }

    handleFilter(event) {
        this.filter = event.detail.value;
    }

    toggle(event) {
        const id = event.currentTarget.dataset.id;
        this.expanded = { ...this.expanded, [id]: !this.expanded[id] };
    }

    openRecord(event) {
        this[NavigationMixin.Navigate]({
            type: 'standard__recordPage',
            attributes: { recordId: event.currentTarget.dataset.id, actionName: 'view' }
        });
    }

    fmtDay(value) {
        if (!value) return '';
        const [y, m, d] = String(value).split('-').map(Number);
        return new Intl.DateTimeFormat(undefined, { day: '2-digit', month: 'short', year: 'numeric' })
            .format(new Date(y, m - 1, d));
    }

    fmtDateTime(value) {
        if (!value) return '';
        return new Intl.DateTimeFormat(undefined, {
            day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit'
        }).format(new Date(value));
    }
}