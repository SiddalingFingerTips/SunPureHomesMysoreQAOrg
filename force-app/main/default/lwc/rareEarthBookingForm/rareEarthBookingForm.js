import { LightningElement, track, api, wire } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { CloseActionScreenEvent } from 'lightning/actions';
import { getRecord } from 'lightning/uiRecordApi';
import SUNPURE_LOGO from '@salesforce/resourceUrl/SunpureLogo';
import RARE_LOGO from '@salesforce/resourceUrl/rareEarthLogo';
import saveBookingFormPdf from '@salesforce/apex/RareEarthBookingFormController.saveBookingFormPdf';
import STATE_FIELD from '@salesforce/schema/Booking__c.State__c';
import { getObjectInfo, getPicklistValues } from 'lightning/uiObjectInfoApi';
import BOOKING_OBJECT from '@salesforce/schema/Booking__c';
import STATE2_FIELD from '@salesforce/schema/Booking__c.State2__c';
import STATE3_FIELD from '@salesforce/schema/Booking__c.State3__c';



import saveBooking from '@salesforce/apex/RareEarthBookingFormController.saveBooking';
import uploadAttachment from '@salesforce/apex/RareEarthBookingFormController.uploadAttachment';
import getBookingData from '@salesforce/apex/RareEarthBookingFormController.getBookingData';
import getProjectEscrow from '@salesforce/apex/RareEarthBookingFormController.getProjectEscrow';

import createApplicantContacts from '@salesforce/apex/RareEarthBookingFormController.createApplicantContacts';


export default class RareEarthBookingForm extends LightningElement {

    /* ──────────────────────────────────────
       Static Resources
    ────────────────────────────────────── */
    sunpureLogo = SUNPURE_LOGO;
    rareEarthLogo = RARE_LOGO;

    /* ──────────────────────────────────────
       @api recordId — use a setter so data loads
       the moment Salesforce assigns the Id,
       whether before or after first render
       (fixes blank form in Quick Actions).
    ────────────────────────────────────── */
    _recordId;
    _dataLoaded = false;

    @api
    get recordId() {
        return this._recordId;
    }
    set recordId(value) {
        this._recordId = value;
        if (value && !this._dataLoaded) {
            this._dataLoaded = true;
            this._loadBookingData(value);
        }
    }

    /* ──────────────────────────────────────
       Page Navigation State
    ────────────────────────────────────── */
    @track currentPage = 1;
    @track isLoading = false;

    get isPage1() { return this.currentPage === 1; }
    get isPage2() { return this.currentPage === 2; }

    /* ──────────────────────────────────────
       Escrow Details — fetched from Project
    ────────────────────────────────────── */
    @track escrowBankName = 'AXIS BANK LTD';
    @track escrowAccountName = 'MK INFRA HOLDINGS PVT LTD COLLECTION DESIGNATED ACCOUNT FOR RARE EARTH';
    @track escrowBranchAddress = 'VIJAYANAGAR 2ND STAGE BRANCH, MYSURU';
    @track escrowAccountNumber = '925020038377015';
    @track escrowIfscCode = 'UTIB0004404';

    /* ──────────────────────────────────────
       Validation Error Getters (1st Applicant)
    ────────────────────────────────────── */
    @track _a1PanError = '';
    @track _a1AadhaarError = '';
    @track _a1EmailError = '';
    @track _a1MobileError = '';

    @track stateOptions = [];

    @wire(getObjectInfo, { objectApiName: BOOKING_OBJECT })
    bookingObjectInfo;

    @wire(getPicklistValues, {
        recordTypeId: '$bookingObjectInfo.data.defaultRecordTypeId',
        fieldApiName: STATE_FIELD
    })
    wiredStatePicklist({ data, error }) {
        if (data) {
            this.stateOptions = data.values;
        } else if (error) {
            console.error('Error loading State picklist:', error);
        }
    }

    @track state2Options = [];

    @wire(getPicklistValues, {
        recordTypeId: '$bookingObjectInfo.data.defaultRecordTypeId',
        fieldApiName: STATE2_FIELD
    })
    wiredState2Picklist({ data, error }) {
        if (data) {
            this.state2Options = data.values;
        } else if (error) {
            console.error('Error loading State2 picklist:', error);
        }
    }

    @track state3Options = [];

    @wire(getPicklistValues, {
        recordTypeId: '$bookingObjectInfo.data.defaultRecordTypeId',
        fieldApiName: STATE3_FIELD
    })
    wiredState3Picklist({ data, error }) {
        if (data) {
            this.state3Options = data.values;
        } else if (error) {
            console.error('Error loading State3 picklist:', error);
        }
    }

    get a1PanError() { return this._a1PanError; }
    get a1AadhaarError() { return this._a1AadhaarError; }
    get a1EmailError() { return this._a1EmailError; }
    get a1MobileError() { return this._a1MobileError; }
    @track fieldErrors = {};

_clearFieldError(field) {
    if (!this.fieldErrors[field]) return;
    const updated = { ...this.fieldErrors };
    delete updated[field];
    this.fieldErrors = updated;
}
_isFieldInvalid(field) {
    return !!this.fieldErrors[field];
}

get plotNoErrorMsg() { return this.fieldErrors.plotNo || ''; }
get plotNoStyle() { return this._isFieldInvalid('plotNo') ? 'border: 2px solid #ea001e !important; background: #fff5f5 !important;' : ''; }

get a1NameErrorMsg() { return this.fieldErrors.a1Name || ''; }
get a1NameStyle() { return this._isFieldInvalid('a1Name') ? 'border: 2px solid #ea001e !important; background: #fff5f5 !important;' : ''; }

get a1MobileStyle() { return (this._isFieldInvalid('a1Mobile') || this._a1MobileError) ? 'border: 2px solid #ea001e !important; background: #fff5f5 !important;' : ''; }
get a1PanStyle() { return (this._isFieldInvalid('a1Pan') || this._a1PanError) ? 'border: 2px solid #ea001e !important; background: #fff5f5 !important;' : ''; }
get a1AadhaarStyle() { return (this._isFieldInvalid('a1Aadhaar') || this._a1AadhaarError) ? 'border: 2px solid #ea001e !important; background: #fff5f5 !important;' : ''; }
get a1EmailStyle() { return (this._isFieldInvalid('a1Email') || this._a1EmailError) ? 'border: 2px solid #ea001e !important; background: #fff5f5 !important;' : ''; }

get permLine1ErrorMsg() { return this.fieldErrors.permLine1 || ''; }
get permLine1Style() { return this._isFieldInvalid('permLine1') ? 'border: 2px solid #ea001e !important; background: #fff5f5 !important;' : ''; }
get permLine2ErrorMsg() { return this.fieldErrors.permLine2 || ''; }
get permLine2Style() { return this._isFieldInvalid('permLine2') ? 'border: 2px solid #ea001e !important; background: #fff5f5 !important;' : ''; }
get permLine3ErrorMsg() { return this.fieldErrors.permLine3 || ''; }
get permLine3Style() { return this._isFieldInvalid('permLine3') ? 'border: 2px solid #ea001e !important; background: #fff5f5 !important;' : ''; }
get permCityErrorMsg() { return this.fieldErrors.permCity || ''; }
get permCityStyle() { return this._isFieldInvalid('permCity') ? 'border: 2px solid #ea001e !important; background: #fff5f5 !important;' : ''; }
get permPinErrorMsg() { return this.fieldErrors.permPin || ''; }
get permPinStyle() { return this._isFieldInvalid('permPin') ? 'border: 2px solid #ea001e !important; background: #fff5f5 !important;' : ''; }
get permDistrictErrorMsg() { return this.fieldErrors.permDistrict || ''; }
get permDistrictStyle() { return this._isFieldInvalid('permDistrict') ? 'border: 2px solid #ea001e !important; background: #fff5f5 !important;' : ''; }
get permStateErrorMsg() { return this.fieldErrors.permState || ''; }
get permStateStyle() { return this._isFieldInvalid('permState') ? 'border: 2px solid #ea001e !important; background: #fff5f5 !important;' : ''; }
get permCountryErrorMsg() { return this.fieldErrors.permCountry || ''; }
get permCountryStyle() { return this._isFieldInvalid('permCountry') ? 'border: 2px solid #ea001e !important; background: #fff5f5 !important;' : ''; }

    _stateSelectSynced = false;
    _corrAddressSynced = false;
    _state2SelectSynced = false;
    _a2AddressSynced = false;

    _state3SelectSynced = false;

    renderedCallback() {
        if (this.stateOptions.length && this.formData.permState && !this._stateSelectSynced) {
            const selectEl = this.template.querySelector('select[data-field="permState"]');
            if (selectEl) {
                selectEl.value = this.formData.permState;
                this._stateSelectSynced = true;
            }
        }

        if (this.formData.corrAddress && !this._corrAddressSynced) {
            const textareaEl = this.template.querySelector('textarea[data-field="corrAddress"]');
            if (textareaEl) {
                textareaEl.value = this.formData.corrAddress;
                this._corrAddressSynced = true;
            }
        }

        if (this.formData.a2Address && !this._a2AddressSynced) {
            const textareaEl = this.template.querySelector('textarea[data-field="a2Address"]');
            if (textareaEl) {
                textareaEl.value = this.formData.a2Address;
                this._a2AddressSynced = true;
            }
        }

        if (this.state2Options.length && this.formData.a2State && !this._state2SelectSynced) {
            const selectEl = this.template.querySelector('select[data-field="a2State"]');
            if (selectEl) {
                selectEl.value = this.formData.a2State;
                this._state2SelectSynced = true;
            }
        }

        if (this.state3Options.length && this.formData.a3State && !this._state3SelectSynced) {
            const selectEl = this.template.querySelector('select[data-field="a3State"]');
            if (selectEl) {
                selectEl.value = this.formData.a3State;
                this._state3SelectSynced = true;
            }
        }
    }
    /* ──────────────────────────────────────
       Apex call — load booking record data
    ────────────────────────────────────── */
    _loadBookingData(bookingId) {
        this.isLoading = true;
        getBookingData({ bookingId: bookingId })
            .then(data => {
                if (data) {
                    this._populateFormFromRecord(data);
                    if (data.Project__c) {
                        this._fetchProjectEscrow(data.Project__c);
                    }
                }
            })
            .catch(err => {
                console.error('Error loading booking data:', err);
            })
            .finally(() => {
                this.isLoading = false;
            });
    }

    /* ──────────────────────────────────────
       Fetch Project Escrow Details
    ────────────────────────────────────── */
    _fetchProjectEscrow(projectId) {
        getProjectEscrow({ projectId: projectId })
            .then(proj => {
                if (proj) {
                    this.escrowBankName = proj.Name_of_the_Bank__c || this.escrowBankName;
                    this.escrowAccountName = proj.Account_Name__c || this.escrowAccountName;
                    this.escrowBranchAddress = proj.Branch_Address__c || this.escrowBranchAddress;
                    this.escrowAccountNumber = proj.Account_Number__c || this.escrowAccountNumber;
                    this.escrowIfscCode = proj.IFSC_Code__c || this.escrowIfscCode;
                }
            })
            .catch(err => {
                console.error('Error loading project escrow data:', err);
            });
    }



