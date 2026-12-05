public without sharing class SAPMultiApplicantQueueable
        implements Queueable, Database.AllowsCallouts {

    private static final String SAP_CREDENTIAL_NAME  = 'Customer_Master';
    private static final String DEFAULT_WHT_SCENARIO = 'X194IA_RES_PAN';

    // SEARCH_TERM truncation disabled (0) so the full "Project - Type - Unit"
    // reaches SAP. If the SAP-side field needs a cap, set the length here.
    private static final Integer SEARCH_TERM_MAX_LEN = 0;

    // SAP field length limits — values are trimmed on our side before sending
    private static final Integer NAME_MAX_LEN       = 40;   // NAME1..NAME4 each (SAP ADRC standard)
    private static final Integer NAME_LINE_COUNT    = 4;    // SAP standard exposes NAME1-NAME4 only
    private static final Integer STREET_MAX_LEN     = 60;
    private static final Integer CITY_MAX_LEN       = 40;
    private static final Integer POSTL_CODE_MAX_LEN = 10;

    private Set<Id> bookingIds;

    public SAPMultiApplicantQueueable(Set<Id> bookingIds) {
        this.bookingIds = bookingIds;
    }

    // ===========================
    // INNER CLASSES
    // ===========================
    public class SAPAttachment {
        public String FILE_NAME;
        public String MIME_TYPE;
        public String FILE_CONTENT_BASE64;
    }

    // ADR6-style email entry (array format per SAP sample)
    public class SAPEmail {
        public String TASK;        // 'I' = insert
        public String E_MAIL;
        public String CONSNUMBER;  // '001', '002', ...
        public String HOME_FLAG;   // 'X' on the first (standard/default) entry
    }

    // ADR2-style telephone entry
    public class SAPMobile {
        public String TASK;
        public String TELEPHONE;
        public String R_3_USER;    // '3' = mobile
        public String CONSNUMBER;
        public String HOME_FLAG;
    }

    public class SAPCustomerPayload {
        public String TITLE_KEY;
        public String TITLE;
        public String CUSTOMER_CATEGORY;
        public String NAME1;
        public String NAME2;
        public String NAME3;
        public String NAME4;
        public String SEARCH_TERM;
        public String STREET;
        public String CITY;
        public String DISTRICT;
        public String POSTL_CODE;
        public String PO_BOX;
        public String LAND1;
        public String REGIO;
        public String GSTIN;
        public String PAN;
        public List<SAPMobile> MOBILE;
        public List<SAPEmail>  EMAIL;
        public String WITH_TAX_TYPE;
        public String WITH_TAX_CODE;
        public String BANKS;
        public String BANKK;
        public String BANKN;
        public String BKONT;
        public String KOINH;
        public List<SAPAttachment> ATTACHMENT;
    }

    // One applicant slot
    private class Applicant {
        Integer no;
        String  fullName;
        String  pan;
        String  email;
        String  mobile;
        String  state;
        Boolean hasData() {
            return String.isNotBlank(fullName) && String.isNotBlank(pan);
        }
    }

    // ===========================
    // METADATA CACHE
    // ===========================
    private Map<String, String> stateMap;
    private WithholdingTaxMaster__mdt defaultWht;
    private SAP_Credential__mdt sapCredential;

    private void loadMetadata() {
        if (stateMap == null) {
            stateMap = new Map<String, String>();
            for (StateMaster__mdt s : [SELECT MasterLabel, Code__c FROM StateMaster__mdt]) {
                stateMap.put(s.MasterLabel.toLowerCase(), s.Code__c);
            }
        }
        if (defaultWht == null) {
            List<WithholdingTaxMaster__mdt> w = [
                SELECT Tax_Type__c, Tax_Code__c FROM WithholdingTaxMaster__mdt
                WHERE DeveloperName = :DEFAULT_WHT_SCENARIO LIMIT 1];
            if (!w.isEmpty()) defaultWht = w[0];
        }
        if (sapCredential == null) {
            List<SAP_Credential__mdt> c = [
                SELECT End_Point__c, User_Name__c, Password__c FROM SAP_Credential__mdt
                WHERE DeveloperName = :SAP_CREDENTIAL_NAME LIMIT 1];
            if (!c.isEmpty()) sapCredential = c[0];
        }
    }

    // ===========================
    // EXECUTE — ONE callout per booking (single customer, all applicants merged)
    // ===========================
    public void execute(QueueableContext ctx) {

        loadMetadata();

        List<Booking__c> bookings = [
            SELECT Id,
                   // Applicant 1
                   Full_Name__c, PAN__c, Email_ID__c, Mobile_No__c,
                   // Applicant 2  (secondbookingform)
                   Full_Name_secondbookingform__c,
                   PAN_secondbookingform__c, E_mail_ID_secondbookingform__c, Mobile_No_secondbookingform__c,
                   // Applicant 3  (thirdbookingform)
                   Full_Name_thirdbookingform__c,
                   PAN_thirdbookingform__c, E_mail_ID_thirdbookingform__c, Mobile_No_thirdbookingform__c,
                   // Shared address + bank
                   Address_Line_1__c, Address_Line_2__c, Address_Line_3__c,
                   City_Town__c, PIN__c, District__c, State__c, Country__c,
                   IFSC_Code__c, Bank_Account_Number__c, Bank_Control_Key__c,
                   Unit__r.Name, Project__r.Name, Project__r.Property_Type__c,
                   Quote__c, Quote__r.AccountId, Quote__r.Account.SAP_Code__c
            FROM Booking__c
            WHERE Id IN :bookingIds
        ];

        // ALL Aadhaar/PAN attachments per booking go into the single payload
        Map<Id, List<ContentDocumentLink>> attMap = new Map<Id, List<ContentDocumentLink>>();
        for (ContentDocumentLink cdl : [
            SELECT LinkedEntityId, ContentDocument.Title,
                   ContentDocument.FileExtension,
                   ContentDocument.LatestPublishedVersion.VersionData
            FROM ContentDocumentLink
            WHERE LinkedEntityId IN :bookingIds
            AND (ContentDocument.Title LIKE 'Aadhaar_Card%'
                 OR ContentDocument.Title LIKE 'PAN_Card%')
        ]) {
            if (!attMap.containsKey(cdl.LinkedEntityId)) {
                attMap.put(cdl.LinkedEntityId, new List<ContentDocumentLink>());
            }
            attMap.get(cdl.LinkedEntityId).add(cdl);
        }

        List<Booking__c> updates = new List<Booking__c>();
        List<SAP_Customer_Snapshot__c> snapshots = new List<SAP_Customer_Snapshot__c>();
        Map<Id, Account> accountUpdates = new Map<Id, Account>();

        for (Booking__c bk : bookings) {

            // ---- ONE CODE PER CUSTOMER: if the Account (via Quote) already
            //      has a SAP code, do NOT call SAP — just copy it down. ----
            Id accountId = bk.Quote__r != null ? bk.Quote__r.AccountId : null;
            String accountSapCode = (bk.Quote__r != null && bk.Quote__r.Account != null)
                                    ? bk.Quote__r.Account.SAP_Code__c : null;
            if (String.isNotBlank(accountSapCode)) {
                updates.add(new Booking__c(
                    Id = bk.Id,
                    SAP_Code__c = accountSapCode,
                    SAP_Message__c = 'Existing SAP customer ' + accountSapCode +
                                     ' reused from Account. No callout made.'
                ));
                continue;
            }

            List<Applicant> applicants = extractApplicants(bk);
            if (applicants.isEmpty()) continue;

            List<ContentDocumentLink> bookingLinks =
                attMap.containsKey(bk.Id) ? attMap.get(bk.Id) : new List<ContentDocumentLink>();

            SAPCustomerPayload payload = buildPayload(bk, applicants, bookingLinks);
            String jsonBody = JSON.serialize(payload, true);   // real body (with attachments)

            // Log a copy WITHOUT base64 content
            Integer attCount = payload.ATTACHMENT != null ? payload.ATTACHMENT.size() : 0;
            payload.ATTACHMENT = null;
            System.debug('Payload (' + attCount + ' attachment(s)) => ' +
                         JSON.serialize(payload, true));

            Booking__c upd = new Booking__c(Id = bk.Id);
            String code;
            String msg;

            if (sapCredential == null) {
                msg = 'SAP_Credential__mdt "' + SAP_CREDENTIAL_NAME + '" not found.';
            } else {
                try {
                    HttpRequest req = new HttpRequest();
                    req.setEndpoint(sapCredential.End_Point__c);
                    req.setMethod('POST');
                    req.setTimeout(120000);
                    req.setHeader('Content-Type', 'application/json');
                    String auth = EncodingUtil.base64Encode(Blob.valueOf(
                        sapCredential.User_Name__c + ':' + sapCredential.Password__c));
                    req.setHeader('Authorization', 'Basic ' + auth);
                    req.setBody(jsonBody);

                    HttpResponse res = new Http().send(req);
                    System.debug('STATUS => ' + res.getStatusCode());
                    System.debug('BODY   => ' + res.getBody());

                    if (res.getStatusCode() == 200 || res.getStatusCode() == 201) {
                        Map<String, Object> r =
                            (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
                        code = (String) r.get('CUSTOMER');   // change to 'CODE' if needed
                        msg  = 'HTTP ' + res.getStatusCode() + ' | ' +
                               String.valueOf(r.get('MESSAGE'));
                    } else if (res.getStatusCode() >= 300 && res.getStatusCode() < 400) {
                        String location = res.getHeader('Location');
                        System.debug(LoggingLevel.ERROR,
                            'REDIRECT => HTTP ' + res.getStatusCode() +
                            ' | Location: ' + location);
                        msg = 'HTTP ' + res.getStatusCode() +
                              ' redirect | correct endpoint = ' + location;
                    } else {
                        msg = 'HTTP ' + res.getStatusCode() + ' | ' + res.getBody();
                    }
                } catch (Exception e) {
                    msg = e.getMessage();
                    System.debug(LoggingLevel.ERROR, 'CALLOUT EXCEPTION => ' +
                        e.getTypeName() + ': ' + e.getMessage());
                }
            }

            if (String.isNotBlank(code)) {
                upd.SAP_Code__c = code;
                // One code per customer: stamp the Account too so every future
                // booking under this customer reuses it without a callout.
                if (accountId != null) {
                    accountUpdates.put(accountId,
                        new Account(Id = accountId, SAP_Code__c = code));
                }
                // Snapshot the payload (attachments already stripped above) so
                // the change path can diff CONSNUMBERs later (U vs I).
                snapshots.add(new SAP_Customer_Snapshot__c(
                    Booking__c = bk.Id,
                    SAP_Code__c = code,
                    Type__c = 'Insert',
                    Payload__c = JSON.serialize(payload, true)
                ));
            }
            upd.SAP_Message__c = fitSapMessage(new List<String>{ msg });
            updates.add(upd);
        }

        if (!updates.isEmpty()) update updates;
        if (!accountUpdates.isEmpty()) update accountUpdates.values();
        if (!snapshots.isEmpty()) insert snapshots;
    }

    // ===========================
    // APPLICANT EXTRACTION
    // ===========================
    private List<Applicant> extractApplicants(Booking__c bk) {
        List<Applicant> slots = new List<Applicant>();

        Applicant a1 = new Applicant();
        a1.no = 1;
        a1.fullName = bk.Full_Name__c;
        a1.pan = bk.PAN__c; a1.email = bk.Email_ID__c; a1.mobile = bk.Mobile_No__c;
        a1.state = bk.State__c;
        if (a1.hasData()) slots.add(a1);

        Applicant a2 = new Applicant();
        a2.no = 2;
        a2.fullName = bk.Full_Name_secondbookingform__c;
        a2.pan = bk.PAN_secondbookingform__c;
        a2.email = bk.E_mail_ID_secondbookingform__c;
        a2.mobile = bk.Mobile_No_secondbookingform__c;
        if (a2.hasData()) slots.add(a2);

        Applicant a3 = new Applicant();
        a3.no = 3;
        a3.fullName = bk.Full_Name_thirdbookingform__c;
        a3.pan = bk.PAN_thirdbookingform__c;
        a3.email = bk.E_mail_ID_thirdbookingform__c;
        a3.mobile = bk.Mobile_No_thirdbookingform__c;
        if (a3.hasData()) slots.add(a3);

        return slots;
    }

    // ===========================
    // PAYLOAD BUILDER — single payload for ALL applicants
    // ===========================
    private SAPCustomerPayload buildPayload(
            Booking__c bk, List<Applicant> applicants,
            List<ContentDocumentLink> cdLinks) {

        Applicant primary = applicants[0];

        SAPCustomerPayload p = new SAPCustomerPayload();
        p.TITLE_KEY = '0006';
        p.TITLE = 'Individual';
        p.CUSTOMER_CATEGORY = '2';

        // ---- NAME1..NAME4 sequential packing (SAP ADRC standard = 4 x 40) ----
        // Each applicant's name is split into 40-char chunks and appended in
        // order: applicant 1 fills NAME1 (and NAME2 if >40 chars), applicant 2
        // takes the next free line(s), and so on. Anything beyond NAME4 is
        // dropped — SAP standard address (ADRC) has no NAME5.
        List<String> nameLines = packNames(applicants);
        p.NAME1 = nameLines[0];
        p.NAME2 = nameLines[1];
        p.NAME3 = nameLines[2];
        p.NAME4 = nameLines[3];

        // ---- SEARCH_TERM = Project Name - Type - Unit Name ----
        String projectName  = bk.Project__r != null ? bk.Project__r.Name : '';
        String propertyType = bk.Project__r != null ? bk.Project__r.Property_Type__c : '';
        String unitNo       = (bk.Unit__r != null && String.isNotBlank(bk.Unit__r.Name))
                              ? bk.Unit__r.Name : '';
        p.SEARCH_TERM = buildSearchTerm(projectName, propertyType, unitNo);

        p.STREET = trimTo(
            ((bk.Address_Line_1__c != null ? bk.Address_Line_1__c : '') + ' ' +
             (bk.Address_Line_2__c != null ? bk.Address_Line_2__c : '') + ' ' +
             (bk.Address_Line_3__c != null ? bk.Address_Line_3__c : '')).normalizeSpace(),
            STREET_MAX_LEN);

        p.CITY = trimTo(bk.City_Town__c, CITY_MAX_LEN);
        p.DISTRICT = bk.District__c;
        p.POSTL_CODE = trimTo(bk.PIN__c, POSTL_CODE_MAX_LEN);
        p.PO_BOX = '';

        p.REGIO = stateMap.get(bk.State__c != null ? bk.State__c.toLowerCase() : '');

        p.GSTIN = '';
        p.PAN   = primary.pan;   // single PAN field — primary applicant

        // ---- EMAIL / MOBILE arrays: one entry per applicant, CONSNUMBER
        //      sequential, HOME_FLAG 'X' on the first (SAP default address) ----
        p.EMAIL  = new List<SAPEmail>();
        p.MOBILE = new List<SAPMobile>();
        Integer cons = 0;
        for (Applicant app : applicants) {
            cons++;
            String consNo = String.valueOf(cons).leftPad(3, '0');

            if (String.isNotBlank(app.email)) {
                SAPEmail em = new SAPEmail();
                em.TASK = 'I';
                em.E_MAIL = app.email.trim();
                em.CONSNUMBER = consNo;
                em.HOME_FLAG = (cons == 1) ? 'X' : '';
                p.EMAIL.add(em);
            }
            if (String.isNotBlank(app.mobile)) {
                SAPMobile mb = new SAPMobile();
                mb.TASK = 'I';
                mb.TELEPHONE = app.mobile.trim();
                mb.R_3_USER = '3';
                mb.CONSNUMBER = consNo;
                mb.HOME_FLAG = (cons == 1) ? 'X' : '';
                p.MOBILE.add(mb);
            }
        }

        if (defaultWht != null) {
            p.WITH_TAX_TYPE = defaultWht.Tax_Type__c != null ? defaultWht.Tax_Type__c : '';
            p.WITH_TAX_CODE = defaultWht.Tax_Code__c != null ? defaultWht.Tax_Code__c : '';
        } else {
            p.WITH_TAX_TYPE = '';
            p.WITH_TAX_CODE = '';
        }

        p.LAND1 = 'IN';
        p.BANKS = 'IN';
        p.BANKK = bk.IFSC_Code__c;
        p.BANKN = bk.Bank_Account_Number__c;
        p.BKONT = formatBKONT(bk.Bank_Control_Key__c);
        p.KOINH = primary.fullName;

        // ALL applicants' Aadhaar/PAN files in the one payload
        p.ATTACHMENT = new List<SAPAttachment>();
        for (ContentDocumentLink cdl : cdLinks) {
            SAPAttachment att = new SAPAttachment();
            att.FILE_NAME = buildFileName(cdl);
            att.MIME_TYPE = getMimeType(cdl.ContentDocument.FileExtension);
            att.FILE_CONTENT_BASE64 =
                EncodingUtil.base64Encode(cdl.ContentDocument.LatestPublishedVersion.VersionData);
            p.ATTACHMENT.add(att);
        }
        return p;
    }

    // ===========================
    // NAME PACKING
    // Sequentially fills NAME1..NAME4 (40 chars each). Each applicant starts
    // on the next free line; a name longer than 40 spills onto the following
    // line(s). E.g. applicant1 = 35 chars -> NAME1; applicant2 = 70 chars ->
    // NAME2 + NAME3; applicant3 -> NAME4. Overflow past NAME4 is dropped.
    // ===========================
    private List<String> packNames(List<Applicant> applicants) {
        List<String> lines = new List<String>();
        for (Applicant app : applicants) {
            String n = app.fullName == null ? '' : app.fullName.trim();
            Integer idx = 0;
            while (idx < n.length() && lines.size() < NAME_LINE_COUNT) {
                lines.add(n.substring(idx, Math.min(n.length(), idx + NAME_MAX_LEN)));
                idx += NAME_MAX_LEN;
            }
            if (lines.size() >= NAME_LINE_COUNT) break;
        }
        while (lines.size() < NAME_LINE_COUNT) lines.add('');
        return lines;
    }

    private String buildFileName(ContentDocumentLink cdl) {
        String fname = cdl.ContentDocument.Title != null
                       ? cdl.ContentDocument.Title.trim() : 'file';
        String ext = cdl.ContentDocument.FileExtension != null
                     ? cdl.ContentDocument.FileExtension : '';
        if (String.isNotBlank(ext) &&
            !fname.toLowerCase().endsWith('.' + ext.toLowerCase())) {
            fname += '.' + ext;
        }
        return fname;
    }

    // ===========================
    // HELPERS
    // ===========================
    private String fitSapMessage(List<String> messages) {
        Integer maxLen =
            Schema.SObjectType.Booking__c.fields.SAP_Message__c.getLength();
        String joined = String.join(messages, '\n');
        if (joined.length() <= maxLen) return joined;
        return maxLen >= 4 ? joined.abbreviate(maxLen) : joined.substring(0, maxLen);
    }

    private String trimTo(String value, Integer maxLen) {
        if (value == null) return null;
        value = value.trim();
        return value.length() > maxLen ? value.substring(0, maxLen) : value;
    }

    private String buildSearchTerm(String projectName, String unitType, String unitNo) {
        List<String> parts = new List<String>();
        if (String.isNotBlank(projectName)) parts.add(projectName.trim());
        if (String.isNotBlank(unitType))    parts.add(unitType.trim());
        if (String.isNotBlank(unitNo))      parts.add(unitNo.trim());
        String term = String.join(parts, ' - ');
        if (SEARCH_TERM_MAX_LEN > 0 && term.length() > SEARCH_TERM_MAX_LEN) {
            term = term.substring(0, SEARCH_TERM_MAX_LEN).trim();
        }
        return term;
    }

    private String formatBKONT(String value) {
        if (String.isBlank(value)) return '000';
        value = value.replaceAll('[^0-9]', '');
        return value.length() >= 3 ? value.substring(0, 3) : value.leftPad(3, '0');
    }

    private String getMimeType(String ext) {
        if (ext == null) return 'application/octet-stream';
        String e = ext.toLowerCase();
        if (e == 'pdf') return 'application/pdf';
        if (e == 'png') return 'image/png';
        if (e == 'jpg' || e == 'jpeg') return 'image/jpeg';
        return 'application/octet-stream';
    }
}

/*
System.enqueueJob(new SAPMultiApplicantQueueable(new Set<Id>{ 'a0AC10000041UD6MAM' }));
*/