import { LightningElement, wire } from 'lwc';
import { CurrentPageReference } from 'lightning/navigation';
import SUNPURE_LOGO from '@salesforce/resourceUrl/SunpureLogo';
import getFeedbackForm from '@salesforce/apex/SunpureFeedbackController.getFeedbackForm';
import submitFeedback from '@salesforce/apex/SunpureFeedbackController.submitFeedback';

import BUYING_STAGE from '@salesforce/schema/Feedback__c.What_s_your_current_buying_stage__c';
import BUDGET from '@salesforce/schema/Feedback__c.Budget__c';
import SATISFACTION from '@salesforce/schema/Feedback__c.Rating__c';
import FACTORS from '@salesforce/schema/Feedback__c.Purchase_Decision_Factors__c';
import TIMELINE from '@salesforce/schema/Feedback__c.Expected_Timeline_to_Book__c';
import CONCERNS from '@salesforce/schema/Feedback__c.Key_factors_preventing_you_from_booking__c';
import OTHER_CONCERNS from '@salesforce/schema/Feedback__c.Any_other_blocker_not_listed_above__c';
import SALES_TEAM from '@salesforce/schema/Feedback__c.Sales_Team_Satisfaction__c';
import QUESTIONS_ANSWERED from '@salesforce/schema/Feedback__c.Questions_Answered__c';
import NEXT_STEP from '@salesforce/schema/Feedback__c.Next_Step_Assistance__c';
import ADDITIONAL from '@salesforce/schema/Feedback__c.Feedback__c';

import TAGLINE from '@salesforce/label/c.SV_FB_Tagline';
import EYEBROW from '@salesforce/label/c.SV_FB_Eyebrow';
import TITLE from '@salesforce/label/c.SV_FB_Title';
import INTRO from '@salesforce/label/c.SV_FB_Intro';
import DURATION from '@salesforce/label/c.SV_FB_Duration';
import TRACKER from '@salesforce/label/c.SV_FB_Tracker';
import ANSWERED from '@salesforce/label/c.SV_FB_Answered';
import VISIT_INFO from '@salesforce/label/c.SV_FB_Visit_Info';
import VISITOR_DETAILS from '@salesforce/label/c.SV_FB_Visitor_Details';
import NAME from '@salesforce/label/c.SV_FB_Name';
import PHONE from '@salesforce/label/c.SV_FB_Phone';
import EMAIL from '@salesforce/label/c.SV_FB_Email';
import VISIT_DATE from '@salesforce/label/c.SV_FB_Visit_Date';
import PROJECT from '@salesforce/label/c.SV_FB_Project';
import SALES_EXECUTIVE from '@salesforce/label/c.SV_FB_Sales_Executive';
import QUESTION_OF from '@salesforce/label/c.SV_FB_Question_Of';
import Q1 from '@salesforce/label/c.SV_FB_Q1';
import Q2 from '@salesforce/label/c.SV_FB_Q2';
import Q3 from '@salesforce/label/c.SV_FB_Q3';
import Q4 from '@salesforce/label/c.SV_FB_Q4';
import Q5 from '@salesforce/label/c.SV_FB_Q5';
import Q6 from '@salesforce/label/c.SV_FB_Q6';
import Q7 from '@salesforce/label/c.SV_FB_Q7';
import Q7_SUB from '@salesforce/label/c.SV_FB_Q7_Sub';
import Q8 from '@salesforce/label/c.SV_FB_Q8';
import HINT_ONE from '@salesforce/label/c.SV_FB_Hint_One';
import Q2_HINT from '@salesforce/label/c.SV_FB_Q2_Hint';
import Q4_HINT from '@salesforce/label/c.SV_FB_Q4_Hint';
import Q5_HINT from '@salesforce/label/c.SV_FB_Q5_Hint';
import Q6_HINT from '@salesforce/label/c.SV_FB_Q6_Hint';
import OTHER_LABEL from '@salesforce/label/c.SV_FB_Other_Concerns';
import OTHER_PLACEHOLDER from '@salesforce/label/c.SV_FB_Other_Placeholder';
import ADDITIONAL_LABEL from '@salesforce/label/c.SV_FB_Additional_Feedback';
import ADDITIONAL_PLACEHOLDER from '@salesforce/label/c.SV_FB_Feedback_Placeholder';
import MAX_FACTORS_ERROR from '@salesforce/label/c.SV_FB_Max_Factors_Error';
import REQUIRED_QUESTION from '@salesforce/label/c.SV_FB_Required_Question';
import REQUIRED_FIELD from '@salesforce/label/c.SV_FB_Required_Field';
import FIX_ERRORS from '@salesforce/label/c.SV_FB_Fix_Errors';
import CLEAR from '@salesforce/label/c.SV_FB_Clear';
import CLEAR_CONFIRM from '@salesforce/label/c.SV_FB_Clear_Confirm';
import CLEAR_YES from '@salesforce/label/c.SV_FB_Clear_Yes';
import CANCEL from '@salesforce/label/c.SV_FB_Cancel';
import SUBMIT from '@salesforce/label/c.SV_FB_Submit';
import SUBMITTING from '@salesforce/label/c.SV_FB_Submitting';
import CLOSING from '@salesforce/label/c.SV_FB_Closing';
import THANKS_TITLE from '@salesforce/label/c.SV_FB_Thanks_Title';
import THANKS_MOTTO from '@salesforce/label/c.SV_FB_Thanks_Motto';
import THANKS_TEXT from '@salesforce/label/c.SV_FB_Thanks_Text';
import ALREADY_TITLE from '@salesforce/label/c.SV_FB_Already_Title';
import ALREADY_TEXT from '@salesforce/label/c.SV_FB_Already_Text';
import INVALID_TITLE from '@salesforce/label/c.SV_FB_Invalid_Title';
import INVALID_TEXT from '@salesforce/label/c.SV_FB_Invalid_Text';
import SUBMIT_ERROR from '@salesforce/label/c.SV_FB_Submit_Error';
import LOADING from '@salesforce/label/c.SV_FB_Loading';
import FOOTER_CITY from '@salesforce/label/c.SV_FB_Footer_City';
import WEBSITE from '@salesforce/label/c.SV_FB_Website';

