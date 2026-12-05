/**
 * REST API to create Leads from the Gallabox WhatsApp bot (via n8n).
 * Endpoint: /services/apexrest/gallabox/lead   Method: POST
 *
 * Thin wrapper: URL, alias-based request format and response are unchanged for
 * Gallabox / n8n. All lead logic lives in LeadIntakeService.gallabox().
 */
@RestResource(urlMapping='/gallabox/lead')
global without sharing class GallaboxLeadCreate {
    @HttpPost
    global static void createLead() {
        LeadIntakeService.gallabox();
    }
}