    /* ──────────────────────────────────────
       Populate form fields from existing record
       CHANGE: projectPhase ← Project_c (Name),
               plotNo       ← Unit__c,
               bookingFormNo← Name
    ────────────────────────────────────── */
    _populateFormFromRecord(d) {
        let leadSource = '';
        let subSource = '';

        if (d.Opportunity__r) {
            if (d.Opportunity__r.Lead__r) {
                leadSource = d.Opportunity__r.Lead__r.LeadSource || '';
                subSource = d.Opportunity__r.Lead__r.Lead_Sub_Source__c || '';
            } else {
                leadSource = d.Opportunity__r.LeadSource || '';
                subSource = d.Opportunity__r.Sub_Sources__c || '';
            }
        }

        this.formData = {
            ...this.formData,
            // CHANGE: Map Project Name → projectPhase, Unit__c → plotNo, Name → bookingFormNo
            projectPhase: d.Project__r ? (d.Project__r.Name || '') : (d.Project_Phase__c || ''),
            plotNo: (d.Unit__r ? d.Unit__r.Name : null) || d.Unit__c || d.Plot_No__c || '',
            bookingFormNo: d.Name || d.Booking_Form_No__c || '',
            dateOfBooking: d.Date_of_Booking__c || '',
            leadId: d.Lead_ID__c || '',
            // Applicant 1
            a1Salutation: d.Salutation__c || '',
            a1Name: d.Full_Name__c || '',
            a1Dob: d.Date_of_Birth__c || '',
            a1RelativeName: d.Son_Daughter_Wife_of__c || '',
            a1Nationality: d.Nationality__c || 'Indian',
            a1Pan: d.PAN__c || '',
            a1Aadhaar: d.Aadhaar_No__c || '',
            a1Email: d.Email_ID__c || '',
            a1Mobile: d.Mobile_No__c || '',
            a1AltMobile: d.Alternative_No__c || '',
            // Applicant 2
            a2Salutation: d.Salutation_secondbookingform__c || '',
            a2Name: d.Full_Name_secondbookingform__c || '',
            a2Address: d.Address__c || '',
            a2State: d.State2__c || '',
            a2Dob: d.Date_of_Birth_secondbookingform__c || '',
            a2RelativeName: d.Son_Daughter_Wife_of_secondbookingform__c || '',
            a2Nationality: d.Nationality_secondbookingform__c || '',
            a2Pan: d.PAN_secondbookingform__c || '',
            a2Aadhaar: d.Aadhaar_No_secondbookingform__c || '',
            a2Email: d.E_mail_ID_secondbookingform__c || '',
            a2Mobile: d.Mobile_No_secondbookingform__c || '',
            a2AltMobile: d.Alternative_No_secondbookingform__c || '',
            // Applicant 3
            a3Salutation: d.Salutation_thirdbookingform__c || '',
            a3Name: d.Full_Name_thirdbookingform__c || '',
            a3Dob: d.Date_of_Birth_thirdbookingform__c || '',
            a3RelativeName: d.Son_Daughter_Wife_of_thirdbookingform__c || '',
            a3Nationality: d.Nationality_thirdbookingform__c || '',
            a3Pan: d.PAN_thirdbookingform__c || '',
            a3Aadhaar: d.Aadhaar_No_thirdbookingform__c || '',
            a3Email: d.E_mail_ID_thirdbookingform__c || '',
            a3Mobile: d.Mobile_No_thirdbookingform__c || '',
            a3AltMobile: d.Alternative_No_thirdbookingform__c || '',
            // Addresses
            corrAddress: d.Address_for_Correspondence__c || '',
            // permAddress: d.Permanent_Address__c || '',
            permLine1: d.Address_Line_1__c || '',
            permLine2: d.Address_Line_2__c || '',
            permLine3: d.Address_Line_3__c || '',
            permCity: d.City_Town__c || '',
            permPin: d.PIN__c || '',
            permDistrict: d.District__c || '',
            permState: d.State__c || '',
            permCountry: d.Country__c || '',
            // Personal Details
            orgTypeOther: d.Others_please_specify__c || '',
            industryOther: d.Others_industry_please_specify__c || '',
            functionOther: d.Others_function_please_specify__c || '',
            officeAddress: d.Office_Address__c || '',
            officePhone: d.Office_Phone_Number__c || '',
            // Source of Booking
            portalOther: d.portalOther || '',
            referralName: d.Referral_Customer_Name__c || '',
            referralProject: d.Referrer_s_Project_Name_Unit_No__c || '',
            referralCoupon: d.Referral_Coupon_Code__c || '',
            empName: d.Employee_Name__c || '',
            empId: d.Employee_ID__c || '',
            // Funding — CHANGE: now single-select radio, stored as string
            fundingSource: d.Source_of_Funding__c || '',
            bankOther: d.Others_Bank__c || '',
            // Payment — CHANGE: now single-select radio
            paymentMethod: d.Earnest_Money_Deposited__c || '',
            transactionNo: d.Cheque_Draft_Transaction_No__c || '',
            payAmount: d.Amount__c || '',
            payDate: d.Date__c || '',
            payBank: d.Bank__c || '',
            payBranch: d.Branch__c || '',
            // Declarations
            decl1: d.Declaration_Confirmation__c || false,
            decl2: d.TDS_Declaration_194IA__c || false,
            decl3: d.Address_Change_Notification_Undertaking__c || false,
            declNri: d.NRI_PIO_OCI_Declaration__c || false,
            opportunityLeadSource: leadSource,
            opportunitySubSource: subSource,
            a3State: d.State3__c || '',

        };

        // Restore bank radio selection from saved value
        if (d.List_of_Banks__c) {
            this.banks = this.banks.map(b => ({ ...b, checked: b.value === d.List_of_Banks__c }));
        }
    }

    handleNextPage() {
        if (!this._validatePage1()) return;
        this.currentPage = 2;
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        setTimeout(() => {
            const el = this.template.querySelector('.form-wrapper');
            if (el) el.scrollIntoView({ behavior: 'smooth', block: 'start' });
        }, 50);
    }

    handlePrevPage() {
        this.currentPage = 1;
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        setTimeout(() => {
            const el = this.template.querySelector('.form-wrapper');
            if (el) el.scrollIntoView({ behavior: 'smooth', block: 'start' });
        }, 50);
    }

    /* ──────────────────────────────────────
       Form Data
       CHANGE: replaced fundingBankLoan/fundingSelf boolean pair
               with fundingSource string; same for paymentMethod
    ────────────────────────────────────── */
    @track formData = {
        projectPhase: '', plotNo: '', bookingFormNo: '', dateOfBooking: '', leadId: '',
        a1Salutation: '', a1Name: '', a1Dob: '', a1RelativeName: '',
        a1Nationality: 'Indian', a1Pan: '', a1Aadhaar: '',
        a1Email: '', a1Mobile: '', a1AltMobile: '',
        a2Salutation: '', a2Name: '', a2Dob: '', a2RelativeName: '',
        a2Nationality: '', a2Pan: '', a2Aadhaar: '',
        a2Email: '', a2Mobile: '', a2AltMobile: '',
        a3Salutation: '', a3Name: '', a3Dob: '', a3RelativeName: '',
        a3Nationality: '', a3Pan: '', a3Aadhaar: '',
        a3Email: '', a3Mobile: '', a3AltMobile: '',
        // corrAddress: '', permAddress: '',
        permLine1: '', permLine2: '', permLine3: '',
        permCity: '', permPin: '', permDistrict: '',
        permState: '', permCountry: '',
        orgTypeOther: '', industryOther: '', functionOther: '',
        officeAddress: '', officePhone: '',
        portalOther: '',
        referralName: '', referralProject: '', referralPlotNo: '', referralCoupon: '',
        empName: '', empId: '',
        // CHANGE: single string instead of two booleans
        fundingSource: '',
        bankOther: '',
        // CHANGE: single string instead of three booleans
        paymentMethod: '',
        transactionNo: '', payAmount: '', payDate: '', payBank: '', payBranch: '',
        decl1: false, decl2: false, decl3: false, declNri: false,
        sig1Date: '', sig1Place: '',
        sig2Date: '', sig2Place: '',
        sig3Date: '', sig3Place: '',
        opportunityLeadSource: '',
        opportunitySubSource: '',
        a2Address: '', a2State: '',
        a3State: '',


    };

    /* ──────────────────────────────────────
       Toast / Loading State
    ────────────────────────────────────── */
    @track showToast = false;
    @track toastMessage = '';
    @track isGeneratingPdf = false;
    @track isSaving = false;

    /* ──────────────────────────────────────
       Nationality Getters
    ────────────────────────────────────── */
    get a1IsIndian() { return this.formData.a1Nationality === 'Indian'; }
    get a1IsNri() { return this.formData.a1Nationality === 'NRI'; }
    get a2IsIndian() { return this.formData.a2Nationality === 'Indian'; }
    get a2IsNri() { return this.formData.a2Nationality === 'NRI'; }
    get a3IsIndian() { return this.formData.a3Nationality === 'Indian'; }
    get a3IsNri() { return this.formData.a3Nationality === 'NRI'; }

    /* ──────────────────────────────────────
       CHANGE: Funding / Payment Radio Getters
    ────────────────────────────────────── */
    get isBankLoan() { return this.formData.fundingSource === 'Bank Loan'; }
    get isSelfFunding() { return this.formData.fundingSource === 'Self Funding'; }
    get isPayCheque() { return this.formData.paymentMethod === 'Cheque / Draft'; }
    get isPayNeft() { return this.formData.paymentMethod === 'NEFT / RTGS'; }
    get isPayCard() { return this.formData.paymentMethod === 'Credit / Debit Card'; }

    /* ──────────────────────────────────────
       Funding / Document Visibility Getters
    ────────────────────────────────────── */
    get hasAnyFundingSelected() {
        return !!this.formData.fundingSource;
    }

    get hasNriApplicant() {
        return (
            this.formData.a1Nationality === 'NRI' ||
            this.formData.a2Nationality === 'NRI' ||
            this.formData.a3Nationality === 'NRI'
        );
    }

    /*
     * CHANGE: Swapped logic:
     *   Bank Loan    → KYC + Financial/Income + Self-Employed + Additional (previously Self Funding logic)
     *   Self Funding → KYC only                                             (previously Bank Loan logic)
     *   NRI shown only when applicant is NRI (unchanged)
     */


