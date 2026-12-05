/**
 * FRESH LEADS ONLY (after insert).
 *
 * Sends the Gallabox contact upsert so the WhatsApp contact exists and carries
 * the round-robin owner as contactOwnerId. Deliberately does NOT attempt a
 * conversation assignment: a brand-new lead has no open conversation, and the
 * Gallabox assign endpoint errors in that state. Owner changes on an existing
 * lead are handled by GallaboxOwnerChangeQueueable.
 */
public without sharing class GallaboxContactOwnerQueueable implements Queueable, Database.AllowsCallouts {

    private static final String DEFAULT_COUNTRY_CODE = '91';
    private static final Integer CALLOUT_CAP = 90; // stay under the 100/txn limit

    // Written to Whatsapp_Log__c.Template_Name__c so these rows are
    // distinguishable from real template sends in the same object.
    private static final String LOG_TEMPLATE_NAME = 'contact_owner_upsert';

    // Per-transaction recursion guard: a Lead is upserted at most once even if
    // other automation (Flows, LeadOwnerUpdateAPI, round-robin) re-inserts it.
    private static final Set<Id> ALREADY_SYNCED = new Set<Id>();

    private List<Lead> leads;

    public GallaboxContactOwnerQueueable(List<Lead> leads) {
        this.leads = leads;
    }

    /**
     * Entry point from LeadTrigger, after insert only.
     * There is no oldMap parameter by design - if you find yourself wanting to
     * pass one, the record is an existing lead and belongs in
     * GallaboxOwnerChangeQueueable instead.
     */
    public static void syncOwners(List<Lead> newLeads) {
        List<Lead> toSync = new List<Lead>();

        System.debug(LoggingLevel.INFO,
            'GBOWNER: syncOwners entered | context=INSERT | leads=' + newLeads.size());

        for (Lead l : newLeads) {
            if (l.OwnerId == null) {
                System.debug(LoggingLevel.INFO, 'GBOWNER: skip ' + l.Id + ' - null OwnerId');
                continue;
            }
            // Queue owners (00G...) have no Gallabox login - only User owners (005...).
            if (!String.valueOf(l.OwnerId).startsWith('005')) {
                System.debug(LoggingLevel.INFO,
                    'GBOWNER: skip ' + l.Id + ' - owner is not a User: ' + l.OwnerId);
                continue;
            }
            if (l.Is_Duplicate__c == true) {
                System.debug(LoggingLevel.INFO, 'GBOWNER: skip ' + l.Id + ' - duplicate lead');
                continue;
            }
            if (String.isBlank(l.Phone)) {
                System.debug(LoggingLevel.INFO, 'GBOWNER: skip ' + l.Id + ' - blank Phone');
                continue;
            }
            // Once per Lead per transaction.
            if (ALREADY_SYNCED.contains(l.Id)) {
                System.debug(LoggingLevel.INFO,
                    'GBOWNER: skip ' + l.Id + ' - already synced this transaction');
                continue;
            }
            ALREADY_SYNCED.add(l.Id);
            toSync.add(l);
            System.debug(LoggingLevel.INFO,
                'GBOWNER: queued ' + l.Id + ' | owner=' + l.OwnerId);
        }

        if (toSync.isEmpty()) {
            System.debug(LoggingLevel.INFO, 'GBOWNER: nothing to sync, no job enqueued');
            return;
        }

        // Never let this sync break the Lead DML. If the transaction has already
        // exhausted its queueable slots, silently skip instead of throwing.
        if (Limits.getQueueableJobs() >= Limits.getLimitQueueableJobs()) {
            System.debug(LoggingLevel.ERROR, 'GBOWNER: queueable slots exhausted (' +
                Limits.getQueueableJobs() + '/' + Limits.getLimitQueueableJobs() +
                ') - sync skipped for ' + toSync.size() + ' lead(s)');
            return;
        }

        try {
            System.enqueueJob(new GallaboxContactOwnerQueueable(toSync));
            System.debug(LoggingLevel.INFO,
                'GBOWNER: job enqueued for ' + toSync.size() + ' lead(s)');
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'GBOWNER: enqueue skipped: ' + e.getMessage());
        }
    }

    public void execute(QueueableContext ctx) {
        System.debug(LoggingLevel.INFO, 'GBOWNER: execute started | leads=' + leads.size());

        // Only failures are persisted; successful upserts stay in the debug log.
        List<Whatsapp_Log__c> errorLogs = new List<Whatsapp_Log__c>();

        Set<Id> ownerIds = new Set<Id>();
        for (Lead l : leads) ownerIds.add(l.OwnerId);

        // SYSTEM_MODE so the query also works when the enqueuing user is the site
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
                'GBOWNER: resolved ' + owners.size() + ' of ' + ownerIds.size() + ' owner(s)');
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'GBOWNER: owner lookup failed: ' + e.getMessage());
            return;
        }

        Gallabox_Setting__mdt setting = Gallabox_Setting__mdt.getInstance('Default');
        if (setting == null || String.isBlank(setting.EndPoint2__c)) {
            System.debug(LoggingLevel.ERROR,
                'GBOWNER: EndPoint2__c not configured on Gallabox_Setting__mdt Default');
            return;
        }
        System.debug(LoggingLevel.INFO, 'GBOWNER: endpoint=' + setting.EndPoint2__c);

        Integer sent = 0;

        for (Lead l : leads) {
            if (sent >= CALLOUT_CAP) {
                System.debug(LoggingLevel.ERROR,
                    'GBOWNER: callout cap ' + CALLOUT_CAP + ' reached, remaining leads skipped');
                break;
            }

            User owner = owners.get(l.OwnerId);
            if (owner == null) {
                System.debug(LoggingLevel.ERROR, 'GBOWNER: skip ' + l.Id +
                    ' - owner ' + l.OwnerId + ' not found or inactive');
                continue;
            }
            if (String.isBlank(owner.Email)) {
                System.debug(LoggingLevel.ERROR, 'GBOWNER: skip ' + l.Id +
                    ' - owner ' + owner.Name + ' has no Email');
                continue;
            }

            String phone = normalizePhone(l.Phone);
            if (String.isBlank(phone)) {
                System.debug(LoggingLevel.ERROR,
                    'GBOWNER: skip ' + l.Id + ' - invalid phone: ' + l.Phone);
                continue;
            }

            String leadName = String.isNotBlank(l.FirstName)
                              ? l.FirstName + ' ' + l.LastName : l.LastName;

            System.debug(LoggingLevel.INFO, 'GBOWNER: sending ' + l.Id +
                ' | name=' + leadName +
                ' | phone=' + l.Phone + ' -> ' + phone +
                ' | owner=' + owner.Name + ' | contactOwnerId=' + owner.Email);

            Map<String, Object> body = new Map<String, Object>{
                'name'           => leadName,
                'phone'          => new List<String>{ phone },
                'contactOwnerId' => owner.Email
            };
            String reqBody = JSON.serialize(body);
            System.debug(LoggingLevel.INFO, 'GBOWNER: payload: ' + reqBody);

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
                sent++;
                Integer code = res.getStatusCode();
                if (code >= 200 && code < 300) {
                    // Gallabox echoes the contactId and the resolved owner here -
                    // the only real proof the agent email matched a Gallabox login.
                    System.debug(LoggingLevel.INFO, 'GBOWNER: OK ' + l.Id +
                        ' [' + code + '] response: ' + res.getBody());
                } else {
                    System.debug(LoggingLevel.ERROR,
                        'GBOWNER: FAILED ' + l.Id + ' [' + code + '] ' +
                        res.getBody() + ' | payload: ' + reqBody);
                    errorLogs.add(buildLog(l, phone, code, reqBody, res.getBody()));
                }
            } catch (Exception e) {
                sent++;
                System.debug(LoggingLevel.ERROR,
                    'GBOWNER: EXCEPTION ' + l.Id + ': ' + e.getMessage() +
                    ' | payload: ' + reqBody);
                errorLogs.add(buildLog(l, phone, null, reqBody, 'EXCEPTION: ' + e.getMessage()));
            }
        }

        if (!errorLogs.isEmpty()) {
            // SYSTEM_MODE so guest-user FLS on Whatsapp_Log__c cannot block the
            // log write, matching GallaboxLeadCreationQueueable.
            Database.insert(errorLogs, false, AccessLevel.SYSTEM_MODE);
            System.debug(LoggingLevel.ERROR,
                'GBOWNER: ' + errorLogs.size() + ' error log(s) written');
        }

        System.debug(LoggingLevel.INFO,
            'GBOWNER: execute finished | callouts=' + sent + ' of ' + leads.size() + ' lead(s)');
    }

    // Mirrors the REQUEST / RESPONSE layout GallaboxAPIHelper writes into
    // Error_Message__c, so both integrations read the same way in the log list.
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

    // Gallabox expects E.164 with the plus sign:
    // Strips spaces/dashes/brackets, drops a leading 0, adds 91 for bare 10-digit numbers.
    private static String normalizePhone(String raw) {
        if (String.isBlank(raw)) return null;
        String digits = raw.replaceAll('[^0-9]', '');
        if (digits.startsWith('0')) digits = digits.substring(1);
        if (digits.length() == 10) digits = DEFAULT_COUNTRY_CODE + digits;
        if (digits.length() < 11 || digits.length() > 15) return null;
        return '+' + digits;
    }
}