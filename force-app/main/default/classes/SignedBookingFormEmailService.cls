/**
 * Emails the signed booking form PDF the moment a "Signed_BookingForm*" file is
 * attached to a Booking.
 *
 *   From : Org-Wide Email Address ORG_WIDE_EMAIL (CRM), if configured & verified
 *   To   : Finance Head
 *   CC   : Business Head, Booking Owner, + any addresses in the SignEmailUsers custom label
 *
 * The Sunpure logo is embedded inline (Content-ID) from the SunpureLogo static
 * resource, so it renders without the recipient clicking "Show content".
 *
 * Guards:
 *   - Only files whose Title starts with "Signed_BookingForm" are actioned
 *     (checked in-memory FIRST, so non-matching uploads cost no SOQL/DML/email).
 *   - Only files linked to a Booking__c are actioned.
 */
public without sharing class SignedBookingFormEmailService {

    private static final String TITLE_PREFIX      = 'Signed_BookingForm';
    private static final String ESIGN_CONFIG_NAME = 'Booking Form';
    private static final String ORG_WIDE_EMAIL    = 'crm@sunpurehomes.com';   // must be a VERIFIED Org-Wide Address
    // Logo is embedded INLINE (cid) — the only method that renders in every mail
    // client with no external fetch, no redirect, no proxy, no "Show content".
    // Cost: one small attachment. Reads the SunpureLogo static resource.
    private static final String LOGO_RESOURCE = 'SunpureLogo';
    private static final String BOOKING_PREFIX    = Booking__c.SObjectType.getDescribe().getKeyPrefix();

    public static void handleInsert(List<ContentVersion> newVersions) {

        // 1) CHEAP GATE: keep only signed booking-form uploads.
        Set<Id> docIds = new Set<Id>();
        for (ContentVersion cv : newVersions) {
            if (String.isNotBlank(cv.Title)
                && cv.Title.startsWithIgnoreCase(TITLE_PREFIX)) {
                docIds.add(cv.ContentDocumentId);
            }
        }
        if (docIds.isEmpty()) return;

        // 2) Map each ContentDocument -> Booking it is linked to
        Map<Id, Id> docToBooking = new Map<Id, Id>();
        Set<Id> bookingIds = new Set<Id>();
        for (ContentDocumentLink cdl : [
            SELECT ContentDocumentId, LinkedEntityId
            FROM ContentDocumentLink
            WHERE ContentDocumentId IN :docIds
        ]) {
            if (String.valueOf(cdl.LinkedEntityId).startsWith(BOOKING_PREFIX)) {
                docToBooking.put(cdl.ContentDocumentId, cdl.LinkedEntityId);
                bookingIds.add(cdl.LinkedEntityId);
            }
        }
        if (bookingIds.isEmpty()) return;

        // 3) Load bookings + owner (incl. owner email for CC)
        Map<Id, Booking__c> bookings = new Map<Id, Booking__c>([
            SELECT Id, Name, OwnerId, Owner.Name, Owner.Email
            FROM Booking__c
            WHERE Id IN :bookingIds
        ]);

        // 4) Load file bodies (VersionData not reliably populated in Trigger.new)
        Map<Id, ContentVersion> docToVersion = new Map<Id, ContentVersion>();
        for (ContentVersion cv : [
            SELECT Id, Title, FileExtension, VersionData, ContentDocumentId
            FROM ContentVersion
            WHERE ContentDocumentId IN :docIds AND IsLatest = true
        ]) {
            docToVersion.put(cv.ContentDocumentId, cv);
        }

        // 5) Resolve head recipients + static extra CC list + CRM From address
        Esigning_User__c cfg = getESignConfig();
        String financeTo  = emailOf(cfg.Finance_Head__r);
        String businessCc = emailOf(cfg.Business_Head__r);
        List<String> labelCc = parseLabelEmails();
        Id orgWideId = crmOrgWideEmailId();                             // null if not configured/verified
        Messaging.EmailFileAttachment logoInline = buildLogoInline();  // null if static resource missing

        // 6) Build one email per signed file
        List<Messaging.SingleEmailMessage> emails = new List<Messaging.SingleEmailMessage>();
        Set<Id> emailedBookingIds = new Set<Id>();

        for (Id docId : docToBooking.keySet()) {
            Id bookingId = docToBooking.get(docId);
            Booking__c b = bookings.get(bookingId);
            ContentVersion cv = docToVersion.get(docId);
            if (b == null || cv == null || cv.VersionData == null) continue;
            if (emailedBookingIds.contains(bookingId)) continue;

            if (String.isBlank(financeTo)) {
                System.debug(LoggingLevel.ERROR,
                    'Signed booking form for ' + b.Name +
                    ' NOT emailed — Finance Head has no email on Esigning User "'
                    + ESIGN_CONFIG_NAME + '".');
                continue;
            }

            // CC = Business Head + Booking Owner + label addresses (deduped, case-insensitive)
            Set<String> ccSeen = new Set<String>();
            List<String> cc = new List<String>();
            addCc(cc, ccSeen, businessCc);
            addCc(cc, ccSeen, ownerEmailOf(b));
            for (String e : labelCc) addCc(cc, ccSeen, e);

            Messaging.EmailFileAttachment att = new Messaging.EmailFileAttachment();
            att.setFileName(cv.Title.endsWithIgnoreCase('.pdf') ? cv.Title : cv.Title + '.pdf');
            att.setBody(cv.VersionData);
            att.setContentType('application/pdf');

            List<Messaging.EmailFileAttachment> atts =
                new List<Messaging.EmailFileAttachment>{ att };
            if (logoInline != null) atts.add(logoInline);

            Messaging.SingleEmailMessage msg = new Messaging.SingleEmailMessage();
            if (orgWideId != null) {
                msg.setOrgWideEmailAddressId(orgWideId);   // send from CRM
            }
            msg.setToAddresses(new List<String>{ financeTo });
            if (!cc.isEmpty()) msg.setCcAddresses(cc);
            msg.setSubject('Signed Booking Form – ' + b.Name);
            msg.setHtmlBody(buildHtmlBody(b, logoInline != null));
            msg.setPlainTextBody(buildPlainBody(b));
            msg.setFileAttachments(atts);
            msg.setSaveAsActivity(false);
            emails.add(msg);

            emailedBookingIds.add(bookingId);
        }

        if (!emails.isEmpty()) {
            OrgEmailSender.apply(emails);   // company sender (Org Email Setting)
            Messaging.sendEmail(emails, false);   // allOrNone=false: one bad address won't block others
        }
    }

    /* ---------------- Recipient / sender helpers ---------------- */

    private static Esigning_User__c getESignConfig() {
        List<Esigning_User__c> cfgs = [
            SELECT Id, Name,
                   Business_Head__r.Name, Business_Head__r.Email,
                   Finance_Head__r.Name,  Finance_Head__r.Email
            FROM Esigning_User__c
            WHERE Name = :ESIGN_CONFIG_NAME
            LIMIT 1
        ];
        if (cfgs.isEmpty()) {
            throw new IllegalArgumentException(
                'Esigning User record "' + ESIGN_CONFIG_NAME + '" not found — cannot email signed booking form.');
        }
        return cfgs[0];
    }

    /** Verified CRM Org-Wide Email Address Id, or null if not set up. */
    private static Id crmOrgWideEmailId() {
        List<OrgWideEmailAddress> owe = [
            SELECT Id FROM OrgWideEmailAddress WHERE Address = :ORG_WIDE_EMAIL LIMIT 1
        ];
        if (owe.isEmpty()) {
            System.debug(LoggingLevel.WARN,
                'Org-Wide Email Address "' + ORG_WIDE_EMAIL +
                '" not found/verified — email will send from the running user instead.');
            return null;
        }
        return owe[0].Id;
    }


    /** Comma-separated emails from the SignEmailUsers custom label -> clean list. */
    @TestVisible
    private static List<String> parseLabelEmails() {
        List<String> out = new List<String>();
        String raw;
        try {
            raw = System.Label.SignEmailUsers;
        } catch (Exception e) {
            return out;   // label not present -> no extra CC
        }
        if (String.isBlank(raw)) return out;

        for (String part : raw.split(',')) {
            String e = part == null ? '' : part.trim();
            if (String.isNotBlank(e) && e.contains('@')) {
                out.add(e);
            }
        }
        return out;
    }

    /** Add an address to the CC list once (case-insensitive), skipping blanks. */
    private static void addCc(List<String> cc, Set<String> seen, String email) {
        if (String.isBlank(email)) return;
        String key = email.trim().toLowerCase();
        if (seen.contains(key)) return;
        seen.add(key);
        cc.add(email.trim());
    }

    /** Booking Owner's email — only Users have one (Queue owners return blank). */
    private static String ownerEmailOf(Booking__c b) {
        if (b.OwnerId != null
            && b.OwnerId.getSobjectType() == User.SObjectType
            && b.Owner != null
            && String.isNotBlank(b.Owner.Email)) {
            return b.Owner.Email.trim();
        }
        return null;
    }

    private static String emailOf(User u) {
        return (u != null && String.isNotBlank(u.Email)) ? u.Email.trim() : null;
    }

    /* ---------------- Email content ---------------- */

    /** Sunpure logo as an INLINE attachment; referenced in HTML via src="cid:SunpureLogo". */
    private static Messaging.EmailFileAttachment buildLogoInline() {
        List<StaticResource> srs = [
            SELECT Body, ContentType FROM StaticResource
            WHERE Name = :LOGO_RESOURCE LIMIT 1
        ];
        if (srs.isEmpty()) {
            System.debug(LoggingLevel.WARN,
                'Static Resource "' + LOGO_RESOURCE + '" not found — logo omitted.');
            return null;
        }
        Messaging.EmailFileAttachment logo = new Messaging.EmailFileAttachment();
        logo.setFileName('SunpureLogo');   // cid must match this filename
        logo.setBody(srs[0].Body);
        logo.setContentType(String.isNotBlank(srs[0].ContentType) ? srs[0].ContentType : 'image/jpeg');
        logo.setInline(true);
        return logo;
    }

    private static String buildHtmlBody(Booking__c b, Boolean hasLogo) {
        String recordUrl = URL.getOrgDomainUrl().toExternalForm() + '/' + b.Id;
        return
            '<div style="font-family:Arial,Helvetica,sans-serif;font-size:14px;color:#2b2b2b;line-height:1.6;">'
          +   '<p>Dear Finance Head,</p>'
          +   '<p>To keep you informed that the booking form for <b>' + b.Name + '</b> '
          +     'has been duly executed by all the concerned parties.</p>'
          +   '<p>Kindly find the fully signed booking form attached for your records and further necessary processing.</p>'
          +   '<p>You can view the booking record here: '
          +     '<a href="' + recordUrl + '" style="color:#1a73e8;text-decoration:none;">' + b.Name + '</a></p>'
          +   '<p style="margin-top:20px;">Thanks &amp; Regards</p>'
          +   signatureHtml(hasLogo)
          + '</div>';
    }

    private static String signatureHtml(Boolean hasLogo) {
        String logoCell = !hasLogo ? ''
            : '<td style="vertical-align:middle;padding-right:16px;">'
            + '<img src="cid:SunpureLogo" alt="Sunpure Homes" width="100" height="100" '
            + 'style="display:block;width:100px;height:100px;border:0;outline:none;" /></td>';
        return
            '<table cellpadding="0" cellspacing="0" style="margin-top:16px;border-collapse:collapse;font-family:Arial,Helvetica,sans-serif;">'
          +   '<tr>'
          +     logoCell
          +     '<td style="vertical-align:top;border-left:2px solid #C9A24B;padding-left:16px;font-size:13px;color:#2b2b2b;line-height:1.5;">'
          +       '<div style="font-weight:bold;color:#C9A24B;font-size:14px;">CRM Team</div>'
          +       '<div>Email: <a href="mailto:' + ORG_WIDE_EMAIL + '" style="color:#1a73e8;text-decoration:none;">' + ORG_WIDE_EMAIL + '</a></div>'
          +       '<div>Sunpure Homes</div>'
          +       '<div>MK Infra Holding Pvt. Limited.,</div>'
          +       '<div>Sy No. 389, MB Road, Kaveri Layout,</div>'
          +       '<div>Srirangapatna, Karnataka - 571438.</div>'
          +       '<div><a href="https://www.sunpurehomes.com" style="color:#c0392b;text-decoration:none;">www.sunpurehomes.com</a></div>'
          +     '</td>'
          +   '</tr>'
          + '</table>';
    }

    private static String buildPlainBody(Booking__c b) {
        String recordUrl = URL.getOrgDomainUrl().toExternalForm() + '/' + b.Id;
        return
            'Dear Finance Head,\n\n'
          + 'To keep you informed that the booking form for ' + b.Name
          + ' has been duly executed by all the concerned parties.\n\n'
          + 'Kindly find the fully signed booking form attached for your records and further necessary processing.\n\n'
          + 'View the booking record: ' + recordUrl + '\n\n'
          + 'Thanks & Regards\n\n'
          + 'CRM Team\n'
          + 'Email: ' + ORG_WIDE_EMAIL + '\n'
          + 'Sunpure Homes\n'
          + 'MK Infra Holding Pvt. Limited.,\n'
          + 'Sy No. 389, MB Road, Kaveri Layout,\n'
          + 'Srirangapatna, Karnataka - 571438.\n'
          + 'www.sunpurehomes.com';
    }
}