    get visibleDocumentCategories() {
        const allCats = this.documentCategories;
        let visibleNames = [];

        if (this.formData.fundingSource === 'Self Funding') {
            // CHANGE: Self Funding now shows KYC only (previously Bank Loan behaviour)
            visibleNames = ['KYC Documents'];
        } else if (this.formData.fundingSource === 'Bank Loan') {
            // CHANGE: Bank Loan now shows all categories (previously Self Funding behaviour)
            visibleNames = [
                'KYC Documents',
                'Financial / Income Compliance',
                'Self-Employed / Business Owners',
                'Additional Documents',
            ];
        }
        //kunj
        if (this.a2HasData) visibleNames.push('KYC Documents — 2nd Applicant');
        if (this.a3HasData) visibleNames.push('KYC Documents — 3rd Applicant');
        //kunj
        // NRI shown only when an NRI applicant exists
        if (this.hasNriApplicant) {
            if (!visibleNames.includes('NRI / OCI / Foreign National')) {
                const insertIdx = visibleNames.indexOf('Additional Documents');
                if (insertIdx !== -1) {
                    visibleNames.splice(insertIdx, 0, 'NRI / OCI / Foreign National');
                } else {
                    visibleNames.push('NRI / OCI / Foreign National');
                }
            }
        }

        return allCats
            .filter(c => visibleNames.includes(c.category))
            .map(c => ({
                ...c,
                isKycCategory: c.category.startsWith('KYC Documents'),//kunj
                docs: c.docs.map(d => ({
                    ...d,
                    uploadedFiles: d.uploadedFiles || [],
                    hasUploadedFiles: (d.uploadedFiles || []).length > 0,
                })),
            }));
    }

    /* ──────────────────────────────────────
       Organisation Types
    ────────────────────────────────────── */
    @track orgTypes = [
        { value: 'Pvt. Ltd.', checked: false },
        { value: 'Public Ltd.', checked: false },
        { value: 'Govt', checked: false },
        { value: 'Self Employed / Business', checked: false },
        { value: 'Self Employed Professional', checked: false },
    ];

    @track industries = [
        { value: 'IT', checked: false },
        { value: 'ITES/BPO/KPO', checked: false },
        { value: 'Manufacturing', checked: false },
        { value: 'Retail Service', checked: false },
        { value: 'Hospitality Service', checked: false },
        { value: 'Travel/Transport', checked: false },
        { value: 'Medical/Pharmaceuticals', checked: false },
        { value: 'Media/Entertainment', checked: false },
        { value: 'Real Estate', checked: false },
        { value: 'FMCG', checked: false },
    ];

    @track functions = [
        { value: 'Software', checked: false },
        { value: 'Sales & Marketing', checked: false },
        { value: 'HR/Administration', checked: false },
        { value: 'Legal', checked: false },
        { value: 'Production', checked: false },
        { value: 'HR', checked: false },
    ];

    @track generalSources = [
        { value: 'Print Ads', checked: false },
        { value: 'Social Media', checked: false },
        { value: 'Sunpure homes website', checked: false },
        { value: 'Hoardings', checked: false },
        { value: 'Other Outdoor', checked: false },
        { value: 'Promotional SMS/e-mail', checked: false },
        { value: 'Television', checked: false },
        { value: 'Radio', checked: false },
        { value: 'Expo', checked: false },
        { value: 'Word of Mouth', checked: false },
        { value: 'Flute Board', checked: false },
        { value: 'Events / NRI Expo', checked: false },
    ];

    @track portalSources = [
        { value: 'Housing', checked: false },
        { value: '99 Acres', checked: false },
        { value: 'Magic Bricks', checked: false },
        { value: 'Channel Partner', checked: false },
        { value: 'Common Floor', checked: false },
        { value: 'Roof & Floor', checked: false },
    ];

    /* CHANGE: Banks now use radio (single-select) — checked acts as selected */
    @track banks = [
        { value: 'SBI', checked: false },
        { value: 'ICICI', checked: false },
        { value: 'HDFC', checked: false },
        { value: 'LIC', checked: false },
        { value: 'Canara Bank', checked: false },
    ];

    @track documentCategories = [
        {
            category: 'KYC Documents', note: 'Mandatory' ,isMandatory: true,
            docs: [
                { id: 'kyc1', label: 'PAN Card — Permanent Account Number Card', checked: false, uploadedFiles: [] },
                { id: 'kyc2', label: 'Aadhaar Card — Government-issued unique identity card', checked: false, uploadedFiles: [] },
                { id: 'kyc3', label: 'Proof of Address (any one): Aadhaar / Passport / Voter ID / Driving Licence / Electricity Bill / Telephone Bill / Rental Agreement', checked: false, uploadedFiles: [] },
                { id: 'kyc4', label: 'Passport-size Photographs (Two copies of each Applicant)', checked: false, uploadedFiles: [] },
            ]
        },
         //kunj
        {
            category: 'KYC Documents — 2nd Applicant', note: '2nd Applicant details provided',isMandatory: true,
            docs: [
                { id: 'kyc1_a2', label: 'PAN Card — Permanent Account Number Card', checked: false, uploadedFiles: [] },
                { id: 'kyc2_a2', label: 'Aadhaar Card — Government-issued unique identity card', checked: false, uploadedFiles: [] },
                { id: 'kyc3_a2', label: 'Proof of Address (any one): Aadhaar / Passport / Voter ID / Driving Licence / Electricity Bill / Telephone Bill / Rental Agreement', checked: false, uploadedFiles: [] },
                { id: 'kyc4_a2', label: 'Passport-size Photographs (Two copies of each Applicant)', checked: false, uploadedFiles: [] },
            ]
        },
        {
            category: 'KYC Documents — 3rd Applicant', note: '3rd Applicant details provided',isMandatory: true,
            docs: [
                { id: 'kyc1_a3', label: 'PAN Card — Permanent Account Number Card', checked: false, uploadedFiles: [] },
                { id: 'kyc2_a3', label: 'Aadhaar Card — Government-issued unique identity card', checked: false, uploadedFiles: [] },
                { id: 'kyc3_a3', label: 'Proof of Address (any one): Aadhaar / Passport / Voter ID / Driving Licence / Electricity Bill / Telephone Bill / Rental Agreement', checked: false, uploadedFiles: [] },
                { id: 'kyc4_a3', label: 'Passport-size Photographs (Two copies of each Applicant)', checked: false, uploadedFiles: [] },
            ]
        },
        //kunj
        {
            category: 'Financial / Income Compliance', note: 'For verification or bank loan processing',
            docs: [
                { id: 'fin1', label: 'Latest 3 Months\' Bank Statements', checked: false, uploadedFiles: [] },
                { id: 'fin2', label: 'Latest 3 Months\' Salary Slips', checked: false, uploadedFiles: [] },
                { id: 'fin3', label: 'Income Tax Returns (ITR) for the last 2 years', checked: false, uploadedFiles: [] },
                { id: 'fin4', label: 'Form 16 (latest) — Annual salary certificate issued by employer', checked: false, uploadedFiles: [] },
            ]
        },
        {
            category: 'Self-Employed / Business Owners', note: 'As applicable',
            docs: [
                { id: 'se1', label: 'GST Registration Certificate — if applicable', checked: false, uploadedFiles: [] },
                { id: 'se2', label: 'Business Establishment Documents (Partnership Deed / LLP Agreement / Certificate of Incorporation)', checked: false, uploadedFiles: [] },
                { id: 'se3', label: 'Latest 12 Months\' Bank Statements (Business Account)', checked: false, uploadedFiles: [] },
                { id: 'se4', label: 'Audited Financial Statements for the last 2 years (P&L + Balance Sheet)', checked: false, uploadedFiles: [] },
            ]
        },
        {
            category: 'NRI / OCI / Foreign National', note: 'NRI = Non-Resident Indian; OCI = Overseas Citizen of India',
            docs: [
                { id: 'nri1', label: 'Passport (Foreign or Indian) — Notarized copy', checked: false, uploadedFiles: [] },
                { id: 'nri2', label: 'OCI Card / PIO Card', checked: false, uploadedFiles: [] },
                { id: 'nri3', label: 'Valid Visa or Work Permit', checked: false, uploadedFiles: [] },
                { id: 'nri4', label: 'Overseas Address Proof', checked: false, uploadedFiles: [] },
                { id: 'nri5', label: 'NRE / NRO Bank Account Details', checked: false, uploadedFiles: [] },
                { id: 'nri6', label: 'PAN Card — Mandatory even for NRIs', checked: false, uploadedFiles: [] },
            ]
        },
        {
            category: 'Additional Documents', note: 'As Applicable',
            docs: [
                { id: 'add1', label: 'Proof of Relationship for Joint Purchasers (Marriage Certificate / Birth Certificate / Legal Guardianship)', checked: false, uploadedFiles: [] },
                { id: 'add2', label: 'Power of Attorney (POA) — Notarized/registered as applicable', checked: false, uploadedFiles: [] },
                { id: 'add3', label: 'For Company / Corporate Purchases: Board Resolution + Authorisation Letter + KYC of authorised signatory', checked: false, uploadedFiles: [] },
                { id: 'add4', label: 'Any Other Document Required by the Company, RERA authorities, or lending institutions', checked: false, uploadedFiles: [] },
            ]
        },
    ];
//kunj
    get a2HasData() {
        const fd = this.formData;
        return !!(fd.a2Name || fd.a2Dob || fd.a2RelativeName ||
            fd.a2Pan || fd.a2Aadhaar || fd.a2Email || fd.a2Mobile ||
            fd.a2AltMobile || fd.a2Address);
    }

