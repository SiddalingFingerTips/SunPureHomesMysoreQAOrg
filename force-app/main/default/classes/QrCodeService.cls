/**
 * QrCodeService
 * -------------
 * Site Visit QR pass, generated inside Salesforce (no outside QR service).
 *  - Code: random 128-bit value (32 hex characters); only its SHA-256 hash is stored on the visit.
 *  - Image: QR Code (ISO/IEC 18004, byte mode, error correction level M, versions 1-10) written as a
 *    1-bit PNG by this class.
 *  - Hosting: Salesforce File owned by the QR file owner from Site Visit Setting, not linked to the
 *    visit, with a public link (ContentDistribution) whose image URL is stored on the visit.
 *  - Revoke: the file is deleted when the visit is completed / cancelled (the link stops working).
 * The numeric constants below are fixed by the QR Code and PNG standards.
 */
public without sharing class QrCodeService implements Queueable {

    // ---------------------------------------------------------------- QR tables (error correction level M)
    private static final List<Integer> EC_PER_BLOCK = new List<Integer>{ 0, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26 };
    private static final List<Integer> BLOCKS       = new List<Integer>{ 0, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5 };
    private static final List<Integer> TOTAL_CW     = new List<Integer>{ 0, 26, 44, 70, 100, 134, 172, 196, 242, 292, 346 };
    private static final List<List<Integer>> ALIGN = new List<List<Integer>>{
        new List<Integer>(), new List<Integer>(), new List<Integer>{ 6, 18 }, new List<Integer>{ 6, 22 },
        new List<Integer>{ 6, 26 }, new List<Integer>{ 6, 30 }, new List<Integer>{ 6, 34 },
        new List<Integer>{ 6, 22, 38 }, new List<Integer>{ 6, 24, 42 }, new List<Integer>{ 6, 26, 46 },
        new List<Integer>{ 6, 28, 50 } };
    private static final Integer GF_POLY = 285;        // x^8 + x^4 + x^3 + x^2 + 1
    private static final Integer VERSION_POLY = 7973;  // BCH(18,6)
    private static final Integer FORMAT_POLY = 1335;   // BCH(15,5)
    private static final Integer FORMAT_MASK = 21522;
    private static final Integer MODULE_PX = 6;        // pixels per module
    private static final Integer QUIET = 4;            // modules of white border

    /** Codes issued in this transaction (tests read them to "scan" a visit QR). */
    @TestVisible private static List<String> issuedTokens = new List<String>();

    private static List<Integer> gfExp;
    private static List<Integer> gfLog;
    private static List<Long> crcTable;
    private static List<String> hexByte;

    /** Visits whose QR could not be made in the save (CPU) get it in this queueable. */
    private final Set<Id> visitIds;
    public QrCodeService(Set<Id> visitIds) { this(visitIds, false); }
    /** sendAfter: email the QR pass once the image exists (bulk insert, confirmation went out without QR). */
    public QrCodeService(Set<Id> visitIds, Boolean sendAfter) {
        this.visitIds = visitIds;
        this.sendAfter = sendAfter == true;
    }
    private Boolean sendAfter = false;

    // ================================================================ Site Visit use
    public class Pass {
        public String token;
        public String hash;
        public String imageUrl;
    }

    public static String newToken() {
        String token = EncodingUtil.convertToHex(Crypto.generateAesKey(128));
        if (Test.isRunningTest()) issuedTokens.add(token);
        return token;
    }

    public static String hash(String token) {
        return token == null ? null : EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Blob.valueOf(token.trim())));
    }

    /** File / public link name for a pass (used to find it again for revoke). */
    private static String fileName(String hash) {
        return 'SV QR ' + hash;
    }

    /**
     * Before insert: every visit gets a code + hash; the image and its public link are made while
     * CPU allows (single saves always). The rest are finished by the queueable after insert.
     */
    public static void assign(List<Site_Visit__c> visits) {
        List<Site_Visit__c> withImage = new List<Site_Visit__c>();
        List<String> tokens = new List<String>();
        Integer cpuBudget = Limits.getLimitCpuTime() / 2;
        Set<String> open = openStatuses();
        for (Site_Visit__c v : visits) {
            if (String.isNotBlank(v.QR_Token_Hash__c)) continue;
            if (!open.isEmpty() && !open.contains(v.Status__c)) continue;   // created closed: no QR
            String token = newToken();
            v.QR_Token_Hash__c = hash(token);
            v.QR_Code_Image_URL__c = null;
            if (Limits.getCpuTime() < cpuBudget) {
                withImage.add(v);
                tokens.add(token);
            }
        }
        if (withImage.isEmpty()) return;
        List<String> urls = publish(tokens, withImage);
        for (Integer i = 0; i < withImage.size(); i++) withImage[i].QR_Code_Image_URL__c = urls[i];
    }

    /** After insert: visits still without an image (bulk) are finished asynchronously. */
    public static void finishLater(List<Site_Visit__c> visits) {
        Set<Id> ids = new Set<Id>();
        for (Site_Visit__c v : visits) {
            if (String.isBlank(v.QR_Code_Image_URL__c) && String.isNotBlank(v.QR_Token_Hash__c)) ids.add(v.Id);
        }
        if (ids.isEmpty() || Limits.getQueueableJobs() >= Limits.getLimitQueueableJobs()) return;
        System.enqueueJob(new QrCodeService(ids, true));
    }

    /**
     * Before update: an open visit that is rescheduled (Status to Rescheduled, or a new date) and has no
     * QR image yet gets one now, so the reschedule email carries it. A visit with a QR keeps the same QR.
     */
    public static void ensureOnReschedule(List<Site_Visit__c> visits, Map<Id, Site_Visit__c> oldMap) {
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        Set<String> open = openStatuses();
        List<Site_Visit__c> todo = new List<Site_Visit__c>();
        for (Site_Visit__c v : visits) {
            Site_Visit__c old = oldMap.get(v.Id);
            if (String.isNotBlank(v.QR_Code_Image_URL__c) || !open.contains(v.Status__c)) continue;
            Boolean rescheduled = (v.Status__c == s.Rescheduled_Status__c && old.Status__c != v.Status__c)
                || v.Scheduled_Date_Time__c != old.Scheduled_Date_Time__c
                || v.Re_scheduled_Date_Time__c != old.Re_scheduled_Date_Time__c;
            if (!rescheduled) continue;
            v.QR_Token_Hash__c = null;   // no image was ever made for it: a new code is issued
            todo.add(v);
        }
        if (!todo.isEmpty()) assign(todo);
    }

    public void execute(QueueableContext ctx) {
        regenerate(visitIds, sendAfter);
    }

    /** New code + image (record card "Generate QR Code", legacy backfill). Sends no email. */
    public static void regenerate(Set<Id> ids) {
        regenerate(ids, false);
    }

    /** New code + image; sendAfter = also email the QR pass to the customer (bulk insert finish). */
    public static void regenerate(Set<Id> ids, Boolean sendAfter) {
        List<Site_Visit__c> visits = [SELECT Id, QR_Token_Hash__c FROM Site_Visit__c WHERE Id IN :ids WITH SYSTEM_MODE];
        List<String> oldHashes = new List<String>();
        List<String> tokens = new List<String>();
        List<Site_Visit__c> todo = new List<Site_Visit__c>();
        Integer cpuBudget = (Limits.getLimitCpuTime() * 7) / 10;
        for (Site_Visit__c v : visits) {
            if (Limits.getCpuTime() >= cpuBudget) break;
            if (String.isNotBlank(v.QR_Token_Hash__c)) oldHashes.add(v.QR_Token_Hash__c);
            String token = newToken();
            v.QR_Token_Hash__c = hash(token);
            tokens.add(token);
            todo.add(v);
        }
        if (todo.isEmpty()) return;
        List<String> urls = publish(tokens, todo);
        for (Integer i = 0; i < todo.size(); i++) todo[i].QR_Code_Image_URL__c = urls[i];
        SiteVisitCheckInService.systemUpdate(todo);
        revokeHashes(oldHashes);
        if (sendAfter == true) {
            Set<Id> ready = new Set<Id>();
            for (Site_Visit__c v : todo) if (String.isNotBlank(v.QR_Code_Image_URL__c)) ready.add(v.Id);
            SiteVisitNotificationService.sendQrPasses(ready);
        }
        Set<Id> left = new Set<Id>(ids);
        for (Site_Visit__c v : todo) left.remove(v.Id);
        if (!left.isEmpty() && !Test.isRunningTest()) System.enqueueJob(new QrCodeService(left, sendAfter));
    }

    private static Set<String> openStatuses() {
        return new Set<String>(SiteVisitNotificationService.csv(SiteVisitNotificationService.setting().Open_Visit_Statuses__c));
    }

    /** After update: completed / cancelled (closed) visits lose their public QR file. */
    public static void revokeClosed(List<Site_Visit__c> visits, Map<Id, Site_Visit__c> oldMap) {
        Set<String> open = new Set<String>(SiteVisitNotificationService.csv(SiteVisitNotificationService.setting().Open_Visit_Statuses__c));
        List<String> hashes = new List<String>();
        for (Site_Visit__c v : visits) {
            Site_Visit__c old = oldMap.get(v.Id);
            if (String.isBlank(v.QR_Token_Hash__c) || String.isBlank(v.QR_Code_Image_URL__c)) continue;
            if (!open.contains(v.Status__c) && (open.contains(old.Status__c) || v.QR_Code_Image_URL__c != old.QR_Code_Image_URL__c)) {
                hashes.add(v.QR_Token_Hash__c);
            }
        }
        revokeHashes(hashes);
    }

    private static void revokeHashes(List<String> hashes) {
        if (hashes.isEmpty()) return;
        List<String> names = new List<String>();
        for (String h : hashes) names.add(fileName(h));
        List<ContentDocument> docs = new List<ContentDocument>();
        for (ContentVersion cv : [SELECT ContentDocumentId FROM ContentVersion WHERE Title IN :names WITH SYSTEM_MODE]) {
            docs.add(new ContentDocument(Id = cv.ContentDocumentId));
        }
        if (docs.isEmpty()) return;
        List<String> errors = new List<String>();
        for (Database.DeleteResult r : Database.delete(docs, false, AccessLevel.SYSTEM_MODE)) {
            if (!r.isSuccess()) errors.add(r.getErrors()[0].getMessage());
        }
        log('QR revoke failed: ' + String.join(errors, '; '), errors.isEmpty());
    }

    /** PNG files + public links for the tokens; returns the image URL per token (null when it failed). */
    private static List<String> publish(List<String> tokens, List<Site_Visit__c> visits) {
        List<String> urls = new List<String>();
        for (Integer i = 0; i < tokens.size(); i++) urls.add(null);
        try {
            Id owner = fileOwner();
            List<ContentVersion> files = new List<ContentVersion>();
            for (Integer i = 0; i < tokens.size(); i++) {
                ContentVersion cv = new ContentVersion(Title = fileName(visits[i].QR_Token_Hash__c),
                    PathOnClient = 'site-visit-qr.png', VersionData = png(tokens[i]));
                if (owner != null) cv.OwnerId = owner;
                files.add(cv);
            }
            Database.SaveResult[] saved = Database.insert(files, false, AccessLevel.SYSTEM_MODE);
            List<ContentDistribution> links = new List<ContentDistribution>();
            List<Integer> linkIndex = new List<Integer>();
            List<String> errors = new List<String>();
            for (Integer i = 0; i < saved.size(); i++) {
                if (!saved[i].isSuccess()) { errors.add(saved[i].getErrors()[0].getMessage()); continue; }
                links.add(new ContentDistribution(Name = files[i].Title, ContentVersionId = files[i].Id,
                    PreferencesAllowViewInBrowser = true, PreferencesAllowOriginalDownload = true,
                    PreferencesLinkLatestVersion = true, PreferencesNotifyOnVisit = false,
                    PreferencesPasswordRequired = false));
                linkIndex.add(i);
            }
            if (!links.isEmpty()) {
                Database.SaveResult[] made = Database.insert(links, false, AccessLevel.SYSTEM_MODE);
                Set<Id> ok = new Set<Id>();
                for (Integer i = 0; i < made.size(); i++) {
                    if (made[i].isSuccess()) ok.add(links[i].Id);
                    else errors.add(made[i].getErrors()[0].getMessage());
                }
                Map<Id, ContentDistribution> byId = new Map<Id, ContentDistribution>(
                    [SELECT Id, ContentDownloadUrl FROM ContentDistribution WHERE Id IN :ok WITH SYSTEM_MODE]);
                for (Integer i = 0; i < links.size(); i++) {
                    ContentDistribution d = byId.get(links[i].Id);
                    if (d != null) urls[linkIndex[i]] = d.ContentDownloadUrl;
                }
            }
            log('QR file / link failed: ' + String.join(errors, '; '), errors.isEmpty());
        } catch (Exception e) {
            log('QR generation failed: ' + e.getMessage(), false);
        }
        return urls;
    }

    private static Id fileOwner() {
        String username = SiteVisitNotificationService.setting().QR_File_Owner_Username__c;
        if (String.isBlank(username)) return null;
        List<User> u = [SELECT Id FROM User WHERE Username = :username AND IsActive = true LIMIT 1];
        return u.isEmpty() ? null : u[0].Id;
    }

    private static void log(String message, Boolean skip) {
        if (skip) return;
        try {
            Database.insert(new Integration_Log__c(Apex_Class__c = 'QrCodeService', Status_Code__c = 'WARN',
                Error_Message__c = message.abbreviate(32000)), false, AccessLevel.SYSTEM_MODE);
        } catch (Exception ignore) {
            System.debug(LoggingLevel.ERROR, message);
        }
    }

    // ================================================================ QR Code encoder
    public class Matrix {
        public Integer size;
        public Integer version;
        public List<Boolean> dark;
        public Boolean get(Integer x, Integer y) { return dark[y * size + x]; }
    }

    public static Matrix encode(String text) {
        initTables();
        List<Integer> bytes = utf8(text);
        Integer v = 1;
        for (; v <= 10; v++) {
            Integer countBits = v < 10 ? 8 : 16;
            if (4 + countBits + 8 * bytes.size() <= 8 * dataCapacity(v)) break;
        }
        if (v > 10) throw new QrException('Text too long for a QR code.');

        List<Integer> bits = new List<Integer>();
        putBits(bits, 4, 4);                               // byte mode
        putBits(bits, bytes.size(), v < 10 ? 8 : 16);
        for (Integer b : bytes) putBits(bits, b, 8);
        Integer capacity = dataCapacity(v) * 8;
        putBits(bits, 0, Math.min(4, capacity - bits.size()));
        while (Math.mod(bits.size(), 8) != 0) bits.add(0);
        List<Integer> data = new List<Integer>();
        for (Integer i = 0; i < bits.size(); i += 8) {
            Integer b = 0;
            for (Integer j = 0; j < 8; j++) b = (b << 1) | bits[i + j];
            data.add(b);
        }
        Integer pad = 236;
        while (data.size() < dataCapacity(v)) { data.add(pad); pad = pad == 236 ? 17 : 236; }

        List<Integer> codewords = interleave(data, v);
        Matrix m = new Matrix();
        m.version = v;
        m.size = 17 + 4 * v;
        Integer n = m.size;
        m.dark = new List<Boolean>();
        List<Boolean> fn = new List<Boolean>();
        for (Integer i = 0; i < n * n; i++) { m.dark.add(false); fn.add(false); }
        drawFunctionPatterns(m, fn);
        drawCodewords(m, fn, codewords);
        Integer best = 0;
        Integer bestPenalty = null;
        for (Integer mask = 0; mask < 8; mask++) {
            applyMask(m, fn, mask);
            drawFormat(m, fn, mask);
            Integer p = penalty(m);
            if (bestPenalty == null || p < bestPenalty) { bestPenalty = p; best = mask; }
            applyMask(m, fn, mask);
        }
        applyMask(m, fn, best);
        drawFormat(m, fn, best);
        return m;
    }

    public class QrException extends Exception {}

    private static Integer dataCapacity(Integer v) {
        return TOTAL_CW[v] - EC_PER_BLOCK[v] * BLOCKS[v];
    }

    private static void putBits(List<Integer> bits, Integer value, Integer len) {
        for (Integer i = len - 1; i >= 0; i--) bits.add((value >>> i) & 1);
    }

    private static List<Integer> utf8(String text) {
        String hex = EncodingUtil.convertToHex(Blob.valueOf(text == null ? '' : text));
        List<Integer> out = new List<Integer>();
        for (Integer i = 0; i < hex.length(); i += 2) out.add(hexValue(hex.charAt(i)) * 16 + hexValue(hex.charAt(i + 1)));
        return out;
    }

    private static Integer hexValue(Integer ch) {
        return ch <= 57 ? ch - 48 : ch - 87;   // '0'..'9' / 'a'..'f' (convertToHex is lower case)
    }

    private static void initTables() {
        if (gfExp != null) return;
        gfExp = new List<Integer>();
        gfLog = new List<Integer>();
        for (Integer i = 0; i < 256; i++) gfLog.add(0);
        Integer x = 1;
        for (Integer i = 0; i < 255; i++) {
            gfExp.add(x);
            gfLog[x] = i;
            x = x << 1;
            if ((x & 256) != 0) x = x ^ GF_POLY;
        }
        for (Integer i = 255; i < 512; i++) gfExp.add(gfExp[i - 255]);
    }

    private static Integer gfMul(Integer a, Integer b) {
        if (a == 0 || b == 0) return 0;
        return gfExp[gfLog[a] + gfLog[b]];
    }

    private static List<Integer> rsGenerator(Integer degree) {
        List<Integer> g = new List<Integer>{ 1 };
        for (Integer i = 0; i < degree; i++) {
            List<Integer> ng = new List<Integer>();
            for (Integer j = 0; j <= g.size(); j++) ng.add(0);
            for (Integer j = 0; j < g.size(); j++) {
                ng[j] = ng[j] ^ g[j];
                ng[j + 1] = ng[j + 1] ^ gfMul(g[j], gfExp[i]);
            }
            g = ng;
        }
        return g;
    }

    private static List<Integer> rsRemainder(List<Integer> data, List<Integer> gen) {
        Integer degree = gen.size() - 1;
        List<Integer> res = new List<Integer>();
        for (Integer i = 0; i < degree; i++) res.add(0);
        for (Integer b : data) {
            Integer factor = b ^ res[0];
            res.remove(0);
            res.add(0);
            for (Integer i = 0; i < degree; i++) res[i] = res[i] ^ gfMul(gen[i + 1], factor);
        }
        return res;
    }

    private static List<Integer> interleave(List<Integer> data, Integer v) {
        Integer nb = BLOCKS[v];
        Integer ec = EC_PER_BLOCK[v];
        Integer total = TOTAL_CW[v];
        Integer shortLen = total / nb;
        Integer numShort = nb - Math.mod(total, nb);
        List<Integer> gen = rsGenerator(ec);
        List<List<Integer>> dataBlocks = new List<List<Integer>>();
        List<List<Integer>> ecBlocks = new List<List<Integer>>();
        Integer k = 0;
        for (Integer i = 0; i < nb; i++) {
            Integer dlen = shortLen - ec + (i < numShort ? 0 : 1);
            List<Integer> d = new List<Integer>();
            for (Integer j = 0; j < dlen; j++) d.add(data[k + j]);
            k += dlen;
            dataBlocks.add(d);
            ecBlocks.add(rsRemainder(d, gen));
        }
        List<Integer> out = new List<Integer>();
        Integer maxD = shortLen - ec + 1;
        for (Integer i = 0; i < maxD; i++) {
            for (Integer j = 0; j < nb; j++) if (i < dataBlocks[j].size()) out.add(dataBlocks[j][i]);
        }
        for (Integer i = 0; i < ec; i++) {
            for (Integer j = 0; j < nb; j++) out.add(ecBlocks[j][i]);
        }
        return out;
    }

    private static void setFn(Matrix m, List<Boolean> fn, Integer x, Integer y, Boolean isDark) {
        m.dark[y * m.size + x] = isDark;
        fn[y * m.size + x] = true;
    }

    private static void drawFunctionPatterns(Matrix m, List<Boolean> fn) {
        Integer n = m.size;
        for (Integer i = 0; i < n; i++) {
            setFn(m, fn, 6, i, Math.mod(i, 2) == 0);
            setFn(m, fn, i, 6, Math.mod(i, 2) == 0);
        }
        drawFinder(m, fn, 3, 3);
        drawFinder(m, fn, n - 4, 3);
        drawFinder(m, fn, 3, n - 4);
        List<Integer> al = ALIGN[m.version];
        Integer na = al.size();
        for (Integer i = 0; i < na; i++) {
            for (Integer j = 0; j < na; j++) {
                if ((i == 0 && j == 0) || (i == 0 && j == na - 1) || (i == na - 1 && j == 0)) continue;
                for (Integer dy = -2; dy <= 2; dy++) {
                    for (Integer dx = -2; dx <= 2; dx++) {
                        setFn(m, fn, al[i] + dx, al[j] + dy, Math.max(Math.abs(dx), Math.abs(dy)) != 1);
                    }
                }
            }
        }
        drawFormat(m, fn, 0);
        if (m.version >= 7) {
            Integer rem = m.version;
            for (Integer i = 0; i < 12; i++) rem = (rem << 1) ^ ((rem >>> 11) * VERSION_POLY);
            Integer bitsV = (m.version << 12) | rem;
            for (Integer i = 0; i < 18; i++) {
                Boolean bit = ((bitsV >>> i) & 1) == 1;
                Integer a = n - 11 + Math.mod(i, 3);
                Integer b = i / 3;
                setFn(m, fn, a, b, bit);
                setFn(m, fn, b, a, bit);
            }
        }
    }

    private static void drawFinder(Matrix m, List<Boolean> fn, Integer x, Integer y) {
        for (Integer dy = -4; dy <= 4; dy++) {
            for (Integer dx = -4; dx <= 4; dx++) {
                Integer d = Math.max(Math.abs(dx), Math.abs(dy));
                Integer xx = x + dx;
                Integer yy = y + dy;
                if (xx >= 0 && xx < m.size && yy >= 0 && yy < m.size) setFn(m, fn, xx, yy, d != 2 && d != 4);
            }
        }
    }

    private static void drawFormat(Matrix m, List<Boolean> fn, Integer mask) {
        Integer n = m.size;
        Integer data = mask;                               // error correction level M = 00
        Integer rem = data;
        for (Integer i = 0; i < 10; i++) rem = (rem << 1) ^ ((rem >>> 9) * FORMAT_POLY);
        Integer bitsF = ((data << 10) | rem) ^ FORMAT_MASK;
        for (Integer i = 0; i <= 5; i++) setFn(m, fn, 8, i, bit(bitsF, i));
        setFn(m, fn, 8, 7, bit(bitsF, 6));
        setFn(m, fn, 8, 8, bit(bitsF, 7));
        setFn(m, fn, 7, 8, bit(bitsF, 8));
        for (Integer i = 9; i < 15; i++) setFn(m, fn, 14 - i, 8, bit(bitsF, i));
        for (Integer i = 0; i < 8; i++) setFn(m, fn, n - 1 - i, 8, bit(bitsF, i));
        for (Integer i = 8; i < 15; i++) setFn(m, fn, 8, n - 15 + i, bit(bitsF, i));
        setFn(m, fn, 8, n - 8, true);
    }

    private static Boolean bit(Integer value, Integer i) {
        return ((value >>> i) & 1) == 1;
    }

    private static void drawCodewords(Matrix m, List<Boolean> fn, List<Integer> codewords) {
        Integer n = m.size;
        Integer i = 0;
        Integer total = codewords.size() * 8;
        for (Integer right = n - 1; right >= 1; right -= 2) {
            if (right == 6) right = 5;
            Boolean upward = ((right + 1) & 2) == 0;
            for (Integer vert = 0; vert < n; vert++) {
                for (Integer j = 0; j < 2; j++) {
                    Integer x = right - j;
                    Integer y = upward ? n - 1 - vert : vert;
                    if (!fn[y * n + x] && i < total) {
                        m.dark[y * n + x] = ((codewords[i >>> 3] >>> (7 - (i & 7))) & 1) == 1;
                        i++;
                    }
                }
            }
        }
    }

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

    private static void applyMask(Matrix m, List<Boolean> fn, Integer mask) {
        Integer n = m.size;
        for (Integer y = 0; y < n; y++) {
            for (Integer x = 0; x < n; x++) {
                Integer idx = y * n + x;
                if (!fn[idx] && maskBit(mask, x, y)) m.dark[idx] = !m.dark[idx];
            }
        }
    }

    private static Boolean at(Matrix m, Integer pass, Integer a, Integer b) {
        return pass == 0 ? m.dark[a * m.size + b] : m.dark[b * m.size + a];
    }

    private static Integer penalty(Matrix m) {
        Integer n = m.size;
        Integer p = 0;
        // 1: runs of 5+ same-colour modules in rows / columns
        for (Integer pass = 0; pass < 2; pass++) {
            for (Integer a = 0; a < n; a++) {
                Integer run = 1;
                for (Integer b = 1; b < n; b++) {
                    if (at(m, pass, a, b) == at(m, pass, a, b - 1)) {
                        run++;
                        if (run == 5) p += 3;
                        else if (run > 5) p++;
                    } else {
                        run = 1;
                    }
                }
            }
        }
        // 2: 2x2 blocks of one colour
        for (Integer y = 0; y < n - 1; y++) {
            for (Integer x = 0; x < n - 1; x++) {
                Boolean c = m.dark[y * n + x];
                if (c == m.dark[y * n + x + 1] && c == m.dark[(y + 1) * n + x] && c == m.dark[(y + 1) * n + x + 1]) p += 3;
            }
        }
        // 3: finder-like 1:1:3:1:1 patterns with 4 light modules on one side
        List<Boolean> pat = new List<Boolean>{ true, false, true, true, true, false, true };
        for (Integer pass = 0; pass < 2; pass++) {
            for (Integer a = 0; a < n; a++) {
                for (Integer b = 0; b + 6 < n; b++) {
                    Boolean match = true;
                    for (Integer k = 0; k < 7; k++) {
                        if (at(m, pass, a, b + k) != pat[k]) { match = false; break; }
                    }
                    if (!match) continue;
                    Boolean lightBefore = true;
                    Boolean lightAfter = true;
                    for (Integer k = 1; k <= 4; k++) {
                        if (b - k >= 0 && at(m, pass, a, b - k)) lightBefore = false;
                        if (b + 6 + k < n && at(m, pass, a, b + 6 + k)) lightAfter = false;
                    }
                    if (lightBefore || lightAfter) p += 40;
                }
            }
        }
        // 4: dark / light balance
        Integer darkCount = 0;
        for (Boolean c : m.dark) if (c) darkCount++;
        Integer total = n * n;
        p += (Math.abs(darkCount * 20 - total * 10) / total) * 10;
        return p;
    }

    // ================================================================ PNG writer (1-bit grayscale, stored deflate)
    public static Blob png(String text) {
        Matrix m = encode(text);
        Integer n = m.size;
        Integer px = (n + 2 * QUIET) * MODULE_PX;
        Integer rowBytes = (px + 7) / 8;
        List<Integer> raw = new List<Integer>();
        for (Integer my = -QUIET; my < n + QUIET; my++) {
            // one module row -> MODULE_PX identical pixel rows
            List<Integer> row = new List<Integer>{ 0 };   // filter type None
            for (Integer bx = 0; bx < rowBytes; bx++) {
                Integer b = 0;
                for (Integer k = 0; k < 8; k++) {
                    Integer x = bx * 8 + k;
                    Integer white = 1;
                    if (x < px) {
                        Integer mx = x / MODULE_PX - QUIET;
                        if (mx >= 0 && mx < n && my >= 0 && my < n && m.dark[my * n + mx]) white = 0;
                    }
                    b = (b << 1) | white;
                }
                row.add(b);
            }
            for (Integer r = 0; r < MODULE_PX; r++) raw.addAll(row);
        }
        Long a = 1;
        Long s2 = 0;
        for (Integer x : raw) { a = Math.mod(a + x, 65521); s2 = Math.mod(s2 + a, 65521); }
        List<Integer> z = new List<Integer>{ 120, 1 };     // zlib header, no compression
        Integer pos = 0;
        while (pos < raw.size()) {
            Integer len = Math.min(65535, raw.size() - pos);
            Integer last = pos + len >= raw.size() ? 1 : 0;
            Integer nlen = 65535 - len;
            z.add(last); z.add(len & 255); z.add(len >>> 8); z.add(nlen & 255); z.add(nlen >>> 8);
            for (Integer i = 0; i < len; i++) z.add(raw[pos + i]);
            pos += len;
        }
        z.addAll(u32((s2 << 16) | a));
        List<Integer> ihdr = u32(px);
        ihdr.addAll(u32(px));
        ihdr.addAll(new List<Integer>{ 1, 0, 0, 0, 0 });   // bit depth 1, grayscale
        List<Integer> out = new List<Integer>{ 137, 80, 78, 71, 13, 10, 26, 10 };
        out.addAll(chunk('IHDR', ihdr));
        out.addAll(chunk('IDAT', z));
        out.addAll(chunk('IEND', new List<Integer>()));
        return toBlob(out);
    }

    private static List<Integer> u32(Long v) {
        return new List<Integer>{ ((v >>> 24) & 255).intValue(), ((v >>> 16) & 255).intValue(),
                                  ((v >>> 8) & 255).intValue(), (v & 255).intValue() };
    }

    private static List<Integer> chunk(String type, List<Integer> data) {
        List<Integer> typed = utf8(type);
        typed.addAll(data);
        List<Integer> out = u32(data.size());
        out.addAll(typed);
        out.addAll(u32(crc32(typed)));
        return out;
    }

    private static Long crc32(List<Integer> bytes) {
        if (crcTable == null) {
            crcTable = new List<Long>();
            Long poly = 3988292384L;                         // reversed CRC-32 polynomial
            for (Integer i = 0; i < 256; i++) {
                Long c = i;
                for (Integer k = 0; k < 8; k++) c = (c & 1) == 1 ? (poly ^ (c >>> 1)) : (c >>> 1);
                crcTable.add(c);
            }
        }
        Long all = 4294967295L;
        Long c = all;
        for (Integer b : bytes) c = crcTable[((c ^ b) & 255).intValue()] ^ (c >>> 8);
        return c ^ all;
    }

    private static Blob toBlob(List<Integer> bytes) {
        if (hexByte == null) {
            hexByte = new List<String>();
            for (Integer i = 0; i < 256; i++) hexByte.add(hexDigit(i >>> 4) + hexDigit(i & 15));
        }
        List<String> parts = new List<String>();
        for (Integer b : bytes) parts.add(hexByte[b]);
        return EncodingUtil.convertFromHex(String.join(parts, ''));
    }

    private static String hexDigit(Integer d) {
        return String.fromCharArray(new List<Integer>{ d < 10 ? 48 + d : 87 + d });
    }
}