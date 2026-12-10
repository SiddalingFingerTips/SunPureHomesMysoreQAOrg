import { LightningElement, api, track } from 'lwc';
import LOGO from '@salesforce/resourceUrl/SunpureLogo';
import getForm from '@salesforce/apex/BookingFormPublicController.getForm';
import uploadDocument from '@salesforce/apex/BookingFormPublicController.uploadDocument';
import submitForm from '@salesforce/apex/BookingFormPublicController.submitForm';

const MAX_FILE_BYTES = 3 * 1024 * 1024;
const WIDE_TYPES = ['textarea'];

// Public Booking Form (BRD 9.4). Opened from a one-time link; the token is the only key.
export default class BookingApplicantForm extends LightningElement {
    @api token;

    logoUrl = LOGO;
    state = 'loading'; // loading, open, used, invalid, done
    subtitle = '';
    isSaving = false;
    errorMessage = '';

    @track sections = [];
    @track documents = [];
    values = {};
    enabled = {};

    connectedCallback() {
        this.load();
    }

    async load() {
        try {
            const form = await getForm({ token: this.token });
            if (!form || form.status !== 'open') {
                this.state = form && form.status === 'used' ? 'used' : 'invalid';
                return;
            }
            const parts = [form.projectName, form.unitName ? 'Unit ' + form.unitName : null, form.bookingName];
            this.subtitle = parts.filter((p) => p).join(' | ');
            this.values = { ...(form.values || {}) };
            this.sections = form.sections || [];
            this.sections.forEach((sec) => {
                this.enabled[sec.key] = !sec.optional;
            });
            this.documents = (form.documentTypes || []).map((type) => ({
                type,
                fileName: '',
                base64: '',
                uploaded: false,
                statusText: ''
            }));
            this.state = 'open';
        } catch (e) {
            this.state = 'invalid';
        }
    }

    get isLoading() { return this.state === 'loading'; }
    get isOpen() { return this.state === 'open'; }
    get isUsed() { return this.state === 'used'; }
    get isInvalid() { return this.state === 'invalid'; }
    get isDone() { return this.state === 'done'; }
    get submitLabel() { return this.isSaving ? 'Submitting...' : 'Submit'; }

    get viewSections() {
        const today = new Date().toISOString().slice(0, 10);
        return this.sections.map((sec) => ({
            key: sec.key,
            label: sec.label,
            optional: sec.optional,
            toggleLabel: sec.toggleLabel,
            enabled: this.enabled[sec.key] === true,
            fields: (sec.fields || []).map((f) => ({
                ...f,
                value: this.values[f.name] || '',
                isPicklist: f.inputType === 'picklist',
                isTextarea: f.inputType === 'textarea',
                isInput: f.inputType !== 'picklist' && f.inputType !== 'textarea',
                max: f.inputType === 'date' ? today : undefined,
                size: WIDE_TYPES.includes(f.inputType) ? '12' : '6'
            }))
        }));
    }

    handleToggle(event) {
        const key = event.target.dataset.section;
        this.enabled = { ...this.enabled, [key]: event.target.checked };
        this.sections = [...this.sections];
    }

    handleChange(event) {
        const name = event.target.dataset.field;
        this.values[name] = event.detail.value;
    }

    handleFile(event) {
        const type = event.target.dataset.doc;
        const file = event.target.files && event.target.files[0];
        const doc = this.documents.find((d) => d.type === type);
        if (!doc || !file) {
            return;
        }
        this.errorMessage = '';
        if (file.size > MAX_FILE_BYTES) {
            doc.fileName = file.name;
            doc.base64 = '';
            doc.uploaded = false;
            doc.statusText = 'Too large (limit 3 MB): ' + file.name;
            return;
        }
        const reader = new FileReader();
        reader.onload = () => {
            doc.fileName = file.name;
            doc.base64 = String(reader.result).split(',')[1] || '';
            doc.uploaded = false;
            doc.statusText = 'Selected: ' + file.name;
        };
        reader.readAsDataURL(file);
    }

    validate() {
        let valid = true;
        this.template.querySelectorAll('.baf-input').forEach((input) => {
            if (!input.reportValidity()) {
                valid = false;
            }
        });
        return valid;
    }

    async handleSubmit() {
        this.errorMessage = '';
        if (!this.validate()) {
            this.errorMessage = 'Please correct the highlighted fields.';
            return;
        }
        this.isSaving = true;
        try {
            // Files first, while the link is still open. A file already sent is not sent again on retry.
            for (const doc of this.documents) {
                if (doc.base64 && !doc.uploaded) {
                    doc.statusText = 'Uploading: ' + doc.fileName;
                    // eslint-disable-next-line no-await-in-loop
                    await uploadDocument({
                        token: this.token,
                        documentType: doc.type,
                        fileName: doc.fileName,
                        base64Data: doc.base64
                    });
                    doc.uploaded = true;
                    doc.base64 = '';
                    doc.statusText = 'Uploaded: ' + doc.fileName;
                }
            }

            const enabledSections = Object.keys(this.enabled).filter((key) => this.enabled[key]);
            await submitForm({
                token: this.token,
                valuesJson: JSON.stringify(this.values),
                enabledSections
            });
            this.state = 'done';
            window.scrollTo(0, 0);
        } catch (e) {
            this.errorMessage =
                e && e.body && e.body.message ? e.body.message : 'Something went wrong. Please try again.';
        } finally {
            this.isSaving = false;
        }
    }
}