    get a3HasData() {
        const fd = this.formData;
        return !!(fd.a3Name || fd.a3Dob || fd.a3RelativeName ||
            fd.a3Pan || fd.a3Aadhaar || fd.a3Email || fd.a3Mobile ||
            fd.a3AltMobile);
    }
    //kunj
    /* ──────────────────────────────────────
       Terms & Conditions
    ────────────────────────────────────── */
    get termsAndConditions() {
        return [
            { id: 1, title: 'Application & Acceptance', body: 'Submission of this Booking Form along with payment of the Booking Amount constitutes a firm and unconditional offer by the Purchaser to purchase the Unit, subject to acceptance by the Company. Acceptance shall be at the sole discretion of the Company.' },
            { id: 2, title: 'Booking Amount (Non-Interest Bearing)', body: 'The booking amount payable by the Purchaser constitutes 10% of the total consideration of the said Unit and shall be payable immediately by the Purchaser on signing the Booking Form.' },
            { id: 3, title: 'No Right Created by Application', body: 'Mere submission of the booking application does not create any right, title, interest, or claim over the said Property. Allotment of the said Property shall be solely at the discretion of the Company - M.K. Infra Holdings Pvt Ltd. (Sunpure Homes). In case the said Property is not allotted, the booking amount shall be refunded immediately without interest.' },
            { id: 4, title: 'Execution of Agreement for Sale', body: 'The Purchaser shall, within 15 (fifteen) days from the date of booking, execute the Agreement for Sale and simultaneously remit an amount equivalent to 20% of the Total Consideration (inclusive of the Booking Amount). In the event the Purchaser fails to execute the Agreement for Sale and/or remit the aforesaid amount within the stipulated period, the booking of the Unit shall stand automatically cancelled without further notice, and the amounts paid till such date shall be dealt with in accordance with Clause 6 herein.' },
            { id: 5, title: 'Payment Obligations, Schedule & Delay', body: 'The Purchaser shall strictly adhere to the payment schedule as set out in the Booking Form and/or Agreement for Sale. Any delay in payment shall attract interest at the rate of 18% per annum for the period of delay until realization. Without prejudice to the above, in the event of continued default beyond 15 (fifteen) days from the due date, or failure to complete execution of the Sale Agreement within the agreed timelines, the Seller/Developer shall be entitled to cancel the booking by written notice, and the amounts paid shall be dealt with in accordance with Clause 6 herein.' },
            {
                id: 6,
                title: 'Cancellation, Refund, Forfeiture & Withdrawal',
                body: 'In the event of:',
                subList: [
                    'Failure to execute the Agreement for Sale within the stipulated timeline;',
                    'Delay or default in payment beyond the permitted cure period;',
                    'Failure to complete execution/registration of the Sale Deed within the agreed timelines;',
                    'Dishonour of any payment instrument; or',
                    'Material misrepresentation or suppression of facts by the Purchaser, the Seller/Developer shall be entitled to cancel the booking, either automatically where expressly provided or by issuance of written notice.'
                ],
                body2: 'Upon such cancellation, the amounts paid by the Purchaser shall be refunded after deduction of reasonable cancellation charges, which shall include:',
                bulletList: [
                    'The Booking Amount, to the extent permissible under applicable law;',
                    'Brokerage/commission actually incurred;',
                    'Statutory dues, taxes, and government charges already paid or payable;',
                    'Administrative and processing costs; and',
                    'Any other actual and demonstrable losses or expenses incurred by the Seller/Developer on account of such cancellation.'
                ],
                body3: 'All deductions shall be reasonable, proportionate, and supported by records, and the balance amount, if any, shall be refunded within 60 (sixty) days from the date of cancellation. In the case of voluntary cancellation by the Purchaser, the above provisions shall apply mutatis mutandis.'
            }, { id: 7, title: 'Execution of Sale Deed', body: 'The Seller is and shall at all times remain ready and willing to execute the absolute Sale Deed in favour of the Purchaser, subject solely to the Purchaser remitting the entire Sale Consideration as agreed. Upon receipt of the full Sale Consideration, the Seller shall execute the Sale Deed at any time as may be mutually scheduled, and in any event within a period of thirty (30) days from the date of execution of this Agreement. It is expressly clarified that no delay shall be attributable to the Seller in the absence of receipt of the full Sale Consideration.' },
            { id: 8, title: 'Project Details & Definitive Documentation', body: 'Details relating to carpet area (for apartments), plot extent (for villas, where applicable), specifications, amenities, plans, and timelines shall be governed by the Agreement for Sale and related documents.' },
            { id: 9, title: 'Taxes & Statutory Charges', body: 'All applicable charges including stamp duty, registration charges, GST, statutory levies, and any future increases shall be borne solely by the Purchaser.' },
            { id: 10, title: 'Price Applicability', body: 'The applicable price shall be the one prevailing on the date of booking and shall be confirmed upon issuance of the allotment.' },
            { id: 11, title: 'No Transfer / No Shifting', body: 'The Purchaser shall not be entitled to shift the booking within or across projects, except at the sole discretion of the Company. Transfer to a third party shall be permitted only after execution of definitive agreements and subject to applicable charges and approvals.' },
            { id: 12, title: 'Modifications & Approvals', body: 'The Company reserves the right to make modifications to layout plans, building plans, specifications, or amenities, as required by competent authorities or for technical reasons, provided such changes do not materially and adversely affect the Unit.' },
            { id: 13, title: 'Project-Specific Payment', body: 'All payments made shall be specific to the Unit applied for, and no claim shall arise in respect of any other project of the Company.' },
            { id: 14, title: 'Binding Nature & Governing Documents', body: 'These Terms & Conditions form an integral part of the Application for Allotment and shall be read along with the Agreement for Sale. In case of conflict, the terms of the Agreement for Sale shall prevail. The Purchaser affirms that he/she/they have understood the legal implications of these conditions and agree to be fully bound by them.' },
            { id: 15, title: 'Legal Nature & Jurisdiction', body: 'This Booking Form is merely an expression of interest and does not create any right to allotment or conveyance in favour of the Purchaser, and the Company shall not be obligated to allot the plot or execute any conveyance until execution of the Sale Agreement. The Purchaser expressly agrees that no right to seek specific performance shall arise solely on the basis of this Booking Form. The Company shall not be liable for any delay or non-performance arising due to force majeure events, including but not limited to acts of God, governmental actions, statutory approvals, court orders, or circumstances beyond the Company\'s reasonable control. All disputes arising out of or in connection with this Booking Form shall be subject to the exclusive jurisdiction of the courts at Mysuru City.' },
        ];
    }

    /* ──────────────────────────────────────
       Generic Field Change Handler
    ────────────────────────────────────── */
    handleChange(event) {
        const field = event.target.dataset.field;
        const type = event.target.dataset.type;
        if (!field) return;
        let value;
        if (type === 'checkbox') {
            value = event.target.checked;
        } else if (event.target.type === 'radio') {
            value = event.target.value;
        } else {
            value = event.target.value;
        }
        this.formData = { ...this.formData, [field]: value };
        this._clearFieldError(field);

        // CHANGE: inline format validation for 1st Applicant fields
        if (field === 'a1Pan') this._a1PanError = this._validatePan(value);
        if (field === 'a1Aadhaar') this._a1AadhaarError = this._validateAadhaar(value);
        if (field === 'a1Email') this._a1EmailError = this._validateEmail(value);
        if (field === 'a1Mobile') this._a1MobileError = this._validateMobile(value);
    }

    /* ──────────────────────────────────────
       CHANGE: Radio Handlers for Funding & Payment
    ────────────────────────────────────── */
    handleFundingChange(event) {
        this.formData = { ...this.formData, fundingSource: event.target.value };
    }

    handlePayMethodChange(event) {
        this.formData = { ...this.formData, paymentMethod: event.target.value };
    }

    /* ──────────────────────────────────────
       Checkbox Array Handlers
    ────────────────────────────────────── */
    handleOrgTypeChange(event) { this.orgTypes = this._toggleCheckbox(this.orgTypes, event.target.dataset.value); }
    handleIndustryChange(event) { this.industries = this._toggleCheckbox(this.industries, event.target.dataset.value); }
    handleFunctionChange(event) { this.functions = this._toggleCheckbox(this.functions, event.target.dataset.value); }
    handleGeneralSourceChange(event) { this.generalSources = this._toggleCheckbox(this.generalSources, event.target.dataset.value); }
    handlePortalSourceChange(event) { this.portalSources = this._toggleCheckbox(this.portalSources, event.target.dataset.value); }

    /* CHANGE: Banks are now single-select radio buttons */
    handleBankChange(event) {
        const selected = event.target.value;
        this.banks = this.banks.map(b => ({ ...b, checked: b.value === selected }));
    }

    handleDocCheck(event) {
        const cat = event.target.dataset.cat;
        const id = event.target.dataset.id;
        this.documentCategories = this.documentCategories.map(c => {
            if (c.category !== cat) return c;
            return { ...c, docs: c.docs.map(d => d.id === id ? { ...d, checked: !d.checked } : d) };
        });
    }

    _toggleCheckbox(arr, value) {
        return arr.map(item => item.value === value ? { ...item, checked: !item.checked } : item);
    }

    /* ──────────────────────────────────────
       Format Validators (1st Applicant)
    ────────────────────────────────────── */
    _validatePan(value) {
        if (!value) return '';
        return /^[A-Z]{5}[0-9]{4}[A-Z]{1}$/.test(value.toUpperCase())
            ? '' : 'Invalid PAN. Format: ABCDE1234F';
    }

    _validateAadhaar(value) {
        if (!value) return '';
        const digits = value.replace(/\s/g, '');
        return /^\d{12}$/.test(digits)
            ? '' : 'Invalid Aadhaar. Must be 12 digits.';
    }

    _validateEmail(value) {
        if (!value) return '';
        return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value)
            ? '' : 'Invalid email address.';
    }

    _validateMobile(value) {
        if (!value) return '';
        const digits = value.replace(/[\s\-\+]/g, '');
        return /^[6-9]\d{9}$/.test(digits)
            ? '' : 'Invalid mobile. Must be a 10-digit Indian number.';
    }

    /* ──────────────────────────────────────
       Per-Document File Upload Handler
    ────────────────────────────────────── */
    // handleDocFileUpload(event) {
    //     const catName = event.target.dataset.cat;
    //     const docId = event.target.dataset.docId;
    //     const files = Array.from(event.target.files);
    //     if (!files.length) return;

    //     files.forEach(file => {
    //         const reader = new FileReader();
    //         reader.onload = () => {
    //             const base64Data = reader.result.split(',')[1];
    //             this.documentCategories = this.documentCategories.map(c => {
    //                 if (c.category !== catName) return c;
    //                 return {
    //                     ...c,
    //                     docs: c.docs.map(d => {
    //                         if (d.id !== docId) return d;
    //                         const alreadyAdded = (d.uploadedFiles || []).some(f => f.name === file.name);
    //                         if (alreadyAdded) return d;
    //                         return {
    //                             ...d,
    //                             uploadedFiles: [
    //                                 ...(d.uploadedFiles || []),
    //                                 { name: file.name, base64: base64Data, type: file.type }
    //                             ]
    //                         };
    //                     })
    //                 };
    //             });
    //             // Upload immediately if we already have a recordId
    //             //  if (this._recordId) {
    //             //   this._uploadFileToSalesforce(file.name, file.type, base64Data, this._recordId, `${catName} — ${docId}`);
    //             //   }
    //         };
    //         reader.readAsDataURL(file);
    //     });
    //     event.target.value = '';
    // }
    handleDocFileUpload(event) {
        const catName = event.target.dataset.cat;
        const docId = event.target.dataset.docId;
        const files = Array.from(event.target.files);
        if (!files.length) return;

        files.forEach(file => {
            const reader = new FileReader();
            reader.onload = () => {
                const base64Data = reader.result.split(',')[1];
                const ext = this._getFileExtension(file.name);

                this.documentCategories = this.documentCategories.map(c => {
                    if (c.category !== catName) return c;
                    return {
                        ...c,
                        docs: c.docs.map(d => {
                            if (d.id !== docId) return d;

                            const existingCount = (d.uploadedFiles || []).length;
                            const cleanLabel = this._sanitizeLabel(d.label);
                            const applicantTag = this._applicantTagFromCategory(catName);//kunj
                            const suffix = existingCount > 0 ? `_${existingCount + 1}` : '';
                             const displayName = `${applicantTag}${cleanLabel}${suffix}${ext}`;// kunj

                            return {
                                ...d,
                                uploadedFiles: [
                                    ...(d.uploadedFiles || []),
                                    { name: displayName, base64: base64Data, type: file.type }
                                ]
                            };
                        })
                    };
                });
            };
            reader.readAsDataURL(file);
        });
        event.target.value = '';
    }
