public without sharing class LeegalitySignedDocQueueable implements Queueable, Database.AllowsCallouts {

    private final Id     bookingId;
    private final String documentId;

    public LeegalitySignedDocQueueable(Id bookingId, String documentId) {
        this.bookingId  = bookingId;
        this.documentId = documentId;
    }

    public void execute(QueueableContext ctx) {

        try {
            // Dedupe guard: if this document's signed copy is already attached
            // (webhook retry / duplicate Completed event), skip cleanly.
            String signedTitle = 'Signed_BookingForm_' + documentId;
            Integer existing = [
                SELECT COUNT()
                FROM ContentDocumentLink
                WHERE LinkedEntityId = :bookingId
                  AND ContentDocument.Title = :signedTitle
            ];
            if (existing > 0) {
                System.debug('=== LEEGALITY FETCH: signed copy already attached, skipping ===');
                return;
            }

            Blob signedPdf  = fetchBinary('DOCUMENT');
            Blob auditTrail = fetchBinary('AUDIT_TRAIL');

            if (signedPdf == null) {
                // Fetch failed (e.g. transient) — leave status untouched; Leegality's
                // webhook retry or a manual re-trigger can recover:
                //   System.enqueueJob(new LeegalitySignedDocQueueable(bookingId, documentId));
                logFailure('FETCH_FAILED',
                    'Signed document could not be retrieved from Leegality (see lastFetchError).',
                    lastFetchStatus);
                System.debug('=== LEEGALITY FETCH: signed document unavailable, aborting ===');
                return;
            }

            List<ContentVersion> toInsert = new List<ContentVersion>();

            ContentVersion doc = new ContentVersion();
            doc.Title        = signedTitle;
            doc.PathOnClient = signedTitle + '.pdf';
            doc.VersionData  = signedPdf;
            doc.FirstPublishLocationId = bookingId;   // auto-links to the Booking
            toInsert.add(doc);

            if (auditTrail != null) {
                ContentVersion at = new ContentVersion();
                at.Title        = 'AuditTrail_' + documentId;
                at.PathOnClient = at.Title + '.pdf';
                at.VersionData  = auditTrail;
                at.FirstPublishLocationId = bookingId;
                toInsert.add(at);
            } else {
                logFailure('AUDIT_TRAIL_MISSING',
                    'Signed PDF retrieved but audit trail was unavailable.', lastFetchStatus);
            }

            insert toInsert;

            // Partial-success DML: a downstream flow/trigger/validation failure must NOT
            // roll back the attachments we just inserted.
            Database.SaveResult sr = Database.update(
                new Booking__c(Id = bookingId, eSign_Status__c = 'Signed'), false);

            if (!sr.isSuccess()) {
                String errs = '';
                for (Database.Error e : sr.getErrors()) {
                    errs += e.getStatusCode() + ': ' + e.getMessage()
                         + ' | fields=' + e.getFields() + '\n';
                }
                logFailure('STATUS_UPDATE_FAILED',
                    'Files attached successfully but eSign_Status__c update failed.\n' + errs, null);
                System.debug(LoggingLevel.ERROR,
                    '=== LEEGALITY: files attached but status update FAILED === ' + errs);
            }

            System.debug('=== LEEGALITY SIGNED COPY ATTACHED === booking=' + bookingId
                + ' | files=' + toInsert.size());

        } catch (Exception e) {
            logFailure('UNHANDLED_EXCEPTION',
                'Type: ' + e.getTypeName()
                + '\nMessage: ' + e.getMessage()
                + '\nLine: ' + e.getLineNumber()
                + '\nStack: ' + e.getStackTraceString(), null);
            System.debug(LoggingLevel.ERROR, '=== LEEGALITY QUEUEABLE FAILED === ' + e);
        }
    }

    /* ---------------- Integration logging ---------------- */

    private String  lastFetchError;
    private Integer lastFetchStatus;

    /**
     * Writes an Integration_Log__c row. Never throws — logging must not break the job,
     * and never participates in an all-or-none DML with the payload.
     */
    private void logFailure(String stage, String message, Integer httpStatus) {
        try {
            Integration_Log__c log = new Integration_Log__c();
            log.Apex_Class__c    = 'LeegalitySignedDocQueueable';
            log.Error_Message__c = truncate(
                'Stage: ' + stage
                + '\nBooking: ' + bookingId
                + '\nDocumentId: ' + documentId
                + '\n\n' + message
                + (String.isNotBlank(lastFetchError)
                    ? '\n\nLast fetch response:\n' + lastFetchError : ''), 32000);
            log.JSON__c = truncate(JSON.serializePretty(new Map<String, Object>{
                'bookingId'   => String.valueOf(bookingId),
                'documentId'  => documentId,
                'stage'       => stage,
                'endpoint'    => safeEndpoint(),
                'httpStatus'  => httpStatus
            }), 32000);
            log.Status_Code__c = (httpStatus != null) ? String.valueOf(httpStatus) : '500';

            Database.insert(log, false);
        } catch (Exception ignored) {
            System.debug(LoggingLevel.ERROR,
                '=== LEEGALITY: Integration_Log__c write failed === ' + ignored.getMessage());
        }
    }

    private String safeEndpoint() {
        try { return LeegalityESignService.fetchEndpoint(); }
        catch (Exception e) { return 'unavailable: ' + e.getMessage(); }
    }

    private static String truncate(String s, Integer max) {
        if (String.isBlank(s)) return s;
        return (s.length() <= max) ? s : s.substring(0, max);
    }

    /* ---------------- Helpers ---------------- */

    /**
     * Calls v3.1 fetchDocument for one download type.
     * Returns the PDF Blob, or null if Leegality returned an error JSON.
     */
    @TestVisible
    private Blob fetchBinary(String downloadType) {

        HttpRequest req = new HttpRequest();
        req.setEndpoint(LeegalityESignService.fetchEndpoint()
            + '?documentId=' + EncodingUtil.urlEncode(documentId, 'UTF-8')
            + '&documentDownloadType=' + downloadType);      // must be UPPERCASE
        req.setMethod('GET');
        req.setHeader('X-Auth-Token', LeegalityESignService.authToken());
        req.setTimeout(120000);

        HttpResponse res = new Http().send(req);
        lastFetchStatus = res.getStatusCode();

        System.debug('=== LEEGALITY FETCH ' + downloadType + ' === HTTP ' + res.getStatusCode()
            + ' | Content-Type: ' + res.getHeader('Content-Type'));

        if (res.getStatusCode() != 200) {
            lastFetchError = downloadType + ' -> HTTP ' + res.getStatusCode() + ': ' + res.getBody();
            System.debug('=== LEEGALITY FETCH ' + downloadType + ' failed: ' + res.getBody());
            return null;
        }

        Blob payload = res.getBodyAsBlob();

        // Success = raw PDF (starts with %PDF). Errors come as HTTP 200 JSON.
        if (isPdf(payload, res.getHeader('Content-Type'))) {
            return payload;
        }

        String errBody = payload.toString().abbreviate(1000);
        lastFetchError = downloadType + ' -> HTTP 200 but non-PDF body: ' + errBody;
        System.debug('=== LEEGALITY FETCH ' + downloadType + ' error body: ' + errBody);
        return null;
    }

    @TestVisible
    private static Boolean isPdf(Blob payload, String contentType) {
        if (payload == null || payload.size() < 4) return false;
        if (String.isNotBlank(contentType) && contentType.containsIgnoreCase('application/pdf')) {
            return true;
        }
        // Fallback: check %PDF magic bytes
        try {
            return payload.toString().startsWith('%PDF');
        } catch (Exception e) {
            // Binary not valid UTF-8 -> almost certainly a real PDF, not error JSON
            return true;
        }
    }
}