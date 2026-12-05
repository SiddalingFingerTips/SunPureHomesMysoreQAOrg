/**
 * REST API for third-party lead partners.
 * Endpoint: /services/apexrest/lead/partner   Method: POST   Header: x-api-key
 *
 * Each partner has its own API key. Partners are set up in the Lead API Partner
 * custom metadata (name, key hash, Lead Source, Lead Sub Source), so adding a
 * partner needs no code change. All lead logic lives in LeadIntakeService.partner().
 *
 * Sample body:
 * {
 *   "name": "John Doe", "mobileNo": "+91 9876543210", "email": "john@example.com",
 *   "projectName": "The Curve", "city": "Mysore", "message": "Looking for 3BHK",
 *   "budget": "1-1.5 Cr", "timelineToBuy": "Within 3 months", "lookingFor": "Apartment",
 *   "preferredTimeToCall": "Evening", "campaign": "Diwali Offer", "partnerLeadId": "P-1001"
 * }
 */
@RestResource(urlMapping='/lead/partner')
global without sharing class WebhookLeadPartnerRestService {

    global class LeadResponse {
        public Boolean success;
        public String  leadId;
        public String  message;
        public String  leadType;   // Fresh | Re-Engaged | Re-Opened
        public LeadResponse(Boolean s, String id, String msg, String lt) {
            success = s; leadId = id; message = msg; leadType = lt;
        }
    }

    @HttpPost
    global static LeadResponse createLead() {
        LeadIntakeService.Result r = LeadIntakeService.partner();
        return new LeadResponse(r.success, r.leadId, r.message, r.leadType);
    }
}