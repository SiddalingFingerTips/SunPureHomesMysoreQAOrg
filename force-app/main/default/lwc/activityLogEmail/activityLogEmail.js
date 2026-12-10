import { LightningElement, api, wire } from 'lwc';
import { getRecord, getFieldValue } from 'lightning/uiRecordApi';
import TYPE_FIELD from '@salesforce/schema/Activity_Log__c.Type__c';
import TITLE from '@salesforce/label/c.ALE_Title';

const EMAIL = 'Email';
const MIN_HEIGHT = 200;
const MAX_HEIGHT = 4000;

/**
 * An Activity Log email exactly as it was sent (colours, layout, images), shown from the
 * ActivityLogEmail page in a frame that grows to the email's height.
 * On the Activity Log record page it shows only for Email rows; inside the Activity tab the
 * timeline passes always-show.
 */
export default class ActivityLogEmail extends LightningElement {
    @api recordId;
    @api alwaysShow = false;
    height = 480;
    title = TITLE;

    @wire(getRecord, { recordId: '$recordId', fields: [TYPE_FIELD] })
    record;

    get showView() {
        if (!this.recordId) return false;
        if (this.alwaysShow) return true;
        return this.record && this.record.data && getFieldValue(this.record.data, TYPE_FIELD) === EMAIL;
    }

    get src() {
        return '/apex/ActivityLogEmail?id=' + encodeURIComponent(this.recordId);
    }

    get frameStyle() {
        return `width: 100%; border: 0; height: ${this.height}px;`;
    }

    connectedCallback() {
        this.onMessage = (event) => {
            const d = event.data;
            if (!d || d.activityLogEmail !== this.recordId || typeof d.height !== 'number') return;
            this.height = Math.min(MAX_HEIGHT, Math.max(MIN_HEIGHT, Math.ceil(d.height) + 16));
        };
        window.addEventListener('message', this.onMessage);
    }

    disconnectedCallback() {
        window.removeEventListener('message', this.onMessage);
    }
}