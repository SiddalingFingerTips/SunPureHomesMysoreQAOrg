import { LightningElement, api, wire } from 'lwc';
import { getRecord } from 'lightning/uiRecordApi';
import { NavigationMixin } from 'lightning/navigation';
import getActivities from '@salesforce/apex/OpportunityActivityService.getActivities';
import getQuoteActivities from '@salesforce/apex/QuoteTimelineService.getActivities';
import getLegend from '@salesforce/apex/OpportunityActivityService.getLegend';
import getEmail from '@salesforce/apex/OpportunityActivityService.getEmail';
import EMAIL_FROM from '@salesforce/label/c.OAT_Email_From';
import EMAIL_TO from '@salesforce/label/c.OAT_Email_To';
import EMAIL_CC from '@salesforce/label/c.OAT_Email_Cc';
import EMAIL_FILES from '@salesforce/label/c.OAT_Email_Files';
import SENT from '@salesforce/label/c.OAT_Sent';
import FAILED from '@salesforce/label/c.OAT_Failed';
import BOUNCED from '@salesforce/label/c.OAT_Bounced';
import TITLE from '@salesforce/label/c.OAT_Title';
import UPCOMING from '@salesforce/label/c.OAT_Upcoming';
import NONE from '@salesforce/label/c.OAT_None';
import ALL from '@salesforce/label/c.OAT_All';
import CALLS from '@salesforce/label/c.OAT_Calls';
import EMAILS from '@salesforce/label/c.OAT_Emails';
import WHATSAPP from '@salesforce/label/c.OAT_WhatsApp';
import TASKS from '@salesforce/label/c.OAT_Tasks';
import REFRESH from '@salesforce/label/c.OAT_Refresh';
import COLOUR_GUIDE from '@salesforce/label/c.OAT_Colour_Guide';
import OVERDUE from '@salesforce/label/c.OAT_Overdue';
import DUE from '@salesforce/label/c.OAT_Due';
import BY from '@salesforce/label/c.OAT_By';
import SHOW_MORE from '@salesforce/label/c.OAT_Show_Details';
import SHOW_LESS from '@salesforce/label/c.OAT_Hide_Details';
import ERROR from '@salesforce/label/c.OAT_Error';
import UPDATES from '@salesforce/label/c.OAT_Updates';
import APPROVALS from '@salesforce/label/c.OAT_Approvals';
import QUOTE_TITLE from '@salesforce/label/c.QTL_Title';

const QUOTE = 'Quote';
// kinds with their own filter button; everything else is under Other
const OWN_FILTER = ['Call', 'Email', 'WhatsApp'];

// email delivery badge (Item.delivery): text and style
const DELIVERY = {
    Sent: { text: SENT, cls: 'oat-badge oat-badge_ok' },
    Failed: { text: FAILED, cls: 'oat-badge oat-badge_bad' },
    Bounced: { text: BOUNCED, cls: 'oat-badge oat-badge_bad' }
};

const ICONS = {
    Call: 'standard:log_a_call', Email: 'standard:email', WhatsApp: 'standard:sms', Visit: 'standard:location',
    Reminder: 'standard:today', Note: 'standard:note', Event: 'standard:event',
    Update: 'standard:record_update', Approval: 'standard:approval'
};

/**
 * Activity timeline on the Opportunity page: the Lead's calls, emails, tasks and events
 * plus anything logged on the Opportunity. Upcoming & Overdue first, then history by month.
 * On a Quote: created, field changes, approvals, emails, bookings and tasks (QuoteTimelineService).
 */
export default class OpportunityActivityTimeline extends NavigationMixin(LightningElement) {
    @api recordId;
    @api objectApiName;
    items = [];
    filter = 'All';
    expanded = {};
    emails = {};   // email row id -> From / To / Cc / body (loaded on first open)
    isLoading = true;
    errorMessage;
    lastLoadedFor;
    labels = { refresh: REFRESH, colourGuide: COLOUR_GUIDE, none: NONE, from: EMAIL_FROM, to: EMAIL_TO, cc: EMAIL_CC, files: EMAIL_FILES };

    // reload whenever the record (Opportunity / Lead / Quote) is saved (call popup, path, edit)
    get modifiedField() {
        return [(this.objectApiName || 'Opportunity') + '.LastModifiedDate'];
    }

    get isQuote() {
        return this.objectApiName === QUOTE;
    }