const STATE_LOADING = 'LOADING';
const STATE_OPEN = 'OPEN';
const STATE_SUBMITTED = 'SUBMITTED';
const STATE_NOT_AVAILABLE = 'NOT_AVAILABLE';
const STATE_DONE = 'DONE';
const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

/**
 * Form structure only. Question texts are Custom Labels, and the options are the active
 * values of each Feedback__c picklist (returned by getFeedbackForm), so nothing is hardcoded.
 */
const QUESTIONS = [
    { id: 'q1', field: BUYING_STAGE, text: Q1, hint: HINT_ONE },
    { id: 'q2', field: BUDGET, text: Q2, hint: Q2_HINT, wide: true },
    { id: 'q3', field: SATISFACTION, text: Q3, hint: HINT_ONE },
    { id: 'q4', field: FACTORS, text: Q4, hint: Q4_HINT, multi: true, limited: true, wide: true },
    { id: 'q5', field: TIMELINE, text: Q5, hint: Q5_HINT, wide: true },
    {
        id: 'q6',
        field: CONCERNS,
        text: Q6,
        hint: Q6_HINT,
        multi: true,
        exclusive: true,
        textField: OTHER_CONCERNS,
        textLabel: OTHER_LABEL,
        textPlaceholder: OTHER_PLACEHOLDER
    },
    { id: 'q7', field: SALES_TEAM, text: Q7, hint: HINT_ONE, sub: { field: QUESTIONS_ANSWERED, text: Q7_SUB } },
    {
        id: 'q8',
        field: NEXT_STEP,
        text: Q8,
        hint: HINT_ONE,
        textField: ADDITIONAL,
        textLabel: ADDITIONAL_LABEL,
        textPlaceholder: ADDITIONAL_PLACEHOLDER
    }
];

const VISITOR_FIELDS = ['name', 'phone', 'email'];
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const BLANK = '-';

const format = (text, ...args) => String(text).replace(/\{(\d+)\}/g, (m, i) => (args[i] === undefined ? m : args[i]));
const pad = (n) => String(n).padStart(2, '0');
const apiName = (field) => field.fieldApiName;

