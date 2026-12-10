import { LightningElement, api } from 'lwc';
import check from '@salesforce/apex/RoleBoundaryService.check';
import TITLE from '@salesforce/label/c.Role_Action_Title';
import MESSAGE from '@salesforce/label/c.Role_Action_Message';
import CONTACT_NO_OWNER from '@salesforce/label/c.Role_Action_Contact_No_Owner';
import OK from '@salesforce/label/c.Role_Action_Ok';

/**
 * Friendly "not in your role" notice for actions a Sales Co-ordinator can open but not use
 * (RoleBoundaryService.check): what the action is for and who to contact. Fires "close" on Got it.
 * A verdict can be passed in by the parent; otherwise it is loaded for recordId.
 */
export default class RoleActionNotice extends LightningElement {
    @api recordId;
    @api verdict;
    labels = { ok: OK };
    loaded;

    connectedCallback() {
        if (this.verdict || !this.recordId) return;
        check({ recordId: this.recordId })
            .then((v) => { this.loaded = v; })
            .catch(() => { this.loaded = null; });
    }

    get v() { return this.verdict || this.loaded; }
    get title() { return (this.v && this.v.title) || TITLE; }
    get message() { return (this.v && this.v.message) || MESSAGE; }
    get contactText() { return (this.v && this.v.contact) || CONTACT_NO_OWNER; }

    handleOk() {
        this.dispatchEvent(new CustomEvent('close'));
    }
}