/**
 * ActivityLogEmailController
 * --------------------------
 * Shows an Activity Log email exactly as it was sent (original HTML with its colours and layout)
 * on the ActivityLogEmail page, which the Activity tab and the record page show in a frame.
 * Shown to anyone who can open the row or one of its records (see OpportunityActivityService.readableLog). Anything executable is removed
 * (scripts, event handlers, javascript: links, frames, forms); the frame also blocks scripts.
 */
public with sharing class ActivityLogEmailController {

    public String html { get; private set; }

    public ActivityLogEmailController() {
        html = load(ApexPages.currentPage().getParameters().get('id'));
    }

    @TestVisible
    private static String load(String rowId) {
        Id recordId;
        try { recordId = Id.valueOf(rowId); } catch (Exception e) { return ''; }
        // shown to anyone who can open the row or one of its records (Lead, Visit, Quote...)
        Activity_Log__c a = OpportunityActivityService.readableLog(recordId);
        if (a == null) return '';
        String body = String.isNotBlank(a.Email_Html__c) ? a.Email_Html__c
                    : String.isNotBlank(a.Email_Body__c) ? a.Email_Body__c
                    : ActivityLogService.htmlOf(a.Details__c);
        return clean(body);
    }

    /** Email HTML without anything that can run. */
    @TestVisible
    private static String clean(String body) {
        if (String.isBlank(body)) return '';
        return body
            .replaceAll('(?is)<script\\b.*?</script\\s*>', '')
            .replaceAll('(?is)<(script|iframe|frame|frameset|object|embed|form|base|meta|link)\\b[^>]*>', '')
            .replaceAll('(?is)</(iframe|frame|frameset|object|embed|form)\\s*>', '')
            .replaceAll('(?i)\\son[a-z]+\\s*=\\s*("[^"]*"|\'[^\']*\'|[^\\s>]+)', '')
            .replaceAll('(?i)(href|src)\\s*=\\s*(["\']?)\\s*(javascript|vbscript|data:text/html)[^"\'>\\s]*', '$1=$2#');
    }
}