export default class SiteVisitFeedbackForm extends LightningElement {
    logoUrl = SUNPURE_LOGO;
    label = {
        TAGLINE,
        EYEBROW,
        TITLE,
        INTRO,
        DURATION,
        TRACKER,
        VISIT_INFO,
        VISITOR_DETAILS,
        NAME,
        PHONE,
        EMAIL,
        VISIT_DATE,
        PROJECT,
        SALES_EXECUTIVE,
        CLEAR,
        CLEAR_CONFIRM,
        CLEAR_YES,
        CANCEL,
        SUBMIT,
        SUBMITTING,
        CLOSING,
        THANKS_TITLE,
        THANKS_MOTTO,
        THANKS_TEXT,
        ALREADY_TITLE,
        ALREADY_TEXT,
        INVALID_TITLE,
        INVALID_TEXT,
        LOADING,
        FOOTER_CITY,
        WEBSITE
    };

    state = STATE_LOADING;
    siteVisitId;
    options = {};
    maxFactors = 3;
    noConcernValue;

    visitor = {};
    originalVisitor = {};
    selections = {};
    texts = {};
    errors = {};
    visitorErrors = {};
    formError;
    saving = false;
    confirmingClear = false;

    @wire(CurrentPageReference)
    pageRef(ref) {
        const state = (ref && ref.state) || {};
        const id = state.recordId || state.c__recordId || null;
        if (!ref || id === this.siteVisitId) {
            return;
        }
        this.siteVisitId = id;
        this.load();
    }

    async load() {
        if (!this.siteVisitId) {
            this.state = STATE_NOT_AVAILABLE;
            return;
        }
        this.state = STATE_LOADING;
        try {
            const form = await getFeedbackForm({ siteVisitId: this.siteVisitId });
            this.options = form.options || {};
            this.maxFactors = form.maxFactors || 3;
            this.noConcernValue = form.noConcernValue;
            const v = form.visitor || {};
            this.originalVisitor = {
                name: v.name || '',
                phone: v.phone || '',
                email: v.email || '',
                visitDate: v.visitDate || '',
                projectName: v.projectName || '',
                salesExecutiveId: v.salesExecutiveId || null,
                salesExecutiveName: v.salesExecutiveName || ''
            };
            this.visitor = { ...this.originalVisitor };
            this.state = form.state || STATE_NOT_AVAILABLE;
        } catch {
            this.state = STATE_NOT_AVAILABLE;
        }
    }

    // ── Screens ──────────────────────────────────────────────────────────
    get isLoading() {
        return this.state === STATE_LOADING;
    }
    get isOpen() {
        return this.state === STATE_OPEN;
    }
    get isDone() {
        return this.state === STATE_DONE;
    }
    get isSubmitted() {
        return this.state === STATE_SUBMITTED;
    }
    get isNotAvailable() {
        return this.state === STATE_NOT_AVAILABLE;
    }

    // ── Progress ─────────────────────────────────────────────────────────
    get answeredCount() {
        return QUESTIONS.filter((q) => this.isAnswered(q)).length;
    }
    get answeredText() {
        return format(ANSWERED, this.answeredCount, QUESTIONS.length);
    }
    get progressStyle() {
        return `width:${Math.round((this.answeredCount / QUESTIONS.length) * 100)}%`;
    }
    get progressValue() {
        return this.answeredCount;
    }
    get questionTotal() {
        return QUESTIONS.length;
    }

    isAnswered(q) {
        const main = this.selections[apiName(q.field)];
        const done = Array.isArray(main) ? main.length > 0 : !!main;
        return q.sub ? done && !!this.selections[apiName(q.sub.field)] : done;
    }

    // ── View model for the question cards ────────────────────────────────
    get questions() {
        return QUESTIONS.map((q, index) => {
            const key = apiName(q.field);
            const error = this.errors[q.id];
            const view = {
                id: q.id,
                eyebrow: format(QUESTION_OF, pad(index + 1), pad(QUESTIONS.length)),
                text: q.text,
                hint: q.hint,
                headingId: `${q.id}-heading`,
                groupRole: q.multi ? 'group' : 'radiogroup',
                cardClass: `card question${error ? ' has-error' : ''}`,
                optionsClass: q.wide ? 'options wide' : 'options',
                error,
                options: this.optionViews(q, key),
                hasText: !!q.textField,
                textField: q.textField ? apiName(q.textField) : null,
                textLabel: q.textLabel,
                textPlaceholder: q.textPlaceholder,
                textValue: q.textField ? this.texts[apiName(q.textField)] || '' : '',
                hasSub: !!q.sub
            };
            if (q.sub) {
                view.sub = {
                    text: q.sub.text,
                    headingId: `${q.id}-sub-heading`,
                    options: this.optionViews({ id: `${q.id}sub` }, apiName(q.sub.field))
                };
            }
            return view;
        });
    }

