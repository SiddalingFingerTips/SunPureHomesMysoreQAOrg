/**
 * @description  Site Visit QR pass, generated entirely inside Salesforce (no outside QR service).
 *
 *               Flow:  code  ->  QR matrix  ->  (logo badge)  ->  PNG  ->  Salesforce File + public link  ->  revoke
 *
 *               - Code:    random 128-bit value (32 hex characters). Only its SHA-256 hash is stored on the
 *                          visit; the plain code exists only inside the QR image.
 *               - Matrix:  QR Code, ISO/IEC 18004, byte mode, versions 1-10. Error correction level M for the
 *                          plain QR, level H (30 % recovery) when the company logo is drawn in the centre.
 *               - Logo:    round badge read from the static resource named in Site Visit Setting
 *                          (QR_Logo_Resource__c). The badge's opaque disc is painted over the modules, so the
 *                          cut edge is a true circle. A guard skips the logo (plain QR, logged) whenever the badge would
 *                          touch a finder / timing / alignment pattern or hide more than error correction can
 *                          safely repair - a visit never loses its QR because of the logo.
 *               - Image:   PNG written by this class: 1-bit grey (plain) or 4-bit palette (logo). Modules are
 *                          always dark on a light background, because both scanners (Site Visit Scanner and
 *                          GRE form) read camera frames with jsQR "dontInvert".
 *               - Hosting: Salesforce File owned by the QR file owner from Site Visit Setting
 *                          (QR_File_Owner_Username__c), published into that owner's own library and not linked
 *                          to the visit, with a public link (ContentDistribution) whose image URL is stored on
 *                          the visit.
 *               - Revoke:  the file is deleted when the visit is completed / cancelled (the link stops working).
 *
 *               Sharing: "without sharing" is required because the file is created for, and later deleted
 *               from, the QR file owner's library on behalf of whichever sales user saves the visit. All SOQL
 *               and DML state SYSTEM_MODE explicitly; no user-entered data is queried.
 *
 *               Limits: a single save makes the image in the same transaction while CPU allows; bulk saves
 *               finish in this Queueable. The logo resource is read once per transaction.
 *
 *               Standards: ISO/IEC 18004:2015 (QR Code), RFC 2083 / W3C PNG (image), RFC 1950 / RFC 1951
 *               (zlib "stored" deflate blocks). Every numeric constant below is fixed by those standards
 *               unless its comment says otherwise.
 *
 * @author       Basavaraju H S
 * @group        Site Visit QR
 * @since        2026-11-27
 *
 * Change history
 * --------------------------------------------------------------------------------------------------------------
 * Date        Author           Change
 * 2026-11-27  Basavaraju H S   First version: QR pass on the visit, PNG file + public link, revoke on close.
 * 2026-11-29  Basavaraju H S   QR on create / reschedule, "Generate QR Code" button, background finish + email.
 * 2026-12-09  Basavaraju H S   File owner fix: the file is published into the owner's own library
 *                              (FirstPublishLocationId), so Sales Managers / Co-ordinators get their QR; a file
 *                              the owner cannot take is kept by the creating user and logged.
 *                              Company logo in the centre of the QR (level H, safety guard, 4-bit palette PNG).
 * 2026-12-09  Basavaraju H S   Round logo: modules are no longer cleared module by module (stepped, square-looking
 *                              edge); the round badge with its black edge ring is painted over them instead.
 * --------------------------------------------------------------------------------------------------------------
 */