//kunj
    _applicantTagFromCategory(catName) {
        if (catName === 'KYC Documents — 2nd Applicant') return 'A2_';
        if (catName === 'KYC Documents — 3rd Applicant') return 'A3_';
        return '';
    }
    //kunj
    _getFileExtension(fileName) {
        if (!fileName) return '';
        const idx = fileName.lastIndexOf('.');
        return idx !== -1 ? fileName.substring(idx) : '';
    }

    _sanitizeLabel(label) {
        if (!label) return 'Document';
        let short = label.split('—')[0].split('(')[0].trim();
        return short.replace(/[^a-zA-Z0-9]+/g, '_').replace(/^_+|_+$/g, '') || 'Document';
    }

    handleRemoveDocFile(event) {
        const catName = event.currentTarget.dataset.cat;
        const docId = event.currentTarget.dataset.docId;
        const fileName = event.currentTarget.dataset.name;
        this.documentCategories = this.documentCategories.map(c => {
            if (c.category !== catName) return c;
            return {
                ...c,
                docs: c.docs.map(d => {
                    if (d.id !== docId) return d;
                    return { ...d, uploadedFiles: (d.uploadedFiles || []).filter(f => f.name !== fileName) };
                })
            };
        });
    }

    _uploadFileToSalesforce(fileName, fileType, base64Data, recordId, description) {
        uploadAttachment({ parentId: recordId, fileName, base64Data, contentType: fileType, description })
            .then(() => { this._showInlineToast(`"${fileName}" uploaded.`); })
            .catch(err => { this._showInlineToast('Upload error: ' + (err?.body?.message || 'Failed.')); });
    }

    // _uploadStagedFiles(recordId) {
    //     this.documentCategories.forEach(cat => {
    //         cat.docs.forEach(doc => {
    //             (doc.uploadedFiles || []).forEach(file => {
    //                 this._uploadFileToSalesforce(file.name, file.type, file.base64, recordId, `${cat.category} — ${doc.id}`);
    //             });
    //         });
    //     });
    // }
    _uploadStagedFiles(recordId) {
        this.documentCategories.forEach(cat => {
            cat.docs.forEach(doc => {
                (doc.uploadedFiles || []).forEach(file => {
                    this._uploadFileToSalesforce(file.name, file.type, file.base64, recordId, `${cat.category} — ${doc.id}`);
                });
            });
        });
    }
    /* ──────────────────────────────────────
       Build Payload
       CHANGE: uses fundingSource string &
               paymentMethod string; bank is single radio
    ────────────────────────────────────── */
    _buildPayload() {
        const fd = this.formData;

        const generalChecked = this.generalSources.some(o => o.checked);
        const portalChecked = this.portalSources.some(o => o.checked);
        const referralFilled = !!(fd.referralName || fd.referralProject || fd.referralCoupon);
        const empFilled = !!(fd.empName || fd.empId);

        let bookingSourceCategory = null;
        if (generalChecked) bookingSourceCategory = 'General';
        else if (portalChecked) bookingSourceCategory = 'Property Portals';
        else if (referralFilled) bookingSourceCategory = 'Referral (Existing Customer)';
        else if (empFilled) bookingSourceCategory = 'Employee Referral';

        const generalSourceDetails = this.generalSources.filter(o => o.checked).map(o => o.value).join('; ');
        const portalSourceDetails = this.portalSources.filter(o => o.checked).map(o => o.value).join('; ');
        const subSourceVal = [generalSourceDetails, portalSourceDetails].filter(Boolean).join('; ') || null;

        // CHANGE: fundingSource is now a single string
        const fundingSource = fd.fundingSource || null;

        // CHANGE: bank is now single radio selection
        const selectedBanks = this.banks.filter(o => o.checked).map(o => o.value).join('; ');

        const orgType = this.orgTypes.filter(o => o.checked).map(o => o.value).join('; ');
        const industry = this.industries.filter(o => o.checked).map(o => o.value).join('; ');
        const functionVal = this.functions.filter(o => o.checked).map(o => o.value).join('; ');

        // CHANGE: paymentMethod is now a single string
        const paymentMethod = fd.paymentMethod || null;

        return {
            projectPhase: fd.projectPhase, plotNo: fd.plotNo, bookingFormNo: fd.bookingFormNo,
            dateOfBooking: fd.dateOfBooking, leadId: fd.leadId,
            a1Salutation: fd.a1Salutation, a1Name: fd.a1Name, a1Dob: fd.a1Dob,
            a1RelativeName: fd.a1RelativeName, a1Nationality: fd.a1Nationality,
            a1Pan: fd.a1Pan, a1Aadhaar: fd.a1Aadhaar, a1Email: fd.a1Email,
            a1Mobile: fd.a1Mobile, a1AltMobile: fd.a1AltMobile,
            a2Salutation: fd.a2Salutation, a2Name: fd.a2Name, a2Dob: fd.a2Dob,
            a2RelativeName: fd.a2RelativeName, a2Nationality: fd.a2Nationality,
            a2Pan: fd.a2Pan, a2Aadhaar: fd.a2Aadhaar, a2Email: fd.a2Email,
            a2Mobile: fd.a2Mobile, a2AltMobile: fd.a2AltMobile,
            a3Salutation: fd.a3Salutation, a3Name: fd.a3Name, a3Dob: fd.a3Dob,
            a3RelativeName: fd.a3RelativeName, a3Nationality: fd.a3Nationality,
            a3Pan: fd.a3Pan, a3Aadhaar: fd.a3Aadhaar, a3Email: fd.a3Email,
            a3Mobile: fd.a3Mobile, a3AltMobile: fd.a3AltMobile,
            corrAddress: fd.corrAddress, permLine1: fd.permLine1,
            permLine2: fd.permLine2,
            permLine3: fd.permLine3,
            permCity: fd.permCity,
            permPin: fd.permPin,
            permDistrict: fd.permDistrict,
            permState: fd.permState,
            permCountry: fd.permCountry,
            orgType, orgTypeOther: fd.orgTypeOther,
            industry, industryOther: fd.industryOther,
            functionVal, functionOther: fd.functionOther,
            officeAddress: fd.officeAddress, officePhone: fd.officePhone,
            generalSource: bookingSourceCategory, portalSource: subSourceVal,
            portalOther: fd.portalOther, referralName: fd.referralName,
            referralProject: fd.referralProject, referralCoupon: fd.referralCoupon,
            empName: fd.empName, empId: fd.empId,
            fundingSource, selectedBanks, bankOther: fd.bankOther,
            paymentMethod, transactionNo: fd.transactionNo,
            payAmount: fd.payAmount, payDate: fd.payDate,
            payBank: fd.payBank, payBranch: fd.payBranch,
            decl1: fd.decl1, decl2: fd.decl2, decl3: fd.decl3, declNri: fd.declNri,
            bookingFormSubmitted: true,
            a2Address: fd.a2Address, a2State: fd.a2State,
            a3State: fd.a3State,


        };
    }

    /* ──────────────────────────────────────
       SUBMIT
    ────────────────────────────────────── */
    handleSubmit() {
        if (!this._validateRequired()) return;

        this.isSaving = true;
        const payload = this._buildPayload();

        saveBooking({ bookingId: this._recordId || null, formPayload: payload })
            .then(recordId => {
                this._uploadStagedFiles(recordId);

                const a2HasName = !!(payload.a2Name || '').trim();
                const a3HasName = !!(payload.a3Name || '').trim();

                if (a2HasName || a3HasName) {
                    createApplicantContacts({
                        bookingId: recordId,
                        formPayload: payload
                    })
                        .then(() => {
                            this._showInlineToast('Applicant contacts created successfully.');
                        })
                        .catch(err => {
                            const msg = err?.body?.message || 'Contact creation failed.';
                            this.dispatchEvent(new ShowToastEvent({
                                title: 'Warning',
                                message: 'Booking saved, but contact creation failed: ' + msg,
                                variant: 'warning',
                            }));
                        });
                }

                // ── NEW: Save Booking Form PDF ──
                Promise.all([
                    this._loadJsPdf(),
                    this._loadImageAsBase64(this.sunpureLogo),
                    this._loadImageAsBase64(this.rareEarthLogo)
                ])
                    .then(([JsPDF, sunpureImg, rareImg]) => {
                        if (JsPDF) {
                            const applicantName = (this.formData.a1Name || 'Applicant').replace(/\s+/g, '_');
                            const today = new Date().toISOString().split('T')[0];
                            const filename = `BookingForm_${applicantName}_${today}.pdf`;
                            const base64 = this._generateFullFormPdf(JsPDF, filename, true, { sunpureImg, rareImg });
                            if (base64) {
                                saveBookingFormPdf({
                                    bookingId: recordId,
                                    base64Data: base64,
                                    fileName: filename
                                }).catch(err => {
                                    console.error('PDF save error:', err);
                                });
                            }
                        }
                    });

                // ── Success toast ──
                this.dispatchEvent(new ShowToastEvent({
                    title: 'Booking Updated',
                    message: 'The booking record has been updated successfully.',
                    variant: 'success',
                }));

                setTimeout(() => {
                    try {
                        this.dispatchEvent(new CloseActionScreenEvent());
                    } catch (e) {
                        this.dispatchEvent(new CustomEvent('close', { bubbles: true, composed: true }));
                    }
                }, 1500);
            })
            .catch(error => {
                const msg = error?.body?.message || 'Unknown error occurred.';
                this.dispatchEvent(new ShowToastEvent({
                    title: 'Save Failed', message: msg, variant: 'error', mode: 'sticky',
                }));
                this._showInlineToast('Error: ' + msg);
            })
            .finally(() => { this.isSaving = false; });
    }

    /* ──────────────────────────────────────
       Download as PDF
    ────────────────────────────────────── */
    /* ──────────────────────────────────────
   Download as PDF — Full Form (Both Pages)
   Uses jsPDF from CDN (no static resource needed)
────────────────────────────────────── */
    handleDownloadPdf() {
        this.isGeneratingPdf = true;
        Promise.all([
            this._loadJsPdf(),
            this._loadImageAsBase64(this.sunpureLogo),
            this._loadImageAsBase64(this.rareEarthLogo)
        ])
            .then(([JsPDF, sunpureImg, rareImg]) => {
                if (JsPDF) {
                    const applicantName = (this.formData.a1Name || 'Applicant').replace(/\s+/g, '_');
                    const today = new Date().toISOString().split('T')[0];
                    const filename = `RareEarth_BookingForm_${applicantName}_${today}.pdf`;
                    this._generateFullFormPdf(JsPDF, filename, false, { sunpureImg, rareImg });
                } else {
                    this._showInlineToast('PDF library failed to load. Please try again.');
                }
            })
            .catch(() => {
                this._showInlineToast('PDF generation failed. Please try again.');
            })
            .finally(() => {
                this.isGeneratingPdf = false;
            });
    }

    _loadJsPdf() {
        return new Promise(resolve => {
            // Already loaded
            if (window.jspdf && window.jspdf.jsPDF) {
                resolve(window.jspdf.jsPDF);
                return;
            }
            // Try CDN
            const script = document.createElement('script');
            script.src = 'https://cdnjs.cloudflare.com/ajax/libs/jspdf/2.5.1/jspdf.umd.min.js';
            script.onload = () => {
                resolve(window.jspdf && window.jspdf.jsPDF ? window.jspdf.jsPDF : null);
            };
            script.onerror = () => resolve(null);
            document.head.appendChild(script);
        });
    }

    /* ──────────────────────────────────────
       Load an image URL (static resource) as base64.
       Returns { data, w, h } or null on failure so the
       PDF still renders with a text-only header if a
       logo can't be loaded.
    ────────────────────────────────────── */
    _loadImageAsBase64(url) {
        return new Promise(resolve => {
            try {
                const img = new Image();
                img.crossOrigin = 'Anonymous';
                img.onload = () => {
                    try {
                        const canvas = document.createElement('canvas');
                        canvas.width = img.naturalWidth;
                        canvas.height = img.naturalHeight;
                        const ctx = canvas.getContext('2d');
                        ctx.drawImage(img, 0, 0);
                        resolve({
                            data: canvas.toDataURL('image/png'),
                            w: img.naturalWidth,
                            h: img.naturalHeight
                        });
                    } catch (e) {
                        resolve(null); // tainted canvas or other failure
                    }
                };
                img.onerror = () => resolve(null);
                img.src = url;
            } catch (e) {
                resolve(null);
            }
        });
    }

    // ══════════════════════════════════════════════════════════════
    //  FIXED SECTION — Replace these methods in your existing JS
    // ══════════════════════════════════════════════════════════════

    // ── 1. REPLACE _generateFullFormPdf() ──────────────────────────

    _generateFullFormPdf(JsPDF, filename, skipSave = false, logos = {}) {
        const doc = new JsPDF({ orientation: 'portrait', unit: 'mm', format: 'a4' });

        // ── Brand Colors ──
        const GOLD = [201, 164, 74];
        const BROWN = [78, 51, 32];
        const SLATE = [123, 142, 160];   // #7B8EA0 section bar
        const WHITE = [255, 255, 255];
        const DARK = [44, 26, 14];
        const MUTED = [90, 64, 48];
        const DOTGREY = [150, 140, 128];
        const ESCROW_BG = [244, 237, 227];   // warm parchment
        const BORDER_C = [221, 213, 200];

        const pageW = 210;
        const margin = 14;
        const colW = pageW - margin * 2;
        let y = 14;

        // ── Helpers ──
        const addPage = () => { doc.addPage(); y = 14; };
        const checkY = (needed = 10) => { if (y + needed > 282) addPage(); };

        const hRule = (color = GOLD, w = 0.4) => {
            doc.setDrawColor(...color);
            doc.setLineWidth(w);
            doc.line(margin, y, margin + colW, y);
            y += 2;
        };

        // Dotted leader line from x1 to x2 at vertical position yy
        const dottedLeader = (x1, x2, yy) => {
            if (x2 <= x1) return;
            doc.setLineDashPattern([0.4, 0.8], 0);
            doc.setDrawColor(...DOTGREY);
            doc.setLineWidth(0.25);
            doc.line(x1, yy, x2, yy);
            doc.setLineDashPattern([], 0); // reset
        };

        const sectionHeader = (title, keepWith = 0) => {
            // keepWith = min height of content that must stay with this header.
            // Prevents a header being stranded at the bottom with its body on the next page.
            if (y + 8 + keepWith > 282) addPage();
            doc.setFillColor(...SLATE);
            doc.rect(margin, y, colW, 8, 'F');
            doc.setTextColor(...WHITE);
            doc.setFontSize(9);
            doc.setFont('helvetica', 'bold');
            doc.text(title.toUpperCase(), margin + 4, y + 5.5);
            y += 12;
            doc.setTextColor(...DARK);
        };

        const subLabel = (text) => {
            checkY(8);
            doc.setFontSize(8.5);
            doc.setFont('helvetica', 'bold');
            doc.setTextColor(...BROWN);
            doc.text(text, margin, y);
            y += 5.5;
            doc.setTextColor(...DARK);
        };

        // Single field with a continuous dotted underline; text sits on top.
        const dottedField = (label, value, colStartX, colEndX, yy) => {
            // Dotted underline spanning the whole field, just below the text baseline
            dottedLeader(colStartX, colEndX, yy + 1);

            doc.setFontSize(8);
            doc.setFont('helvetica', 'normal');
            doc.setTextColor(...MUTED);
            const labelTxt = label + ': ';
            doc.text(labelTxt, colStartX, yy);
            const labelW = doc.getTextWidth(labelTxt);

            const valX = colStartX + labelW + 1;
            const val = value ? String(value) : '';
            if (val) {
                const maxValW = colEndX - valX;
                let printVal = val;
                while (doc.getTextWidth(printVal) > maxValW && printVal.length > 1) {
                    printVal = printVal.slice(0, -1);
                }
                doc.setTextColor(...DARK);
                doc.setFont('helvetica', 'normal');
                doc.text(printVal, valX, yy);
            }
        };

        // Full-width single field
        const field = (label, value) => {
            checkY(7);
            dottedField(label, value, margin, margin + colW, y);
            y += 7;
        };

        // Two fields side by side, each in its own half column
        const fieldPair = (l1, v1, l2, v2) => {
            checkY(7);
            const gap = 8;
            const halfW = (colW - gap) / 2;
            dottedField(l1, v1, margin, margin + halfW, y);
            dottedField(l2, v2, margin + halfW + gap, margin + colW, y);
            y += 7;
        };

        // ── FIX 1: Proper drawn checkbox instead of [ ] text ──
        // Draws a small square box and optionally a tick inside it
        const drawCheckbox = (cx, cy, checked) => {
            const size = 3.2;
            doc.setLineDashPattern([], 0);
            // Box border
            doc.setDrawColor(...SLATE);
            doc.setLineWidth(0.35);
            doc.rect(cx, cy - size + 0.5, size, size);
            if (checked) {
                // Filled background
                doc.setFillColor(...GOLD);
                doc.rect(cx, cy - size + 0.5, size, size, 'F');
                doc.setDrawColor(...WHITE);
                doc.setLineWidth(0.5);
                // Tick: two lines forming a checkmark
                doc.line(cx + 0.5, cy - 0.8, cx + 1.3, cy + 0.3);
                doc.line(cx + 1.3, cy + 0.3, cx + 2.8, cy - 1.6);
            }
        };

        // Checkbox row using drawn checkbox
        const checkField = (checked, text, indentX = 0) => {
            const lines = doc.splitTextToSize(text, colW - 10 - indentX);
            const blockH = lines.length * 5 + 3;
            checkY(blockH);

            const bx = margin + 2 + indentX;
            const by = y;

            drawCheckbox(bx, by, checked);

            doc.setFontSize(7.5);
            doc.setFont('helvetica', checked ? 'bold' : 'normal');
            doc.setTextColor(checked ? BROWN[0] : 60, checked ? BROWN[1] : 50, checked ? BROWN[2] : 40);
            doc.text(lines, bx + 5, by, { lineHeightFactor: 1.4 });
            y += lines.length * 5 + 3;
        };

        // Checkbox grid: draws options across N columns with a checkbox each.
        // options = [{ value, checked }]
        const checkGrid = (options, cols = 3) => {
            if (!options || !options.length) return;
            const colGap = colW / cols;
            const rowH = 5.5;
            let i = 0;
            while (i < options.length) {
                checkY(rowH);
                for (let c = 0; c < cols && i < options.length; c++, i++) {
                    const opt = options[i];
                    const cx = margin + 2 + c * colGap;
                    drawCheckbox(cx, y, opt.checked);
                    const txt = doc.splitTextToSize(opt.value, colGap - 8);
                    doc.setFontSize(7.5);
                    doc.setFont('helvetica', opt.checked ? 'bold' : 'normal');
                    doc.setTextColor(opt.checked ? BROWN[0] : 60, opt.checked ? BROWN[1] : 50, opt.checked ? BROWN[2] : 40);
                    doc.text(txt[0], cx + 5, y);
                }
                y += rowH;
            }
            y += 1.5;
        };
        const applicantBlock = (label, a) => {
            if (!a.name && !a.sal && !a.dob) return;
            checkY(34);
            subLabel(label);
            field('Name', `${a.sal || ''} ${a.name || ''}`.trim());
            fieldPair('Date of Birth', a.dob, 'Son / Daughter / Wife of', a.rel);
            fieldPair('Nationality', a.nat || 'Indian', 'PAN', a.pan);
            fieldPair('Aadhaar No.', a.aad, 'E-mail ID', a.email);
            fieldPair('Mobile No.', a.mob, 'Alternative No.', a.alt);
            y += 3;
        };

        // ════════════════════════════════════
        //  PAGE 1 CONTENT
        // ════════════════════════════════════

        // Header
        // Logos — Sunpure top-left, Rare Earth top-right
        doc.setLineDashPattern([], 0);
        const { sunpureImg, rareImg } = logos;
        const logoH = 16; // mm

        if (sunpureImg && sunpureImg.data) {
            const w = logoH * (sunpureImg.w / sunpureImg.h);
            try { doc.addImage(sunpureImg.data, 'PNG', margin, y, w, logoH); } catch (e) { /* skip */ }
        }
        if (rareImg && rareImg.data) {
            const w = logoH * (rareImg.w / rareImg.h);
            try { doc.addImage(rareImg.data, 'PNG', margin + colW - w, y, w, logoH); } catch (e) { /* skip */ }
        }
        y += logoH + 3;

        doc.setFillColor(...GOLD);
        doc.rect(margin, y, colW, 0.6, 'F');
        y += 5;
        doc.setFontSize(16);
        doc.setFont('helvetica', 'bold');
        doc.setTextColor(...BROWN);
        doc.text('RARE EARTH — SUNPURE HOMES', pageW / 2, y + 3, { align: 'center' });
        y += 7;
        doc.setFontSize(11);
        doc.setFont('helvetica', 'normal');
        doc.setTextColor(...SLATE);
        doc.text('BOOKING APPLICATION FORM', pageW / 2, y + 3, { align: 'center' });
        y += 5;
        doc.setFillColor(...GOLD);
        doc.rect(margin, y, colW, 0.6, 'F');
        y += 9;

        // Meta
        fieldPair('Booking Form No.', this.formData.bookingFormNo, 'Date of Booking', this.formData.dateOfBooking);
        fieldPair('Project Phase', this.formData.projectPhase, 'Plot No.', this.formData.plotNo);
        field('Lead ID', this.formData.leadId);
        y += 2;

        // Section 1: Personal Information
        sectionHeader('Personal Information (To be filled in Block Letters)');

        applicantBlock('1st Applicant', {
            sal: this.formData.a1Salutation, name: this.formData.a1Name,
            dob: this.formData.a1Dob, rel: this.formData.a1RelativeName,
            nat: this.formData.a1Nationality, pan: this.formData.a1Pan,
            aad: this.formData.a1Aadhaar, email: this.formData.a1Email,
            mob: this.formData.a1Mobile, alt: this.formData.a1AltMobile
        });

        applicantBlock('2nd Applicant (If any)', {
            sal: this.formData.a2Salutation, name: this.formData.a2Name,
            dob: this.formData.a2Dob, rel: this.formData.a2RelativeName,
            nat: this.formData.a2Nationality, pan: this.formData.a2Pan,
            aad: this.formData.a2Aadhaar, email: this.formData.a2Email,
            mob: this.formData.a2Mobile, alt: this.formData.a2AltMobile
        });

        applicantBlock('3rd Applicant (If any)', {
            sal: this.formData.a3Salutation, name: this.formData.a3Name,
            dob: this.formData.a3Dob, rel: this.formData.a3RelativeName,
            nat: this.formData.a3Nationality, pan: this.formData.a3Pan,
            aad: this.formData.a3Aadhaar, email: this.formData.a3Email,
            mob: this.formData.a3Mobile, alt: this.formData.a3AltMobile
        });

        field('Address for Correspondence', this.formData.corrAddress);
        const permAddr = [this.formData.permLine1, this.formData.permLine2, this.formData.permLine3,
        this.formData.permCity, this.formData.permDistrict, this.formData.permState,
        this.formData.permPin, this.formData.permCountry].filter(Boolean).join(', ');
        field('Permanent Address', permAddr);
        y += 2;

        // Section 2: Personal Details
        sectionHeader('Personal Details');

        subLabel('Organisation Type');
        checkGrid(this.orgTypes, 3);
        if (this.formData.orgTypeOther) field('Others (Org)', this.formData.orgTypeOther);

        subLabel('Industry');
        checkGrid(this.industries, 3);
        if (this.formData.industryOther) field('Others (Industry)', this.formData.industryOther);

        subLabel('Function');
        checkGrid(this.functions, 3);
        if (this.formData.functionOther) field('Others (Function)', this.formData.functionOther);

        fieldPair('Office Address', this.formData.officeAddress, 'Office Phone', this.formData.officePhone);
        y += 2;

        // Section 3: Source of Booking
        sectionHeader('Source of Booking');
        subLabel('General');
        checkGrid(this.generalSources, 3);
        subLabel('Property Portals');
        checkGrid(this.portalSources, 3);
        if (this.formData.opportunityLeadSource) {
            fieldPair('Lead Source', this.formData.opportunityLeadSource, 'Sub Source', this.formData.opportunitySubSource || '—');
        }
        y += 2;

        // ════════════════════════════════════
        //  CONTINUATION (Funding onwards)
        //  Only force a page break if the funding block won't fit on
        //  what's left of the current page. A compact page 1 otherwise
        //  left a full blank gap before this section.
        // ════════════════════════════════════
        const FUNDING_BLOCK_MIN = 60; // header + funding + banks + payment start
        if (y + FUNDING_BLOCK_MIN > 282) {
            addPage();
            doc.setFontSize(9);
            doc.setFont('helvetica', 'bold');
            doc.setTextColor(...BROWN);
            doc.text('RARE EARTH — SUNPURE HOMES  |  Booking Application Form (Continued)', pageW / 2, y, { align: 'center' });
            y += 4;
            hRule(GOLD, 0.5);
            y += 3;
        } else {
            y += 4;
        }

        // Section 4: Source of Funding
        sectionHeader('Source of Funding', 30);

        field('Funding Source', this.formData.fundingSource || '—');
        subLabel('List of Banks');
        checkGrid(this.banks, 3);
        if (this.formData.bankOther) field('Other Bank', this.formData.bankOther);
        y += 2;

        // Payment Details
        subLabel('Payment Details — Earnest Money Deposited');
        field('Payment Method', this.formData.paymentMethod || '—');
        fieldPair('Cheque / Draft / Txn No.', this.formData.transactionNo, 'Amount (Rs.)', this.formData.payAmount);
        fieldPair('Date', this.formData.payDate, 'Bank', this.formData.payBank);
        field('Branch', this.formData.payBranch);
        y += 2;

        // Escrow — bordered two-column table
        subLabel('Escrow Account Details');
        doc.setLineDashPattern([], 0);
        const escrowData = [
            ['Name of the Bank', this.escrowBankName],
            ['Account Name', this.escrowAccountName],
            ['Branch Address', this.escrowBranchAddress],
            ['Account Number', this.escrowAccountNumber],
            ['IFSC Code', this.escrowIfscCode],
        ];
        const keyColW = 50;
        const valColW = colW - keyColW;
        const padX = 3;
        const padY = 3;

        escrowData.forEach(([k, v]) => {
            const vText = v ? String(v) : '—';
            doc.setFontSize(8);
            const vLines = doc.splitTextToSize(vText, valColW - padX * 2);
            const rowH = Math.max(vLines.length * 4.2 + padY * 2, 9);
            checkY(rowH);

            const rowTop = y;

            // Key cell background
            doc.setFillColor(...ESCROW_BG);
            doc.rect(margin, rowTop, keyColW, rowH, 'F');

            // Cell borders
            doc.setDrawColor(...BORDER_C);
            doc.setLineWidth(0.2);
            doc.rect(margin, rowTop, keyColW, rowH);
            doc.rect(margin + keyColW, rowTop, valColW, rowH);

            // Key text (vertically centered)
            doc.setFont('helvetica', 'bold');
            doc.setTextColor(...BROWN);
            doc.text(k, margin + padX, rowTop + rowH / 2 + 1.4);

            // Value text (vertically centered)
            doc.setFont('helvetica', 'normal');
            doc.setTextColor(...DARK);
            const vBlockH = vLines.length * 4.2;
            const vStartY = rowTop + (rowH - vBlockH) / 2 + 3;
            doc.text(vLines, margin + keyColW + padX, vStartY);

            y += rowH;
        });
        y += 5;

        // Payment Schedule — bordered two-column table
        subLabel('Payment Schedule');
        doc.setLineDashPattern([], 0);
        const schedule = [
            ['Booking Amount', '10% of the Sale Consideration (Non-interest bearing)'],
            ['Agreement Amount', '20% of the Sale Consideration (Including Booking Amount)'],
            ['TDS (Sec 194-IA)', '1% of total sale consideration if exceeds Rs.50,00,000'],
            ['Balance Amount', 'On or Before the Sale Deed Registration'],
        ];
        const schedKeyW = 50;
        const schedValW = colW - schedKeyW;

        schedule.forEach(([k, v]) => {
            doc.setFontSize(8);
            const vLines = doc.splitTextToSize(v, schedValW - padX * 2);
            const rowH = Math.max(vLines.length * 4.2 + padY * 2, 9);
            checkY(rowH);

            const rowTop = y;

            doc.setFillColor(...ESCROW_BG);
            doc.rect(margin, rowTop, schedKeyW, rowH, 'F');

            doc.setDrawColor(...BORDER_C);
            doc.setLineWidth(0.2);
            doc.rect(margin, rowTop, schedKeyW, rowH);
            doc.rect(margin + schedKeyW, rowTop, schedValW, rowH);

            doc.setFont('helvetica', 'bold');
            doc.setTextColor(...BROWN);
            doc.text(k, margin + padX, rowTop + rowH / 2 + 1.4);

            doc.setFont('helvetica', 'normal');
            doc.setTextColor(...DARK);
            const vBlockH = vLines.length * 4.2;
            const vStartY = rowTop + (rowH - vBlockH) / 2 + 3;
            doc.text(vLines, margin + schedKeyW + padX, vStartY);

            y += rowH;
        });
        y += 5;

        // Terms & Conditions
        sectionHeader('Terms & Conditions');
        this.termsAndConditions.forEach(term => {
            checkY(12);
            doc.setFontSize(7.5);
            doc.setFont('helvetica', 'bold');
            doc.setTextColor(...BROWN);
            doc.text(`${term.id}. ${term.title}`, margin, y);
            y += 5;
            doc.setFont('helvetica', 'normal');
            doc.setTextColor(80, 60, 40);
            const bodyLines = doc.splitTextToSize(term.body, colW - 4);
            bodyLines.forEach(line => {
                checkY(5);
                doc.text(line, margin + 4, y);
                y += 4.5;
            });
            y += 2;
        });
        y += 4;

        // ── FIX 3: Declarations with drawn checkboxes ──
        sectionHeader('Declarations', 18);
        y += 4;

        checkField(this.formData.decl1,
            'I / We confirm all the details given above are true to my / our knowledge and I / We have gone through the terms and conditions stated above and agree to the same.');
        checkField(this.formData.decl2,
            'I / We agree to remit 1% TDS under Section 194-IA to the concerned authorities with each instalment, if the Agreement value is 50 lakhs and above.');
        checkField(this.formData.decl3,
            'I / We also hereby undertake to promptly notify you of any change in my / our residential address and / or details for communication.');

        subLabel('NRI / PIO / OCI Declaration');
        checkField(this.formData.declNri,
            'I / We do hereby declare that I am / we are NRI / PIO / OCI as on date and affirm that the payment of the sale consideration to the Company for the purchase of immovable property in India will be made through normal banking channels in compliance with FEMA, 1999.');
        y += 4;

        // Signatures — keep header with the applicant signature grid.
        sectionHeader('Signatures', 45);

        const sigW = (colW - 8) / 3;
        const sigLabels = ['1st Applicant', '2nd Applicant', '3rd Applicant'];
        const sigDates = [this.formData.sig1Date, this.formData.sig2Date, this.formData.sig3Date];
        const sigPlaces = [this.formData.sig1Place, this.formData.sig2Place, this.formData.sig3Place];

        sigLabels.forEach((lbl, i) => {
            const xBase = margin + i * (sigW + 4);
            doc.setFontSize(7);
            doc.setFont('helvetica', 'normal');
            doc.setTextColor(...DARK);
            doc.text(`Date:  ${sigDates[i] || '___________'}`, xBase, y);
            doc.text(`Place: ${sigPlaces[i] || '___________'}`, xBase, y + 5);
            doc.setDrawColor(...SLATE);
            doc.setLineWidth(0.4);
            doc.rect(xBase, y + 8, sigW, 20);
            doc.setFontSize(7);
            doc.setFont('helvetica', 'bold');
            doc.setTextColor(...BROWN);
            doc.text(`${lbl}'s Signature`, xBase + sigW / 2, y + 32, { align: 'center' });
        });
        y += 38;

        checkY(32);
        const coLabels = ['Property Advisor', 'Finance Manager', 'Business Head'];
        coLabels.forEach((lbl, i) => {
            const xBase = margin + i * (sigW + 4);
            doc.setDrawColor(...SLATE);
            doc.setLineWidth(0.4);
            doc.rect(xBase, y, sigW, 22);
            doc.setFontSize(7.5);
            doc.setFont('helvetica', 'bold');
            doc.setTextColor(...BROWN);
            doc.text(lbl, xBase + sigW / 2, y + 26, { align: 'center' });
        });
        y += 32;

        // ── FIX 4: Document Checklist with drawn checkboxes ──
        sectionHeader('Required Documents Checklist', 16);
        y += 4;

        this.visibleDocumentCategories.forEach(cat => {
            checkY(14);
            subLabel(cat.category + (cat.note ? `  (${cat.note})` : ''));

            cat.docs.forEach(d => {
                const labelLines = doc.splitTextToSize(d.label, colW - 10);
                const blockH = labelLines.length * 5 + 3;
                checkY(blockH);

                const bx = margin + 2;
                const by = y;

                // Drawn checkbox
                drawCheckbox(bx, by, d.checked);

                // Label text
                doc.setFontSize(7.5);
                doc.setFont('helvetica', d.checked ? 'bold' : 'normal');
                doc.setTextColor(
                    d.checked ? BROWN[0] : 60,
                    d.checked ? BROWN[1] : 50,
                    d.checked ? BROWN[2] : 40
                );
                doc.text(labelLines, bx + 5, by, { lineHeightFactor: 1.4 });
                y += labelLines.length * 5 + 3;

                // Uploaded files
                if (d.uploadedFiles && d.uploadedFiles.length > 0) {
                    doc.setFont('helvetica', 'italic');
                    doc.setFontSize(7);
                    doc.setTextColor(60, 130, 60);
                    d.uploadedFiles.forEach(f => {
                        checkY(5);
                        doc.text(`   -> ${f.name}`, margin + 6, y);
                        y += 4.5;
                    });
                }
            });
            y += 3;
        });

        // Footer on every page
        doc.setLineDashPattern([], 0);
        const totalPages = doc.internal.getNumberOfPages();
        for (let p = 1; p <= totalPages; p++) {
            doc.setPage(p);
            doc.setFontSize(7);
            doc.setFont('helvetica', 'normal');
            doc.setTextColor(160, 140, 120);
            doc.setDrawColor(...GOLD);
            doc.setLineWidth(0.4);
            doc.line(margin, 288, pageW - margin, 288);
            doc.text(
                `www.sunpurehomes.com  |  Page ${p} of ${totalPages}  |  Rare Earth — Sunpure Homes`,
                pageW / 2, 292, { align: 'center' }
            );
        }

        if (!skipSave) {
            doc.save(filename);
            this._showInlineToast('PDF downloaded successfully!');
        }
        return doc.output('datauristring').split(',')[1];
    }


    // ══════════════════════════════════════════════════════════════
    // HTML TEMPLATE FIX — Escrow strikethrough issue
    // In your rareEarthBookingForm.html, the escrow-val span may be
    // picking up a global CSS rule like `del`, `s`, or
    // `text-decoration: line-through`. Add this to your CSS file:
    //
    //   .escrow-val {
    //       text-decoration: none !important;
    //   }
    //
    // Or inline in the template:
    //   <span class="escrow-val" style="text-decoration:none">{escrowBankName}</span>
    //
    // Apply to all 5 escrow-val spans in the template.
    // ══════════════════════════════════════════════════════════════





    _generateWithPrint(filename) {
        const formEl = this.template.querySelector('.form-wrapper');
        if (!formEl) { this._showInlineToast('Unable to generate PDF.'); return; }
        const w = window.open('', '_blank', 'width=900,height=700');
        if (!w) { this._showInlineToast('Pop-up blocked. Please allow pop-ups.'); return; }
        w.document.write(`<!DOCTYPE html><html><head><title>${filename}</title>
        <style>*{box-sizing:border-box;margin:0;padding:0}body{font-family:'Segoe UI',sans-serif;font-size:11px;color:#2C1A0E;padding:20px}
        .action-row,.toast,.upload-input,.doc-upload-row,.page-nav-row{display:none!important}
        .section-header{background:#7B8EA0;color:#fff;padding:5px 10px;font-weight:bold;text-transform:uppercase;font-size:9px;margin:14px 0 8px}
        .applicant-block{border:1px solid #DDD5C8;padding:10px;margin-bottom:10px;page-break-inside:avoid}
        .field-row{display:flex;gap:10px;margin-bottom:7px;flex-wrap:wrap}
        .field-group{flex:1;min-width:140px}
        input,select,textarea{width:100%;border:1px solid #CCC;padding:3px 6px;font-size:11px}
        @media print{@page{margin:15mm;size:A4}body{padding:0}}</style></head>
        <body>${formEl.innerHTML}<script>window.onload=function(){window.print();window.close()}<\/script></body></html>`);
        w.document.close();
        this._showInlineToast('Print dialog opened — save as PDF.');
    }

    /* ──────────────────────────────────────
       Reset
    ────────────────────────────────────── */
    handleReset() {
        this.formData = Object.fromEntries(
            Object.keys(this.formData).map(key => [key, typeof this.formData[key] === 'boolean' ? false : ''])
        );
        this.formData.a1Nationality = 'Indian';
        this.currentPage = 1;
        this.orgTypes = this.orgTypes.map(o => ({ ...o, checked: false }));
        this.industries = this.industries.map(o => ({ ...o, checked: false }));
        this.functions = this.functions.map(o => ({ ...o, checked: false }));
        this.generalSources = this.generalSources.map(o => ({ ...o, checked: false }));
        this.portalSources = this.portalSources.map(o => ({ ...o, checked: false }));
        this.banks = this.banks.map(o => ({ ...o, checked: false }));
        this.documentCategories = this.documentCategories.map(c => ({
            ...c, docs: c.docs.map(d => ({ ...d, checked: false, uploadedFiles: [] }))
        }));
        this._a1PanError = '';
        this._a1AadhaarError = '';
        this._a1EmailError = '';
        this._a1MobileError = '';
        this._a2AddressSynced = false;
        this._state3SelectSynced = false;
        this._corrAddressSynced = false;
        this._stateSelectSynced = false;
        this._state2SelectSynced = false;
        this.fieldErrors = {};


    }

    /* ──────────────────────────────────────
       Validation
    ────────────────────────────────────── */
    _validatePage1() {
    const requiredFields = [
        { field: 'a1Name', label: '1st Applicant Name' },
        { field: 'a1Mobile', label: '1st Applicant Mobile' },
        { field: 'plotNo', label: 'Plot No.' },
        { field: 'permLine1', label: 'Permanent Address - Line 1' },
        { field: 'permLine2', label: 'Permanent Address - Line 2' },
        { field: 'permLine3', label: 'Permanent Address - Line 3' },
        { field: 'permCity', label: 'Permanent Address - City / Town' },
        { field: 'permPin', label: 'Permanent Address - PIN' },
        { field: 'permDistrict', label: 'Permanent Address - District' },
        { field: 'permState', label: 'Permanent Address - State' },
        { field: 'permCountry', label: 'Permanent Address - Country' },
    ];
    let newErrors = {};
    let firstInvalidField = null;
    requiredFields.forEach(({ field, label }) => {
        if (!this.formData[field]) {
            newErrors[field] = `${label} is required`;
            if (!firstInvalidField) firstInvalidField = field;
        }
    });
    if (this._a1PanError) newErrors.a1Pan = this._a1PanError;
    if (this._a1AadhaarError) newErrors.a1Aadhaar = this._a1AadhaarError;
    if (this._a1EmailError) newErrors.a1Email = this._a1EmailError;
    if (this._a1MobileError) newErrors.a1Mobile = this._a1MobileError;
    this.fieldErrors = newErrors;
    if (Object.keys(newErrors).length > 0) {
        if (!firstInvalidField) firstInvalidField = Object.keys(newErrors)[0];
        this._scrollToField(firstInvalidField);
        return false;
    }
    return true;
}