    optionViews(q, key) {
        const opts = this.options[key] || [];
        const current = this.selections[key];
        const picked = Array.isArray(current) ? current : current ? [current] : [];
        const full = q.limited && picked.length >= this.maxFactors;
        const anySelected = picked.length > 0;
        return opts.map((o, i) => {
            const selected = picked.includes(o.value);
            const dim = full && !selected;
            let tabindex = '-1';
            if (q.multi || selected || (!anySelected && i === 0)) {
                tabindex = '0';
            }
            return {
                key: `${key}:${o.value}`,
                value: o.value,
                label: o.label,
                field: key,
                multi: q.multi ? 'true' : 'false',
                role: q.multi ? 'checkbox' : 'radio',
                checked: selected ? 'true' : 'false',
                tabindex,
                className: `option${selected ? ' is-selected' : ''}${dim ? ' is-dim' : ''}${
                    q.multi ? ' is-multi' : ''
                }`
            };
        });
    }

    // ── Selecting answers ────────────────────────────────────────────────
    handleOptionClick(event) {
        const { field, value, multi } = event.currentTarget.dataset;
        this.select(field, value, multi === 'true');
    }

    handleOptionKey(event) {
        const { key } = event;
        const el = event.currentTarget;
        const { field, value, multi } = el.dataset;
        if (key === ' ' || key === 'Enter') {
            event.preventDefault();
            this.select(field, value, multi === 'true');
            return;
        }
        if (multi === 'true' || !['ArrowDown', 'ArrowRight', 'ArrowUp', 'ArrowLeft'].includes(key)) {
            return;
        }
        event.preventDefault();
        const group = [...el.parentElement.querySelectorAll('[role="radio"]')];
        const step = key === 'ArrowDown' || key === 'ArrowRight' ? 1 : -1;
        const next = group[(group.indexOf(el) + step + group.length) % group.length];
        this.select(field, next.dataset.value, false);
        next.focus();
    }

    select(field, value, multi) {
        const question = this.questionOf(field);
        if (!multi) {
            this.selections = { ...this.selections, [field]: value };
        } else {
            let picked = [...(this.selections[field] || [])];
            if (picked.includes(value)) {
                picked = picked.filter((v) => v !== value);
            } else if (question && question.exclusive && value === this.noConcernValue) {
                picked = [value];
            } else {
                picked = picked.filter((v) => !(question && question.exclusive && v === this.noConcernValue));
                if (question && question.limited && picked.length >= this.maxFactors) {
                    this.errors = { ...this.errors, [question.id]: format(MAX_FACTORS_ERROR, this.maxFactors) };
                    return;
                }
                picked.push(value);
            }
            this.selections = { ...this.selections, [field]: picked };
        }
        if (question && this.errors[question.id] && (this.isAnswered(question) || question.limited)) {
            this.errors = { ...this.errors, [question.id]: null };
        }
    }

    questionOf(field) {
        return QUESTIONS.find((q) => apiName(q.field) === field || (q.sub && apiName(q.sub.field) === field));
    }

    handleTextChange(event) {
        this.texts = { ...this.texts, [event.target.dataset.field]: event.target.value };
    }

    // ── Visitor Details ──────────────────────────────────────────────────
    get nameClass() {
        return this.inputClass('name');
    }
    get phoneClass() {
        return this.inputClass('phone');
    }
    get emailClass() {
        return this.inputClass('email');
    }
    inputClass(key) {
        return this.visitorErrors[key] ? 'input has-error' : 'input';
    }

