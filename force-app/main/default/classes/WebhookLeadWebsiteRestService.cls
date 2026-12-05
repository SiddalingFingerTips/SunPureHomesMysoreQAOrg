/**
 * REST API to create Leads from the Sunpure Website contact form.
 * Endpoint: /services/apexrest/lead/website   Method: POST   Header: x-api-key
 *
 * Thin wrapper: URL, request format, key check and response are unchanged for the
 * website team. All lead logic lives in LeadIntakeService.website().
 *
 * Sample body:
 * {
 *   "name": "John Doe", "mobileNo": "+91 9876543210", "email": "john@example.com",
 *   "projectName": "Curve", "message": "Please call me", "intent": "Project queries",
 *   "timelineToBuy": "Immediately", "budget": "Below 50 lakh", "city": "Mysore",
 *   "lookingFor": "Investment", "preferredTimeToCall": "Morning", "source": "Google"
 * }
 */
@RestResource(urlMapping='/lead/website')
global without sharing class WebhookLeadWebsiteRestService {

    // Test seam only. Stays null in production, where the key hash comes from the
    // Website Lead Channel Setting (or the Website_API_Key label until that is set).
    @TestVisible
    private static String expectedKeyHash;

    /** Request contract (documents the payload the website sends). */
    global class LeadRequest {
        public String name;
        public String mobileNo;
        public String email;
        public String projectName;
        public String message;
        public String intent;
        public String timelineToBuy;
        public String budget;
        public String city;
        public String lookingFor;
        public String preferredTimeToCall;
        public String source;
    }

    global class LeadResponse {
        public Boolean success;
        public String  leadId;
        public String  message;
        public String  leadType;   // Fresh | Re-Engaged | Re-Opened
        public LeadResponse(Boolean s, String id, String msg) {
            success = s; leadId = id; message = msg;
        }
    }

    @HttpPost
    global static LeadResponse createLead() {
        LeadIntakeService.Result r = LeadIntakeService.website(expectedKeyHash);
        LeadResponse response = new LeadResponse(r.success, r.leadId, r.message);
        response.leadType = r.leadType;
        return response;
    }
}