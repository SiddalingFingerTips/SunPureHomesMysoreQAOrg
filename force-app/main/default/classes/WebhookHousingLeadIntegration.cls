/**
 * REST API to create Leads from Housing.com.
 * Endpoint: /services/apexrest/housingleads   Method: POST
 *
 * Thin wrapper: URL, request format and response are unchanged for Housing.com.
 * All lead logic lives in LeadIntakeService.housing().
 */
@RestResource(urlMapping='/housingleads')
global without sharing class WebhookHousingLeadIntegration {
    @HttpPost
    global static String createLead() {
        return LeadIntakeService.housing();
    }
}