_scrollToField(fieldName) {
    // eslint-disable-next-line @lwc/lwc/no-async-operation
    setTimeout(() => {
        const el = this.template.querySelector(`[data-field="${fieldName}"]`);
        if (el) { el.scrollIntoView({ behavior: 'smooth', block: 'center' }); el.focus(); }
    }, 50);
}
    _validateRequired() {
        const missing = [];
        if (!this.formData.a1Name) missing.push('1st Applicant Name');
        if (!this.formData.a1Mobile) missing.push('1st Applicant Mobile');
        if (!this.formData.a1Pan) missing.push('PAN (1st Applicant)');
        if (!this.formData.a1Aadhaar) missing.push('Aadhaar (1st Applicant)');
        if (!this.formData.plotNo) missing.push('Plot No.');
        if (!this.formData.decl1) missing.push('Declaration 1');
        //kunj
        if (!this.formData.decl2) missing.push('Declaration 2');
        if (!this.formData.decl3) missing.push('Declaration 3');
        if (!this.formData.declNri) missing.push('NRI / PIO / OCI Declaration');

        // const kycCategory = this.documentCategories.find(
        //     c => c.category === 'KYC Documents'
        // );
        // if (kycCategory) {

        //     kycCategory.docs.forEach(doc => {

        //         const isChecked = doc.checked === true;

        //         const hasFile = (doc.uploadedFiles || []).length > 0;

        //         if (!isChecked) {
        //             missing.push(`${doc.label} - checkbox`);
        //         }

        //         if (!hasFile) {
        //             missing.push(`${doc.label} - file`);
        //         }
        //     });
        // }
        const kycCatsToCheck = ['KYC Documents'];
        if (this.a2HasData) kycCatsToCheck.push('KYC Documents — 2nd Applicant');
        if (this.a3HasData) kycCatsToCheck.push('KYC Documents — 3rd Applicant');

        kycCatsToCheck.forEach(catName => {
            const kycCategory = this.documentCategories.find(c => c.category === catName);
            if (!kycCategory) return;
            kycCategory.docs.forEach(doc => {
                const isChecked = doc.checked === true;
                const hasFile = (doc.uploadedFiles || []).length > 0;
                if (!isChecked) missing.push(`${doc.label} (${catName}) - checkbox`);
                if (!hasFile) missing.push(`${doc.label} (${catName}) - file`);
            });
        });
        //kunj

        const formatErrors = [this._a1PanError, this._a1AadhaarError, this._a1EmailError, this._a1MobileError].filter(Boolean);

        if (missing.length) {
            this.dispatchEvent(new ShowToastEvent({ title: 'Required Fields Missing', message: `Please fill in: ${missing.join(', ')}`, variant: 'warning', mode: 'sticky' }));
            this._showInlineToast(`Missing: ${missing.slice(0, 2).join(', ')}${missing.length > 2 ? '...' : ''}`);
            return false;
        }
        if (formatErrors.length) {
            this.dispatchEvent(new ShowToastEvent({ title: 'Format Errors', message: 'Please fix the highlighted field errors.', variant: 'warning', mode: 'sticky' }));
            return false;
        }
        return true;
    }

    _showInlineToast(message) {
        this.toastMessage = message;
        this.showToast = true;
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        setTimeout(() => { this.showToast = false; }, 4000);
    }
}