    handleVisitorChange(event) {
        const key = event.target.dataset.key;
        if (!VISITOR_FIELDS.includes(key)) {
            return;
        }
        this.visitor = { ...this.visitor, [key]: event.target.value };
        if (this.visitorErrors[key]) {
            this.visitorErrors = { ...this.visitorErrors, [key]: null };
        }
    }

    // Project, Date of Visit and Sales Manager come from the Site Visit and are read-only.
    get visitDateText() {
        const [y, m, d] = String(this.visitor.visitDate || '').split('-');
        const month = MONTHS[Number(m) - 1];
        return y && month && d ? `${d} ${month} ${y}` : BLANK;
    }
    get projectText() {
        return this.visitor.projectName || BLANK;
    }
    get salesManagerText() {
        return this.visitor.salesExecutiveName || BLANK;
    }

    // ── Clear Form ───────────────────────────────────────────────────────
    askClear() {
        this.confirmingClear = true;
    }

    cancelClear() {
        this.confirmingClear = false;
    }

    confirmClear() {
        this.selections = {};
        this.texts = {};
        this.errors = {};
        this.visitorErrors = {};
        this.formError = null;
        this.visitor = { ...this.originalVisitor };
        this.confirmingClear = false;
        window.scrollTo({ top: 0, behavior: 'smooth' });
    }

    // ── Submit ───────────────────────────────────────────────────────────
    get submitLabel() {
        return this.saving ? SUBMITTING : `${SUBMIT} →`;
    }

    validate() {
        const errors = {};
        QUESTIONS.forEach((q) => {
            if (!this.isAnswered(q)) {
                errors[q.id] = REQUIRED_QUESTION;
            }
        });
        const visitorErrors = {};
        if (!(this.visitor.name || '').trim()) {
            visitorErrors.name = REQUIRED_FIELD;
        }
        if (!(this.visitor.phone || '').trim()) {
            visitorErrors.phone = REQUIRED_FIELD;
        }
        const email = (this.visitor.email || '').trim();
        if (email && !EMAIL_PATTERN.test(email)) {
            visitorErrors.email = FIX_ERRORS;
        }
        this.errors = errors;
        this.visitorErrors = visitorErrors;
        const firstVisitor = Object.keys(visitorErrors)[0];
        if (firstVisitor) {
            return 'visitor';
        }
        const firstQuestion = QUESTIONS.find((q) => errors[q.id]);
        return firstQuestion ? firstQuestion.id : null;
    }

    async handleSubmit() {
        if (this.saving) {
            return;
        }
        this.formError = null;
        const invalidAt = this.validate();
        if (invalidAt) {
            this.formError = FIX_ERRORS;
            const target = this.template.querySelector(`[data-anchor="${invalidAt}"]`);
            if (target && target.scrollIntoView) {
                target.scrollIntoView({ behavior: 'smooth', block: 'center' });
            }
            return;
        }
        this.saving = true;
        try {
            const result = await submitFeedback({
                siteVisitId: this.siteVisitId,
                visitorDetails: {
                    name: this.visitor.name,
                    phone: this.visitor.phone,
                    email: this.visitor.email
                },
                answers: this.answers()
            });
            if (result && result.ok) {
                this.state = STATE_DONE;
                window.scrollTo({ top: 0, behavior: 'smooth' });
            } else if (result && (result.state === STATE_SUBMITTED || result.state === STATE_NOT_AVAILABLE)) {
                this.state = result.state;
            } else {
                this.formError = (result && result.message) || SUBMIT_ERROR;
            }
        } catch {
            this.formError = SUBMIT_ERROR;
        } finally {
            this.saving = false;
        }
    }

    answers() {
        const out = {};
        QUESTIONS.forEach((q) => {
            out[apiName(q.field)] = this.selections[apiName(q.field)];
            if (q.sub) {
                out[apiName(q.sub.field)] = this.selections[apiName(q.sub.field)];
            }
            if (q.textField) {
                out[apiName(q.textField)] = this.texts[apiName(q.textField)] || null;
            }
        });
        return out;
    }

    // ── Visitor error texts ──────────────────────────────────────────────
    get nameError() {
        return this.visitorErrors.name;
    }
    get phoneError() {
        return this.visitorErrors.phone;
    }
    get emailError() {
        return this.visitorErrors.email;
    }
}