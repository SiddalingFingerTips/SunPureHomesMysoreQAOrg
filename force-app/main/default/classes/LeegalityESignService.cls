public without sharing class LeegalityESignService {

    // Default API paths — used when the optional CMT path fields are blank.
    // A Leegality version bump (e.g. v3.0 -> v4.0) can be done as a CMT edit
    // (Sign_Path__c / Fetch_Path__c) with NO code deployment.
    private static final String DEFAULT_SIGN_PATH  = '/api/v3.0/sign/request';
    private static final String DEFAULT_FETCH_PATH = '/api/v3.1/document/fetchDocument';

    public class ESignException extends Exception {}

    /* ================= Environment config (Leegality_Setting__mdt) =================
     * Auto-selects by org type so identical code runs everywhere:
     *   Sandbox org -> record 'Sandbox' ; Production org -> record 'Production'
     * Also consumed by LeegalitySignedDocQueueable and LeegalityWebhookReceiver. */

    @TestVisible
    private static Leegality_Setting__mdt cachedCfg;

    public static Leegality_Setting__mdt config() {
        if (cachedCfg == null) {
            // NOTE: do NOT query the Organization object here — the site GUEST USER
            // (webhook context) cannot access it ("sObject type 'Organization' is
            // not supported"). Detect environment from the org domain instead:
            // sandbox domains contain '.sandbox.' (e.g. ...--devsandbox.sandbox.my.salesforce.com)
            Boolean isSandbox = URL.getOrgDomainUrl().toExternalForm()
                                   .toLowerCase().contains('.sandbox.');
            String devName = isSandbox ? 'Sandbox' : 'Production';
            cachedCfg = Leegality_Setting__mdt.getInstance(devName);
            if (cachedCfg == null) {
                throw new ESignException('Leegality_Setting__mdt record "' + devName +
                    '" not found. Create it with Base_URL__c, Auth_Token__c, ' +
                    'Private_Salt__c, Profile_Id__c and Esign_Config_Name__c.');
            }
            if (String.isBlank(cachedCfg.Base_URL__c) || String.isBlank(cachedCfg.Auth_Token__c)) {
                throw new ESignException('Leegality_Setting__mdt "' + devName +
                    '" is missing Base_URL__c or Auth_Token__c.');
            }
        }
        return cachedCfg;
    }

    /**
     * Returns just the origin (https://host[:port]) regardless of whether
     * Base_URL__c holds a bare base or a full endpoint URL — so either
     * 'https://sandbox.leegality.com' or
     * 'https://sandbox.leegality.com/api/v3.0/sign/request' works.
     */
    public static String baseUrl() {
        Url u = new Url(config().Base_URL__c.trim());
        String origin = u.getProtocol() + '://' + u.getHost();
        Integer port = u.getPort();
        if (port != -1 && port != 80 && port != 443) {
            origin += ':' + port;
        }
        return origin;
    }
    public static String authToken()       { return config().Auth_Token__c.trim(); }
    public static String privateSalt()     { return config().Private_Salt__c; }
    public static String profileId()       { return config().Profile_Id__c; }
    public static String esignConfigName() { return config().Esign_Config_Name__c; }

    /** Full sign-request endpoint: base + Sign_Path__c (or built-in default). */
    public static String signEndpoint() {
        return baseUrl() + normalizePath(config().Sign_Path__c, DEFAULT_SIGN_PATH);
    }

    /** Full fetch-document endpoint: base + Fetch_Path__c (or built-in default). */
    public static String fetchEndpoint() {
        return baseUrl() + normalizePath(config().Fetch_Path__c, DEFAULT_FETCH_PATH);
    }

    private static String normalizePath(String configured, String fallback) {
        String p = String.isNotBlank(configured) ? configured.trim() : fallback;
        return p.startsWith('/') ? p : '/' + p;
    }

    /* ---------------- Payload wrappers ---------------- */

    public class SignRequest {
        public String profileId;
        public FileWrap file;
        public List<Invitee> invitees;
        public String irn;
    }

    public class FileWrap {
        public String name;
        public String file;   // base64 PDF
    }

    public class Invitee {
        public String name;
        public String email;
        public String phone;
    }

    /* ---------------- Response wrappers ---------------- */

    public class SignResponse {
        public Integer status;               // 1 = success
        public ResponseData data;
        public List<String> messages;
    }

    public class ResponseData {
        public String documentId;
        public List<ResponseInvitee> invitees;
    }

    public class ResponseInvitee {
        public String name;
        public String email;
        public String phone;
        public String signUrl;
        public Boolean active;
        public String expiryDate;
    }

    /* ---------------- LWC-facing wrappers ---------------- */

    public class SignerPreview {
        @AuraEnabled public String bookingOwnerName;
        @AuraEnabled public List<String> applicants;
        @AuraEnabled public String businessHeadName;
        @AuraEnabled public String financeHeadName;
        @AuraEnabled public String bookingFormTitle;
    }

    /* ================= LWC entry points ================= */

    /** Modal preview: who will sign, and which file will be sent */
    @AuraEnabled(cacheable=true)
    public static SignerPreview getSignerPreview(Id bookingId) {
        try {
            Booking__c b = queryBooking(bookingId);
            Esigning_User__c cfg = getESignConfig();

            SignerPreview p = new SignerPreview();
            p.bookingOwnerName = getBookingOwner(b).Name;
            p.applicants = new List<String>();
            if (String.isNotBlank(b.Full_Name__c))                       p.applicants.add(b.Full_Name__c);
            if (String.isNotBlank(b.Full_Name_secondbookingform__c))     p.applicants.add(b.Full_Name_secondbookingform__c);
            if (String.isNotBlank(b.Full_Name_thirdbookingform__c))      p.applicants.add(b.Full_Name_thirdbookingform__c);

            p.businessHeadName = cfg.Business_Head__r != null ? cfg.Business_Head__r.Name : null;
            p.financeHeadName  = cfg.Finance_Head__r  != null ? cfg.Finance_Head__r.Name  : null;
            p.bookingFormTitle = getLatestBookingForm(bookingId, false).Title;
            return p;
        } catch (Exception e) {
            throw new AuraHandledException(e.getMessage());
        }
    }

    /** Send button handler */
    @AuraEnabled
    public static String sendForESign(Id bookingId, Boolean includeBusinessHead) {
        try {
            SignResponse resp = sendSignRequest(bookingId, includeBusinessHead == true);
            writeBack(bookingId, resp);
            return resp.data.documentId;
        } catch (AuraHandledException ahe) {
            throw ahe;
        } catch (Exception e) {
            throw new AuraHandledException(e.getMessage());
        }
    }

    /* ================= Core ================= */

    public static SignResponse sendSignRequest(Id bookingId, Boolean includeBusinessHead) {

        Booking__c b = queryBooking(bookingId);

        /* ----- Signing order: Owner -> (Business Head OR Finance Head) -> Applicants 1..3 ----- */
        List<Invitee> invitees = new List<Invitee>();

        /* 1) Booking Owner signs FIRST */
        User owner = getBookingOwner(b);
        invitees.add(buildInvitee(owner.Name, owner.Email, owner.MobilePhone));

        /* 2) EXACTLY ONE head signs — mutually exclusive toggle in the LWC:
              includeBusinessHead = true  -> Business Head
              includeBusinessHead = false -> Finance Head */
        Esigning_User__c cfg = getESignConfig();

        if (includeBusinessHead) {
            if (cfg.Business_Head__c == null) {
                throw new ESignException('Business Head is not set on Esigning User "'
                    + esignConfigName() + '".');
            }
            invitees.add(buildInvitee(
                cfg.Business_Head__r.Name,
                cfg.Business_Head__r.Email,
                cfg.Business_Head__r.MobilePhone));
        } else {
            if (cfg.Finance_Head__c == null) {
                throw new ESignException('Finance Head is not set on Esigning User "'
                    + esignConfigName() + '".');
            }
            invitees.add(buildInvitee(
                cfg.Finance_Head__r.Name,
                cfg.Finance_Head__r.Email,
                cfg.Finance_Head__r.MobilePhone));
        }

        /* 3..5) Applicants sign LAST (1st mandatory, 2nd/3rd if populated) */
        if (String.isBlank(b.Full_Name__c)) {
            throw new ESignException('1st Applicant Full Name is missing on ' + b.Name);
        }
        invitees.add(buildInvitee(b.Full_Name__c, b.Email_ID__c, b.Mobile_No__c));

        if (String.isNotBlank(b.Full_Name_secondbookingform__c)) {
            invitees.add(buildInvitee(
                b.Full_Name_secondbookingform__c,
                b.E_mail_ID_secondbookingform__c,
                b.Mobile_No_secondbookingform__c));
        }

        if (String.isNotBlank(b.Full_Name_thirdbookingform__c)) {
            invitees.add(buildInvitee(
                b.Full_Name_thirdbookingform__c,
                b.E_mail_ID_thirdbookingform__c,
                b.Mobile_No_thirdbookingform__c));
        }

        /* ----- Latest BookingForm attachment ----- */
        ContentVersion cv = getLatestBookingForm(bookingId, true);

        /* ----- Assemble payload ----- */
        SignRequest payload = new SignRequest();
        payload.profileId   = profileId();
        payload.irn         = String.valueOf(bookingId);
        payload.invitees    = invitees;
        payload.file        = new FileWrap();
        payload.file.name   = cv.Title.endsWithIgnoreCase('.pdf') ? cv.Title : cv.Title + '.pdf';
        payload.file.file   = EncodingUtil.base64Encode(cv.VersionData);

        /* ----- Callout ----- */
        HttpRequest req = new HttpRequest();
        req.setEndpoint(signEndpoint());
        req.setMethod('POST');
        req.setHeader('Content-Type', 'application/json');
        req.setHeader('X-Auth-Token', authToken());
        req.setTimeout(120000);

        String bodyJson = JSON.serialize(payload, true);
        req.setBody(bodyJson);

        // Debug request with base64 redacted (would flood/truncate the log otherwise)
        String fileB64 = payload.file.file;
        payload.file.file = '<base64: ' + fileB64.length() + ' chars>';
        System.debug('=== LEEGALITY REQUEST BODY === ' + JSON.serializePretty(payload, true));
        payload.file.file = fileB64;

        HttpResponse res = new Http().send(req);

        System.debug('=== LEEGALITY RESPONSE STATUS === ' + res.getStatusCode());
        System.debug('=== LEEGALITY RESPONSE BODY === ' + res.getBody());

        if (res.getStatusCode() != 200) {
            throw new ESignException('Leegality HTTP ' + res.getStatusCode() + ': ' + res.getBody());
        }

        SignResponse parsed = parseResponse(res.getBody());
        if (parsed.status != 1) {
            throw new ESignException('Leegality rejected: ' +
                (!parsed.messages.isEmpty() ? String.join(parsed.messages, '; ') : res.getBody()));
        }

        // Guard: throw ONLY if Leegality DROPPED signers we sent (dangerous).
        // MORE invitees than sent = profile-configured extra slots; log and continue.
        Integer returned = (parsed.data != null && parsed.data.invitees != null)
            ? parsed.data.invitees.size() : 0;
        if (returned < invitees.size()) {
            throw new ESignException('Leegality accepted only ' + returned + ' of '
                + invitees.size() + ' invitees — check the profile invitee limit. '
                + 'Document ' + parsed.data.documentId + ' should be voided in the dashboard.');
        }
        if (returned > invitees.size()) {
            System.debug('=== LEEGALITY: response has ' + returned + ' invitees for '
                + invitees.size() + ' sent — extra profile-configured slots present ===');
        }

        return parsed;
    }

    /* ---------------- Helpers ---------------- */

    private static Booking__c queryBooking(Id bookingId) {
        return [
            SELECT Id, Name, OwnerId,
                   Full_Name__c, Email_ID__c, Mobile_No__c,
                   Full_Name_secondbookingform__c,
                   E_mail_ID_secondbookingform__c,
                   Mobile_No_secondbookingform__c,
                   Full_Name_thirdbookingform__c,
                   E_mail_ID_thirdbookingform__c,
                   Mobile_No_thirdbookingform__c
            FROM Booking__c
            WHERE Id = :bookingId
            LIMIT 1
        ];
    }

    /** Booking Owner must be a User (not a Queue) and must have an email to receive the sign link */
    private static User getBookingOwner(Booking__c b) {
        if (b.OwnerId.getSobjectType() != User.SObjectType) {
            throw new ESignException('Booking ' + b.Name +
                ' is owned by a Queue — assign a User owner before sending for eSign.');
        }
        User u = [SELECT Name, Email, MobilePhone FROM User WHERE Id = :b.OwnerId LIMIT 1];
        if (String.isBlank(u.Email)) {
            throw new ESignException('Booking Owner ' + u.Name + ' has no email on their User record.');
        }
        return u;
    }

    private static Esigning_User__c getESignConfig() {
        String cfgName = esignConfigName();
        List<Esigning_User__c> cfgs = [
            SELECT Id, Name,
                   Business_Head__c, Business_Head__r.Name,
                   Business_Head__r.Email, Business_Head__r.MobilePhone,
                   Finance_Head__c, Finance_Head__r.Name,
                   Finance_Head__r.Email, Finance_Head__r.MobilePhone
            FROM Esigning_User__c
            WHERE Name = :cfgName
            LIMIT 1
        ];
        if (cfgs.isEmpty()) {
            throw new ESignException('Esigning User record "' + cfgName + '" not found.');
        }
        return cfgs[0];
    }

    private static Invitee buildInvitee(String fullName, String email, String phone) {
        Invitee inv = new Invitee();
        inv.name  = fullName.trim();
        inv.email = String.isNotBlank(email) ? email.trim() : null;
        inv.phone = normalizePhone(phone);
        return inv;
    }

    /** Leegality expects bare 10-digit mobile — strip +91 / spaces / dashes */
    private static String normalizePhone(String raw) {
        if (String.isBlank(raw)) return null;
        String digits = raw.replaceAll('[^0-9]', '');
        if (digits.length() > 10) digits = digits.substring(digits.length() - 10);
        return digits;
    }

    /**
     * Latest "BookingForm..." file from Notes & Attachments:
     * highest _V<n> suffix wins (V2 > V1); no suffix ranks as V0;
     * ties broken by latest CreatedDate.
     * @param withBody  true = include VersionData (heavy); false = metadata only (preview)
     */
    @TestVisible
    private static ContentVersion getLatestBookingForm(Id bookingId, Boolean withBody) {

        Set<Id> docIds = new Set<Id>();
        for (ContentDocumentLink cdl : [
            SELECT ContentDocumentId
            FROM ContentDocumentLink
            WHERE LinkedEntityId = :bookingId
        ]) {
            docIds.add(cdl.ContentDocumentId);
        }
        if (docIds.isEmpty()) {
            throw new ESignException('No files found on this Booking.');
        }

        List<ContentVersion> candidates = withBody
            ? [SELECT Id, Title, FileExtension, VersionData, CreatedDate
               FROM ContentVersion
               WHERE ContentDocumentId IN :docIds AND IsLatest = true AND Title LIKE 'BookingForm%'
               ORDER BY CreatedDate DESC]
            : [SELECT Id, Title, FileExtension, CreatedDate
               FROM ContentVersion
               WHERE ContentDocumentId IN :docIds AND IsLatest = true AND Title LIKE 'BookingForm%'
               ORDER BY CreatedDate DESC];

        if (candidates.isEmpty()) {
            throw new ESignException('No attachment starting with "BookingForm" found on this Booking.');
        }

        ContentVersion best = candidates[0];
        Integer bestVer = extractVersion(best.Title);

        for (Integer i = 1; i < candidates.size(); i++) {
            Integer ver = extractVersion(candidates[i].Title);
            if (ver > bestVer) {      // list is CreatedDate DESC, so replace only on strictly higher V
                best = candidates[i];
                bestVer = ver;
            }
        }
        return best;
    }

    /** "BookingForm_Revati_2026_07_02_V2" -> 2 ; no suffix -> 0 */
    @TestVisible
    private static Integer extractVersion(String title) {
        if (String.isBlank(title)) return 0;
        Matcher m = Pattern.compile('(?i)_V(\\d+)(\\.pdf)?$').matcher(title.trim());
        return m.find() ? Integer.valueOf(m.group(1)) : 0;
    }

    /**
     * Lenient parser — Leegality returns "messages" as a list of OBJECTS
     * ({"code":..,"message":..}), not strings.
     */
    @TestVisible
    private static SignResponse parseResponse(String body) {
        Map<String, Object> raw = (Map<String, Object>) JSON.deserializeUntyped(body);

        SignResponse resp = new SignResponse();
        resp.messages = new List<String>();

        Object st = raw.get('status');
        if (st instanceof Boolean) {
            resp.status = ((Boolean) st) ? 1 : 0;
        } else if (st != null) {
            resp.status = Integer.valueOf(String.valueOf(st));
        } else {
            resp.status = 0;
        }

        if (raw.get('messages') instanceof List<Object>) {
            for (Object o : (List<Object>) raw.get('messages')) {
                if (o instanceof Map<String, Object>) {
                    Map<String, Object> mm = (Map<String, Object>) o;
                    Object msg = mm.containsKey('message') ? mm.get('message') : mm;
                    resp.messages.add(String.valueOf(msg));
                } else if (o != null) {
                    resp.messages.add(String.valueOf(o));
                }
            }
        }

        if (raw.get('data') != null) {
            resp.data = (ResponseData) JSON.deserialize(
                JSON.serialize(raw.get('data')), ResponseData.class);
        }
        return resp;
    }

    /* ---------------- Writeback ---------------- */

    public static void writeBack(Id bookingId, SignResponse resp) {
        Booking__c b = new Booking__c(Id = bookingId);
        b.Leegality_Document_Id__c = resp.data.documentId;
        b.eSign_Status__c = 'Sent';
        update b;
    }
}