public without sharing class QrCodeService implements Queueable {

    // =================================================================================================== Configuration

    /** Error correction levels used by this class (ISO/IEC 18004 Table 12 format indicators below). */
    public enum EcLevel { M, H }

    /** Total codewords per version 1-10 (ISO/IEC 18004 Table 9); index 0 unused. */
    private static final List<Integer> TOTAL_CODEWORDS = new List<Integer>{ 0, 26, 44, 70, 100, 134, 172, 196, 242, 292, 346 };
    /** Level M: error correction codewords per block, and number of blocks, per version (Table 9). */
    private static final List<Integer> EC_PER_BLOCK_M  = new List<Integer>{ 0, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26 };
    private static final List<Integer> BLOCKS_M        = new List<Integer>{ 0, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5 };
    /** Level H: error correction codewords per block, and number of blocks, per version (Table 9). */
    private static final List<Integer> EC_PER_BLOCK_H  = new List<Integer>{ 0, 17, 28, 22, 16, 22, 28, 26, 26, 24, 28 };
    private static final List<Integer> BLOCKS_H        = new List<Integer>{ 0, 1, 1, 2, 4, 4, 4, 5, 6, 8, 8 };
    /** Format information error correction level indicators (Table 12): M = 00, H = 10. */
    private static final Integer FORMAT_LEVEL_M = 0;
    private static final Integer FORMAT_LEVEL_H = 2;
    /** Alignment pattern centre coordinates per version (Annex E). */
    private static final List<List<Integer>> ALIGNMENT_CENTRES = new List<List<Integer>>{
        new List<Integer>(), new List<Integer>(), new List<Integer>{ 6, 18 }, new List<Integer>{ 6, 22 },
        new List<Integer>{ 6, 26 }, new List<Integer>{ 6, 30 }, new List<Integer>{ 6, 34 },
        new List<Integer>{ 6, 22, 38 }, new List<Integer>{ 6, 24, 42 }, new List<Integer>{ 6, 26, 46 },
        new List<Integer>{ 6, 28, 50 } };
    private static final Integer MAX_VERSION = 10;
    private static final Integer GF_POLY = 285;          // x^8 + x^4 + x^3 + x^2 + 1 (Reed-Solomon field)
    private static final Integer VERSION_POLY = 7973;    // BCH(18,6) generator for version information
    private static final Integer FORMAT_POLY = 1335;     // BCH(15,5) generator for format information
    private static final Integer FORMAT_MASK = 21522;    // 101010000010010, format information XOR mask
    private static final Integer MODE_BYTE = 4;          // 0100 = byte mode indicator
    private static final Integer PAD_A = 236;            // 11101100 pad codeword
    private static final Integer PAD_B = 17;             // 00010001 pad codeword

    /** Pixels per module: plain QR (unchanged since the first version) and logo QR (sharper badge). Design choice. */
    private static final Integer PLAIN_MODULE_PX = 6;
    private static final Integer LOGO_MODULE_PX = 10;
    /** Light border around the code, in modules (the standard minimum is 4). */
    private static final Integer QUIET_ZONE = 4;

    /** Logo guard (design choices): the badge may cover at most this share of the code width ... */
    private static final Integer MAX_BADGE_SHARE_PERCENT = 30;
    /** ... and must leave this many correctable codewords per block free for camera noise and glare. */
    private static final Integer EC_SAFETY_MARGIN_CODEWORDS = 2;
    /** Output palette for the logo image: white and black first, then up to 14 logo colours (4-bit = 16). */
    private static final Integer WHITE_INDEX = 0;
    private static final Integer BLACK_INDEX = 1;
    private static final Integer MAX_PALETTE_SIZE = 16;
    /** A badge palette entry with alpha below this is see-through (the QR shows). */
    private static final Integer OPAQUE_ALPHA = 128;

    /** PNG / zlib constants (W3C PNG, RFC 1950, RFC 1951). */
    private static final List<Integer> PNG_SIGNATURE = new List<Integer>{ 137, 80, 78, 71, 13, 10, 26, 10 };
    private static final Integer PNG_GREY = 0;           // colour type 0
    private static final Integer PNG_PALETTE = 3;        // colour type 3
    private static final Integer PNG_FILTER_NONE = 0;
    private static final Integer ZLIB_CMF = 120;         // deflate, 32K window
    private static final Integer ZLIB_FLG = 1;           // no dictionary, (CMF*256 + FLG) % 31 == 0
    private static final Integer ZLIB_DEFLATE = 8;       // CM = 8
    private static final Integer STORED_BLOCK_MAX = 65535;
    private static final Integer ADLER_MOD = 65521;
    private static final Integer ADLER_NMAX = 5552;      // bytes between modulo reductions (zlib)
    private static final Integer CRC_POLY = -306674912; // 0xEDB88320, reversed CRC-32 polynomial
    private static final Integer CRC_ALL_ONES = -1;      // 0xFFFFFFFF

    /** File / link naming (internal, used to find the file again on revoke). */
    private static final String FILE_PREFIX = 'SV QR ';
    private static final String FILE_PATH_ON_CLIENT = 'site-visit-qr.png';
    private static final String LOG_CLASS = 'QrCodeService';
    private static final String LOG_STATUS = 'WARN';
    private static final Integer LOG_MAX_LENGTH = 32000;

    /** Codes issued in this transaction (tests read them to "scan" a visit QR). */
    @TestVisible private static List<String> issuedTokens = new List<String>();

    // Per-transaction caches.
    private static List<Integer> gfExp;
    private static List<Integer> gfLog;
    private static List<Integer> crcTable;
    private static List<String> hexByte;
    private static LogoBadge cachedBadge;
    private static Boolean badgeLoaded = false;
    private static Set<String> loggedMessages = new Set<String>();

    // =================================================================================================== Queueable

    /** Visits whose QR could not be made in the save (CPU) get it in this queueable. */
    private final Set<Id> visitIds;
    /** Email the QR pass once the image exists (bulk insert: the confirmation went out without the QR). */
    private final Boolean sendAfter;

    /**
     * @description Background job that makes the QR for the given visits (no email).
     * @param visitIds visits to finish
     */
    public QrCodeService(Set<Id> visitIds) {
        this(visitIds, false);
    }

    /**
     * @description Background job that makes the QR for the given visits.
     * @param visitIds  visits to finish
     * @param sendAfter true = email the QR pass to the customer once the image exists
     */
    public QrCodeService(Set<Id> visitIds, Boolean sendAfter) {
        this.visitIds = visitIds;
        this.sendAfter = sendAfter == true;
    }

    /**
     * @description Queueable entry point.
     * @param ctx queueable context
     */
    public void execute(QueueableContext ctx) {
        regenerate(visitIds, sendAfter);
    }

    // =================================================================================================== Public API

    /** QR pass data (code, hash and image URL) for one visit. */
    public class Pass {
        public String token;
        public String hash;
        public String imageUrl;
    }

    /**
     * @description New random visit code: 128 bits as 32 lower-case hex characters.
     * @return the code (never stored; only its hash is)
     */
    public static String newToken() {
        String token = EncodingUtil.convertToHex(Crypto.generateAesKey(128));
        if (Test.isRunningTest()) {
            issuedTokens.add(token);
        }
        return token;
    }

    /**
     * @description SHA-256 hash of a scanned or issued code; surrounding whitespace from a scanner is ignored.
     * @param token the plain code
     * @return 64 hex characters, or null for a null code
     */
    public static String hash(String token) {
        return token == null ? null : EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Blob.valueOf(token.trim())));
    }

    /**
     * @description Before insert: every open visit gets a code + hash; the image and its public link are made
     *              while CPU allows (single saves always). The rest are finished by the queueable after insert.
     * @param visits Trigger.new
     */
    public static void assign(List<Site_Visit__c> visits) {
        List<Site_Visit__c> withImage = new List<Site_Visit__c>();
        List<String> tokens = new List<String>();
        Integer cpuBudget = Limits.getLimitCpuTime() / 2;
        Set<String> open = openStatuses();
        for (Site_Visit__c v : visits) {
            if (String.isNotBlank(v.QR_Token_Hash__c)) {
                continue;
            }
            if (!open.isEmpty() && !open.contains(v.Status__c)) {
                continue;   // created closed: no QR
            }
            String token = newToken();
            v.QR_Token_Hash__c = hash(token);
            v.QR_Code_Image_URL__c = null;
            if (Limits.getCpuTime() < cpuBudget) {
                withImage.add(v);
                tokens.add(token);
            }
        }
        if (withImage.isEmpty()) {
            return;
        }
        List<String> urls = publish(tokens, withImage);
        for (Integer i = 0; i < withImage.size(); i++) {
            withImage[i].QR_Code_Image_URL__c = urls[i];
        }
    }

    /**
     * @description After insert: visits still without an image (bulk) are finished asynchronously.
     * @param visits Trigger.new
     */
    public static void finishLater(List<Site_Visit__c> visits) {
        Set<Id> ids = new Set<Id>();
        for (Site_Visit__c v : visits) {
            if (String.isBlank(v.QR_Code_Image_URL__c) && String.isNotBlank(v.QR_Token_Hash__c)) {
                ids.add(v.Id);
            }
        }
        if (ids.isEmpty() || Limits.getQueueableJobs() >= Limits.getLimitQueueableJobs()) {
            return;
        }
        System.enqueueJob(new QrCodeService(ids, true));
    }

    /**
     * @description Before update: an open visit that is rescheduled (Status to Rescheduled, or a new date) and
     *              has no QR image yet gets one now, so the reschedule email carries it. A visit with a QR keeps it.
     * @param visits Trigger.new
     * @param oldMap Trigger.oldMap
     */
    public static void ensureOnReschedule(List<Site_Visit__c> visits, Map<Id, Site_Visit__c> oldMap) {
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        Set<String> open = openStatuses();
        List<Site_Visit__c> todo = new List<Site_Visit__c>();
        for (Site_Visit__c v : visits) {
            Site_Visit__c old = oldMap.get(v.Id);
            if (String.isNotBlank(v.QR_Code_Image_URL__c) || !open.contains(v.Status__c)) {
                continue;
            }
            Boolean rescheduled = (v.Status__c == s.Rescheduled_Status__c && old.Status__c != v.Status__c)
                || v.Scheduled_Date_Time__c != old.Scheduled_Date_Time__c
                || v.Re_scheduled_Date_Time__c != old.Re_scheduled_Date_Time__c;
            if (!rescheduled) {
                continue;
            }
            v.QR_Token_Hash__c = null;   // no image was ever made for it: a new code is issued
            todo.add(v);
        }
        if (!todo.isEmpty()) {
            assign(todo);
        }
    }

    /**
     * @description New code + image (record card "Generate QR Code", legacy backfill). Sends no email.
     * @param ids visits to regenerate
     */
    public static void regenerate(Set<Id> ids) {
        regenerate(ids, false);
    }

    /**
     * @description New code + image; the previous file is revoked. Visits left over when CPU runs short are
     *              chained into another queueable.
     * @param ids       visits to regenerate
     * @param sendAfter true = also email the QR pass to the customer (bulk insert finish)
     */
    public static void regenerate(Set<Id> ids, Boolean sendAfter) {
        List<Site_Visit__c> visits = [SELECT Id, QR_Token_Hash__c FROM Site_Visit__c WHERE Id IN :ids WITH SYSTEM_MODE];
        List<String> oldHashes = new List<String>();
        List<String> tokens = new List<String>();
        List<Site_Visit__c> todo = new List<Site_Visit__c>();
        Integer cpuBudget = (Limits.getLimitCpuTime() * 7) / 10;
        for (Site_Visit__c v : visits) {
            if (Limits.getCpuTime() >= cpuBudget) {
                break;
            }
            if (String.isNotBlank(v.QR_Token_Hash__c)) {
                oldHashes.add(v.QR_Token_Hash__c);
            }
            String token = newToken();
            v.QR_Token_Hash__c = hash(token);
            tokens.add(token);
            todo.add(v);
        }
        if (todo.isEmpty()) {
            return;
        }
        List<String> urls = publish(tokens, todo);
        for (Integer i = 0; i < todo.size(); i++) {
            todo[i].QR_Code_Image_URL__c = urls[i];
        }
        SiteVisitCheckInService.systemUpdate(todo);
        revokeHashes(oldHashes);
        if (sendAfter == true) {
            Set<Id> ready = new Set<Id>();
            for (Site_Visit__c v : todo) {
                if (String.isNotBlank(v.QR_Code_Image_URL__c)) {
                    ready.add(v.Id);
                }
            }
            SiteVisitNotificationService.sendQrPasses(ready);
        }
        Set<Id> left = new Set<Id>(ids);
        for (Site_Visit__c v : todo) {
            left.remove(v.Id);
        }
        if (!left.isEmpty() && !Test.isRunningTest()) {
            System.enqueueJob(new QrCodeService(left, sendAfter));
        }
    }

    /**
     * @description After update: completed / cancelled (closed) visits lose their public QR file.
     * @param visits Trigger.new
     * @param oldMap Trigger.oldMap
     */
    public static void revokeClosed(List<Site_Visit__c> visits, Map<Id, Site_Visit__c> oldMap) {
        Set<String> open = openStatuses();
        List<String> hashes = new List<String>();
        for (Site_Visit__c v : visits) {
            Site_Visit__c old = oldMap.get(v.Id);
            if (String.isBlank(v.QR_Token_Hash__c) || String.isBlank(v.QR_Code_Image_URL__c)) {
                continue;
            }
            if (!open.contains(v.Status__c) && (open.contains(old.Status__c) || v.QR_Code_Image_URL__c != old.QR_Code_Image_URL__c)) {
                hashes.add(v.QR_Token_Hash__c);
            }
        }
        revokeHashes(hashes);
    }

    /**
     * @description The visit pass image: the QR with the company logo when one is configured and fits safely,
     *              otherwise the plain QR. The encoded text is always exactly the given code.
     * @param token the visit code
     * @return PNG bytes
     */
    public static Blob passPng(String token) {
        LogoBadge badge = logoBadge();
        if (badge == null) {
            return png(token);
        }
        try {
            Matrix m = encode(token, EcLevel.H);
            String refusal = badgeRefusal(m, badge);
            if (refusal != null) {
                log('QR logo skipped: ' + refusal);
                return writePng(plainImage(m));
            }
            // no module is cleared: the round badge paints over the modules, so the edge stays a true circle
            return writePng(logoImage(m, badge));
        } catch (Exception e) {
            // the logo must never cost the visit its QR: fall back to the plain pass and record why
            log('QR logo skipped: ' + e.getMessage());
            return png(token);
        }
    }

    /**
     * @description Plain QR image (level M, 1-bit grey PNG) - the original pass format, kept byte for byte.
     * @param text text to encode
     * @return PNG bytes
     */
    public static Blob png(String text) {
        return writePng(plainImage(encode(text)));
    }

    // =================================================================================================== File and public link

    /**
     * @description PNG files + public links for the codes; returns the image URL per code (null when it failed).
     * @param tokens visit codes, same order as visits
     * @param visits visits whose QR_Token_Hash__c is already set
     * @return public image URL per visit
     */
    private static List<String> publish(List<String> tokens, List<Site_Visit__c> visits) {
        List<String> urls = new List<String>();
        for (Integer i = 0; i < tokens.size(); i++) {
            urls.add(null);
        }
        try {
            Id owner = fileOwner();
            List<ContentVersion> files = new List<ContentVersion>();
            for (Integer i = 0; i < tokens.size(); i++) {
                files.add(newQrFile(fileName(visits[i].QR_Token_Hash__c), passPng(tokens[i]), owner));
            }
            List<String> errors = new List<String>();
            insertQrFiles(files, owner, errors);
            linkQrFiles(files, urls, errors);
            log('QR file / link failed: ' + String.join(errors, '; '), errors.isEmpty());
        } catch (Exception e) {
            log('QR generation failed: ' + e.getMessage(), false);
        }
        return urls;
    }

    /**
     * @description New, unsaved QR file. With an owner, the file is published straight into that owner's own
     *              library: Salesforce requires a file in a user's private library to be owned by that user, so
     *              OwnerId and FirstPublishLocationId must name the same user. Without FirstPublishLocationId the
     *              file would land in the saving user's library and the insert would fail for everyone but the
     *              owner (the Sales Manager / Co-ordinator issue).
     * @param title file title (also used to find the file on revoke)
     * @param image PNG bytes
     * @param owner QR file owner, or null = the saving user
     * @return the ContentVersion to insert
     */
    private static ContentVersion newQrFile(String title, Blob image, Id owner) {
        ContentVersion cv = new ContentVersion(Title = title, PathOnClient = FILE_PATH_ON_CLIENT, VersionData = image);
        if (owner != null) {
            cv.OwnerId = owner;
            cv.FirstPublishLocationId = owner;
        }
        return cv;
    }

    /**
     * @description Inserts the QR files. A file the configured owner cannot take (for example the owner lost
     *              access) is saved once more, owned by the saving user, so the customer still gets the QR; the
     *              reason is logged so the setting can be corrected.
     * @param files  files to insert; a retried file replaces its entry in this list
     * @param owner  configured QR file owner (null = none)
     * @param errors collects messages for files that could not be saved at all
     */
    private static void insertQrFiles(List<ContentVersion> files, Id owner, List<String> errors) {
        Database.SaveResult[] saved = Database.insert(files, false, AccessLevel.SYSTEM_MODE);
        List<Integer> retryIndex = new List<Integer>();
        List<ContentVersion> retry = new List<ContentVersion>();
        List<String> ownerErrors = new List<String>();
        for (Integer i = 0; i < saved.size(); i++) {
            if (saved[i].isSuccess()) {
                continue;
            }
            String message = saved[i].getErrors()[0].getMessage();
            if (owner == null) {
                errors.add(message);
                continue;
            }
            ownerErrors.add(message);
            retryIndex.add(i);
            retry.add(newQrFile(files[i].Title, files[i].VersionData, null));
        }
        if (retry.isEmpty()) {
            return;
        }
        log('QR file owner could not own the file; kept by the saving user instead: ' + String.join(ownerErrors, '; '), false);
        Database.SaveResult[] second = Database.insert(retry, false, AccessLevel.SYSTEM_MODE);
        for (Integer j = 0; j < second.size(); j++) {
            if (second[j].isSuccess()) {
                files[retryIndex[j]] = retry[j];
            } else {
                errors.add(second[j].getErrors()[0].getMessage());
            }
        }
    }

    /**
     * @description Public links (ContentDistribution) for the saved files; fills the image URL per file.
     * @param files  QR files (entries without an Id were not saved and are skipped)
     * @param urls   receives the public image URL at the file's position
     * @param errors collects messages for links that could not be made
     */
    private static void linkQrFiles(List<ContentVersion> files, List<String> urls, List<String> errors) {
        List<ContentDistribution> links = new List<ContentDistribution>();
        List<Integer> linkIndex = new List<Integer>();
        for (Integer i = 0; i < files.size(); i++) {
            if (files[i].Id == null) {
                continue;
            }
            links.add(new ContentDistribution(Name = files[i].Title, ContentVersionId = files[i].Id,
                PreferencesAllowViewInBrowser = true, PreferencesAllowOriginalDownload = true,
                PreferencesLinkLatestVersion = true, PreferencesNotifyOnVisit = false,
                PreferencesPasswordRequired = false));
            linkIndex.add(i);
        }
        if (links.isEmpty()) {
            return;
        }
        Database.SaveResult[] made = Database.insert(links, false, AccessLevel.SYSTEM_MODE);
        Set<Id> ok = new Set<Id>();
        for (Integer i = 0; i < made.size(); i++) {
            if (made[i].isSuccess()) {
                ok.add(links[i].Id);
            } else {
                errors.add(made[i].getErrors()[0].getMessage());
            }
        }
        Map<Id, ContentDistribution> byId = new Map<Id, ContentDistribution>(
            [SELECT Id, ContentDownloadUrl FROM ContentDistribution WHERE Id IN :ok WITH SYSTEM_MODE]);
        for (Integer i = 0; i < links.size(); i++) {
            ContentDistribution d = byId.get(links[i].Id);
            if (d != null) {
                urls[linkIndex[i]] = d.ContentDownloadUrl;
            }
        }
    }

    /**
     * @description Deletes the QR files of the given hashes (the public links stop working).
     * @param hashes QR_Token_Hash__c values
     */
    private static void revokeHashes(List<String> hashes) {
        if (hashes.isEmpty()) {
            return;
        }
        List<String> names = new List<String>();
        for (String h : hashes) {
            names.add(fileName(h));
        }
        List<ContentDocument> docs = new List<ContentDocument>();
        for (ContentVersion cv : [SELECT ContentDocumentId FROM ContentVersion WHERE Title IN :names WITH SYSTEM_MODE]) {
            docs.add(new ContentDocument(Id = cv.ContentDocumentId));
        }
        if (docs.isEmpty()) {
            return;
        }
        List<String> errors = new List<String>();
        for (Database.DeleteResult r : Database.delete(docs, false, AccessLevel.SYSTEM_MODE)) {
            if (!r.isSuccess()) {
                errors.add(r.getErrors()[0].getMessage());
            }
        }
        log('QR revoke failed: ' + String.join(errors, '; '), errors.isEmpty());
    }

    /**
     * @description File / public link name for a pass (used to find it again on revoke).
     * @param hash QR_Token_Hash__c
     * @return file title
     */
    private static String fileName(String hash) {
        return FILE_PREFIX + hash;
    }

    /**
     * @description Active QR file owner from Site Visit Setting.
     * @return the owner's Id, or null (blank setting or inactive user) = the saving user owns the file
     */
    private static Id fileOwner() {
        String username = SiteVisitNotificationService.setting().QR_File_Owner_Username__c;
        if (String.isBlank(username)) {
            return null;
        }
        List<User> u = [SELECT Id FROM User WHERE Username = :username AND IsActive = true WITH SYSTEM_MODE LIMIT 1];
        return u.isEmpty() ? null : u[0].Id;
    }

    /**
     * @description Open visit statuses from Site Visit Setting.
     * @return statuses in which a visit holds a live QR
     */
    private static Set<String> openStatuses() {
        return new Set<String>(SiteVisitNotificationService.csv(SiteVisitNotificationService.setting().Open_Visit_Statuses__c));
    }

    // =================================================================================================== Logo badge

    /**
     * @description Parsed logo badge: an 8-bit palette PNG with tRNS, built by scripts/qr/make_qr_logo.py.
     *              pixels holds one palette index per pixel, row by row.
     */
    @TestVisible
    private class LogoBadge {
        public Integer width;
        public Integer height;
        public List<Integer> rgb = new List<Integer>();        // palette, 3 values per entry
        public List<Boolean> opaque = new List<Boolean>();     // per palette entry
        public List<Integer> pixels = new List<Integer>();
    }

    /**
     * @description The logo badge named in Site Visit Setting, read once per transaction.
     * @return the badge, or null when none is configured or it cannot be used (logged)
     */
    private static LogoBadge logoBadge() {
        if (badgeLoaded) {
            return cachedBadge;
        }
        badgeLoaded = true;
        String resourceName = SiteVisitNotificationService.setting().QR_Logo_Resource__c;
        if (String.isBlank(resourceName)) {
            return null;
        }
        List<StaticResource> found = [SELECT Body FROM StaticResource WHERE Name = :resourceName WITH SYSTEM_MODE LIMIT 1];
        if (found.isEmpty()) {
            log('QR logo skipped: static resource "' + resourceName + '" was not found.');
            return null;
        }
        try {
            cachedBadge = parseLogoBadge(found[0].Body);
        } catch (QrException e) {
            log('QR logo skipped: static resource "' + resourceName + '" ' + e.getMessage());
        } catch (Exception e) {
            log('QR logo skipped: static resource "' + resourceName + '" could not be read (' + e.getMessage() + ').');
        }
        return cachedBadge;
    }

    /**
     * @description Reads the badge PNG. Only the simple form written by make_qr_logo.py is accepted: palette,
     *              8 bits, no interlace, zlib "stored" blocks, filter 0 on every row.
     * @param body PNG bytes
     * @return the parsed badge
     * @throws QrException when the image is not in that form
     */
    @TestVisible
    private static LogoBadge parseLogoBadge(Blob body) {
        List<Integer> bytes = toBytes(body);
        for (Integer i = 0; i < PNG_SIGNATURE.size(); i++) {
            if (bytes.size() <= i || bytes[i] != PNG_SIGNATURE[i]) {
                throw new QrException('is not a PNG image.');
            }
        }
        LogoBadge badge = new LogoBadge();
        List<Integer> alpha = new List<Integer>();
        List<Integer> idat = new List<Integer>();
        Integer pos = PNG_SIGNATURE.size();
        while (pos + 8 <= bytes.size()) {
            Integer length = readU32(bytes, pos);
            // chunk names are case-sensitive (PNG), so equals() is used, not ==
            String chunkType = String.fromCharArray(new List<Integer>{ bytes[pos + 4], bytes[pos + 5], bytes[pos + 6], bytes[pos + 7] });
            Integer data = pos + 8;
            if (data + length > bytes.size()) {
                throw new QrException('is truncated.');
            }
            if (chunkType.equals('IHDR')) {
                badge.width = readU32(bytes, data);
                badge.height = readU32(bytes, data + 4);
                if (bytes[data + 8] != 8 || bytes[data + 9] != PNG_PALETTE || bytes[data + 10] != 0
                        || bytes[data + 11] != 0 || bytes[data + 12] != 0) {
                    throw new QrException('must be an 8-bit palette PNG without interlace (use scripts/qr/make_qr_logo.py).');
                }
            } else if (chunkType.equals('PLTE')) {
                for (Integer i = 0; i < length; i++) {
                    badge.rgb.add(bytes[data + i]);
                }
            } else if (chunkType.equals('tRNS')) {
                for (Integer i = 0; i < length; i++) {
                    alpha.add(bytes[data + i]);
                }
            } else if (chunkType.equals('IDAT')) {
                for (Integer i = 0; i < length; i++) {
                    idat.add(bytes[data + i]);
                }
            } else if (chunkType.equals('IEND')) {
                break;
            }
            pos = data + length + 4;   // skip CRC
        }
        if (badge.width == null || badge.rgb.isEmpty() || idat.isEmpty()) {
            throw new QrException('has no image data.');
        }
        Integer entries = badge.rgb.size() / 3;
        for (Integer i = 0; i < entries; i++) {
            badge.opaque.add(i >= alpha.size() || alpha[i] >= OPAQUE_ALPHA);
        }
        List<Integer> raw = inflateStored(idat);
        Integer rowLength = badge.width + 1;
        if (raw.size() < rowLength * badge.height) {
            throw new QrException('is truncated.');
        }
        for (Integer y = 0; y < badge.height; y++) {
            Integer start = y * rowLength;
            if (raw[start] != PNG_FILTER_NONE) {
                throw new QrException('must not use PNG row filters (use scripts/qr/make_qr_logo.py).');
            }
            for (Integer x = 1; x < rowLength; x++) {
                Integer index = raw[start + x];
                if (index >= entries) {
                    throw new QrException('uses a colour outside its palette.');
                }
                badge.pixels.add(index);
            }
        }
        return badge;
    }

    /**
     * @description Unpacks a zlib stream made only of "stored" (uncompressed) deflate blocks.
     * @param z zlib bytes
     * @return the raw bytes
     * @throws QrException for a compressed or damaged stream
     */
    private static List<Integer> inflateStored(List<Integer> z) {
        if (z.size() < 2 || (z[0] & 15) != ZLIB_DEFLATE || Math.mod(z[0] * 256 + z[1], 31) != 0) {
            throw new QrException('has an invalid zlib header.');
        }
        List<Integer> out = new List<Integer>();
        Integer pos = 2;
        Boolean finalBlock = false;
        while (!finalBlock) {
            if (pos + 5 > z.size()) {
                throw new QrException('is truncated.');
            }
            Integer header = z[pos];
            finalBlock = (header & 1) == 1;
            if (((header >>> 1) & 3) != 0) {
                throw new QrException('must be saved uncompressed (use scripts/qr/make_qr_logo.py).');
            }
            Integer len = z[pos + 1] | (z[pos + 2] << 8);
            Integer nlen = z[pos + 3] | (z[pos + 4] << 8);
            if ((len ^ STORED_BLOCK_MAX) != nlen || pos + 5 + len > z.size()) {
                throw new QrException('has a damaged data block.');
            }
            for (Integer i = 0; i < len; i++) {
                out.add(z[pos + 5 + i]);
            }
            pos += 5 + len;
        }
        return out;
    }

    /**
     * @description Why the badge cannot be drawn on this matrix, or null when it fits safely. The badge must
     *              stay small, cover no function pattern, and leave EC_SAFETY_MARGIN_CODEWORDS of every block's
     *              correction capacity unused (every codeword with a module in the guard circle counts as lost,
     *              even when the badge only partly covers that module).
     * @param m     QR matrix (level H)
     * @param badge logo badge
     * @return refusal reason, or null
     */
    @TestVisible
    private static String badgeRefusal(Matrix m, LogoBadge badge) {
        Integer diameter = Math.max(badge.width, badge.height);
        if (diameter * 100 > m.size * LOGO_MODULE_PX * MAX_BADGE_SHARE_PERCENT) {
            return 'the logo is wider than ' + MAX_BADGE_SHARE_PERCENT + '% of the QR code.';
        }
        Integer palette = 2;
        Set<String> colours = new Set<String>{ '255,255,255', '0,0,0' };
        for (Integer i = 0; i < badge.opaque.size(); i++) {
            if (badge.opaque[i] && colours.add(String.valueOf(badge.rgb[i * 3]) + ',' + badge.rgb[i * 3 + 1] + ',' + badge.rgb[i * 3 + 2])) {
                palette++;
            }
        }
        if (palette > MAX_PALETTE_SIZE) {
            return 'the logo has more than ' + (MAX_PALETTE_SIZE - 2) + ' colours.';
        }
        Integer n = m.size;
        Set<Integer> lost = new Set<Integer>();
        for (Integer y = 0; y < n; y++) {
            for (Integer x = 0; x < n; x++) {
                if (!underBadge(n, x, y, badge)) {
                    continue;
                }
                Integer idx = y * n + x;
                if (m.reserved[idx]) {
                    return 'the logo would cover a finder, timing or alignment pattern.';
                }
                if (m.moduleCodeword[idx] >= 0) {
                    lost.add(m.moduleCodeword[idx]);
                }
            }
        }
        Integer blocks = blocksFor(m.version, m.level);
        List<Integer> perBlock = new List<Integer>();
        for (Integer b = 0; b < blocks; b++) {
            perBlock.add(0);
        }
        for (Integer cw : lost) {
            Integer b = m.codewordBlock[cw];
            perBlock[b] = perBlock[b] + 1;
        }
        Integer allowed = ecPerBlockFor(m.version, m.level) / 2 - EC_SAFETY_MARGIN_CODEWORDS;
        for (Integer count : perBlock) {
            if (count > allowed) {
                return 'the logo hides ' + count + ' codewords of a block (at most ' + allowed + ' allowed).';
            }
        }
        return null;
    }

    /**
     * @description True when the module's centre lies inside the guard circle: the badge radius plus half a
     *              module, so every module the badge touches is counted as lost. Integer form of
     *              (x + 0.5 - n/2)^2 + (y + 0.5 - n/2)^2 <= (badge/2 / modulePx + 0.5)^2, scaled by 2 * modulePx.
     * @param n     matrix size in modules
     * @param x     module column
     * @param y     module row
     * @param badge logo badge
     * @return true = the module is counted as hidden by the logo
     */
    private static Boolean underBadge(Integer n, Integer x, Integer y, LogoBadge badge) {
        Integer dx = (2 * x + 1 - n) * LOGO_MODULE_PX;
        Integer dy = (2 * y + 1 - n) * LOGO_MODULE_PX;
        Integer radius = Math.min(badge.width, badge.height) + LOGO_MODULE_PX;
        return dx * dx + dy * dy <= radius * radius;
    }

    // =================================================================================================== QR encoder

    /** QR symbol: size x size modules, row by row. */
    public class Matrix {
        public Integer size;
        public Integer version;
        public EcLevel level;
        public List<Boolean> dark;
        /** Function pattern modules (finder, separator, timing, alignment, format, version). */
        public List<Boolean> reserved;
        /** Codeword index of each data module, -1 for function and remainder modules. */
        public List<Integer> moduleCodeword;
        /** Error correction block of each codeword, in placement order. */
        public List<Integer> codewordBlock;

        /**
         * @description Module colour.
         * @param x column
         * @param y row
         * @return true = dark
         */
        public Boolean get(Integer x, Integer y) {
            return dark[y * size + x];
        }
    }

    /** Raised when the text does not fit or a logo resource is unusable. */
    public class QrException extends Exception {}

    /**
     * @description Encodes text at error correction level M (the plain pass).
     * @param text text to encode
     * @return the QR matrix
     * @throws QrException when the text does not fit version 10
     */
    public static Matrix encode(String text) {
        return encode(text, EcLevel.M);
    }

    /**
     * @description Encodes text in byte mode at the given level, using the smallest version 1-10 that fits
     *              and the mask with the lowest penalty (ISO/IEC 18004 clause 7).
     * @param text  text to encode (UTF-8)
     * @param level error correction level
     * @return the QR matrix
     * @throws QrException when the text does not fit version 10
     */
    public static Matrix encode(String text, EcLevel level) {
        initTables();
        List<Integer> bytes = utf8(text);
        Integer v = 1;
        for (; v <= MAX_VERSION; v++) {
            if (4 + countBits(v) + 8 * bytes.size() <= 8 * dataCapacity(v, level)) {
                break;
            }
        }
        if (v > MAX_VERSION) {
            throw new QrException('Text too long for a QR code.');
        }

        List<Integer> bits = new List<Integer>();
        putBits(bits, MODE_BYTE, 4);
        putBits(bits, bytes.size(), countBits(v));
        for (Integer b : bytes) {
            putBits(bits, b, 8);
        }
        Integer capacity = dataCapacity(v, level) * 8;
        putBits(bits, 0, Math.min(4, capacity - bits.size()));   // terminator
        while (Math.mod(bits.size(), 8) != 0) {
            bits.add(0);
        }
        List<Integer> data = new List<Integer>();
        for (Integer i = 0; i < bits.size(); i += 8) {
            Integer b = 0;
            for (Integer j = 0; j < 8; j++) {
                b = (b << 1) | bits[i + j];
            }
            data.add(b);
        }
        Integer pad = PAD_A;
        while (data.size() < dataCapacity(v, level)) {
            data.add(pad);
            pad = pad == PAD_A ? PAD_B : PAD_A;
        }

        Matrix m = new Matrix();
        m.version = v;
        m.level = level;
        m.size = 17 + 4 * v;
        m.codewordBlock = new List<Integer>();
        List<Integer> codewords = interleave(data, v, level, m.codewordBlock);
        Integer n = m.size;
        m.dark = new List<Boolean>();
        m.reserved = new List<Boolean>();
        m.moduleCodeword = new List<Integer>();
        for (Integer i = 0; i < n * n; i++) {
            m.dark.add(false);
            m.reserved.add(false);
            m.moduleCodeword.add(-1);
        }
        drawFunctionPatterns(m);
        drawCodewords(m, codewords);
        Integer best = 0;
        Integer bestPenalty = null;
        for (Integer mask = 0; mask < 8; mask++) {
            applyMask(m, mask);
            drawFormat(m, mask);
            Integer p = penalty(m);
            if (bestPenalty == null || p < bestPenalty) {
                bestPenalty = p;
                best = mask;
            }
            applyMask(m, mask);
        }
        applyMask(m, best);
        drawFormat(m, best);
        return m;
    }

    /**
     * @description Length of the byte-mode character count indicator (clause 7.4.1).
     * @param version QR version
     * @return 8 for versions 1-9, 16 from version 10
     */
    private static Integer countBits(Integer version) {
        return version < 10 ? 8 : 16;   // byte mode character count indicator length
    }

    /**
     * @description Error correction codewords per block (Table 9).
     * @param version QR version
     * @param level   error correction level
     * @return codewords per block
     */
    private static Integer ecPerBlockFor(Integer version, EcLevel level) {
        return level == EcLevel.H ? EC_PER_BLOCK_H[version] : EC_PER_BLOCK_M[version];
    }

    /**
     * @description Number of error correction blocks (Table 9).
     * @param version QR version
     * @param level   error correction level
     * @return block count
     */
    private static Integer blocksFor(Integer version, EcLevel level) {
        return level == EcLevel.H ? BLOCKS_H[version] : BLOCKS_M[version];
    }

    /**
     * @description Data codewords available at a version and level.
     * @param version QR version
     * @param level   error correction level
     * @return data codewords
     */
    private static Integer dataCapacity(Integer version, EcLevel level) {
        return TOTAL_CODEWORDS[version] - ecPerBlockFor(version, level) * blocksFor(version, level);
    }

    /**
     * @description Appends a value as len bits, most significant first.
     * @param bits  bit buffer
     * @param value value to write
     * @param len   number of bits
     */
    private static void putBits(List<Integer> bits, Integer value, Integer len) {
        for (Integer i = len - 1; i >= 0; i--) {
            bits.add((value >>> i) & 1);
        }
    }

    /**
     * @description UTF-8 bytes of a text (null = empty).
     * @param text text
     * @return bytes 0-255
     */
    private static List<Integer> utf8(String text) {
        return toBytes(Blob.valueOf(text == null ? '' : text));
    }

    /**
     * @description Builds the GF(256) exponent / logarithm tables once per transaction.
     */
    private static void initTables() {
        if (gfExp != null) {
            return;
        }
        gfExp = new List<Integer>();
        gfLog = new List<Integer>();
        for (Integer i = 0; i < 256; i++) {
            gfLog.add(0);
        }
        Integer x = 1;
        for (Integer i = 0; i < 255; i++) {
            gfExp.add(x);
            gfLog[x] = i;
            x = x << 1;
            if ((x & 256) != 0) {
                x = x ^ GF_POLY;
            }
        }
        for (Integer i = 255; i < 512; i++) {
            gfExp.add(gfExp[i - 255]);
        }
    }

    /**
     * @description Multiplication in GF(256).
     * @param a factor
     * @param b factor
     * @return product
     */
    private static Integer gfMul(Integer a, Integer b) {
        if (a == 0 || b == 0) {
            return 0;
        }
        return gfExp[gfLog[a] + gfLog[b]];
    }

    /**
     * @description Reed-Solomon generator polynomial of the given degree.
     * @param degree number of error correction codewords
     * @return coefficients, highest first
     */
    private static List<Integer> rsGenerator(Integer degree) {
        List<Integer> g = new List<Integer>{ 1 };
        for (Integer i = 0; i < degree; i++) {
            List<Integer> ng = new List<Integer>();
            for (Integer j = 0; j <= g.size(); j++) {
                ng.add(0);
            }
            for (Integer j = 0; j < g.size(); j++) {
                ng[j] = ng[j] ^ g[j];
                ng[j + 1] = ng[j + 1] ^ gfMul(g[j], gfExp[i]);
            }
            g = ng;
        }
        return g;
    }

    /**
     * @description Reed-Solomon error correction codewords for one block.
     * @param data data codewords of the block
     * @param gen  generator polynomial
     * @return error correction codewords
     */
    private static List<Integer> rsRemainder(List<Integer> data, List<Integer> gen) {
        Integer degree = gen.size() - 1;
        List<Integer> res = new List<Integer>();
        for (Integer i = 0; i < degree; i++) {
            res.add(0);
        }
        for (Integer b : data) {
            Integer factor = b ^ res[0];
            res.remove(0);
            res.add(0);
            for (Integer i = 0; i < degree; i++) {
                res[i] = res[i] ^ gfMul(gen[i + 1], factor);
            }
        }
        return res;
    }

    /**
     * @description Splits the data into error correction blocks, adds Reed-Solomon codewords and interleaves
     *              them (ISO/IEC 18004 clause 7.6).
     * @param data       data codewords
     * @param v          version
     * @param level      error correction level
     * @param blockOfOut receives the block number of every output codeword
     * @return the final codeword sequence
     */
    private static List<Integer> interleave(List<Integer> data, Integer v, EcLevel level, List<Integer> blockOfOut) {
        Integer nb = blocksFor(v, level);
        Integer ec = ecPerBlockFor(v, level);
        Integer total = TOTAL_CODEWORDS[v];
        Integer shortLen = total / nb;
        Integer numShort = nb - Math.mod(total, nb);
        List<Integer> gen = rsGenerator(ec);
        List<List<Integer>> dataBlocks = new List<List<Integer>>();
        List<List<Integer>> ecBlocks = new List<List<Integer>>();
        Integer k = 0;
        for (Integer i = 0; i < nb; i++) {
            Integer dlen = shortLen - ec + (i < numShort ? 0 : 1);
            List<Integer> d = new List<Integer>();
            for (Integer j = 0; j < dlen; j++) {
                d.add(data[k + j]);
            }
            k += dlen;
            dataBlocks.add(d);
            ecBlocks.add(rsRemainder(d, gen));
        }
        List<Integer> out = new List<Integer>();
        Integer maxD = shortLen - ec + 1;
        for (Integer i = 0; i < maxD; i++) {
            for (Integer j = 0; j < nb; j++) {
                if (i < dataBlocks[j].size()) {
                    out.add(dataBlocks[j][i]);
                    blockOfOut.add(j);
                }
            }
        }
        for (Integer i = 0; i < ec; i++) {
            for (Integer j = 0; j < nb; j++) {
                out.add(ecBlocks[j][i]);
                blockOfOut.add(j);
            }
        }
        return out;
    }

    /**
     * @description Sets a function pattern module and marks it reserved.
     * @param m      matrix
     * @param x      column
     * @param y      row
     * @param isDark module colour
     */
    private static void setFunction(Matrix m, Integer x, Integer y, Boolean isDark) {
        m.dark[y * m.size + x] = isDark;
        m.reserved[y * m.size + x] = true;
    }

    /**
     * @description Draws timing, finder, alignment, format (placeholder) and version patterns.
     * @param m matrix
     */
    private static void drawFunctionPatterns(Matrix m) {
        Integer n = m.size;
        for (Integer i = 0; i < n; i++) {
            setFunction(m, 6, i, Math.mod(i, 2) == 0);
            setFunction(m, i, 6, Math.mod(i, 2) == 0);
        }
        drawFinder(m, 3, 3);
        drawFinder(m, n - 4, 3);
        drawFinder(m, 3, n - 4);
        List<Integer> al = ALIGNMENT_CENTRES[m.version];
        Integer na = al.size();
        for (Integer i = 0; i < na; i++) {
            for (Integer j = 0; j < na; j++) {
                if ((i == 0 && j == 0) || (i == 0 && j == na - 1) || (i == na - 1 && j == 0)) {
                    continue;   // these overlap the finder patterns
                }
                for (Integer dy = -2; dy <= 2; dy++) {
                    for (Integer dx = -2; dx <= 2; dx++) {
                        setFunction(m, al[i] + dx, al[j] + dy, Math.max(Math.abs(dx), Math.abs(dy)) != 1);
                    }
                }
            }
        }
        drawFormat(m, 0);
        if (m.version >= 7) {
            Integer rem = m.version;
            for (Integer i = 0; i < 12; i++) {
                rem = (rem << 1) ^ ((rem >>> 11) * VERSION_POLY);
            }
            Integer bitsV = (m.version << 12) | rem;
            for (Integer i = 0; i < 18; i++) {
                Boolean isDark = ((bitsV >>> i) & 1) == 1;
                Integer a = n - 11 + Math.mod(i, 3);
                Integer b = i / 3;
                setFunction(m, a, b, isDark);
                setFunction(m, b, a, isDark);
            }
        }
    }

    /**
     * @description Draws one 7x7 finder pattern with its light separator.
     * @param m matrix
     * @param x centre column
     * @param y centre row
     */
    private static void drawFinder(Matrix m, Integer x, Integer y) {
        for (Integer dy = -4; dy <= 4; dy++) {
            for (Integer dx = -4; dx <= 4; dx++) {
                Integer d = Math.max(Math.abs(dx), Math.abs(dy));
                Integer xx = x + dx;
                Integer yy = y + dy;
                if (xx >= 0 && xx < m.size && yy >= 0 && yy < m.size) {
                    setFunction(m, xx, yy, d != 2 && d != 4);
                }
            }
        }
    }

    /**
     * @description Draws the 15-bit format information (level + mask, BCH protected) in both copies.
     * @param m    matrix
     * @param mask mask pattern 0-7
     */
    private static void drawFormat(Matrix m, Integer mask) {
        Integer n = m.size;
        Integer levelBits = m.level == EcLevel.H ? FORMAT_LEVEL_H : FORMAT_LEVEL_M;
        Integer data = (levelBits << 3) | mask;
        Integer rem = data;
        for (Integer i = 0; i < 10; i++) {
            rem = (rem << 1) ^ ((rem >>> 9) * FORMAT_POLY);
        }
        Integer bitsF = ((data << 10) | rem) ^ FORMAT_MASK;
        for (Integer i = 0; i <= 5; i++) {
            setFunction(m, 8, i, bit(bitsF, i));
        }
        setFunction(m, 8, 7, bit(bitsF, 6));
        setFunction(m, 8, 8, bit(bitsF, 7));
        setFunction(m, 7, 8, bit(bitsF, 8));
        for (Integer i = 9; i < 15; i++) {
            setFunction(m, 14 - i, 8, bit(bitsF, i));
        }
        for (Integer i = 0; i < 8; i++) {
            setFunction(m, n - 1 - i, 8, bit(bitsF, i));
        }
        for (Integer i = 8; i < 15; i++) {
            setFunction(m, 8, n - 15 + i, bit(bitsF, i));
        }
        setFunction(m, 8, n - 8, true);   // the dark module
    }

    /**
     * @description Bit i of a value.
     * @param value value
     * @param i     bit position (0 = lowest)
     * @return true when the bit is 1
     */
    private static Boolean bit(Integer value, Integer i) {
        return ((value >>> i) & 1) == 1;
    }

    /**
     * @description Places the codewords in the zig-zag order of clause 7.7.3 and records which codeword each
     *              module carries (used by the logo guard).
     * @param m         matrix
     * @param codewords final codeword sequence
     */
    private static void drawCodewords(Matrix m, List<Integer> codewords) {
        Integer n = m.size;
        Integer i = 0;
        Integer total = codewords.size() * 8;
        for (Integer right = n - 1; right >= 1; right -= 2) {
            if (right == 6) {
                right = 5;   // skip the vertical timing pattern
            }
            Boolean upward = ((right + 1) & 2) == 0;
            for (Integer vert = 0; vert < n; vert++) {
                for (Integer j = 0; j < 2; j++) {
                    Integer x = right - j;
                    Integer y = upward ? n - 1 - vert : vert;
                    Integer idx = y * n + x;
                    if (!m.reserved[idx] && i < total) {
                        m.dark[idx] = ((codewords[i >>> 3] >>> (7 - (i & 7))) & 1) == 1;
                        m.moduleCodeword[idx] = i >>> 3;
                        i++;
                    }
                }
            }
        }
    }

    /**
     * @description Data mask condition (clause 7.8.2, Table 10).
     * @param mask mask pattern 0-7
     * @param x    column
     * @param y    row
     * @return true = invert this module
     */
    private static Boolean maskBit(Integer mask, Integer x, Integer y) {
        switch on mask {
            when 0 { return Math.mod(x + y, 2) == 0; }
            when 1 { return Math.mod(y, 2) == 0; }
            when 2 { return Math.mod(x, 3) == 0; }
            when 3 { return Math.mod(x + y, 3) == 0; }
            when 4 { return Math.mod(x / 3 + y / 2, 2) == 0; }
            when 5 { return Math.mod(x * y, 2) + Math.mod(x * y, 3) == 0; }
            when 6 { return Math.mod(Math.mod(x * y, 2) + Math.mod(x * y, 3), 2) == 0; }
            when else { return Math.mod(Math.mod(x + y, 2) + Math.mod(x * y, 3), 2) == 0; }
        }
    }

    /**
     * @description Inverts the data modules selected by the mask (applying it twice restores them).
     * @param m    matrix
     * @param mask mask pattern 0-7
     */
    private static void applyMask(Matrix m, Integer mask) {
        Integer n = m.size;
        for (Integer y = 0; y < n; y++) {
            for (Integer x = 0; x < n; x++) {
                Integer idx = y * n + x;
                if (!m.reserved[idx] && maskBit(mask, x, y)) {
                    m.dark[idx] = !m.dark[idx];
                }
            }
        }
    }

    /**
     * @description Module colour by row (pass 0) or by column (pass 1), for the penalty rules.
     * @param m    matrix
     * @param pass 0 = rows, 1 = columns
     * @param a    row (pass 0) or column (pass 1)
     * @param b    position along it
     * @return true = dark
     */
    private static Boolean at(Matrix m, Integer pass, Integer a, Integer b) {
        return pass == 0 ? m.dark[a * m.size + b] : m.dark[b * m.size + a];
    }

    /**
     * @description Mask penalty score (clause 7.8.3, rules N1-N4).
     * @param m matrix with a mask applied
     * @return penalty (lower is better)
     */
    private static Integer penalty(Matrix m) {
        Integer n = m.size;
        Integer p = 0;
        // N1: runs of 5+ same-colour modules in rows / columns
        for (Integer pass = 0; pass < 2; pass++) {
            for (Integer a = 0; a < n; a++) {
                Integer run = 1;
                for (Integer b = 1; b < n; b++) {
                    if (at(m, pass, a, b) == at(m, pass, a, b - 1)) {
                        run++;
                        if (run == 5) {
                            p += 3;
                        } else if (run > 5) {
                            p++;
                        }
                    } else {
                        run = 1;
                    }
                }
            }
        }
        // N2: 2x2 blocks of one colour
        for (Integer y = 0; y < n - 1; y++) {
            for (Integer x = 0; x < n - 1; x++) {
                Boolean c = m.dark[y * n + x];
                if (c == m.dark[y * n + x + 1] && c == m.dark[(y + 1) * n + x] && c == m.dark[(y + 1) * n + x + 1]) {
                    p += 3;
                }
            }
        }
        // N3: finder-like 1:1:3:1:1 patterns with 4 light modules on one side
        List<Boolean> pat = new List<Boolean>{ true, false, true, true, true, false, true };
        for (Integer pass = 0; pass < 2; pass++) {
            for (Integer a = 0; a < n; a++) {
                for (Integer b = 0; b + 6 < n; b++) {
                    Boolean match = true;
                    for (Integer k = 0; k < 7; k++) {
                        if (at(m, pass, a, b + k) != pat[k]) {
                            match = false;
                            break;
                        }
                    }
                    if (!match) {
                        continue;
                    }
                    Boolean lightBefore = true;
                    Boolean lightAfter = true;
                    for (Integer k = 1; k <= 4; k++) {
                        if (b - k >= 0 && at(m, pass, a, b - k)) {
                            lightBefore = false;
                        }
                        if (b + 6 + k < n && at(m, pass, a, b + 6 + k)) {
                            lightAfter = false;
                        }
                    }
                    if (lightBefore || lightAfter) {
                        p += 40;
                    }
                }
            }
        }
        // N4: dark / light balance
        Integer darkCount = 0;
        for (Boolean c : m.dark) {
            if (c) {
                darkCount++;
            }
        }
        Integer total = n * n;
        p += (Math.abs(darkCount * 20 - total * 10) / total) * 10;
        return p;
    }

    // =================================================================================================== PNG writer

    /** One PNG pixel row: filter byte + packed pixels, with its hex form (shared by repeated rows). */
    private class PngRow {
        public List<Integer> bytes;
        public String hex;
    }

    /** Image to write: header values, optional palette (RGB triples) and one row reference per pixel row. */
    private class PngImage {
        public Integer width;
        public Integer bitDepth;
        public Integer colourType;
        public List<Integer> palette;
        public List<PngRow> rows = new List<PngRow>();
    }

    /**
     * @description Plain image: 1-bit grey, 1 = light, PLAIN_MODULE_PX pixels per module.
     * @param m matrix
     * @return image description
     */
    private static PngImage plainImage(Matrix m) {
        Integer n = m.size;
        Integer px = (n + 2 * QUIET_ZONE) * PLAIN_MODULE_PX;
        Integer rowBytes = (px + 7) / 8;
        PngImage img = new PngImage();
        img.width = px;
        img.bitDepth = 1;
        img.colourType = PNG_GREY;
        for (Integer my = -QUIET_ZONE; my < n + QUIET_ZONE; my++) {
            List<Integer> packed = new List<Integer>();
            for (Integer bx = 0; bx < rowBytes; bx++) {
                Integer b = 0;
                for (Integer k = 0; k < 8; k++) {
                    Integer x = bx * 8 + k;
                    Integer white = 1;
                    if (x < px) {
                        Integer mx = x / PLAIN_MODULE_PX - QUIET_ZONE;
                        if (mx >= 0 && mx < n && my >= 0 && my < n && m.dark[my * n + mx]) {
                            white = 0;
                        }
                    }
                    b = (b << 1) | white;
                }
                packed.add(b);
            }
            PngRow row = pngRow(packed);
            for (Integer r = 0; r < PLAIN_MODULE_PX; r++) {
                img.rows.add(row);   // one module row = PLAIN_MODULE_PX identical pixel rows
            }
        }
        return img;
    }

    /**
     * @description Logo image: 4-bit palette (white, black, logo colours), LOGO_MODULE_PX pixels per module,
     *              badge painted in the centre. Rows outside the badge are built once per module row.
     * @param m     QR matrix (level H); the badge is painted over its modules
     * @param badge logo badge
     * @return image description
     */
    private static PngImage logoImage(Matrix m, LogoBadge badge) {
        Integer n = m.size;
        Integer size = (n + 2 * QUIET_ZONE) * LOGO_MODULE_PX;
        PngImage img = new PngImage();
        img.width = size;
        img.bitDepth = 4;
        img.colourType = PNG_PALETTE;
        img.palette = new List<Integer>{ 255, 255, 255, 0, 0, 0 };   // WHITE_INDEX, BLACK_INDEX
        List<Integer> colourOf = badgeColours(badge, img.palette);
        Integer left = (size - badge.width) / 2;
        Integer top = (size - badge.height) / 2;
        for (Integer my = -QUIET_ZONE; my < n + QUIET_ZONE; my++) {
            List<Integer> modulePixels = new List<Integer>();
            for (Integer x = 0; x < size; x++) {
                Integer mx = x / LOGO_MODULE_PX - QUIET_ZONE;
                Boolean isDark = mx >= 0 && mx < n && my >= 0 && my < n && m.dark[my * n + mx];
                modulePixels.add(isDark ? BLACK_INDEX : WHITE_INDEX);
            }
            PngRow plainRow = null;
            for (Integer r = 0; r < LOGO_MODULE_PX; r++) {
                Integer py = (my + QUIET_ZONE) * LOGO_MODULE_PX + r;
                if (py >= top && py < top + badge.height) {
                    img.rows.add(pngRow(packNibbles(paintBadgeRow(modulePixels, badge, colourOf, py - top, left))));
                } else {
                    if (plainRow == null) {
                        plainRow = pngRow(packNibbles(modulePixels));
                    }
                    img.rows.add(plainRow);
                }
            }
        }
        return img;
    }

    /**
     * @description Maps each badge palette entry to the output palette, adding new colours as needed.
     * @param badge   logo badge
     * @param palette output palette (RGB triples), extended in place
     * @return output index per badge entry, -1 for see-through entries
     */
    private static List<Integer> badgeColours(LogoBadge badge, List<Integer> palette) {
        List<Integer> colourOf = new List<Integer>();
        for (Integer i = 0; i < badge.opaque.size(); i++) {
            if (!badge.opaque[i]) {
                colourOf.add(-1);
                continue;
            }
            Integer r = badge.rgb[i * 3];
            Integer g = badge.rgb[i * 3 + 1];
            Integer b = badge.rgb[i * 3 + 2];
            Integer found = -1;
            for (Integer j = 0; j < palette.size() / 3; j++) {
                if (palette[j * 3] == r && palette[j * 3 + 1] == g && palette[j * 3 + 2] == b) {
                    found = j;
                    break;
                }
            }
            if (found < 0) {
                found = palette.size() / 3;
                palette.addAll(new List<Integer>{ r, g, b });
            }
            colourOf.add(found);
        }
        return colourOf;
    }

    /**
     * @description One pixel row crossing the badge: the module pixels with the badge's opaque pixels on top.
     * @param modulePixels palette indexes of the QR row
     * @param badge        logo badge
     * @param colourOf     output index per badge entry
     * @param badgeRow     row inside the badge
     * @param left         badge left edge in pixels
     * @return palette indexes for the row
     */
    private static List<Integer> paintBadgeRow(List<Integer> modulePixels, LogoBadge badge, List<Integer> colourOf,
                                               Integer badgeRow, Integer left) {
        List<Integer> line = modulePixels.clone();
        Integer start = badgeRow * badge.width;
        for (Integer bx = 0; bx < badge.width; bx++) {
            Integer colour = colourOf[badge.pixels[start + bx]];
            if (colour >= 0) {
                line[left + bx] = colour;
            }
        }
        return line;
    }

    /**
     * @description Packs palette indexes two per byte, high nibble first.
     * @param indexes palette index per pixel
     * @return packed bytes
     */
    private static List<Integer> packNibbles(List<Integer> indexes) {
        List<Integer> packed = new List<Integer>();
        Integer count = indexes.size();
        for (Integer i = 0; i < count; i += 2) {
            Integer low = i + 1 < count ? indexes[i + 1] : 0;
            packed.add((indexes[i] << 4) | low);
        }
        return packed;
    }

    /**
     * @description Row with the "None" filter byte in front, plus its hex form.
     * @param packed packed pixel bytes
     * @return the row
     */
    private static PngRow pngRow(List<Integer> packed) {
        PngRow row = new PngRow();
        row.bytes = new List<Integer>{ PNG_FILTER_NONE };
        row.bytes.addAll(packed);
        row.hex = toHex(row.bytes);
        return row;
    }

    /**
     * @description Writes the PNG: signature, IHDR, PLTE (palette images), IDAT (zlib stored blocks, split at
     *              row boundaries) and IEND. Built as one hex string, so no large intermediate byte lists.
     * @param img image description
     * @return PNG bytes
     */
    private static Blob writePng(PngImage img) {
        List<String> hex = new List<String>();
        hex.add(toHex(PNG_SIGNATURE));
        List<Integer> ihdr = u32(img.width);
        ihdr.addAll(u32(img.rows.size()));
        ihdr.addAll(new List<Integer>{ img.bitDepth, img.colourType, 0, 0, 0 });   // compression, filter, interlace
        appendChunk(hex, 'IHDR', ihdr);
        if (img.palette != null) {
            appendChunk(hex, 'PLTE', img.palette);
        }
        appendImageData(hex, img.rows);
        appendChunk(hex, 'IEND', new List<Integer>());
        return EncodingUtil.convertFromHex(String.join(hex, ''));
    }

    /**
     * @description One small chunk: length, type, data and CRC-32 of type + data.
     * @param hex  output
     * @param chunkType chunk type
     * @param data      chunk data
     */
    private static void appendChunk(List<String> hex, String chunkType, List<Integer> data) {
        List<Integer> typeBytes = utf8(chunkType);
        hex.add(toHex(u32(data.size())));
        hex.add(toHex(typeBytes));
        hex.add(toHex(data));
        Integer crc = crcUpdate(crcUpdate(CRC_ALL_ONES, typeBytes), data);
        hex.add(toHex(u32(crc ^ CRC_ALL_ONES)));
    }

    /**
     * @description The IDAT chunk: zlib header, stored deflate blocks of whole rows, Adler-32; the chunk CRC
     *              and the checksum are computed while the rows are written.
     * @param hex  output
     * @param rows one entry per pixel row
     */
    private static void appendImageData(List<String> hex, List<PngRow> rows) {
        Integer rowLength = rows[0].bytes.size();
        Integer rowsPerBlock = STORED_BLOCK_MAX / rowLength;
        Integer blocks = (rows.size() + rowsPerBlock - 1) / rowsPerBlock;
        Integer length = 2 + 5 * blocks + rows.size() * rowLength + 4;
        hex.add(toHex(u32(length)));
        List<Integer> head = utf8('IDAT');
        head.addAll(new List<Integer>{ ZLIB_CMF, ZLIB_FLG });
        hex.add(toHex(head));
        Integer crc = crcUpdate(CRC_ALL_ONES, head);
        Long adlerA = 1;
        Long adlerB = 0;
        Integer sinceReduce = 0;
        for (Integer firstRow = 0; firstRow < rows.size(); firstRow += rowsPerBlock) {
            Integer count = Math.min(rowsPerBlock, rows.size() - firstRow);
            Integer len = count * rowLength;
            Integer finalBlock = firstRow + count >= rows.size() ? 1 : 0;
            Integer nlen = STORED_BLOCK_MAX - len;
            List<Integer> blockHead = new List<Integer>{ finalBlock, len & 255, len >>> 8, nlen & 255, nlen >>> 8 };
            hex.add(toHex(blockHead));
            crc = crcUpdate(crc, blockHead);
            for (Integer r = firstRow; r < firstRow + count; r++) {
                PngRow row = rows[r];
                hex.add(row.hex);
                crc = crcUpdate(crc, row.bytes);
                for (Integer value : row.bytes) {
                    adlerA += value;
                    adlerB += adlerA;
                    sinceReduce++;
                    if (sinceReduce == ADLER_NMAX) {
                        adlerA = Math.mod(adlerA, ADLER_MOD);
                        adlerB = Math.mod(adlerB, ADLER_MOD);
                        sinceReduce = 0;
                    }
                }
            }
        }
        adlerA = Math.mod(adlerA, ADLER_MOD);
        adlerB = Math.mod(adlerB, ADLER_MOD);
        Integer low = adlerA.intValue();
        Integer high = adlerB.intValue();
        List<Integer> adler = new List<Integer>{ (high >>> 8) & 255, high & 255, (low >>> 8) & 255, low & 255 };
        hex.add(toHex(adler));
        crc = crcUpdate(crc, adler);
        hex.add(toHex(u32(crc ^ CRC_ALL_ONES)));
    }

    /**
     * @description CRC-32 (PNG) over more bytes; start with CRC_ALL_ONES and XOR the result with it.
     * @param crc   running value
     * @param bytes bytes to add
     * @return new running value
     */
    private static Integer crcUpdate(Integer crc, List<Integer> bytes) {
        if (crcTable == null) {
            crcTable = new List<Integer>();
            for (Integer i = 0; i < 256; i++) {
                Integer c = i;
                for (Integer k = 0; k < 8; k++) {
                    c = (c & 1) == 1 ? (CRC_POLY ^ (c >>> 1)) : (c >>> 1);
                }
                crcTable.add(c);
            }
        }
        Integer c = crc;
        for (Integer b : bytes) {
            c = crcTable[(c ^ b) & 255] ^ (c >>> 8);
        }
        return c;
    }

    /**
     * @description Four bytes, big-endian (PNG network order).
     * @param v 32-bit value
     * @return bytes
     */
    private static List<Integer> u32(Integer v) {
        return new List<Integer>{ (v >>> 24) & 255, (v >>> 16) & 255, (v >>> 8) & 255, v & 255 };
    }

    /**
     * @description Reads a big-endian 32-bit value.
     * @param bytes source
     * @param pos   first byte
     * @return value
     */
    private static Integer readU32(List<Integer> bytes, Integer pos) {
        return (bytes[pos] << 24) | (bytes[pos + 1] << 16) | (bytes[pos + 2] << 8) | bytes[pos + 3];
    }

    /**
     * @description Bytes of a Blob as integers 0-255.
     * @param body binary data
     * @return bytes
     */
    private static List<Integer> toBytes(Blob body) {
        String hex = EncodingUtil.convertToHex(body);
        List<Integer> out = new List<Integer>();
        for (Integer i = 0; i < hex.length(); i += 2) {
            out.add(hexValue(hex.charAt(i)) * 16 + hexValue(hex.charAt(i + 1)));
        }
        return out;
    }

    /**
     * @description Value of one lower-case hex character code.
     * @param ch character code ('0'-'9', 'a'-'f')
     * @return 0-15
     */
    private static Integer hexValue(Integer ch) {
        return ch <= 57 ? ch - 48 : ch - 87;   // '0'..'9' / 'a'..'f' (convertToHex is lower case)
    }

    /**
     * @description Lower-case hex form of bytes (lookup table, one string per byte).
     * @param bytes bytes 0-255
     * @return hex text
     */
    private static String toHex(List<Integer> bytes) {
        if (hexByte == null) {
            hexByte = new List<String>();
            for (Integer i = 0; i < 256; i++) {
                hexByte.add(hexDigit(i >>> 4) + hexDigit(i & 15));
            }
        }
        List<String> parts = new List<String>();
        for (Integer b : bytes) {
            parts.add(hexByte[b]);
        }
        return String.join(parts, '');
    }

    /**
     * @description One hex digit.
     * @param d 0-15
     * @return '0'-'9' or 'a'-'f'
     */
    private static String hexDigit(Integer d) {
        return String.fromCharArray(new List<Integer>{ d < 10 ? 48 + d : 87 + d });
    }

    // =================================================================================================== Logging

    /**
     * @description Writes a WARN row to Integration_Log__c. The visit code is never part of a message.
     * @param message what happened
     */
    private static void log(String message) {
        log(message, false);
    }

    /**
     * @description Writes a WARN row to Integration_Log__c unless skip is true. The same message is written
     *              once per transaction. Logging must never break the visit save, so a failed log insert is
     *              written to the debug log instead.
     * @param message what happened
     * @param skip    true = nothing to log
     */
    private static void log(String message, Boolean skip) {
        if (skip || !loggedMessages.add(message)) {
            return;   // nothing to log, or already logged in this transaction (bulk saves: one row, not one per visit)
        }
        try {
            Database.insert(new Integration_Log__c(Apex_Class__c = LOG_CLASS, Status_Code__c = LOG_STATUS,
                Error_Message__c = message.abbreviate(LOG_MAX_LENGTH)), false, AccessLevel.SYSTEM_MODE);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, LOG_CLASS + ': ' + message + ' (log insert failed: ' + e.getMessage() + ')');
        }
    }
}