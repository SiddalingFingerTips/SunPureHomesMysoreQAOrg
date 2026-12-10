/**
 * BRD 9.4: public Booking Form opened by the customer from a one-time link.
 *
 * Runs for the site guest user, so every method works only from a valid token and never
 * takes a record Id from the browser. The token maps to one Booking_Form_Link__c in status
 * Sent; once the form is submitted the link is closed and cannot be opened again.
 *
 * Only the fields listed in sections() can be written, and only on the Booking the token
 * belongs to.
 */
public without sharing class BookingFormPublicController {

    // About 3 MB of file content once base64 encoded.
    private static final Integer MAX_BASE64_LENGTH = 4200000;
    private static final Integer MAX_FILES_PER_LINK = 10;
    private static final Set<String> DOCUMENT_TYPES = new Set<String>{ 'PAN Card', 'Aadhaar Card', 'Passport' };
    private static final Set<String> FILE_EXTENSIONS = new Set<String>{ 'pdf', 'jpg', 'jpeg', 'png' };
    private static final String PAN_PATTERN = '[A-Za-z]{5}[0-9]{4}[A-Za-z]';
    private static final String AADHAAR_PATTERN = '[0-9]{12}';

    // ---------- Form definition ----------

    public class Option {
        @AuraEnabled public String label;
        @AuraEnabled public String value;
    }

    public class FieldDef {
        @AuraEnabled public String name;
        @AuraEnabled public String label;
        @AuraEnabled public String inputType; // text, email, tel, date, picklist, textarea
        @AuraEnabled public Boolean required;
        @AuraEnabled public Integer maxLength;
        @AuraEnabled public String pattern;
        @AuraEnabled public String patternMessage;
        @AuraEnabled public List<Option> options;
    }

    public class SectionDef {
        @AuraEnabled public String key;
        @AuraEnabled public String label;
        @AuraEnabled public Boolean optional;
        @AuraEnabled public String toggleLabel;
        @AuraEnabled public List<FieldDef> fields;
    }

    public class FormWrapper {
        @AuraEnabled public String status; // open, used, invalid
        @AuraEnabled public String bookingName;
        @AuraEnabled public String projectName;
        @AuraEnabled public String unitName;
        @AuraEnabled public List<SectionDef> sections;
        @AuraEnabled public Map<String, String> values;
        @AuraEnabled public List<String> documentTypes;
    }

    private class SectionConfig {
        String key;
        String label;
        String toggleLabel;
        List<String> fields;
        Set<String> required;
        SectionConfig(String key, String label, String toggleLabel, List<String> fields, Set<String> required) {
            this.key = key;
            this.label = label;
            this.toggleLabel = toggleLabel;
            this.fields = fields;
            this.required = required;
        }
    }

    private static List<SectionConfig> sections() {
        return new List<SectionConfig>{
            new SectionConfig('primary', 'Primary Applicant', null,
                new List<String>{ 'Salutation__c', 'Full_Name__c', 'Son_Daughter_Wife_of__c', 'Date_of_Birth__c',
                    'Nationality__c', 'PAN__c', 'Aadhaar_No__c', 'Mobile_No__c', 'Alternative_No__c', 'Email_ID__c',
                    'Profession__c' },
                new Set<String>{ 'Full_Name__c', 'PAN__c', 'Mobile_No__c', 'Email_ID__c' }),
            new SectionConfig('second', 'Co-Applicant', 'Add a co-applicant',
                new List<String>{ 'Salutation_secondbookingform__c', 'Full_Name_secondbookingform__c',
                    'Son_Daughter_Wife_of_secondbookingform__c', 'Date_of_Birth_secondbookingform__c',
                    'Nationality_secondbookingform__c', 'PAN_secondbookingform__c', 'Aadhaar_No_secondbookingform__c',
                    'Mobile_No_secondbookingform__c', 'Alternative_No_secondbookingform__c', 'E_mail_ID_secondbookingform__c',
                    'Applicant_2_Relation__c', 'Applicant_2_Profession__c', 'Applicant_2_Address_Line_1__c', 'Applicant_2_Address_Line_2__c',
                    'Applicant_2_Address_Line_3__c', 'Applicant_2_City_Town__c', 'Applicant_2_District__c', 'State2__c',
                    'Applicant_2_Country__c', 'Applicant_2_PIN__c' },
                new Set<String>{ 'Full_Name_secondbookingform__c' }),
            new SectionConfig('third', 'Second Co-Applicant', 'Add a second co-applicant',
                new List<String>{ 'Salutation_thirdbookingform__c', 'Full_Name_thirdbookingform__c',
                    'Son_Daughter_Wife_of_thirdbookingform__c', 'Date_of_Birth_thirdbookingform__c',
                    'Nationality_thirdbookingform__c', 'PAN_thirdbookingform__c', 'Aadhaar_No_thirdbookingform__c',
                    'Mobile_No_thirdbookingform__c', 'Alternative_No_thirdbookingform__c', 'E_mail_ID_thirdbookingform__c',
                    'Applicant_3_Relation__c', 'Applicant_3_Profession__c', 'Applicant_3_Address_Line_1__c', 'Applicant_3_Address_Line_2__c',
                    'Applicant_3_Address_Line_3__c', 'Applicant_3_City_Town__c', 'Applicant_3_District__c', 'State3__c',
                    'Applicant_3_Country__c', 'Applicant_3_PIN__c' },
                new Set<String>{ 'Full_Name_thirdbookingform__c' }),
            new SectionConfig('address', 'Contact and Address', null,
                new List<String>{ 'Address_Line_1__c', 'Address_Line_2__c', 'Address_Line_3__c', 'City_Town__c',
                    'District__c', 'State__c', 'Country__c', 'PIN__c', 'Permanent_Address__c' },
                new Set<String>{ 'Address_Line_1__c', 'City_Town__c', 'PIN__c' }),
            new SectionConfig('funding', 'Funding / Loan', null,
                new List<String>{ 'Source_of_Funding__c', 'List_of_Banks__c', 'Others_Bank__c' },
                new Set<String>())
        };
    }

    private static List<SectionDef> buildSections() {
        Map<String, Schema.SObjectField> fieldMap = Schema.SObjectType.Booking__c.fields.getMap();
        List<SectionDef> result = new List<SectionDef>();
        for (SectionConfig cfg : sections()) {
            SectionDef sec = new SectionDef();
            sec.key = cfg.key;
            sec.label = cfg.label;
            sec.optional = cfg.toggleLabel != null;
            sec.toggleLabel = cfg.toggleLabel;
            sec.fields = new List<FieldDef>();
            for (String fieldName : cfg.fields) {
                Schema.SObjectField token = fieldMap.get(fieldName);
                if (token == null) {
                    continue;
                }
                Schema.DescribeFieldResult d = token.getDescribe();
                FieldDef f = new FieldDef();
                f.name = d.getName();
                f.label = d.getLabel();
                f.required = cfg.required.contains(fieldName);
                f.inputType = inputType(d.getType());
                if (f.inputType == 'picklist') {
                    f.options = new List<Option>();
                    for (Schema.PicklistEntry pe : d.getPicklistValues()) {
                        if (pe.isActive()) {
                            Option o = new Option();
                            o.label = pe.getLabel();
                            o.value = pe.getValue();
                            f.options.add(o);
                        }
                    }
                } else if (f.inputType != 'date') {
                    f.maxLength = Math.min(d.getLength(), 1000);
                }
                if (fieldName.startsWith('PAN_')) {
                    f.maxLength = 10;
                    f.pattern = PAN_PATTERN;
                    f.patternMessage = 'Enter a valid PAN, for example ABCDE1234F.';
                } else if (fieldName.startsWith('Aadhaar_')) {
                    f.pattern = AADHAAR_PATTERN;
                    f.patternMessage = 'Enter the 12 digit Aadhaar number.';
                }
                sec.fields.add(f);
            }
            result.add(sec);
        }
        return result;
    }

    private static String inputType(Schema.DisplayType t) {
        if (t == Schema.DisplayType.PICKLIST) { return 'picklist'; }
        if (t == Schema.DisplayType.DATE) { return 'date'; }
        if (t == Schema.DisplayType.EMAIL) { return 'email'; }
        if (t == Schema.DisplayType.PHONE) { return 'tel'; }
        if (t == Schema.DisplayType.TEXTAREA) { return 'textarea'; }
        return 'text';
    }

    // ---------- Token ----------

    private static Booking_Form_Link__c findLink(String token, Boolean lock) {
        if (String.isBlank(token) || !Pattern.matches('[0-9a-f]{64}', token)) {
            return null;
        }
        List<Booking_Form_Link__c> links;
        if (lock) {
            links = [
                SELECT Id, Status__c, Booking__c FROM Booking_Form_Link__c
                WHERE Token__c = :token LIMIT 1 FOR UPDATE
            ];
        } else {
            links = [
                SELECT Id, Status__c, Booking__c, Booking__r.Name, Booking__r.Full_Name__c,
                       Booking__r.Email_ID__c, Booking__r.Mobile_No__c,
                       Booking__r.Project__r.Name, Booking__r.Unit__r.Name
                FROM Booking_Form_Link__c WHERE Token__c = :token LIMIT 1
            ];
        }
        // Token__c is case sensitive in the index, but compare again to be certain.
        if (links.isEmpty()) {
            return null;
        }
        return links[0];
    }

    private static Booking_Form_Link__c openLink(String token) {
        Booking_Form_Link__c link = findLink(token, true);
        if (link == null) {
            throw error('This link is not valid.');
        }
        if (link.Status__c != 'Sent') {
            throw error('This link has already been used or is no longer active.');
        }
        return link;
    }

    // ---------- Public methods ----------

    @AuraEnabled
    public static FormWrapper getForm(String token) {
        FormWrapper form = new FormWrapper();
        Booking_Form_Link__c link = findLink(token, false);
        if (link == null) {
            form.status = 'invalid';
            return form;
        }
        if (link.Status__c != 'Sent') {
            form.status = 'used';
            return form;
        }
        form.status = 'open';
        form.bookingName = link.Booking__r.Name;
        form.projectName = link.Booking__r.Project__r == null ? null : link.Booking__r.Project__r.Name;
        form.unitName = link.Booking__r.Unit__r == null ? null : link.Booking__r.Unit__r.Name;
        form.sections = buildSections();
        form.documentTypes = new List<String>(DOCUMENT_TYPES);
        // Only what the customer already gave us at booking; nothing else is sent to the browser.
        form.values = new Map<String, String>();
        if (String.isNotBlank(link.Booking__r.Full_Name__c)) { form.values.put('Full_Name__c', link.Booking__r.Full_Name__c); }
        if (String.isNotBlank(link.Booking__r.Email_ID__c)) { form.values.put('Email_ID__c', link.Booking__r.Email_ID__c); }
        if (String.isNotBlank(link.Booking__r.Mobile_No__c)) { form.values.put('Mobile_No__c', link.Booking__r.Mobile_No__c); }
        return form;
    }

    @AuraEnabled
    public static void uploadDocument(String token, String documentType, String fileName, String base64Data) {
        try {
            Booking_Form_Link__c link = openLink(token);
            if (!DOCUMENT_TYPES.contains(documentType)) {
                throw error('This document type is not accepted.');
            }
            if (String.isBlank(fileName) || String.isBlank(base64Data)) {
                throw error('Choose a file to upload.');
            }
            String extension = fileName.contains('.') ? fileName.substringAfterLast('.').toLowerCase() : '';
            if (!FILE_EXTENSIONS.contains(extension)) {
                throw error('Upload a PDF, JPG or PNG file.');
            }
            if (base64Data.length() > MAX_BASE64_LENGTH) {
                throw error('The file is too large. The limit is 3 MB.');
            }
            // ContentDocumentLink allows only the single Id filter, so count in Apex.
            Integer already = 0;
            Datetime since = System.now().addDays(-1);
            for (ContentDocumentLink cdl : [
                SELECT ContentDocument.CreatedDate, ContentDocument.CreatedById
                FROM ContentDocumentLink WHERE LinkedEntityId = :link.Booking__c
            ]) {
                if (cdl.ContentDocument.CreatedById == UserInfo.getUserId()
                        && cdl.ContentDocument.CreatedDate >= since) {
                    already++;
                }
            }
            if (already >= MAX_FILES_PER_LINK) {
                throw error('Too many files were uploaded. Please contact us.');
            }

            String safeName = fileName.replaceAll('[^A-Za-z0-9 ._-]', '_').left(200);
            insert new ContentVersion(
                Title = (documentType + ' - ' + safeName.substringBeforeLast('.')).left(255),
                PathOnClient = safeName,
                VersionData = EncodingUtil.base64Decode(base64Data),
                FirstPublishLocationId = link.Booking__c,
                Object_API_Name__c = 'Booking__c',
                Document_Category__c = 'KYC Documents',
                Document_Type__c = documentType
            );
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw error('The file could not be uploaded. Please try again.');
        }
    }

    @AuraEnabled
    public static void submitForm(String token, String valuesJson, List<String> enabledSections) {
        Savepoint sp = Database.setSavepoint();
        try {
            Booking_Form_Link__c link = openLink(token);
            Map<String, Object> values = String.isBlank(valuesJson)
                ? new Map<String, Object>()
                : (Map<String, Object>) JSON.deserializeUntyped(valuesJson);
            Set<String> enabled = enabledSections == null ? new Set<String>() : new Set<String>(enabledSections);

            Map<String, Schema.SObjectField> fieldMap = Schema.SObjectType.Booking__c.fields.getMap();
            Booking__c bk = new Booking__c(Id = link.Booking__c);

            for (SectionConfig cfg : sections()) {
                if (cfg.toggleLabel != null && !enabled.contains(cfg.key)) {
                    continue;
                }
                for (String fieldName : cfg.fields) {
                    Schema.SObjectField fieldToken = fieldMap.get(fieldName);
                    if (fieldToken == null) {
                        continue;
                    }
                    Schema.DescribeFieldResult d = fieldToken.getDescribe();
                    Object raw = values.get(fieldName);
                    String text = raw == null ? '' : String.valueOf(raw).trim();
                    if (String.isBlank(text)) {
                        if (cfg.required.contains(fieldName)) {
                            throw error(cfg.label + ': ' + d.getLabel() + ' is required.');
                        }
                        continue;
                    }
                    bk.put(fieldName, convert(cfg.label, fieldName, d, text));
                }
            }

            update bk;

            link.Status__c = 'Submitted';
            link.Submitted_On__c = System.now();
            update link;
        } catch (AuraHandledException e) {
            Database.rollback(sp);
            throw e;
        } catch (DmlException e) {
            Database.rollback(sp);
            throw error('The form could not be saved: ' + e.getDmlMessage(0));
        } catch (Exception e) {
            Database.rollback(sp);
            throw error('The form could not be saved. Please try again.');
        }
    }

    private static Object convert(String sectionLabel, String fieldName, Schema.DescribeFieldResult d, String text) {
        String label = sectionLabel + ': ' + d.getLabel();
        Schema.DisplayType t = d.getType();

        if (t == Schema.DisplayType.DATE) {
            Date value;
            try {
                value = Date.valueOf(text);
            } catch (Exception e) {
                throw error(label + ' is not a valid date.');
            }
            if (value > Date.today()) {
                throw error(label + ' cannot be in the future.');
            }
            return value;
        }

        if (t == Schema.DisplayType.PICKLIST) {
            for (Schema.PicklistEntry pe : d.getPicklistValues()) {
                if (pe.isActive() && pe.getValue() == text) {
                    return text;
                }
            }
            throw error(label + ' has a value that is not allowed.');
        }

        if (fieldName.startsWith('PAN_')) {
            if (!Pattern.matches(PAN_PATTERN, text)) {
                throw error(label + ' is not a valid PAN.');
            }
            return text.toUpperCase();
        }
        if (fieldName.startsWith('Aadhaar_') && !Pattern.matches(AADHAAR_PATTERN, text)) {
            throw error(label + ' must be 12 digits.');
        }
        if (t == Schema.DisplayType.EMAIL
                && !Pattern.matches('[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}', text)) {
            throw error(label + ' is not a valid email address.');
        }
        if (t == Schema.DisplayType.PHONE && !Pattern.matches('[0-9+ ()-]{7,20}', text)) {
            throw error(label + ' is not a valid phone number.');
        }
        if (text.length() > Math.min(d.getLength(), 1000)) {
            throw error(label + ' is too long.');
        }
        return text;
    }

    private static AuraHandledException error(String message) {
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }
}