    @wire(getRecord, { recordId: '$recordId', fields: '$modifiedField' })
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
            this.items = this.isQuote
                ? await getQuoteActivities({ quoteId: this.recordId, maxRows: 200 })
                : await getActivities({ opportunityId: this.recordId, maxRows: 200 });
            this.errorMessage = undefined;
        } catch (e) {
            this.errorMessage = (e && e.body && e.body.message) || ERROR;
        } finally {
            this.isLoading = false;
        }
    };

    get titleText() {
        return (this.isQuote ? QUOTE_TITLE : TITLE) + ' (' + this.filtered.length + ')';
    }

    get filterOptions() {
        if (this.isQuote) {
            return [
                { label: ALL, value: 'All' },
                { label: UPDATES, value: 'Update' },
                { label: APPROVALS, value: 'Approval' },
                { label: EMAILS, value: 'Email' },
                { label: TASKS, value: 'Other' }
            ];
        }
        return [
            { label: ALL, value: 'All' },
            { label: CALLS, value: 'Call' },
            { label: EMAILS, value: 'Email' },
            { label: WHATSAPP, value: 'WhatsApp' },
            { label: TASKS, value: 'Other' }
        ];
    }

    get filtered() {
        if (this.filter === 'All') return this.items;
        // Other: everything without its own button (reminders, visits, notes, events...)
        if (this.filter === 'Other') return this.items.filter((i) => !OWN_FILTER.includes(i.kind));
        return this.items.filter((i) => i.kind === this.filter);
    }

    legendRules = [];

    /** Every colour and what it means (Activity Colour), shown at the top. */
    @wire(getLegend)
    wiredLegend({ data }) {
        if (data) this.legendRules = data;
    }

    get legend() {
        if (this.isQuote) return [];
        return this.legendRules.map((r) => ({
            key: r.label, label: r.label, meaning: r.meaning, style: `background: ${r.colour};`
        }));
    }

    /** The colour guide is closed until the user opens it with the button. */
    legendOpen = false;

    toggleLegend() {
        this.legendOpen = !this.legendOpen;
    }

    get showLegend() {
        return this.legendOpen && this.legend.length > 0;
    }

    get legendIcon() {
        return this.legendOpen ? 'utility:chevronup' : 'utility:chevrondown';
    }

    get legendVariant() {
        return this.legendOpen ? 'brand' : 'neutral';
    }

    get legendExpanded() {
        return this.legendOpen ? 'true' : 'false';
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
        const colour = i.colour || '';
        const hasDetails = !!i.description || (i.kind === 'Email' && !i.noLink);
        const delivery = DELIVERY[i.delivery];
        return {
            ...i,
            icon: ICONS[i.kind] || ICONS.Note,
            // Activity Colour rule: left bar, light tint, icon and category tag in the same colour
            rowStyle: colour ? `border-left: 4px solid ${colour}; background: ${colour}0f;` : '',
            iconStyle: colour ? `--slds-c-icon-color-background: ${colour};` : '',
            tagStyle: colour ? `background: ${colour}; color: #fff;` : '',
            dateText,
            dateClass: 'slds-text-body_small slds-m-left_small slds-no-flex' + (i.overdue ? ' oat-overdue' : ''),
            meta,
            expanded,
            isEmail: i.kind === 'Email' && !i.noLink,
            hasDetails,
            // Activity Log rows open here (not on their own page): shown to anyone who can open the record
            opensInline: !!i.isLog && hasDetails,
            deliveryText: delivery ? delivery.text : null,
            deliveryClass: delivery ? delivery.cls : null,
            email: this.emails[i.id],
            toggleText: expanded ? SHOW_LESS : SHOW_MORE
        };
    }

    handleFilter(event) {
        this.filter = event.detail.value;
    }

    toggle(event) {
        const id = event.currentTarget.dataset.id;
        const kind = event.currentTarget.dataset.kind;
        this.expanded = { ...this.expanded, [id]: !this.expanded[id] };
        // emails: From / To / Cc and the body as sent, loaded once
        if (kind === 'Email' && this.expanded[id] && !this.emails[id]) {
            getEmail({ logId: id })
                .then((v) => {
                    const hasMail = v && (v.body || v.toText || v.fromText);
                    const files = ((v && v.files) || []).map((f) => ({
                        ...f, label: f.extension ? f.title + '.' + f.extension : f.title
                    }));
                    this.emails = {
                        ...this.emails,
                        [id]: hasMail ? { ...v, files, hasFiles: files.length > 0 } : { details: v && v.details }
                    };
                })
                .catch(() => {
                    this.emails = { ...this.emails, [id]: {} };
                });
        }
    }

    openRecord(event) {
        this[NavigationMixin.Navigate]({
            type: 'standard__recordPage',
            attributes: { recordId: event.currentTarget.dataset.id, actionName: 'view' }
        });
    }

    openFile(event) {
        this[NavigationMixin.Navigate]({
            type: 'standard__namedPage',
            attributes: { pageName: 'filePreview' },
            state: { selectedRecordId: event.currentTarget.dataset.id }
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