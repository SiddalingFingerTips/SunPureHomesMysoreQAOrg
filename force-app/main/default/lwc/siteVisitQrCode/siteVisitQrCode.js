import { LightningElement, api, wire } from 'lwc';
import { getRecord } from 'lightning/uiRecordApi';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import qrPass from '@salesforce/apex/SiteVisitCheckInService.qrPass';
import sendQrPass from '@salesforce/apex/SiteVisitCheckInService.sendQrPass';
import generateQrPass from '@salesforce/apex/SiteVisitCheckInService.generateQrPass';
import STATUS from '@salesforce/schema/Site_Visit__c.Status__c';

import TITLE from '@salesforce/label/c.SV_QR_Title';
import CAPTION from '@salesforce/label/c.SV_QR_Caption';
import SEND_EMAIL from '@salesforce/label/c.SV_QR_Send_Email';
import SEND_WHATSAPP from '@salesforce/label/c.SV_QR_Send_WhatsApp';
import WHATSAPP_PENDING from '@salesforce/label/c.SV_QR_WhatsApp_Pending';
import REFRESH from '@salesforce/label/c.SV_QR_Refresh';
import GENERATE from '@salesforce/label/c.SV_QR_Generate';

/**
 * Site Visit record page: the visit's QR pass with "Send QR Code" (email to the customer) and
 * "Send on WhatsApp" (shows a notice until the WhatsApp integration is set up).
 * Who sees the card is set in Lightning App Builder (component visibility); the server only checks
 * that the user can open the record. The QR code itself is never sent to the browser, only its image.
 */
export default class SiteVisitQrCode extends LightningElement {
    @api recordId;
    labels = { title: TITLE, caption: CAPTION, sendEmail: SEND_EMAIL, sendWhatsApp: SEND_WHATSAPP, refresh: REFRESH, generate: GENERATE };
    pass;
    error;
    loading = false;
    sending = false;
    generating = false;
    lastStatus;

    // Status changes (completed / cancelled on this page) reload the card
    @wire(getRecord, { recordId: '$recordId', fields: [STATUS] })
    wiredRecord({ data }) {
        if (!data) return;
        const status = data.fields.Status__c.value;
        if (status !== this.lastStatus) {
            this.lastStatus = status;
            this.load();
        }
    }

    async load() {
        if (!this.recordId) return;
        this.loading = true;
        this.error = undefined;
        try {
            this.pass = await qrPass({ recordId: this.recordId });
        } catch (e) {
            this.pass = undefined;
            this.error = this.message(e);
        } finally {
            this.loading = false;
        }
    }

    get isActive() { return this.pass && this.pass.state === 'ACTIVE'; }
    get isPending() { return this.pass && this.pass.state === 'PENDING'; }
    get showNotice() { return this.pass && !this.isActive && this.pass.message; }
    get noticeClass() { return 'notice' + (this.isPending ? ' pending' : ' closed'); }
    get sendDisabled() { return this.sending || !this.isActive; }

    async sendEmail() {
        if (this.sending) return;
        this.sending = true;
        try {
            const res = await sendQrPass({ recordId: this.recordId });
            this.toast(res.message, 'success');
        } catch (e) {
            this.toast(this.message(e), 'error');
            this.load();
        } finally {
            this.sending = false;
        }
    }

    // QR still pending (could not be made at save): make it now on this record. No email is sent.
    async generate() {
        if (this.generating) return;
        this.generating = true;
        try {
            const res = await generateQrPass({ recordId: this.recordId });
            this.pass = res;
            this.toast(res.message, 'success');
        } catch (e) {
            this.toast(this.message(e), 'error');
            this.load();
        } finally {
            this.generating = false;
        }
    }

    sendWhatsApp() {
        this.toast(WHATSAPP_PENDING, 'warning');
    }

    message(e) {
        if (!e) return '';
        if (e.body && e.body.message) return e.body.message;
        return e.message || String(e);
    }

    toast(title, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, variant }));
    }
}