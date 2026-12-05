/**
 * REST API to create Leads from Aaj Neeth (Third Party Agency) form.
 * Endpoint: /services/apexrest/lead/aajneeth   Method: POST   Header: x-api-key
 *
 * Thin wrapper: URL, request format, key check and response are unchanged for the
 * agency. All lead logic lives in LeadIntakeService.aajNeeti().
 */
@RestResource(urlMapping='/lead/aajneeth')
global without sharing class WebhookLeadaajneethRestService {

    // Tests only: lets the key check use a known hash instead of the org's
    // AajNeeth_API_Key label value (same pattern as WebhookLeadWebsiteRestService).
    @TestVisible
    private static String expectedKeyHash;

    /** Request contract (documents the payload the agency sends). */
    global class LeadRequest {
        public String name;
        public String mobileNo;
        public String email;
        public String city;
        public String preferences;
        public String projectName;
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
        LeadIntakeService.Result r = LeadIntakeService.aajNeeti(expectedKeyHash);
        LeadResponse response = new LeadResponse(r.success, r.leadId, r.message);
        response.leadType = r.leadType;
        return response;
    }
}