@RestResource(urlMapping='/leegality/webhook/*')
global without sharing class LeegalityWebhookReceiver {

    @HttpPost
    global static void handleWebhook() {
        RestRequest  req = RestContext.request;
        RestResponse res = RestContext.response;
        res.addHeader('Content-Type', 'application/json');

        String body = (req.requestBody != null) ? req.requestBody.toString() : '';
        System.debug('=== LEEGALITY WEBHOOK RAW BODY === ' + body);

        try {
            Map<String, Object> raw = (Map<String, Object>) JSON.deserializeUntyped(body);

            String webhookType    = asString(raw.get('webhookType'));      // Success | Error
            String documentId     = asString(raw.get('documentId'));
            String documentStatus = asString(raw.get('documentStatus'));   // Draft | Sent | Completed
            String irn            = asString(raw.get('irn'));
            String mac            = asString(raw.get('mac'));

            Map<String, Object> inviteeReq = (raw.get('request') instanceof Map<String, Object>)
                ? (Map<String, Object>) raw.get('request')
                : new Map<String, Object>();
            String  action      = asString(inviteeReq.get('action'));      // Signed | Rejected | null
            String  inviteeName = asString(inviteeReq.get('name'));
            Boolean expired     = (inviteeReq.get('expired') instanceof Boolean)
                                  ? (Boolean) inviteeReq.get('expired') : false;

            /* ----- FAIL-CLOSED mac verification ----- */
            String salt = LeegalityESignService.privateSalt();
            if (String.isBlank(salt)) {
                System.debug('=== LEEGALITY WEBHOOK: Private_Salt__c not configured — rejecting ALL ===');
                res.statusCode = 401;
                res.responseBody = Blob.valueOf('{"status":"salt not configured"}');
                return;
            }
            if (String.isBlank(documentId) || String.isBlank(mac)) {
                res.statusCode = 401;
                res.responseBody = Blob.valueOf('{"status":"missing mac"}');
                return;
            }
            String expectedMac = EncodingUtil.convertToHex(
                Crypto.generateMac('hmacSHA1', Blob.valueOf(documentId), Blob.valueOf(salt)));
            if (!expectedMac.equalsIgnoreCase(mac)) {
                System.debug('=== LEEGALITY WEBHOOK: MAC MISMATCH — rejecting ===');
                res.statusCode = 401;
                res.responseBody = Blob.valueOf('{"status":"invalid mac"}');
                return;
            }

            /* ----- Route by irn -> Booking ----- */
            Id bookingId = toId(irn);
            if (bookingId == null) {
                System.debug('=== LEEGALITY WEBHOOK: missing/invalid irn, ignoring ===');
                res.statusCode = 200;
                res.responseBody = Blob.valueOf('{"status":"ignored"}');
                return;
            }

            System.debug('=== LEEGALITY WEBHOOK PARSED === type=' + webhookType
                + ' | docStatus=' + documentStatus + ' | invitee=' + inviteeName
                + ' | action=' + action + ' | expired=' + expired);

            /* ----- Decide, then publish (no DML as guest) ----- */
            String  newStatus = null;
            Boolean doFetch   = false;

            if (documentStatus == 'Completed') {
                doFetch = true;                       // trigger enqueues fetch; status set after attach
            } else if (action == 'Rejected') {
                // Per docs: rejection payload has action="Rejected"; rejectionMessage often null
                newStatus = 'Rejected';
            } else if (webhookType == 'Error' && expired) {
                newStatus = 'Expired';
            } else if (action == 'Signed') {
                newStatus = 'Partially Signed';       // intermediate signer done
            }

            if (newStatus != null || doFetch) {
                Database.SaveResult sr = EventBus.publish(new Leegality_Event__e(
                    Booking_Id__c        = bookingId,
                    Document_Id__c       = documentId,
                    New_Status__c        = newStatus,
                    Fetch_Signed_Copy__c = doFetch
                ));
                System.debug('=== LEEGALITY EVENT PUBLISH === success=' + sr.isSuccess()
                    + (sr.isSuccess() ? '' : ' | errors=' + sr.getErrors()));
                if (!sr.isSuccess()) {
                    res.statusCode = 500;             // let Leegality retry
                    res.responseBody = Blob.valueOf('{"status":"error"}');
                    return;
                }
            }
            // Unrecognized events: acknowledged, no action

            res.statusCode = 200;
            res.responseBody = Blob.valueOf('{"status":"received"}');

        } catch (Exception e) {
            System.debug('=== LEEGALITY WEBHOOK ERROR === ' + e.getMessage() + '\n' + e.getStackTraceString());
            res.statusCode = 500;   // non-2XX -> Leegality retries the event
            res.responseBody = Blob.valueOf('{"status":"error"}');
        }
    }

    /* ---------------- Platform Event consumer (called by LeegalityEventTrigger) ----------------
     * Runs as AUTOMATED PROCESS — full DML rights. All webhook logic stays in this class;
     * the trigger is only the mandatory subscription stub. */
    public static void processEvents(List<Leegality_Event__e> events) {

        List<Booking__c> toUpdate = new List<Booking__c>();

        for (Leegality_Event__e ev : events) {

            if (String.isBlank(ev.Booking_Id__c)) continue;
            Id bookingId;
            try {
                bookingId = Id.valueOf(ev.Booking_Id__c);
            } catch (Exception e) {
                System.debug('=== LEEGALITY EVENT: invalid Booking_Id ' + ev.Booking_Id__c);
                continue;
            }

            if (ev.Fetch_Signed_Copy__c == true && String.isNotBlank(ev.Document_Id__c)) {
                System.enqueueJob(new LeegalitySignedDocQueueable(bookingId, ev.Document_Id__c));
                System.debug('=== LEEGALITY EVENT: fetch enqueued for ' + bookingId
                    + ' doc ' + ev.Document_Id__c);
            }

            if (String.isNotBlank(ev.New_Status__c)) {
                toUpdate.add(new Booking__c(Id = bookingId, eSign_Status__c = ev.New_Status__c));
            }
        }

        if (!toUpdate.isEmpty()) {
            update toUpdate;
            System.debug('=== LEEGALITY EVENT: status updated on ' + toUpdate.size() + ' booking(s)');
        }
    }

    /* ---------------- Helpers ---------------- */

    private static Id toId(String raw) {
        if (String.isBlank(raw)) return null;
        try {
            Id candidate = Id.valueOf(raw);
            return (candidate.getSobjectType() == Booking__c.SObjectType) ? candidate : null;
        } catch (Exception e) {
            return null;
        }
    }

    private static String asString(Object o) {
        if (o == null) return null;
        String s = String.valueOf(o);
        return (s == 'null') ? null : s;
    }
}

/*
 String docId = '01KWYRYG15A12AXVBP406CQH8E';   // <-- your documentId (must match the JSON below)
System.debug('MAC>>> ' + EncodingUtil.convertToHex(Crypto.generateMac('hmacSHA1',
    Blob.valueOf(docId), Blob.valueOf(LeegalityESignService.privateSalt()))));
 */