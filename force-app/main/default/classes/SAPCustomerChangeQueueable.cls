public without sharing class SAPCustomerChangeQueueable
        implements Queueable, Database.AllowsCallouts {

    private static final String CHANGE_CREDENTIAL_NAME = 'Customer_Change';
    private static final String DEFAULT_WHT_SCENARIO   = 'X194IA_RES_PAN';

    // SEARCH_TERM truncation disabled (0) so the full "Project - Type - Unit"
    // reaches SAP. If the SAP-side field needs a cap, set the length here.
    private static final Integer SEARCH_TERM_MAX_LEN   = 0;

    // SAP field length limits — values are trimmed on our side before sending
    private static final Integer NAME_MAX_LEN       = 40;   // NAME1..NAME4 each (SAP ADRC standard)
    private static final Integer NAME_LINE_COUNT    = 4;
    private static final Integer STREET_MAX_LEN     = 60;
    private static final Integer CITY_MAX_LEN       = 40;
    private static final Integer POSTL_CODE_MAX_LEN = 10;

    private Set<Id> bookingIds;

    // Button / direct invocation — full payload is always sent
    public SAPCustomerChangeQueueable(Set<Id> bookingIds) {
        this.bookingIds = bookingIds;
    }

    // Legacy constructor (trigger handler passed changed-field map). The
    // single-customer change now always sends the FULL payload, so only the
    // booking Ids are used.
    public SAPCustomerChangeQueueable(Map<Id, Set<String>> changedFieldsByBooking) {
        this.bookingIds = changedFieldsByBooking.keySet();
    }

    // Fields the trigger handler monitors to decide whether to enqueue at all
    private static final Set<String> MONITORED_FIELDS = new Set<String>{
        'address_line_1__c', 'address_line_2__c', 'address_line_3__c',
        'city_town__c', 'district__c', 'pin__c', 'state__c',
        'ifsc_code__c', 'bank_account_number__c', 'bank_control_key__c',
        'full_name__c', 'pan__c', 'email_id__c', 'mobile_no__c',
        'full_name_secondbookingform__c', 'pan_secondbookingform__c',
        'e_mail_id_secondbookingform__c', 'mobile_no_secondbookingform__c',
        'full_name_thirdbookingform__c', 'pan_thirdbookingform__c',
        'e_mail_id_thirdbookingform__c', 'mobile_no_thirdbookingform__c'
    };

    public static Set<String> getMonitoredFields() {
        return MONITORED_FIELDS;
    }

    // ===========================
    // INNER CLASSES (same shapes as insert payload)
    // ===========================
    public class SAPEmail {
        public String TASK;
        public String E_MAIL;
        public String CONSNUMBER;
        public String HOME_FLAG;
    }

    public class SAPMobile {
        public String TASK;
        public String TELEPHONE;
        public String R_3_USER;
        public String CONSNUMBER;
        public String HOME_FLAG;
    }

    private class Applicant {
        String fullName;
        String pan;
        String email;
        String mobile;
        Boolean hasData() {
            return String.isNotBlank(fullName) && String.isNotBlank(pan);
        }
    }

    // ===========================
    // METADATA CACHE
    // ===========================
    private Map<String, String> stateMap;
    private WithholdingTaxMaster__mdt defaultWht;
    private SAP_Credential__mdt changeCredential;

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
        if (changeCredential == null) {
            List<SAP_Credential__mdt> c = [
                SELECT End_Point__c, User_Name__c, Password__c FROM SAP_Credential__mdt
                WHERE DeveloperName = :CHANGE_CREDENTIAL_NAME LIMIT 1];
            if (!c.isEmpty()) changeCredential = c[0];
        }
    }

    // ===========================
    // EXECUTE — ONE change callout per booking against SAP_Code__c
    // ===========================
    public void execute(QueueableContext ctx) {

        loadMetadata();

        List<Booking__c> bookings = [
            SELECT Id, SAP_Code__c,
                   Full_Name__c, PAN__c, Email_ID__c, Mobile_No__c,
                   Full_Name_secondbookingform__c,
                   PAN_secondbookingform__c, E_mail_ID_secondbookingform__c, Mobile_No_secondbookingform__c,
                   Full_Name_thirdbookingform__c,
                   PAN_thirdbookingform__c, E_mail_ID_thirdbookingform__c, Mobile_No_thirdbookingform__c,
                   Address_Line_1__c, Address_Line_2__c, Address_Line_3__c,
                   City_Town__c, PIN__c, District__c, State__c, Country__c,
                   IFSC_Code__c, Bank_Account_Number__c, Bank_Control_Key__c,
                   Unit__r.Name, Project__r.Name, Project__r.Property_Type__c
            FROM Booking__c
            WHERE Id IN :bookingIds
        ];

        // NOTE: attachments intentionally NOT sent on the change path
        // (also keeps base64 VersionData out of the async heap).

        // Latest snapshot per booking — tells us which CONSNUMBERs SAP already
        // has, so each EMAIL/MOBILE entry gets TASK 'U' (existing) or 'I' (new).
        Map<Id, SAP_Customer_Snapshot__c> latestSnap = new Map<Id, SAP_Customer_Snapshot__c>();
        for (SAP_Customer_Snapshot__c snap : [
            SELECT Booking__c, Payload__c
            FROM SAP_Customer_Snapshot__c
            WHERE Booking__c IN :bookingIds
            ORDER BY CreatedDate DESC
        ]) {
            if (!latestSnap.containsKey(snap.Booking__c)) {
                latestSnap.put(snap.Booking__c, snap);   // first hit = latest
            }
        }

        List<Booking__c> updates = new List<Booking__c>();
        List<SAP_Customer_Snapshot__c> newSnapshots = new List<SAP_Customer_Snapshot__c>();

        for (Booking__c bk : bookings) {

            // No SAP customer yet -> insert path, not change
            if (String.isBlank(bk.SAP_Code__c)) continue;

            List<Applicant> applicants = extractApplicants(bk);
            if (applicants.isEmpty()) continue;

            // CONSNUMBERs SAP already knows (from the latest snapshot)
            Set<String> knownEmailCons  = new Set<String>();
            Set<String> knownMobileCons = new Set<String>();
            parseSnapshotCons(latestSnap.get(bk.Id), knownEmailCons, knownMobileCons);

            Map<String, Object> payload =
                buildFullPayload(bk, applicants, knownEmailCons, knownMobileCons);
            payload.put('CUSTOMER', bk.SAP_Code__c);   // identifies the SAP customer to change

            String msg = sendChange(payload);
            Boolean success = msg != null && (msg.startsWith('HTTP 200') || msg.startsWith('HTTP 201'));

            if (success) {
                // New snapshot = the payload just accepted by SAP, so the next
                // change diffs against the freshest state.
                newSnapshots.add(new SAP_Customer_Snapshot__c(
                    Booking__c = bk.Id,
                    SAP_Code__c = bk.SAP_Code__c,
                    Type__c = 'Change',
                    Payload__c = JSON.serialize(payload)
                ));
            }

            Booking__c upd = new Booking__c(Id = bk.Id);
            upd.SAP_Message__c = fitSapMessage(new List<String>{ 'Change: ' + msg });
            updates.add(upd);
        }

        if (!updates.isEmpty()) update updates;
        if (!newSnapshots.isEmpty()) insert newSnapshots;
    }

    // ===========================
    // APPLICANT EXTRACTION
    // ===========================
    private List<Applicant> extractApplicants(Booking__c bk) {
        List<Applicant> slots = new List<Applicant>();

        Applicant a1 = new Applicant();
        a1.fullName = bk.Full_Name__c;
        a1.pan = bk.PAN__c; a1.email = bk.Email_ID__c; a1.mobile = bk.Mobile_No__c;
        if (a1.hasData()) slots.add(a1);

        Applicant a2 = new Applicant();
        a2.fullName = bk.Full_Name_secondbookingform__c;
        a2.pan = bk.PAN_secondbookingform__c;
        a2.email = bk.E_mail_ID_secondbookingform__c;
        a2.mobile = bk.Mobile_No_secondbookingform__c;
        if (a2.hasData()) slots.add(a2);

        Applicant a3 = new Applicant();
        a3.fullName = bk.Full_Name_thirdbookingform__c;
        a3.pan = bk.PAN_thirdbookingform__c;
        a3.email = bk.E_mail_ID_thirdbookingform__c;
        a3.mobile = bk.Mobile_No_thirdbookingform__c;
        if (a3.hasData()) slots.add(a3);

        return slots;
    }

    // ===========================
    // FULL PAYLOAD — single customer, all applicants merged
    // (same shape as SAPMultiApplicantQueueable insert payload)
    // ===========================
    private Map<String, Object> buildFullPayload(
            Booking__c bk, List<Applicant> applicants,
            Set<String> knownEmailCons, Set<String> knownMobileCons) {

        Applicant primary = applicants[0];

        // ---- SEARCH_TERM = Project Name - Type - Unit Name ----
        String projectName  = bk.Project__r != null ? bk.Project__r.Name : '';
        String propertyType = bk.Project__r != null ? bk.Project__r.Property_Type__c : '';
        String unitNo       = (bk.Unit__r != null && String.isNotBlank(bk.Unit__r.Name))
                              ? bk.Unit__r.Name : '';

        Map<String, Object> p = new Map<String, Object>();
        p.put('TITLE_KEY', '0006');
        p.put('TITLE', 'Individual');
        p.put('CUSTOMER_CATEGORY', '2');

        // ---- NAME1..NAME4 sequential packing (each applicant starts on the
        //      next free 40-char line; overflow past NAME4 dropped) ----
        List<String> nameLines = packNames(applicants);
        p.put('NAME1', nameLines[0]);
        p.put('NAME2', nameLines[1]);
        p.put('NAME3', nameLines[2]);
        p.put('NAME4', nameLines[3]);

        p.put('SEARCH_TERM', buildSearchTerm(projectName, propertyType, unitNo));

        p.put('STREET', trimTo(
            ((bk.Address_Line_1__c != null ? bk.Address_Line_1__c : '') + ' ' +
             (bk.Address_Line_2__c != null ? bk.Address_Line_2__c : '') + ' ' +
             (bk.Address_Line_3__c != null ? bk.Address_Line_3__c : '')).normalizeSpace(),
            STREET_MAX_LEN));

        p.put('CITY', trimTo(bk.City_Town__c, CITY_MAX_LEN));
        p.put('DISTRICT', bk.District__c);
        p.put('POSTL_CODE', trimTo(bk.PIN__c, POSTL_CODE_MAX_LEN));
        p.put('PO_BOX', '');
        p.put('LAND1', 'IN');
        p.put('REGIO', stateMap.get(bk.State__c != null ? bk.State__c.toLowerCase() : ''));
        p.put('GSTIN', '');
        p.put('PAN', primary.pan);
        p.put('FAX_NUMBER', '');
        p.put('LOEVM', '');

        // ---- EMAIL / MOBILE arrays: one entry per applicant.
        //      TASK per entry from the snapshot diff: CONSNUMBER already sent
        //      to SAP before -> 'U' (update); never sent -> 'I' (insert).
        //      HOME_FLAG 'X' on the first (SAP default) entry ----
        List<SAPEmail>  emails  = new List<SAPEmail>();
        List<SAPMobile> mobiles = new List<SAPMobile>();
        Integer cons = 0;
        for (Applicant app : applicants) {
            cons++;
            String consNo = String.valueOf(cons).leftPad(3, '0');

            if (String.isNotBlank(app.email)) {
                SAPEmail em = new SAPEmail();
                em.TASK = knownEmailCons.contains(consNo) ? 'U' : 'I';
                em.E_MAIL = app.email.trim();
                em.CONSNUMBER = consNo;
                em.HOME_FLAG = (cons == 1) ? 'X' : '';
                emails.add(em);
            }
            if (String.isNotBlank(app.mobile)) {
                SAPMobile mb = new SAPMobile();
                mb.TASK = knownMobileCons.contains(consNo) ? 'U' : 'I';
                mb.TELEPHONE = app.mobile.trim();
                mb.R_3_USER = '3';
                mb.CONSNUMBER = consNo;
                mb.HOME_FLAG = (cons == 1) ? 'X' : '';
                mobiles.add(mb);
            }
        }
        p.put('EMAIL', emails);
        p.put('MOBILE', mobiles);

        p.put('WITH_TAX_TYPE', defaultWht != null && defaultWht.Tax_Type__c != null
                               ? defaultWht.Tax_Type__c : '');
        p.put('WITH_TAX_CODE', defaultWht != null && defaultWht.Tax_Code__c != null
                               ? defaultWht.Tax_Code__c : '');
        p.put('BANKS', 'IN');
        p.put('BANKK', bk.IFSC_Code__c);
        p.put('BANKN', bk.Bank_Account_Number__c);
        p.put('BKONT', formatBKONT(bk.Bank_Control_Key__c));
        p.put('KOINH', primary.fullName);

        // Attachments intentionally excluded from the change path — key stays
        // as an empty array so the JSON shape still matches the CPI spec.
        p.put('ATTACHMENT', new List<Map<String, Object>>());

        return p;
    }

    // ===========================
    // CALLOUT
    // ===========================
    private String sendChange(Map<String, Object> payload) {
        if (changeCredential == null) {
            return 'SAP_Credential__mdt "' + CHANGE_CREDENTIAL_NAME + '" not found.';
        }
        try {
            String jsonBody = JSON.serialize(payload);
            System.debug('CHANGE payload => ' + jsonBody.abbreviate(3000));

            HttpRequest req = new HttpRequest();
            req.setEndpoint(changeCredential.End_Point__c);
            req.setMethod('POST');
            req.setTimeout(120000);
            req.setHeader('Content-Type', 'application/json');
            String auth = EncodingUtil.base64Encode(Blob.valueOf(
                changeCredential.User_Name__c + ':' + changeCredential.Password__c));
            req.setHeader('Authorization', 'Basic ' + auth);
            req.setBody(jsonBody);

            HttpResponse res = new Http().send(req);
            System.debug('CHANGE STATUS => ' + res.getStatusCode());
            System.debug('CHANGE BODY   => ' + res.getBody());

            if (res.getStatusCode() == 200 || res.getStatusCode() == 201) {
                Map<String, Object> r = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
                return 'HTTP ' + res.getStatusCode() + ' | ' + String.valueOf(r.get('MESSAGE'));
            }
            return 'HTTP ' + res.getStatusCode() + ' | ' + res.getBody();
        } catch (Exception e) {
            return e.getTypeName() + ': ' + e.getMessage();
        }
    }

    // ===========================
    // HELPERS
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

    // Pulls the CONSNUMBERs present in the latest snapshot payload. No
    // snapshot (legacy bookings created before snapshotting) -> empty sets,
    // meaning every entry goes as 'U' via the fallback below.
    private void parseSnapshotCons(SAP_Customer_Snapshot__c snap,
                                   Set<String> emailCons, Set<String> mobileCons) {
        if (snap == null || String.isBlank(snap.Payload__c)) {
            // Fallback for pre-snapshot bookings: assume 001-003 all exist,
            // since the insert always sent every applicant together.
            emailCons.addAll(new Set<String>{'001','002','003'});
            mobileCons.addAll(new Set<String>{'001','002','003'});
            return;
        }
        try {
            Map<String, Object> p =
                (Map<String, Object>) JSON.deserializeUntyped(snap.Payload__c);
            for (Object o : (List<Object>) (p.get('EMAIL') != null ? p.get('EMAIL') : new List<Object>())) {
                Map<String, Object> e = (Map<String, Object>) o;
                if (e.get('CONSNUMBER') != null) emailCons.add(String.valueOf(e.get('CONSNUMBER')));
            }
            for (Object o : (List<Object>) (p.get('MOBILE') != null ? p.get('MOBILE') : new List<Object>())) {
                Map<String, Object> m = (Map<String, Object>) o;
                if (m.get('CONSNUMBER') != null) mobileCons.add(String.valueOf(m.get('CONSNUMBER')));
            }
        } catch (Exception ex) {
            System.debug(LoggingLevel.ERROR, 'Snapshot parse failed: ' + ex.getMessage());
            emailCons.addAll(new Set<String>{'001','002','003'});
            mobileCons.addAll(new Set<String>{'001','002','003'});
        }
    }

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
}

/*
// Button / manual:
System.enqueueJob(new SAPCustomerChangeQueueable(new Set<Id>{ 'a0AC10000041UD6MAM' }));
*/
/*
 Id bookingId = 'a0AC1000003F58xMAC';

Map<Id, Set<String>> changed = new Map<Id, Set<String>>{
    bookingId => new Set<String>{ 'city_town__c' }
};

System.enqueueJob(new SAPCustomerChangeQueueable(changed));
 */