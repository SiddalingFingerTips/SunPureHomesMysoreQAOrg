/**
 * EXISTING LEADS ONLY (after update, OwnerId changed).
 *
 * Runs the Gallabox sequence the vendor specified:
 *   1. POST contacts/upsert          - move the contact to the new owner
 *   2. GET  accounts/{id}/users      - resolve owner email -> Gallabox user id
 *   3. POST conversations/.../assign - move the open conversation to that user
 *
 * Steps 2 and 3 only run for leads whose step 1 returned 2xx. Step 2 is a
 * single call for the whole batch, not one per lead. Fresh leads never reach
 * this class - they get the contact upsert only, via GallaboxContactOwnerQueueable.
 */
public without sharing class GallaboxOwnerChangeQueueable implements Queueable, Database.AllowsCallouts {

    private static final String DEFAULT_COUNTRY_CODE = '91';

    // Budget: 1 user-list call + 2 calls per lead (upsert + assign) must stay
    // under the 100 callouts/txn limit. 45 leads -> 91 callouts worst case.
    private static final Integer LEAD_CAP = 45;

    // Written to Whatsapp_Log__c.Template_Name__c so each step is identifiable
    // in the log list.
    private static final String LOG_UPSERT = 'owner_change_contact_upsert';
    private static final String LOG_ASSIGN = 'owner_change_conversation_assign';

    // Per-transaction recursion guard: a Lead is processed at most once even if
    // other automation (Flows, LeadOwnerUpdateAPI, round-robin) re-updates it.
    private static final Set<Id> ALREADY_PROCESSED = new Set<Id>();

    private List<Lead> leads;

    public GallaboxOwnerChangeQueueable(List<Lead> leads) {
        this.leads = leads;
    }

    /**
     * Entry point from LeadTrigger, after update only.
     */
    public static void handleOwnerChange(List<Lead> newLeads, Map<Id, Lead> oldMap) {
        List<Lead> toProcess = new List<Lead>();

        System.debug(LoggingLevel.INFO, 'GBCHANGE: entered | leads=' + newLeads.size());

        for (Lead l : newLeads) {
            if (l.OwnerId == null) continue;
            // Queue owners (00G...) have no Gallabox login - only User owners (005...).
            if (!String.valueOf(l.OwnerId).startsWith('005')) {
                System.debug(LoggingLevel.INFO,
                    'GBCHANGE: skip ' + l.Id + ' - owner is not a User: ' + l.OwnerId);
                continue;
            }
            // Only a real OwnerId change qualifies.
            if (oldMap == null || oldMap.get(l.Id).OwnerId == l.OwnerId) {
                System.debug(LoggingLevel.INFO,
                    'GBCHANGE: skip ' + l.Id + ' - OwnerId unchanged (' + l.OwnerId + ')');
                continue;
            }
            if (l.Is_Duplicate__c == true) {
                System.debug(LoggingLevel.INFO, 'GBCHANGE: skip ' + l.Id + ' - duplicate lead');
                continue;
            }
            if (String.isBlank(l.Phone)) {
                System.debug(LoggingLevel.INFO, 'GBCHANGE: skip ' + l.Id + ' - blank Phone');
                continue;
            }
            // Once per Lead per transaction, so an A -> B -> A owner flip or a
            // re-entrant update cannot fire a second sequence.
            if (ALREADY_PROCESSED.contains(l.Id)) {
                System.debug(LoggingLevel.INFO,
                    'GBCHANGE: skip ' + l.Id + ' - already processed this transaction');
                continue;
            }
            ALREADY_PROCESSED.add(l.Id);
            toProcess.add(l);
            System.debug(LoggingLevel.INFO, 'GBCHANGE: queued ' + l.Id +
                ' | oldOwner=' + oldMap.get(l.Id).OwnerId + ' -> newOwner=' + l.OwnerId);
        }

        if (toProcess.isEmpty()) {
            System.debug(LoggingLevel.INFO, 'GBCHANGE: nothing to process, no job enqueued');
            return;
        }

        // Never let this break the Lead DML.
        if (Limits.getQueueableJobs() >= Limits.getLimitQueueableJobs()) {
            System.debug(LoggingLevel.ERROR, 'GBCHANGE: queueable slots exhausted (' +
                Limits.getQueueableJobs() + '/' + Limits.getLimitQueueableJobs() +
                ') - skipped for ' + toProcess.size() + ' lead(s)');
            return;
        }

        try {
            System.enqueueJob(new GallaboxOwnerChangeQueueable(toProcess));
            System.debug(LoggingLevel.INFO,
                'GBCHANGE: job enqueued for ' + toProcess.size() + ' lead(s)');
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'GBCHANGE: enqueue skipped: ' + e.getMessage());
        }
    }

    public void execute(QueueableContext ctx) {
        System.debug(LoggingLevel.INFO, 'GBCHANGE: execute started | leads=' + leads.size());

        List<Whatsapp_Log__c> errorLogs = new List<Whatsapp_Log__c>();

        Gallabox_Setting__mdt setting = Gallabox_Setting__mdt.getInstance('Default');
        if (setting == null || String.isBlank(setting.EndPoint2__c)) {
            System.debug(LoggingLevel.ERROR,
                'GBCHANGE: EndPoint2__c not configured on Gallabox_Setting__mdt Default');
            return;
        }

        Set<Id> ownerIds = new Set<Id>();
        for (Lead l : leads) ownerIds.add(l.OwnerId);

        // SYSTEM_MODE so the query also works when the running user is the site
        // guest user, which has no CRUD/FLS on User.
        Map<Id, User> owners;
        try {
            owners = new Map<Id, User>(
                (List<User>) Database.query(
                    'SELECT Id, Name, Email FROM User ' +
                    'WHERE Id IN :ownerIds AND IsActive = true',
                    AccessLevel.SYSTEM_MODE
                )
            );
            System.debug(LoggingLevel.INFO,
                'GBCHANGE: resolved ' + owners.size() + ' of ' + ownerIds.size() + ' owner(s)');
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'GBCHANGE: owner lookup failed: ' + e.getMessage());
            return;
        }

        // ---------- STEP 1: contact upsert ----------
        // Only leads that come back 2xx here are eligible for steps 2 and 3.
        List<Lead> upserted = new List<Lead>();
        Integer processed = 0;

        for (Lead l : leads) {
            if (processed >= LEAD_CAP) {
                System.debug(LoggingLevel.ERROR, 'GBCHANGE: lead cap ' + LEAD_CAP +
                    ' reached, remaining leads skipped');
                break;
            }

            User owner = owners.get(l.OwnerId);
            if (owner == null || String.isBlank(owner.Email)) {
                System.debug(LoggingLevel.ERROR, 'GBCHANGE: skip ' + l.Id +
                    ' - owner ' + l.OwnerId + ' missing, inactive, or has no Email');
                continue;
            }

            String phone = normalizePhone(l.Phone);
            if (String.isBlank(phone)) {
                System.debug(LoggingLevel.ERROR,
                    'GBCHANGE: skip ' + l.Id + ' - invalid phone: ' + l.Phone);
                continue;
            }

            String leadName = String.isNotBlank(l.FirstName)
                              ? l.FirstName + ' ' + l.LastName : l.LastName;

            String reqBody = JSON.serialize(new Map<String, Object>{
                'name'           => leadName,
                'phone'          => new List<String>{ phone },
                'contactOwnerId' => owner.Email
            });

            System.debug(LoggingLevel.INFO, 'GBCHANGE: [1/3] upsert ' + l.Id +
                ' | phone=' + l.Phone + ' -> ' + phone +
                ' | owner=' + owner.Name + ' (' + owner.Email + ')' +
                ' | payload: ' + reqBody);

            HttpRequest req = new HttpRequest();
            req.setEndpoint(setting.EndPoint2__c);
            req.setMethod('POST');
            req.setHeader('apiKey', setting.API_Key__c);
            req.setHeader('apiSecret', setting.API_Secret__c);
            req.setHeader('Content-Type', 'application/json');
            req.setTimeout(30000);
            req.setBody(reqBody);

            try {
                HttpResponse res = new Http().send(req);
                processed++;
                Integer code = res.getStatusCode();
                if (code >= 200 && code < 300) {
                    System.debug(LoggingLevel.INFO, 'GBCHANGE: [1/3] OK ' + l.Id +
                        ' [' + code + '] ' + res.getBody());
                    upserted.add(l);
                } else {
                    System.debug(LoggingLevel.ERROR, 'GBCHANGE: [1/3] FAILED ' + l.Id +
                        ' [' + code + '] ' + res.getBody() + ' | payload: ' + reqBody);
                    errorLogs.add(buildLog(LOG_UPSERT, l, phone, code, reqBody, res.getBody()));
                }
            } catch (Exception e) {
                processed++;
                System.debug(LoggingLevel.ERROR,
                    'GBCHANGE: [1/3] EXCEPTION ' + l.Id + ': ' + e.getMessage());
                errorLogs.add(buildLog(LOG_UPSERT, l, phone, null, reqBody,
                    'EXCEPTION: ' + e.getMessage()));
            }
        }

        // ---------- STEP 2: resolve Gallabox users ----------
        // Gated on step 1: no successful upsert means nothing to assign, and the
        // user-list callout is not spent.
        if (upserted.isEmpty()) {
            System.debug(LoggingLevel.ERROR,
                'GBCHANGE: no successful upserts - steps 2 and 3 skipped');
            writeLogs(errorLogs);
            return;
        }

        if (String.isBlank(setting.EndPoint3__c) || String.isBlank(setting.AccountId__c)
                                                 || String.isBlank(setting.Channel_Id__c)) {
            System.debug(LoggingLevel.ERROR,
                'GBCHANGE: EndPoint3__c / AccountId__c / Channel_Id__c not configured' +
                ' - upserts done, assignment skipped');
            writeLogs(errorLogs);
            return;
        }

        Map<String, String> emailToUserId = fetchGallaboxUsers(setting);
        if (emailToUserId == null) {
            System.debug(LoggingLevel.ERROR, 'GBCHANGE: [2/3] user list unavailable' +
                ' - assignment aborted for ' + upserted.size() + ' lead(s)');
            writeLogs(errorLogs);
            return;
        }

        // ---------- STEP 3: assign the conversation ----------
        for (Lead l : upserted) {
            User owner = owners.get(l.OwnerId);
            String gbUserId = emailToUserId.get(owner.Email.toLowerCase());

            if (String.isBlank(gbUserId)) {
                // The owner has no Gallabox agent account - the real cause of a
                // silently unassigned conversation, so it is persisted.
                String msg = 'No Gallabox user found for owner email: ' + owner.Email;
                System.debug(LoggingLevel.ERROR, 'GBCHANGE: [3/3] skip ' + l.Id + ' - ' + msg);
                errorLogs.add(buildLog(LOG_ASSIGN, l, digitsOnly(l.Phone), null, 'lookup', msg));
                continue;
            }

            String phoneDigits = digitsOnly(l.Phone);

            // .../accounts/{accountId}/conversations/phone/{phone}/assign?channelId={channelId}
            String url = setting.EndPoint3__c + '/' + setting.AccountId__c +
                         '/conversations/phone/' + phoneDigits +
                         '/assign?channelId=' + setting.Channel_Id__c;

            String reqBody = JSON.serialize(new Map<String, Object>{ 'userId' => gbUserId });

            System.debug(LoggingLevel.INFO, 'GBCHANGE: [3/3] assign ' + l.Id +
                ' | phone=' + phoneDigits + ' | gbUserId=' + gbUserId + ' | url=' + url);

            HttpRequest req = new HttpRequest();
            req.setEndpoint(url);
            req.setMethod('POST');
            req.setHeader('apiKey', setting.API_Key__c);
            req.setHeader('apiSecret', setting.API_Secret__c);
            req.setHeader('Content-Type', 'application/json');
            req.setTimeout(30000);
            req.setBody(reqBody);

            try {
                HttpResponse res = new Http().send(req);
                Integer code = res.getStatusCode();

                if (code >= 200 && code < 300) {
                    System.debug(LoggingLevel.INFO, 'GBCHANGE: [3/3] OK ' + l.Id +
                        ' [' + code + '] ' + res.getBody());
                } else if (code == 404 || code == 422) {
                    // No open conversation. Gallabox returns 422 UNPROCESSABLE_ENTITY
                    // ("Conversation that you are trying to assign is not open") when the
                    // 24-hour window has closed, and 404 when the phone has no
                    // conversation at all. The contact upsert in step 1 has already moved
                    // ownership, so neither is an error and neither is persisted - logging
                    // them would flood Whatsapp_Log__c on every routine reassignment.
                    System.debug(LoggingLevel.INFO, 'GBCHANGE: [3/3] no open conversation for ' +
                        l.Id + ' [' + code + '] ' + res.getBody());
                } else {
                    System.debug(LoggingLevel.ERROR, 'GBCHANGE: [3/3] FAILED ' + l.Id +
                        ' [' + code + '] ' + res.getBody() + ' | url: ' + url);
                    errorLogs.add(buildLog(LOG_ASSIGN, l, phoneDigits, code, reqBody, res.getBody()));
                }
            } catch (Exception e) {
                System.debug(LoggingLevel.ERROR,
                    'GBCHANGE: [3/3] EXCEPTION ' + l.Id + ': ' + e.getMessage());
                errorLogs.add(buildLog(LOG_ASSIGN, l, phoneDigits, null, reqBody,
                    'EXCEPTION: ' + e.getMessage()));
            }
        }

        writeLogs(errorLogs);
        System.debug(LoggingLevel.INFO, 'GBCHANGE: execute finished | upserted=' +
            upserted.size() + ' of ' + leads.size() + ' lead(s)');
    }

    /**
     * GET /devapi/accounts/{accountId}/users
     * Returns lowercased email -> Gallabox user id, or null when the call fails.
     */
    private static Map<String, String> fetchGallaboxUsers(Gallabox_Setting__mdt setting) {
        String url = setting.EndPoint3__c + '/' + setting.AccountId__c + '/users';

        HttpRequest req = new HttpRequest();
        req.setEndpoint(url);
        req.setMethod('GET');
        req.setHeader('apiKey', setting.API_Key__c);
        req.setHeader('apiSecret', setting.API_Secret__c);
        req.setHeader('Content-Type', 'application/json');
        req.setTimeout(30000);

        try {
            HttpResponse res = new Http().send(req);
            Integer code = res.getStatusCode();
            if (code < 200 || code >= 300) {
                System.debug(LoggingLevel.ERROR,
                    'GBCHANGE: [2/3] user list failed [' + code + '] ' + res.getBody());
                return null;
            }

            Map<String, String> result = new Map<String, String>();
            for (Object o : (List<Object>) JSON.deserializeUntyped(res.getBody())) {
                Map<String, Object> u = (Map<String, Object>) o;
                String email = (String) u.get('email');
                String gbId  = (String) u.get('id');
                if (String.isNotBlank(email) && String.isNotBlank(gbId)) {
                    result.put(email.toLowerCase(), gbId);
                }
            }
            System.debug(LoggingLevel.INFO,
                'GBCHANGE: [2/3] fetched ' + result.size() + ' Gallabox user(s)');
            return result;

        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR,
                'GBCHANGE: [2/3] user list exception: ' + e.getMessage());
            return null;
        }
    }

    private static void writeLogs(List<Whatsapp_Log__c> errorLogs) {
        if (errorLogs.isEmpty()) return;
        // SYSTEM_MODE so guest-user FLS on Whatsapp_Log__c cannot block the write.
        Database.insert(errorLogs, false, AccessLevel.SYSTEM_MODE);
        System.debug(LoggingLevel.ERROR,
            'GBCHANGE: ' + errorLogs.size() + ' error log(s) written');
    }

    // Mirrors the REQUEST / RESPONSE layout GallaboxAPIHelper writes into
    // Error_Message__c, so all Gallabox integrations read the same way.
    private static Whatsapp_Log__c buildLog(String templateName, Lead l, String phone,
                                            Integer statusCode, String reqBody, String resBody) {
        String message = 'REQUEST: ' + reqBody + '\n\nRESPONSE: ' + resBody;
        if (message.length() > 32000) message = message.substring(0, 32000);

        return new Whatsapp_Log__c(
            Template_Name__c     = templateName,
            Phone__c             = phone,
            Related_Record_Id__c = l.Id,
            Error_Message__c     = message,
            Status_Code__c       = statusCode
        );
    }

    // Contact upsert needs E.164 with the plus sign: +917972797940
    private static String normalizePhone(String raw) {
        String digits = digitsOnly(raw);
        return String.isBlank(digits) ? null : '+' + digits;
    }

    // The assign URL takes bare digits with country code and NO plus sign:
    // 917972797940
    private static String digitsOnly(String raw) {
        if (String.isBlank(raw)) return null;
        String digits = raw.replaceAll('[^0-9]', '');
        if (digits.startsWith('0')) digits = digits.substring(1);
        if (digits.length() == 10) digits = DEFAULT_COUNTRY_CODE + digits;
        if (digits.length() < 11 || digits.length() > 15) return null;
        return digits;
    }
}