@RestResource(urlMapping='/gallabox/sitevisit')
global without sharing class GallaboxSiteVisitCreate {

    /**
     * Creates a Site Visit for an existing Lead from the Gallabox WhatsApp AI bot.
     *
     * Body:
     * {
     *   "LeadId":        "00QC100000IWhM1MAL",
     *   "ProjectName":   "RARE EARTH",                // queried -> Project__c lookup
     *   "ScheduledDate": "2026-08-05 11:30",          // IST
     *   "AgentEmail":    "priya.sales@sunpurehomes.com", // optional -> OwnerId
     *   "Remarks":       "customer prefers morning"   // optional
     * }
     *
     * Field behaviour:
     *   Status__c            hardcoded 'Scheduled'
     *   Visit_Type__c        'First Visit' when the Lead has no Site Visit yet,
     *                        otherwise 'Revisit'
     *   Phone__c / Email__c  copied from the Lead (payload can override)
     *   Project__c           from ProjectName, else inherited from the Lead
     *   OwnerId              the User matching AgentEmail; when absent or
     *                        unresolvable it falls back to the Lead's owner so
     *                        the visit never sits with the integration user
     *   Visit_Number__c      left alone - existing org automation owns it
     *
     * Idempotency key: Lead__c + Project__c + the scheduled minute. All three
     * must match for a post to be treated as a repeat. A second visit for the
     * SAME Lead at the SAME time but a DIFFERENT project is a new record.
     *
     * Concurrency: the parent Lead row is locked with FOR UPDATE before the
     * idempotency check runs. The duplicate check is a read-then-write, so
     * without that lock two simultaneous posts both see "no existing visit"
     * and both insert. Locking the Lead serialises them instead.
     *
     * HTTP status codes are chosen so a retrying caller can never create a
     * duplicate Site Visit:
     *   400/404 - bad payload or missing parent  (retry fails identically, safe)
     *   500     - nothing was written            (retry is wanted, safe)
     *   200     - visit was written, already existed, or a sibling request is
     *             writing it (retry would duplicate, so never signal failure)
     * Always read the "status" key in the body, not just the HTTP code.
     *
     * ScheduledDate accepted formats (all read as IST):
     *   "2026-08-05 11:30"      "2026-08-05 11:30:00"     "2026-08-05T11:30:00"
     *   "05-08-2026 11:30"      "2026-08-05 11:30 AM"     "2026-08-05"
     * Or send the parts separately: "ScheduledDate":"2026-08-05","ScheduledTime":"11:30"
     */

    private static final String  STATUS_SCHEDULED   = 'Scheduled';
    private static final String  VISIT_TYPE_FIRST   = 'First Visit';
    private static final String  VISIT_TYPE_REVISIT = 'Revisit';
    private static final Integer IST_OFFSET_MINUTES = 330;   // +05:30

    // Control characters other than newline. n8n and Gallabox both pass trailing
    // \n or \r inside values (AgentEmail especially), which silently breaks
    // exact-match lookups and is invalid inside a JSON string.
    private static final String CTRL_CHARS = '[\\x00-\\x09\\x0B-\\x1F\\x7F]';

    @HttpPost
    global static void createSiteVisit() {
        RestRequest  req = RestContext.request;
        RestResponse res = RestContext.response;
        String requestBody = '';

        // Set the moment the insert succeeds. If anything after that point
        // throws, the record is committed and the caller must NOT retry.
        Id savedVisitId = null;

        try {
            requestBody = req.requestBody != null ? req.requestBody.toString() : '';
            if (String.isBlank(requestBody)) {
                respond(res, 400, new Map<String, Object>{
                    'status' => 'error', 'retryable' => false,
                    'message' => 'Empty request body'}, requestBody);
                return;
            }

            Object parsed;
            try {
                parsed = JSON.deserializeUntyped(requestBody);
            } catch (Exception je) {
                respond(res, 400, new Map<String, Object>{
                    'status' => 'error', 'retryable' => false,
                    'message' => 'Malformed JSON body: ' + je.getMessage()}, requestBody);
                return;
            }
            if (!(parsed instanceof Map<String, Object>)) {
                respond(res, 400, new Map<String, Object>{
                    'status' => 'error', 'retryable' => false,
                    'message' => 'Body must be a JSON object'}, requestBody);
                return;
            }
            Map<String, Object> p = normalizeKeys((Map<String, Object>) parsed);

            String leadIdIn  = pick(p, 'leadid,lead,leadrecordid,sfleadid');
            String phoneIn   = pick(p, 'phonenumber,phone,mobile,whatsappnumber');
            String emailIn   = pick(p, 'emailid,email,emailaddress');
            String projectIn = pick(p, 'projectname,project');
            String dateIn    = pick(p, 'scheduleddate,scheduleddatetime,visitdate,sitevisitdate,datetime,date');
            String timeIn    = pick(p, 'scheduledtime,visittime,sitevisittime,time');
            String remarksIn = pickMultiline(p, 'remarks,notes,comments,description,sitevisitremarks');
            String agentIn   = pick(p, 'agentemail,agent,agentmail,assignto,assignedto,owneremail,ownermail,salesagentemail,rmemail');

            // Emails must never carry embedded whitespace.
            emailIn = stripAllWhitespace(emailIn);
            agentIn = stripAllWhitespace(agentIn);
            leadIdIn = stripAllWhitespace(leadIdIn);

            // -- Resolve the Lead: Id preferred, phone as fallback --------
            Lead ld = findLead(leadIdIn, phoneIn);
            if (ld == null) {
                String msg = String.isNotBlank(leadIdIn)
                    ? 'Lead not found for Id: ' + leadIdIn
                    : 'Provide a valid LeadId (or PhoneNumber of an existing Lead)';
                respond(res, 404, new Map<String, Object>{
                    'status' => 'error', 'retryable' => false, 'message' => msg}, requestBody);
                return;
            }

            // -- Scheduled date/time (IST) --------------------------------
            Datetime scheduled = parseIstDatetime(dateIn, timeIn);
            if (scheduled == null) {
                respond(res, 400, new Map<String, Object>{
                    'status'    => 'error',
                    'retryable' => false,
                    'message'   => 'ScheduledDate could not be parsed or is not a real calendar '
                                 + 'date. Use "yyyy-MM-dd HH:mm" (IST).'
                }, requestBody);
                return;
            }

            // -- Serialise concurrent posts for this Lead -----------------
            // The duplicate check below is a read-then-write. Locking the parent
            // Lead makes a second simultaneous request wait for this one to
            // commit, so it sees the visit and returns action = existing rather
            // than inserting a second copy.
            try {
                List<Lead> lock = [SELECT Id FROM Lead WHERE Id = :ld.Id LIMIT 1 FOR UPDATE];
                if (lock.isEmpty()) {
                    respond(res, 404, new Map<String, Object>{
                        'status' => 'error', 'retryable' => false,
                        'message' => 'Lead no longer accessible: ' + ld.Id}, requestBody);
                    return;
                }
            } catch (Exception lockEx) {
                logError('Lock wait on Lead ' + ld.Id + ': ' + lockEx.getMessage(),
                         requestBody, '200');
                respond(res, 200, new Map<String, Object>{
                    'status'  => 'conflict',
                    'leadId'  => ld.Id,
                    'message' => 'Another request for this Lead is in progress; that request '
                               + 'will persist the visit. Do not retry.'
                }, null);
                return;
            }

            // -- Project: explicit name wins, else inherit from the Lead --
            Id projectId;
            String projectResolved;
            if (String.isNotBlank(projectIn)) {
                String pn = projectIn.trim();
                List<Project__c> projects = [
                    SELECT Id, Name FROM Project__c WHERE Name = :pn LIMIT 1
                ];
                if (projects.isEmpty()) {
                    respond(res, 404, new Map<String, Object>{
                        'status' => 'error', 'retryable' => false,
                        'message' => 'Project not found: ' + pn}, requestBody);
                    return;
                }
                projectId       = projects[0].Id;
                projectResolved = projects[0].Name;
            } else if (ld.Project__c != null) {
                projectId       = ld.Project__c;
                projectResolved = ld.Project__r.Name;
            } else {
                respond(res, 400, new Map<String, Object>{
                    'status'    => 'error',
                    'retryable' => false,
                    'message'   => 'ProjectName is required (the Lead has no Project either)'
                }, requestBody);
                return;
            }

            // -- First Visit vs Revisit, decided on existing Site Visits --
            Integer priorVisits = [
                SELECT COUNT() FROM Site_Visit__c WHERE Lead__c = :ld.Id
            ];
            String visitType = (priorVisits == 0) ? VISIT_TYPE_FIRST : VISIT_TYPE_REVISIT;

            // -- Idempotency: same Lead + same PROJECT + same slot ---------
            // Project__c is part of the key. The same customer can legitimately
            // book two different projects in one conversation, so a visit to a
            // different project is a new record, not a duplicate.
            // Matched across the whole minute, because "11:30" and "11:30:45"
            // are different instants but the same appointment.
            Datetime winStart = scheduled.addSeconds(-59);
            Datetime winEnd   = scheduled.addSeconds(59);
            List<Site_Visit__c> dup = [
                SELECT Id, Name, Visit_Type__c, Scheduled_Date_Time__c,
                       Project__c, Project__r.Name
                FROM Site_Visit__c
                WHERE Lead__c = :ld.Id
                  AND Project__c = :projectId
                  AND Scheduled_Date_Time__c >= :winStart
                  AND Scheduled_Date_Time__c <= :winEnd
                ORDER BY CreatedDate ASC
                LIMIT 1
            ];
            if (!dup.isEmpty()) {
                respond(res, 200, new Map<String, Object>{
                    'status'        => 'success',
                    'action'        => 'existing',
                    'siteVisitId'   => dup[0].Id,
                    'siteVisitName' => dup[0].Name,
                    'leadId'        => ld.Id,
                    'project'       => dup[0].Project__r.Name,
                    'projectId'     => dup[0].Project__c,
                    'scheduled'     => istString(dup[0].Scheduled_Date_Time__c),
                    'visitType'     => dup[0].Visit_Type__c,
                    'visitStatus'   => STATUS_SCHEDULED,
                    'priorVisits'   => priorVisits
                }, null);
                return;
            }

            // -- Build the record ----------------------------------------
            // Phone/Email default to the Lead's values so the visit record is
            // self-contained; a payload value overrides when supplied.
            String phoneVal = String.isNotBlank(phoneIn)
                ? phoneIn.trim()
                : (String.isNotBlank(ld.Phone) ? ld.Phone : ld.MobilePhone);
            String emailVal = String.isNotBlank(emailIn) ? emailIn : ld.Email;

            // Owner: AgentEmail first, then the Lead's owner (only when that
            // owner is a User - a queue-owned Lead cannot pass its Id here).
            Id     ownerId       = null;
            String ownerSource   = null;
            String agentResolved = null;
            if (String.isNotBlank(agentIn)) {
                String ae = agentIn;
                List<User> agents = [
                    SELECT Id, Email FROM User
                    WHERE IsActive = true AND (Email = :ae OR Username = :ae)
                    ORDER BY LastModifiedDate DESC
                    LIMIT 1
                ];
                if (!agents.isEmpty()) {
                    ownerId       = agents[0].Id;
                    agentResolved = agents[0].Email;
                    ownerSource   = 'agent_email';
                }
            }
            if (ownerId == null && ld.OwnerId != null
                && String.valueOf(ld.OwnerId).startsWith('005')) {
                ownerId     = ld.OwnerId;
                ownerSource = 'lead_owner';
            }

            Site_Visit__c sv = new Site_Visit__c();
            sv.Lead__c                 = ld.Id;
            if (ownerId != null) sv.OwnerId = ownerId;
            sv.Project__c              = projectId;
            sv.Scheduled_Date_Time__c  = scheduled;
            sv.Status__c               = STATUS_SCHEDULED;
            sv.Visit_Type__c           = visitType;
            if (String.isNotBlank(phoneVal))  sv.Phone__c = truncate(phoneVal, 40);
            if (String.isNotBlank(emailVal))  sv.Email__c = truncate(emailVal, 80);
            if (String.isNotBlank(remarksIn)) {
                sv.Site_Visit_Remarks__c = truncate(remarksIn.trim(), 32000);
            }

            Database.SaveResult sr = Database.insert(sv, false);
            if (!sr.isSuccess()) {
                Boolean lockConflict = false;
                String dmlErrors = '';
                for (Database.Error err : sr.getErrors()) {
                    if (err.getStatusCode() == StatusCode.UNABLE_TO_LOCK_ROW) lockConflict = true;
                    List<String> flds = err.getFields();
                    dmlErrors += 'StatusCode: ' + err.getStatusCode()
                              +  ' | Message: ' + err.getMessage()
                              +  ' | Fields: '  + (flds == null || flds.isEmpty()
                                                   ? '-' : String.join(flds, ',')) + '\n';
                }
                logError('DML failed on Site_Visit__c insert:\n' + dmlErrors,
                         requestBody, lockConflict ? '200' : '500');

                if (lockConflict) {
                    respond(res, 200, new Map<String, Object>{
                        'status'  => 'conflict',
                        'leadId'  => ld.Id,
                        'message' => 'Row locked by a concurrent request. Do not retry.'}, null);
                } else {
                    respond(res, 500, new Map<String, Object>{
                        'status'    => 'error',
                        'retryable' => true,
                        'message'   => 'Site Visit insert failed: ' + dmlErrors}, null);
                }
                return;
            }

            savedVisitId = sr.getId();

            // Read back the auto-number so the bot can quote it to the customer
            String visitName;
            try {
                List<Site_Visit__c> back = [
                    SELECT Name FROM Site_Visit__c WHERE Id = :savedVisitId LIMIT 1
                ];
                if (!back.isEmpty()) visitName = back[0].Name;
            } catch (Exception ignored) { /* name is cosmetic */ }

            respond(res, 200, new Map<String, Object>{
                'status'        => 'success',
                'action'        => 'created',
                'siteVisitId'   => savedVisitId,
                'siteVisitName' => visitName,
                'leadId'        => ld.Id,
                'project'       => projectResolved,
                'scheduled'     => istString(scheduled),
                'visitType'     => visitType,
                'visitStatus'   => STATUS_SCHEDULED,
                'phone'         => phoneVal,
                'email'         => emailVal,
                'ownerId'       => ownerId,
                'ownerSource'   => ownerSource,
                'agentEmail'    => agentResolved,
                'priorVisits'   => priorVisits
            }, null);

        } catch (Exception e) {
            String errorDetails = 'Type: '      + e.getTypeName()
                                + '\nMessage: ' + e.getMessage()
                                + '\nLine: '    + e.getLineNumber()
                                + '\nStack: '   + e.getStackTraceString();
            logError(errorDetails, requestBody, savedVisitId == null ? '500' : '200');

            if (savedVisitId != null) {
                // The visit is committed. Reporting failure here is what causes
                // duplicate Site Visits, because the caller retries a request
                // that already succeeded.
                respond(res, 200, new Map<String, Object>{
                    'status'      => 'success_with_warning',
                    'action'      => 'created',
                    'siteVisitId' => savedVisitId,
                    'message'     => 'Site Visit saved. Post-save step failed: '
                                   + e.getMessage() + ' Do not retry.'}, null);
            } else {
                respond(res, 500, new Map<String, Object>{
                    'status'    => 'error',
                    'retryable' => true,
                    'message'   => e.getMessage()}, null);
            }
        }
    }

    // -------------------------- helpers --------------------------

    private static Lead findLead(String leadIdIn, String phoneIn) {
        if (String.isNotBlank(leadIdIn)) {
            String lid = leadIdIn.trim();
            if (lid.length() == 15 || lid.length() == 18) {
                try {
                    Id parsedId = Id.valueOf(lid);
                    if (parsedId.getSobjectType() == Lead.SObjectType) {
                        List<Lead> l = [
                            SELECT Id, OwnerId, Phone, MobilePhone, Email,
                                   Project__c, Project__r.Name
                            FROM Lead WHERE Id = :parsedId LIMIT 1
                        ];
                        if (!l.isEmpty()) return l[0];
                    }
                } catch (Exception ignored) { /* fall through */ }
            }
            return null;   // an Id was supplied but it is not a usable Lead Id
        }

        if (String.isBlank(phoneIn)) return null;

        String digits = phoneIn.replaceAll('[^0-9]', '');
        if (digits.length() < 10) return null;
        String last10 = digits.substring(digits.length() - 10);

        // Pass 1: exact match on the formats a phone is actually stored in.
        // The Phone / MobilePhone indexes can serve this. The old trailing-digit
        // LIKE forced a full table scan on every single request.
        Set<String> phoneKeys = new Set<String>{
            last10, '+91' + last10, '91' + last10, '0' + last10,
            '+' + digits, digits, phoneIn.trim()
        };
        phoneKeys.remove(null);
        phoneKeys.remove('');

        List<Lead> l = [
            SELECT Id, CreatedDate, OwnerId, Phone, MobilePhone, Email,
                   Project__c, Project__r.Name
            FROM Lead
            WHERE IsConverted = false
              AND (Phone IN :phoneKeys OR MobilePhone IN :phoneKeys)
            LIMIT 5
        ];

        // Pass 2: only when pass 1 misses, so the expensive scan stops being
        // the default path.
        if (l.isEmpty()) {
            String phoneLk = '%' + last10;
            l = [
                SELECT Id, CreatedDate, OwnerId, Phone, MobilePhone, Email,
                       Project__c, Project__r.Name
                FROM Lead
                WHERE IsConverted = false
                  AND (Phone LIKE :phoneLk OR MobilePhone LIKE :phoneLk)
                LIMIT 5
            ];
        }

        Lead newest = null;
        for (Lead cand : l) {
            if (newest == null || cand.CreatedDate > newest.CreatedDate) newest = cand;
        }
        return newest;
    }

    /** Parses an IST date/time into the correct UTC Datetime. */
    private static Datetime parseIstDatetime(String dateIn, String timeIn) {
        if (String.isBlank(dateIn)) return null;
        String s = dateIn.trim().replace('T', ' ').replace('/', '-');

        // strip a trailing zone marker - the value is treated as IST regardless
        s = s.replaceAll('(?i)\\s*(z|[+-][0-9]{2}:?[0-9]{2})$', '').trim();

        // \\s+ not ' ' : Apex split is regex-based, so a double space with a
        // literal space delimiter yields an empty element and loses the time.
        List<String> parts = s.split('\\s+');
        String datePart    = parts[0];
        String timePart    = parts.size() > 1 ? parts[1] : null;
        if (parts.size() > 2) timePart += ' ' + parts[2];              // "11:30 AM"
        if (String.isBlank(timePart) && String.isNotBlank(timeIn)) timePart = timeIn.trim();

        List<String> d = datePart.split('-');
        if (d.size() != 3) return null;

        Integer yy, mm, dd;
        try {
            if (d[0].length() == 4) {                 // yyyy-MM-dd
                yy = Integer.valueOf(d[0]); mm = Integer.valueOf(d[1]); dd = Integer.valueOf(d[2]);
            } else {                                   // dd-MM-yyyy
                dd = Integer.valueOf(d[0]); mm = Integer.valueOf(d[1]); yy = Integer.valueOf(d[2]);
            }
        } catch (Exception e) { return null; }

        Integer hh = 0, mi = 0, ss = 0;
        if (String.isNotBlank(timePart)) {
            String tp = timePart.toUpperCase();
            Boolean isPm = tp.contains('PM');
            Boolean isAm = tp.contains('AM');
            tp = tp.replaceAll('[^0-9:]', '');
            List<String> t = tp.split(':');
            try {
                hh = Integer.valueOf(t[0]);
                if (t.size() > 1) mi = Integer.valueOf(t[1]);
                if (t.size() > 2) ss = Integer.valueOf(t[2]);
            } catch (Exception e) { return null; }
            if (isPm && hh < 12) hh += 12;
            if (isAm && hh == 12) hh = 0;
        }

        if (hh > 23 || mi > 59 || ss > 59) return null;

        // Real calendar check. Date.newInstance(2026, 2, 30) does NOT throw -
        // it rolls forward to 2 March - so the components are compared back.
        Date chk;
        try { chk = Date.newInstance(yy, mm, dd); } catch (Exception e) { return null; }
        if (chk.year() != yy || chk.month() != mm || chk.day() != dd) return null;

        // Build in GMT then shift back by the IST offset, so the stored UTC
        // instant is correct whatever timezone the integration user has.
        return Datetime.newInstanceGmt(yy, mm, dd, hh, mi, ss)
                       .addMinutes(-IST_OFFSET_MINUTES);
    }

    private static String istString(Datetime utc) {
        if (utc == null) return null;
        return utc.addMinutes(IST_OFFSET_MINUTES).formatGmt('yyyy-MM-dd HH:mm') + ' IST';
    }

    private static Map<String, Object> normalizeKeys(Map<String, Object> raw) {
        Map<String, Object> out = new Map<String, Object>();
        for (String k : raw.keySet()) {
            out.put(k.toLowerCase().replaceAll('[^a-z0-9]', ''), raw.get(k));
        }
        return out;
    }

    /** First non-blank value among a comma-separated list of normalized aliases.
     *  Control characters are stripped: a stray \n or \r from the caller is the
     *  most common cause of a value that looks correct but will not match. */
    private static String pick(Map<String, Object> p, String aliasCsv) {
        String s = pickMultiline(p, aliasCsv);
        if (s == null) return null;
        s = s.replaceAll('[\\n\\r]', ' ').replaceAll('\\s+', ' ').trim();
        return String.isBlank(s) ? null : s;
    }

    /** Same as pick() but newlines survive, for remark/summary style fields. */
    private static String pickMultiline(Map<String, Object> p, String aliasCsv) {
        for (String k : aliasCsv.split(',')) {
            Object o = p.get(k.trim());
            if (o == null) continue;
            String s = String.valueOf(o).replaceAll(CTRL_CHARS, ' ').trim();
            if (String.isBlank(s) || s.equalsIgnoreCase('null')
                || s.equalsIgnoreCase('skip') || s.equalsIgnoreCase('n/a')) continue;
            return s;
        }
        return null;
    }

    private static String stripAllWhitespace(String s) {
        if (String.isBlank(s)) return null;
        String out = s.replaceAll('\\s+', '');
        return String.isBlank(out) ? null : out;
    }

    /** Single exit point for every response, so Content-Type is always set and
     *  a serialization failure can never leave the caller with an empty body. */
    private static void respond(RestResponse res, Integer code,
                                Map<String, Object> body, String logPayload) {
        if (code >= 400 && logPayload != null) {
            logError(String.valueOf(body.get('message')), logPayload, String.valueOf(code));
        }
        res.statusCode = code;
        res.addHeader('Content-Type', 'application/json; charset=UTF-8');
        try {
            res.responseBody = Blob.valueOf(JSON.serialize(body));
        } catch (Exception se) {
            Object svid = body.get('siteVisitId');
            res.responseBody = Blob.valueOf(
                '{"status":"unknown","siteVisitId":'
                + (svid == null ? 'null' : '"' + svid + '"')
                + ',"message":"Response could not be serialized."}'
            );
        }
    }

    private static void logError(String errorMessage, String jsonPayload, String statusCode) {
        try {
            Integration_Log__c log = new Integration_Log__c();
            log.Apex_Class__c    = 'GallaboxSiteVisitCreate';
            log.Status_Code__c   = statusCode;
            log.Error_Message__c = truncate(errorMessage, 32768);
            log.JSON__c          = truncate(jsonPayload,  32768);
            insert log;
        } catch (Exception logEx) {
            System.debug(LoggingLevel.ERROR,
                'Failed to insert Integration_Log__c: ' + logEx.getMessage()
                + '\nOriginal Error: ' + errorMessage);
        }
    }

    private static String truncate(String s, Integer max) {
        if (s == null) return null;
        return s.length() > max ? s.substring(0, max) : s;
    }
}