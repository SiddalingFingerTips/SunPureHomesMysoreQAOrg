public without sharing class GallaboxConversationAssignQueueable implements Queueable, Database.AllowsCallouts {

    private static final String DEFAULT_COUNTRY_CODE = '91';
    private static final Integer CALLOUT_CAP = 90; // stay under the 100/txn limit

    // Written to Whatsapp_Log__c.Template_Name__c so these rows are
    // distinguishable from template sends and contact upserts.
    private static final String LOG_TEMPLATE_NAME = 'conversation_assign';

    // Per-transaction recursion guard: a Lead is assigned at most once even if
    // other automation (Flows, LeadOwnerUpdateAPI, round-robin) re-updates it.
    private static final Set<Id> ALREADY_ASSIGNED = new Set<Id>();

    private List<Lead> leads;

    public GallaboxConversationAssignQueueable(List<Lead> leads) {
        this.leads = leads;
    }

    /**
     * Entry point from LeadTrigger.
     * oldMap == null  -> after insert (every assigned owner is new)
     * oldMap != null  -> after update (only OwnerId changes qualify)
     */
    public static void assignConversations(List<Lead> newLeads, Map<Id, Lead> oldMap) {
        List<Lead> toAssign = new List<Lead>();

        System.debug(LoggingLevel.INFO, 'GBASSIGN: entered | context=' +
            (oldMap == null ? 'INSERT' : 'UPDATE') + ' | leads=' + newLeads.size());

        for (Lead l : newLeads) {
            if (l.OwnerId == null) continue;
            // Queue owners (00G...) have no Gallabox login - only User owners (005...).
            if (!String.valueOf(l.OwnerId).startsWith('005')) {
                System.debug(LoggingLevel.INFO,
                    'GBASSIGN: skip ' + l.Id + ' - owner is not a User: ' + l.OwnerId);
                continue;
            }
            // Guard 1: on update, only a real OwnerId change qualifies.
            if (oldMap != null && oldMap.get(l.Id).OwnerId == l.OwnerId) {
                System.debug(LoggingLevel.INFO,
                    'GBASSIGN: skip ' + l.Id + ' - OwnerId unchanged');
                continue;
            }
            if (l.Is_Duplicate__c == true) {
                System.debug(LoggingLevel.INFO, 'GBASSIGN: skip ' + l.Id + ' - duplicate lead');
                continue;
            }
            if (String.isBlank(l.Phone)) {
                System.debug(LoggingLevel.INFO, 'GBASSIGN: skip ' + l.Id + ' - blank Phone');
                continue;
            }
            // Guard 2: once per Lead per transaction.
            if (ALREADY_ASSIGNED.contains(l.Id)) {
                System.debug(LoggingLevel.INFO,
                    'GBASSIGN: skip ' + l.Id + ' - already assigned this transaction');
                continue;
            }
            ALREADY_ASSIGNED.add(l.Id);
            toAssign.add(l);
        }

        if (toAssign.isEmpty()) {
            System.debug(LoggingLevel.INFO, 'GBASSIGN: nothing to assign, no job enqueued');
            return;
        }

        // Never let this break the Lead DML.
        if (Limits.getQueueableJobs() >= Limits.getLimitQueueableJobs()) {
            System.debug(LoggingLevel.ERROR, 'GBASSIGN: queueable slots exhausted (' +
                Limits.getQueueableJobs() + '/' + Limits.getLimitQueueableJobs() + ')');
            return;
        }

        try {
            System.enqueueJob(new GallaboxConversationAssignQueueable(toAssign));
            System.debug(LoggingLevel.INFO,
                'GBASSIGN: job enqueued for ' + toAssign.size() + ' lead(s)');
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'GBASSIGN: enqueue skipped: ' + e.getMessage());
        }
    }

    public void execute(QueueableContext ctx) {
        System.debug(LoggingLevel.INFO, 'GBASSIGN: execute started | leads=' + leads.size());

        List<Whatsapp_Log__c> errorLogs = new List<Whatsapp_Log__c>();

        Gallabox_Setting__mdt setting = Gallabox_Setting__mdt.getInstance('Default');
        if (setting == null || String.isBlank(setting.EndPoint3__c)
                            || String.isBlank(setting.AccountId__c)
                            || String.isBlank(setting.Channel_Id__c)) {
            System.debug(LoggingLevel.ERROR,
                'GBASSIGN: EndPoint3__c / AccountId__c / Channel_Id__c not configured');
            return;
        }

        Set<Id> ownerIds = new Set<Id>();
        for (Lead l : leads) ownerIds.add(l.OwnerId);

        // SYSTEM_MODE so the query also works for the site guest user.
        Map<Id, User> owners;
        try {
            owners = new Map<Id, User>(
                (List<User>) Database.query(
                    'SELECT Id, Name, Email FROM User ' +
                    'WHERE Id IN :ownerIds AND IsActive = true',
                    AccessLevel.SYSTEM_MODE
                )
            );
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'GBASSIGN: owner lookup failed: ' + e.getMessage());
            return;
        }

        // STEP 1 - one callout for the whole batch, not one per lead.
        Map<String, String> emailToUserId = fetchGallaboxUsers(setting);
        if (emailToUserId == null) {
            System.debug(LoggingLevel.ERROR,
                'GBASSIGN: user list unavailable, aborting ' + leads.size() + ' assignment(s)');
            return;
        }

        Integer sent = 0;

        // STEP 2 - assign the conversation for each lead.
        for (Lead l : leads) {
            if (sent >= CALLOUT_CAP) {
                System.debug(LoggingLevel.ERROR, 'GBASSIGN: callout cap reached');
                break;
            }

            User owner = owners.get(l.OwnerId);
            if (owner == null || String.isBlank(owner.Email)) {
                System.debug(LoggingLevel.ERROR,
                    'GBASSIGN: skip ' + l.Id + ' - owner missing or has no Email');
                continue;
            }

            String gbUserId = emailToUserId.get(owner.Email.toLowerCase());
            if (String.isBlank(gbUserId)) {
                // The owner has no Gallabox agent account - the real cause of a
                // silently unassigned conversation, so it is persisted.
                String msg = 'No Gallabox user found for owner email: ' + owner.Email;
                System.debug(LoggingLevel.ERROR, 'GBASSIGN: skip ' + l.Id + ' - ' + msg);
                errorLogs.add(buildLog(l, digitsOnly(l.Phone), null, 'lookup', msg));
                continue;
            }

            String phoneDigits = digitsOnly(l.Phone);
            if (String.isBlank(phoneDigits)) {
                System.debug(LoggingLevel.ERROR,
                    'GBASSIGN: skip ' + l.Id + ' - invalid phone: ' + l.Phone);
                continue;
            }

            // .../accounts/{accountId}/conversations/phone/{phone}/assign?channelId={channelId}
            String url = setting.EndPoint3__c + '/' + setting.AccountId__c +
                         '/conversations/phone/' + phoneDigits +
                         '/assign?channelId=' + setting.Channel_Id__c;

            String reqBody = JSON.serialize(new Map<String, Object>{ 'userId' => gbUserId });

            System.debug(LoggingLevel.INFO, 'GBASSIGN: assigning ' + l.Id +
                ' | phone=' + phoneDigits +
                ' | owner=' + owner.Name + ' (' + owner.Email + ')' +
                ' | gbUserId=' + gbUserId);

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
                sent++;
                Integer code = res.getStatusCode();

                if (code >= 200 && code < 300) {
                    System.debug(LoggingLevel.INFO, 'GBASSIGN: OK ' + l.Id +
                        ' [' + code + '] ' + res.getBody());
                } else if (code == 404) {
                    // Expected for a brand-new lead: no WhatsApp conversation exists
                    // yet because the customer has never messaged. Not an error, and
                    // deliberately not persisted so it cannot flood Whatsapp_Log__c.
                    System.debug(LoggingLevel.INFO, 'GBASSIGN: no conversation yet for ' +
                        l.Id + ' [404] ' + res.getBody());
                } else {
                    System.debug(LoggingLevel.ERROR, 'GBASSIGN: FAILED ' + l.Id +
                        ' [' + code + '] ' + res.getBody() + ' | url: ' + url);
                    errorLogs.add(buildLog(l, phoneDigits, code, reqBody, res.getBody()));
                }
            } catch (Exception e) {
                sent++;
                System.debug(LoggingLevel.ERROR,
                    'GBASSIGN: EXCEPTION ' + l.Id + ': ' + e.getMessage());
                errorLogs.add(buildLog(l, phoneDigits, null, reqBody,
                    'EXCEPTION: ' + e.getMessage()));
            }
        }

        if (!errorLogs.isEmpty()) {
            Database.insert(errorLogs, false, AccessLevel.SYSTEM_MODE);
            System.debug(LoggingLevel.ERROR,
                'GBASSIGN: ' + errorLogs.size() + ' error log(s) written');
        }

        System.debug(LoggingLevel.INFO,
            'GBASSIGN: execute finished | callouts=' + sent + ' of ' + leads.size());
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
                    'GBASSIGN: user list failed [' + code + '] ' + res.getBody());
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
                'GBASSIGN: fetched ' + result.size() + ' Gallabox user(s)');
            return result;

        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR,
                'GBASSIGN: user list exception: ' + e.getMessage());
            return null;
        }
    }

    private static Whatsapp_Log__c buildLog(Lead l, String phone, Integer statusCode,
                                            String reqBody, String resBody) {
        String message = 'REQUEST: ' + reqBody + '\n\nRESPONSE: ' + resBody;
        if (message.length() > 32000) message = message.substring(0, 32000);

        return new Whatsapp_Log__c(
            Template_Name__c     = LOG_TEMPLATE_NAME,
            Phone__c             = phone,
            Related_Record_Id__c = l.Id,
            Error_Message__c     = message,
            Status_Code__c       = statusCode
        );
    }

    // The assign URL takes bare digits with country code and NO plus sign
    // (917972797940), unlike the contact upsert which needs +91...
    private static String digitsOnly(String raw) {
        if (String.isBlank(raw)) return null;
        String digits = raw.replaceAll('[^0-9]', '');
        if (digits.startsWith('0')) digits = digits.substring(1);
        if (digits.length() == 10) digits = DEFAULT_COUNTRY_CODE + digits;
        if (digits.length() < 11 || digits.length() > 15) return null;
        return digits;
    }
}