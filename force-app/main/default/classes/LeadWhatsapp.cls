@RestResource(urlMapping='/leadwhatsapp/*')
global without sharing class LeadWhatsapp {

    // ==================== Site Visit DTO ====================
    global class SiteVisitInfo {
        public String   id;
        public String   projectId;
        public String   projectName;
        public Datetime scheduledDateTime;
        public String   status;
        public String   name;
        public Datetime createdDate;
        public Datetime lastModifiedDate;
    }

    // ==================== Response DTO ====================
    global class LookupResponse {
        public String  status;              // Existing | Fresh | Error
        public String  matchedOn;           // Site Visit | Lead
        public String  recordId;
        public String  recordName;
        public String  matchedPhoneField;   // Phone | MobilePhone | Both

        // Timestamps of whichever record matched (Site Visit or Lead)
        public Datetime recordCreatedDate;
        public Datetime recordLastModifiedDate;

        public String  ownerId;
        public String  ownerName;
        public String  ownerPhone;
        public String  ownerEmail;

        // Lead context, populated whenever a Lead is in the chain
        public String   leadId;
        public String   leadName;
        public String   leadStatus;
        public Datetime leadCreatedDate;
        public Datetime leadLastModifiedDate;

        // Site Visit context
        public String   siteVisitId;
        public String   siteVisitName;
        public Datetime siteVisitCreatedDate;
        public Datetime siteVisitLastModifiedDate;

        // All Site Visits under the matched Lead(s), newest first.
        // Left null unless visits exist, so Fresh and Lead-only responses
        // keep their original shape.
        public List<SiteVisitInfo> siteVisits;

        public Integer totalLeadsMatched;
        public Integer totalSiteVisits;
        public String  searchedNumber;
        public String  message;
    }

    // ==================== GET ====================
    @HttpGet
    global static LookupResponse doGet() {
        RestRequest req = RestContext.request;

        String mobile = req.params.get('mobile');
        if (String.isBlank(mobile)) mobile = req.params.get('phone');

        // Allow the number as a trailing path segment too
        if (String.isBlank(mobile)) {
            String pathPart = req.requestURI.substringAfterLast('/');
            if (digitsOnly(pathPart) != null && digitsOnly(pathPart).length() >= 6) {
                mobile = pathPart;
            }
        }
        return lookup(mobile);
    }

    // ==================== POST ====================
    @HttpPost
    global static LookupResponse doPost() {
        RestRequest req = RestContext.request;

        String mobile = req.params.get('mobile');
        if (String.isBlank(mobile) && req.requestBody != null) {
            try {
                Map<String, Object> parsed =
                    (Map<String, Object>) JSON.deserializeUntyped(req.requestBody.toString());
                if (parsed.containsKey('mobile') && parsed.get('mobile') != null) {
                    mobile = String.valueOf(parsed.get('mobile'));
                }
            } catch (Exception e) {
                // fall through; lookup() reports the missing number
            }
        }
        return lookup(mobile);
    }

    // ==================== Core logic ====================
    // Escalation hierarchy, most advanced stage wins:
    //   Site Visit -> Lead -> Fresh
    // Owner always comes from the level that matched.
    public static LookupResponse lookup(String rawMobile) {
        LookupResponse resp = new LookupResponse();
        resp.searchedNumber = rawMobile;

        if (String.isBlank(rawMobile)) {
            resp.status  = 'Error';
            resp.message = 'Mobile number parameter is required.';
            if (RestContext.response != null) RestContext.response.statusCode = 400;
            return resp;
        }

        String normalized = digitsOnly(rawMobile);
        if (String.isBlank(normalized) || normalized.length() < 10) {
            resp.status  = 'Error';
            resp.message = 'Mobile number must contain at least 10 digits. '
                         + 'Partial numbers are rejected to prevent matching the wrong record.';
            if (RestContext.response != null) RestContext.response.statusCode = 400;
            return resp;
        }

        // EXACT matching on the final 10 digits. Country codes and trunk
        // prefixes are tolerated (+971507025728, 0971507025728, 971507025728
        // all reduce to 1507025728), but a partial number such as 507025728
        // is rejected above rather than suffix-matched.
        String last10  = normalized.substring(normalized.length() - 10);
        String likeKey = '%' + last10;

        try {
            // -------- 1. LEAD (all matches, newest first) --------
            List<Lead> leads = [
                SELECT Id, Name, Status, IsConverted, CreatedDate, LastModifiedDate,
                       Phone, MobilePhone,
                       OwnerId, Owner.Name, Owner.Phone, Owner.Email
                FROM Lead
                WHERE Phone LIKE :likeKey OR MobilePhone LIKE :likeKey
                ORDER BY CreatedDate DESC
                LIMIT 200
            ];

            // The LIKE above is only a pre-filter; it can still match a longer
            // number that happens to end with these digits. Confirm each row
            // by comparing its own final 10 digits for equality.
            List<Lead> exactLeads = new List<Lead>();
            for (Lead l : leads) {
                if (last10Equals(l.Phone, last10) || last10Equals(l.MobilePhone, last10)) {
                    exactLeads.add(l);
                }
            }
            leads = exactLeads;

            resp.totalLeadsMatched = leads.size();

            if (leads.isEmpty()) {
                resp.status          = 'Fresh';
                resp.totalSiteVisits = 0;
                resp.message         = 'No matching record found. Treat as a fresh enquiry.';
                return resp;
            }

            Map<Id, Lead> leadMap = new Map<Id, Lead>(leads);

            // -------- 2. SITE VISIT under any matched Lead, latest first --------
            List<Site_Visit__c> visits = [
                SELECT Id, Name, Lead__c, CreatedDate, LastModifiedDate,
                       Project__c, Project__r.Name,
                       Scheduled_Date_Time__c, Status__c,
                       OwnerId, Owner.Name, Owner.Phone, Owner.Email
                FROM Site_Visit__c
                WHERE Lead__c IN :leadMap.keySet()
                ORDER BY CreatedDate DESC
            ];
            resp.totalSiteVisits = visits.size();

            if (!visits.isEmpty()) {
                Site_Visit__c sv = visits[0];
                Lead relatedLead = leadMap.get(sv.Lead__c);

                resp.status                    = 'Existing';
                resp.matchedOn                 = 'Site Visit';
                resp.recordId                  = sv.Id;
                resp.recordName                = sv.Name;
                resp.recordCreatedDate         = sv.CreatedDate;
                resp.recordLastModifiedDate    = sv.LastModifiedDate;
                resp.siteVisitId               = sv.Id;
                resp.siteVisitName             = sv.Name;
                resp.siteVisitCreatedDate      = sv.CreatedDate;
                resp.siteVisitLastModifiedDate = sv.LastModifiedDate;

                // A Lead can have multiple Site Visits, so all rows are returned
                // here. Owner resolution below still uses visits[0] only.
                resp.siteVisits = new List<SiteVisitInfo>();
                for (Site_Visit__c v : visits) {
                    SiteVisitInfo info = new SiteVisitInfo();
                    info.id                = v.Id;
                    info.projectId         = v.Project__c;
                    info.projectName       = (v.Project__r != null) ? v.Project__r.Name : null;
                    info.scheduledDateTime = v.Scheduled_Date_Time__c;
                    info.status            = v.Status__c;
                    info.name              = v.Name;
                    info.createdDate       = v.CreatedDate;
                    info.lastModifiedDate  = v.LastModifiedDate;
                    resp.siteVisits.add(info);
                }

                if (relatedLead != null) {
                    resp.leadId               = relatedLead.Id;
                    resp.leadName             = relatedLead.Name;
                    resp.leadStatus           = relatedLead.Status;
                    resp.leadCreatedDate      = relatedLead.CreatedDate;
                    resp.leadLastModifiedDate = relatedLead.LastModifiedDate;
                    resp.matchedPhoneField    = matchedLeadField(relatedLead, last10);
                }

                applyOwner(resp, sv.OwnerId, sv.Owner);
                resp.message = 'Matched existing enquiry already at Site Visit stage.';
                return resp;
            }

            // -------- 3. LEAD only --------
            Lead ld = leads[0];
            resp.status                 = 'Existing';
            resp.matchedOn              = 'Lead';
            resp.recordId               = ld.Id;
            resp.recordName             = ld.Name;
            resp.recordCreatedDate      = ld.CreatedDate;
            resp.recordLastModifiedDate = ld.LastModifiedDate;
            resp.leadId                 = ld.Id;
            resp.leadName               = ld.Name;
            resp.leadStatus             = ld.Status;
            resp.leadCreatedDate        = ld.CreatedDate;
            resp.leadLastModifiedDate   = ld.LastModifiedDate;
            resp.matchedPhoneField      = matchedLeadField(ld, last10);
            applyOwner(resp, ld.OwnerId, ld.Owner);
            resp.message                = 'Matched existing Lead with no Site Visit yet.';
            return resp;

        } catch (Exception e) {
            resp.status  = 'Error';
            resp.message = 'Error: ' + e.getMessage();
            if (RestContext.response != null) RestContext.response.statusCode = 500;
            return resp;
        }
    }

    // ==================== Helpers ====================

    /**
     * Owner details are read from the parent relationship (Owner.Name etc.)
     * rather than a separate User/Group query.
     *
     * The parameter type is Name (not User): owners may be a User or a Queue,
     * so Salesforce types the Owner relationship as the polymorphic Name
     * entity. Name exposes Name, Email and Phone only - there is no
     * MobilePhone field on it.
     */
    private static void applyOwner(LookupResponse resp, Id ownerId, Name ownerRec) {
        resp.ownerId = ownerId;
        if (ownerRec == null) return;

        resp.ownerName  = ownerRec.Name;
        resp.ownerEmail = ownerRec.Email;
        resp.ownerPhone = ownerRec.Phone;
    }

    private static String matchedLeadField(Lead ld, String last10) {
        if (ld == null) return null;
        Boolean inPhone  = last10Equals(ld.Phone, last10);
        Boolean inMobile = last10Equals(ld.MobilePhone, last10);

        if (inPhone && inMobile) return 'Both';
        if (inMobile)            return 'MobilePhone';
        if (inPhone)             return 'Phone';
        return null;
    }

    /**
     * True only when the stored value's own final 10 digits equal last10.
     * This is an equality test, not a suffix test: 8005541317 will not match
     * a search for 005541317, and 5541317 matches nothing.
     */
    private static Boolean last10Equals(String fieldValue, String last10) {
        if (String.isBlank(fieldValue) || String.isBlank(last10)) return false;
        String d = fieldValue.replaceAll('[^0-9]', '');
        if (d.length() < 10) return d == last10;
        return d.substring(d.length() - 10) == last10;
    }

    private static String digitsOnly(String val) {
        if (String.isBlank(val)) return null;
        String d = val.replaceAll('[^0-9]', '');
        return String.isBlank(d) ? null : d;
    }
}