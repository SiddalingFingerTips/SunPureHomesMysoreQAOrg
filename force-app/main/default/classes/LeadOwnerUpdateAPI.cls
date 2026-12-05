@RestResource(urlMapping='/LeadOwnerUpdate/*')
global without sharing class LeadOwnerUpdateAPI {

    private static Map<String, Schema.DescribeFieldResult> DFR_CACHE =
        new Map<String, Schema.DescribeFieldResult>();

    // Control characters other than newline — n8n often passes a trailing \n
    // inside a value (AgentEmail especially).
    private static final String CTRL_CHARS = '[\\x00-\\x09\\x0B-\\x1F\\x7F]';

    private static final Integer DESC_MAX = 32000;

    global class Res {
        global Boolean success;
        global String  message;
        global String  leadId;
        global String  ownerId;
        global String  ownerEmail;
        global Boolean ownerAssigned;
        global Integer siteVisitsUpdated;
        global String  project;
        global String  projectId;
        global Boolean projectMatched;
        global List<String> fieldsUpdated;
        global List<String> unmapped;
    }

    @HttpPost
    global static Res updateOwner() {

        Res r = new Res();
        r.ownerAssigned     = false;
        r.siteVisitsUpdated = 0;
        r.projectMatched    = false;
        r.fieldsUpdated     = new List<String>();
        r.unmapped          = new List<String>();

        String requestBody = '';

        try {
            requestBody = RestContext.request.requestBody != null
                        ? RestContext.request.requestBody.toString() : '';
            if (String.isBlank(requestBody)) return fail(r, 'Empty request body', requestBody);

            Object parsed;
            try {
                parsed = JSON.deserializeUntyped(requestBody);
            } catch (Exception je) {
                return fail(r, 'Malformed JSON body: ' + je.getMessage(), requestBody);
            }
            if (!(parsed instanceof Map<String, Object>)) {
                return fail(r, 'Body must be a JSON object', requestBody);
            }
            Map<String, Object> p = normalizeKeys((Map<String, Object>) parsed);

            /* -- Read values: same alias sets as GallaboxLeadCreate -- */
            String agentEmail   = pick(p, 'agentemail,agent,agentmail,assignto,assignedto,owneremail,ownermail,salesagentemail,rmemail');
            String leadIdRaw    = pick(p, 'leadid,lead,recordid');
            String email        = pick(p, 'emailid,email,emailaddress');
            String projectName  = pick(p, 'projectname,project');
            String subSource    = pick(p, 'source,subsource,leadsubsource,heardfrom,wheredidyouhear,channel,campaign');
            String propertyType = pick(p, 'propertytype,lookingfor,interest,interestedin,type,requirementtype');
            String purpose      = pick(p, 'purpose,requirement,buyingpurpose,intent,lookingforpurpose');
            String budget       = pick(p, 'budget,pricerange,plannedbudget,budgetrange');
            String timeline     = pick(p, 'timeline,timelinetobuy,purchasetimeline,planningtobuy,buytimeline');
            String city         = pick(p, 'city,cityname,currentcity');
            String altPhone     = pick(p, 'alternatenumber,alternatephone,alternatemobile,secondarynumber,mobilephone,altnumber');
            String notes        = pickMultiline(p, 'notes,remarks,chatsummary,description,othersource,sourceother,comments');

            email      = stripAllWhitespace(email);
            agentEmail = stripAllWhitespace(agentEmail);

            // leadId is the ONLY required field. agentEmail is optional — the
            // vendor omits the key entirely when no agent is assigned yet, and
            // a details-only update must still succeed.
            if (String.isBlank(leadIdRaw)) return fail(r, 'leadId is required', requestBody);

            Id leadId;
            try { leadId = (Id) leadIdRaw; }
            catch (Exception e) { return fail(r, 'Invalid leadId: ' + leadIdRaw, requestBody); }
            if (leadId.getSObjectType() != Lead.SObjectType) {
                return fail(r, 'Id is not a Lead: ' + leadIdRaw, requestBody);
            }

            List<Lead> leads = [
                SELECT Id, OwnerId, IsConverted, Description
                FROM Lead
                WHERE Id = :leadId
                LIMIT 1
            ];
            if (leads.isEmpty())      return fail(r, 'Lead not found: ' + leadIdRaw, requestBody);
            if (leads[0].IsConverted) return fail(r, 'Lead already converted: ' + leadIdRaw, requestBody);

            r.leadId = leadId;

            /* -- Resolve owner ONLY when an agent email was supplied -------
             * An unknown agent email is reported in `unmapped` rather than
             * failing the call, so the field updates below still land. */
            Id newOwnerId;
            if (String.isNotBlank(agentEmail)) {
                String ae = agentEmail;
                List<User> usrs = [
                    SELECT Id, Email
                    FROM User
                    WHERE IsActive = true
                      AND (Email = :ae OR Username = :ae)
                    ORDER BY LastModifiedDate DESC
                    LIMIT 1
                ];
                if (usrs.isEmpty()) {
                    r.unmapped.add('Agent email not found, owner unchanged: ' + ae);
                } else {
                    newOwnerId    = usrs[0].Id;
                    r.ownerId     = newOwnerId;
                    r.ownerEmail  = usrs[0].Email;
                }
            }

            /* -- Build the update -- */
            Lead ld = new Lead(Id = leadId);
            Boolean changed = false;

            if (newOwnerId != null && leads[0].OwnerId != newOwnerId) {
                ld.OwnerId        = newOwnerId;
                ld.Assign_To__c   = newOwnerId;
                ld.Round_Robin__c = false;
                changed = true;
                r.ownerAssigned = true;
                r.fieldsUpdated.add('OwnerId');
            }

            if (String.isNotBlank(email)) {
                ld.Email = truncate(email, 80);
                changed = true; r.fieldsUpdated.add('Email');
            }
            if (String.isNotBlank(altPhone)) {
                ld.MobilePhone = truncate(altPhone.trim(), 40);
                changed = true; r.fieldsUpdated.add('MobilePhone');
            }
            if (String.isNotBlank(city)) {
                ld.City__c = truncate(city.trim(), 50);
                changed = true; r.fieldsUpdated.add('City__c');
            }
            if (String.isNotBlank(budget)) {
                ld.Price_Range__c = truncate(budget.trim(), 255);
                changed = true; r.fieldsUpdated.add('Price_Range__c');
            }

            String cleanType = stripEmoji(propertyType);
            if (String.isNotBlank(cleanType)) {
                ld.Property_Type__c = truncate(cleanType, 255);
                changed = true; r.fieldsUpdated.add('Property_Type__c');

                if (cleanType.toLowerCase().contains('plot') && String.isNotBlank(budget)) {
                    ld.Plot_Range__c = truncate(budget.trim(), 255);
                    r.fieldsUpdated.add('Plot_Range__c');
                }
            }

            /* -- Picklists: unmatched restricted values fall through to notes -- */
            String v = resolvePicklist('Timeline_to_Buy__c', timeline);
            if (v != null) {
                ld.Timeline_to_Buy__c = v;
                changed = true; r.fieldsUpdated.add('Timeline_to_Buy__c');
            } else if (String.isNotBlank(timeline)) {
                r.unmapped.add('Timeline: ' + timeline.trim());
            }

            v = resolvePicklist('Purpose_of_Purchase__c', purpose);
            if (v != null) {
                ld.Purpose_of_Purchase__c = v;
                changed = true; r.fieldsUpdated.add('Purpose_of_Purchase__c');
            } else if (String.isNotBlank(purpose)) {
                r.unmapped.add('Purpose: ' + purpose.trim());
            }

            v = resolvePicklist('Lead_Sub_Source__c', subSource);
            if (v != null) {
                ld.Lead_Sub_Source__c = v;
                changed = true; r.fieldsUpdated.add('Lead_Sub_Source__c');
            } else if (String.isNotBlank(subSource)) {
                r.unmapped.add('Heard from: ' + subSource.trim());
            }

            /* -- Project: name -> lookup -- */
            if (String.isNotBlank(projectName)) {
                String pn = projectName.trim();
                List<Project__c> projects = [
                    SELECT Id, Name FROM Project__c WHERE Name = :pn LIMIT 1
                ];
                if (!projects.isEmpty()) {
                    ld.Project__c    = projects[0].Id;
                    pn               = projects[0].Name;
                    r.projectId      = projects[0].Id;
                    r.projectMatched = true;
                    r.fieldsUpdated.add('Project__c');
                } else {
                    r.unmapped.add('Project not found in Salesforce: ' + pn);
                }
                ld.Project_Name__c = truncate(pn, 255);
                r.project = pn;
                changed = true;
                r.fieldsUpdated.add('Project_Name__c');
            }

            /* -- Notes + unmatched answers appended to Description -- */
            List<String> noteLines = new List<String>();
            if (String.isNotBlank(notes)) noteLines.add(notes.trim());
            noteLines.addAll(r.unmapped);
            if (!noteLines.isEmpty()) {
                String stamp = '[' + String.valueOf(System.now()) + ' | LeadOwnerUpdate]\n';
                String block = stamp + String.join(noteLines, '\n');
                ld.Description = keepTail(
                    String.isBlank(leads[0].Description) ? block
                                                         : leads[0].Description + '\n\n' + block,
                    DESC_MAX);
                changed = true;
                r.fieldsUpdated.add('Description');
            }

            Database.DMLOptions dmo = new Database.DMLOptions();
            dmo.EmailHeader.triggerUserEmail  = false;   // no owner-change email
            dmo.DuplicateRuleHeader.AllowSave = true;

            if (changed) {
                ld.setOptions(dmo);
                update ld;
            }

            /* -- Site Visits: owned by the Lead's Sales Manager (Round Robin), so their
                  owner is NOT changed here. The new Lead owner becomes the Sales
                  Coordinator of the open visits (RoundRobinService.syncFromLead);
                  siteVisitsUpdated stays 0 for API compatibility. -- */

            r.success = true;
            r.message = (changed ? 'Lead updated (' + r.fieldsUpdated.size() + ' field(s))'
                                 : 'No changes required')
                      + (newOwnerId == null ? '; owner not supplied'
                                            : '; site visits updated: ' + r.siteVisitsUpdated);
            RestContext.response.statusCode = 200;
            return r;

        } catch (Exception e) {
            logError('Type: ' + e.getTypeName()
                   + '\nMessage: ' + e.getMessage()
                   + '\nLine: '    + e.getLineNumber()
                   + '\nStack: '   + e.getStackTraceString(), requestBody, '500');
            return fail(r, 'Error: ' + e.getMessage(), null);
        }
    }

    /* ---------------- helpers (mirrored from GallaboxLeadCreate) ---------------- */

    private static Map<String, Object> normalizeKeys(Map<String, Object> raw) {
        Map<String, Object> out = new Map<String, Object>();
        for (String k : raw.keySet()) {
            out.put(k.toLowerCase().replaceAll('[^a-z0-9]', ''), raw.get(k));
        }
        return out;
    }

    private static String pick(Map<String, Object> p, String aliasCsv) {
        String s = pickMultiline(p, aliasCsv);
        if (s == null) return null;
        s = s.replaceAll('[\\n\\r]', ' ').replaceAll('\\s+', ' ').trim();
        return String.isBlank(s) ? null : s;
    }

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

    private static String resolvePicklist(String fieldApi, String incoming) {
        if (String.isBlank(incoming)) return null;
        String t = stripEmoji(incoming);
        if (String.isBlank(t)) return null;

        Schema.DescribeFieldResult dfr = fieldDescribe(fieldApi);
        if (dfr == null) return null;

        List<Schema.PicklistEntry> entries = dfr.getPicklistValues();

        for (Schema.PicklistEntry pe : entries) {
            if (!pe.isActive()) continue;
            if (pe.getValue().equalsIgnoreCase(t) || pe.getLabel().equalsIgnoreCase(t)) {
                return pe.getValue();
            }
        }
        String key = squash(t);
        for (Schema.PicklistEntry pe : entries) {
            if (!pe.isActive()) continue;
            if (squash(pe.getValue()).equals(key) || squash(pe.getLabel()).equals(key)) {
                return pe.getValue();
            }
        }
        if (!dfr.isRestrictedPicklist()) return truncate(t, 255);
        return null;
    }

    private static Schema.DescribeFieldResult fieldDescribe(String fieldApi) {
        if (DFR_CACHE.containsKey(fieldApi)) return DFR_CACHE.get(fieldApi);
        Schema.DescribeFieldResult dfr = null;
        Schema.SObjectField f = Lead.SObjectType.getDescribe().fields.getMap().get(fieldApi);
        if (f != null) dfr = f.getDescribe();
        DFR_CACHE.put(fieldApi, dfr);
        return dfr;
    }

    private static String squash(String s) {
        return s == null ? '' : s.toLowerCase().replaceAll('[^a-z0-9]', '');
    }

    private static String stripEmoji(String s) {
        if (String.isBlank(s)) return null;
        String out = s.replaceAll('[^\\p{L}\\p{N}\\s\\-\\.,&/()\\u20B9+]', ' ')
                      .replaceAll('\\s+', ' ')
                      .trim();
        return String.isBlank(out) ? null : out;
    }

    private static String truncate(String s, Integer max) {
        if (s == null) return null;
        return s.length() > max ? s.substring(0, max) : s;
    }

    private static String keepTail(String s, Integer max) {
        if (s == null) return null;
        return s.length() > max ? s.substring(s.length() - max) : s;
    }

    private static void logError(String errorMessage, String jsonPayload, String statusCode) {
        try {
            Integration_Log__c log = new Integration_Log__c();
            log.Apex_Class__c    = 'LeadOwnerUpdateAPI';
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

    private static Res fail(Res r, String msg, String body) {
        if (body != null) logError(msg, body, '400');
        r.success = false;
        r.message = msg;
        RestContext.response.statusCode = 400;
        return r;
    }
}