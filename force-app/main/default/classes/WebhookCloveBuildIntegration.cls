/**
 * REST API to create Leads from CloveBuild.
 * Endpoint: /services/apexrest/createLead   Method: POST
 *
 * Thin wrapper: URL, request format and response are unchanged for CloveBuild.
 * All lead logic lives in LeadIntakeService.cloveBuild().
 */
@RestResource(urlMapping='/createLead')
global without sharing class WebhookCloveBuildIntegration {
    @HttpPost
    global static void createLead() {
        LeadIntakeService.cloveBuild();
    }
}