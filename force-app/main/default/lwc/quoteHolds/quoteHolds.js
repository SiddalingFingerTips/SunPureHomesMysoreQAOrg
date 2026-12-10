import { LightningElement } from 'lwc';
import getHolds from '@salesforce/apex/QuoteHoldService.getHolds';
import ACTIVE from '@salesforce/label/c.Quote_Holds_Active';
import EXPIRED from '@salesforce/label/c.Quote_Holds_Expired';
import HELP from '@salesforce/label/c.Quote_Holds_Help';
import EMPTY from '@salesforce/label/c.Quote_Holds_Empty';
import REFRESH from '@salesforce/label/c.Inventory_Refresh';
import COL_QUOTE from '@salesforce/label/c.Quote_Holds_Col_Quote';
import COL_UNIT from '@salesforce/label/c.Quote_Holds_Col_Unit';
import COL_PROJECT from '@salesforce/label/c.Quote_Holds_Col_Project';
import COL_OPP from '@salesforce/label/c.Quote_Holds_Col_Opportunity';
import COL_OWNER from '@salesforce/label/c.Quote_Holds_Col_Owner';
import COL_STATUS from '@salesforce/label/c.Quote_Holds_Col_Status';
import COL_CREATED from '@salesforce/label/c.Quote_Holds_Col_Created';
import COL_EXPIRES from '@salesforce/label/c.Quote_Holds_Col_Expires';
import COL_DAYS from '@salesforce/label/c.Quote_Holds_Col_Days_Left';

const link = (label, field, text) => ({
    label, fieldName: field, type: 'url', typeAttributes: { label: { fieldName: text }, target: '_self' }
});
const date = (label, fieldName) => ({ label, fieldName, type: 'date-local', typeAttributes: { day: '2-digit', month: 'short', year: 'numeric' } });
const BASE = [
    link(COL_QUOTE, 'quoteUrl', 'name'),
    link(COL_UNIT, 'unitUrl', 'unit'),
    { label: COL_PROJECT, fieldName: 'project' },
    link(COL_OPP, 'oppUrl', 'opportunity'),
    { label: COL_OWNER, fieldName: 'owner' },
    { label: COL_STATUS, fieldName: 'status' },
    date(COL_CREATED, 'createdOn'),
    date(COL_EXPIRES, 'expiresOn')
];
/** Days left at or below this are shown in red. */
const WARN_DAYS = 2;

export default class QuoteHolds extends LightningElement {
    labels = { active: ACTIVE, expired: EXPIRED, empty: EMPTY, refresh: REFRESH };
    activeColumns = [...BASE, { label: COL_DAYS, fieldName: 'daysLeft', type: 'number', cellAttributes: { class: { fieldName: 'daysClass' }, alignment: 'left' } }];
    expiredColumns = BASE;
    active = [];
    expired = [];
    holdDays;
    error;

    connectedCallback() {
        this.load();
    }

    get helpText() {
        return this.holdDays ? HELP.replace('{0}', this.holdDays) : '';
    }
    get hasActive() { return this.active.length > 0; }
    get hasExpired() { return this.expired.length > 0; }

    async load() {
        try {
            const r = await getHolds();
            const shape = (h) => ({
                ...h,
                quoteUrl: '/' + h.id,
                unitUrl: h.unitId ? '/' + h.unitId : null,
                oppUrl: h.opportunityId ? '/' + h.opportunityId : null,
                daysClass: h.daysLeft != null && h.daysLeft <= WARN_DAYS ? 'slds-text-color_error' : ''
            });
            this.holdDays = r.holdDays;
            this.active = r.active.map(shape);
            this.expired = r.expired.map(shape);
            this.error = undefined;
        } catch (e) {
            this.error = e?.body?.message || e?.message;
        }
    }
}