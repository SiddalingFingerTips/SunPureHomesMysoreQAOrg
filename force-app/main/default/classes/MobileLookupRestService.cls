@RestResource(urlMapping='/ctiownerdid/*')
global without sharing class MobileLookupRestService {


// ==================== Response DTO ====================
global class LookupResponse {
    public String status;            // "Existing" | "Fresh Lead"
    public String matchedOn;         // "Booking" | "Opportunity" | "Lead" | null
    public String recordId;
    public String recordName;
    public String ownerId;
    public String ownerName;
    public String agentDidNumber;
    public String matchedPhoneField;
    public String message;
}

// ==================== GET handler ====================
@HttpGet
global static LookupResponse doGet() {
    RestRequest req = RestContext.request;
    String mobile = req.params.get('mobile');
    return lookup(mobile);
}

// ==================== POST handler ====================
@HttpPost
global static LookupResponse doPost() {
    RestRequest req = RestContext.request;
    String mobile = req.params.get('mobile');

    // If not in query params, try body
    if (String.isBlank(mobile) && req.requestBody != null) {
        try {
            String body = req.requestBody.toString();
            Map<String, Object> parsed = (Map<String, Object>) JSON.deserializeUntyped(body);
            if (parsed.containsKey('mobile') && parsed.get('mobile') != null) {
                mobile = String.valueOf(parsed.get('mobile'));
            }
        } catch (Exception e) {
            // fall through with null mobile — lookup() will handle
        }
    }
    return lookup(mobile);
}

// ==================== Core logic ====================
public static LookupResponse lookup(String rawMobile) {
    LookupResponse resp = new LookupResponse();

    if (String.isBlank(rawMobile)) {
        resp.status  = 'Error';
        resp.message = 'Mobile number parameter is required.';
        RestContext.response.statusCode = 400;
        return resp;
    }

    // Normalize: strip non-digits so we can fuzzy-match on the last 10
    String normalized = rawMobile.replaceAll('[^0-9]', '');
    if (String.isBlank(normalized)) {
        resp.status  = 'Error';
        resp.message = 'Mobile number must contain digits.';
        RestContext.response.statusCode = 400;
        return resp;
    }

    // Tolerant match: last 10 digits so "+919876543210", "919876543210",
    // "9876543210", "98765-43210" all land on the same record.
    String last10 = normalized.length() >= 10
                    ? normalized.substring(normalized.length() - 10)
                    : normalized;
    String likeKey = '%' + last10;

    // -------- 1. BOOKING (highest priority) --------
    List<Booking__c> bookings = [
        SELECT Id, Name, OwnerId, Owner.Name, Owner.Phone,
               Mobile_No__c, Alternative_No__c,
               Mobile_No_secondbookingform__c, Alternative_No_secondbookingform__c,
               Mobile_No_thirdbookingform__c, Alternative_No_thirdbookingform__c
        FROM Booking__c
        WHERE Mobile_No__c LIKE :likeKey
           OR Alternative_No__c LIKE :likeKey
           OR Mobile_No_secondbookingform__c LIKE :likeKey
           OR Alternative_No_secondbookingform__c LIKE :likeKey
           OR Mobile_No_thirdbookingform__c LIKE :likeKey
           OR Alternative_No_thirdbookingform__c LIKE :likeKey
        ORDER BY CreatedDate DESC
        LIMIT 1
    ];

    if (!bookings.isEmpty()) {
        Booking__c b = bookings[0];
        resp.status            = 'Existing';
        resp.matchedOn         = 'Booking';
        resp.recordId          = b.Id;
        resp.recordName        = b.Name;
        resp.ownerId           = b.OwnerId;
        resp.ownerName         = (b.Owner != null) ? b.Owner.Name : null;
        resp.matchedPhoneField = identifyMatchedBookingField(b, last10);
        resp.agentDidNumber    = (b.Owner != null) ? b.Owner.Phone : null;
        resp.message           = 'Matched existing Booking.';
        return resp;
    }

    // -------- 2. OPPORTUNITY --------
    List<Opportunity> opps = [
        SELECT Id, Name, OwnerId, Owner.Name, Owner.Phone, Phone__c
        FROM Opportunity
        WHERE Phone__c LIKE :likeKey
        ORDER BY CreatedDate DESC
        LIMIT 1
    ];

    if (!opps.isEmpty()) {
        Opportunity o = opps[0];
        resp.status            = 'Existing';
        resp.matchedOn         = 'Opportunity';
        resp.recordId          = o.Id;
        resp.recordName        = o.Name;
        resp.ownerId           = o.OwnerId;
        resp.ownerName         = (o.Owner != null) ? o.Owner.Name : null;
        resp.matchedPhoneField = 'Phone__c';
        resp.agentDidNumber    = (o.Owner != null) ? o.Owner.Phone : null;
        resp.message           = 'Matched existing Opportunity.';
        return resp;
    }

    // -------- 3. LEAD --------
    List<Lead> leads = [
        SELECT Id, Name, OwnerId, Owner.Name, Owner.Phone,
               Phone, MobilePhone, IsConverted
        FROM Lead
        WHERE (Phone LIKE :likeKey OR MobilePhone LIKE :likeKey)
          AND IsConverted = false
        ORDER BY CreatedDate DESC
        LIMIT 1
    ];

    if (leads.isEmpty()) {
        // Fallback: allow converted leads if no unconverted match
        leads = [
            SELECT Id, Name, OwnerId, Owner.Name, Owner.Phone,
                   Phone, MobilePhone, IsConverted
            FROM Lead
            WHERE Phone LIKE :likeKey OR MobilePhone LIKE :likeKey
            ORDER BY CreatedDate DESC
            LIMIT 1
        ];
    }

    if (!leads.isEmpty()) {
        Lead l = leads[0];
        resp.status            = 'Existing';
        resp.matchedOn         = 'Lead';
        resp.recordId          = l.Id;
        resp.recordName        = l.Name;
        resp.ownerId           = l.OwnerId;
        resp.ownerName         = (l.Owner != null) ? l.Owner.Name : null;
        resp.matchedPhoneField = endsWith(l.MobilePhone, last10)
                                   ? 'MobilePhone'
                                   : 'Phone';
        resp.agentDidNumber    = (l.Owner != null) ? l.Owner.Phone : null;
        resp.message           = 'Matched existing Lead.';
        return resp;
    }

    // -------- 4. FRESH LEAD --------
    resp.status    = 'Fresh Lead';
    resp.matchedOn = null;
    resp.message   = 'No matching record found. This is a fresh lead.';
    return resp;
}

// ==================== Helpers ====================

private static String fetchAgentDid(Id ownerId) {
    if (ownerId == null) return null;

    String sobjType = String.valueOf(ownerId.getSobjectType());
    if (sobjType != 'User') return null;

    List<AgentConfig__c> agents = [
        SELECT Id, Name, DID_Number__c, User__c
        FROM AgentConfig__c
        WHERE User__c = :ownerId
        LIMIT 1
    ];

    if (agents.isEmpty()) return null;
    return agents[0].DID_Number__c;
}

/**
 * True if the field value ends with the given 10-digit suffix,
 * ignoring any non-digits (spaces, hyphens, country code prefixes).
 */
private static Boolean endsWith(String fieldValue, String last10) {
    if (String.isBlank(fieldValue) || String.isBlank(last10)) return false;
    String digitsOnly = fieldValue.replaceAll('[^0-9]', '');
    return digitsOnly.endsWith(last10);
}

/**
 * Identifies which of the 6 booking phone fields matched.
 */
private static String identifyMatchedBookingField(Booking__c b, String last10) {
    if (endsWith(b.Mobile_No__c, last10))                        return 'Mobile_No__c';
    if (endsWith(b.Alternative_No__c, last10))                   return 'Alternative_No__c';
    if (endsWith(b.Mobile_No_secondbookingform__c, last10))      return 'Mobile_No_secondbookingform__c';
    if (endsWith(b.Alternative_No_secondbookingform__c, last10)) return 'Alternative_No_secondbookingform__c';
    if (endsWith(b.Mobile_No_thirdbookingform__c, last10))       return 'Mobile_No_thirdbookingform__c';
    if (endsWith(b.Alternative_No_thirdbookingform__c, last10))  return 'Alternative_No_thirdbookingform__c';
    return null;
}


}