/**
 * LeadIntakeService
 * -----------------
 * Single home for lead insertion logic for every inbound channel:
 *
 *   Channel              Entry point (vendor URL unchanged)                Method here
 *   -------------------  ------------------------------------------------  ------------------
 *   Website              /services/apexrest/lead/website   (thin wrapper)  website()
 *   AajNeeti agency      /services/apexrest/lead/aajneeth  (thin wrapper)  aajNeeti()
 *   Housing.com          /services/apexrest/housingleads   (thin wrapper)  housing()
 *   CloveBuild           /services/apexrest/createLead     (thin wrapper)  cloveBuild()
 *   Gallabox WhatsApp    /services/apexrest/gallabox/lead  (thin wrapper)  gallabox()
 *   Third-party partner  /services/apexrest/lead/partner  (thin wrapper)  partner()
 *   MCUBE inbound call   VF callback, mCubeController.inboundCall()        createCallRecord()
 *   Meta Lead Capture    managed package inserts directly -> LeadTrigger   (not routed here)
 *   Manual / walk-in     Salesforce UI -> LeadTrigger                      (not routed here)
 *
 * Contract rule: the wrappers keep URL, request format, API key check, HTTP status
 * codes and response body exactly as they are today, so no vendor changes anything.
 *
 * "One Lead per customer" (match, Lead Type Fresh / Re-Engaged / Re-Opened,
 * enquiry history) is owned by LeadEnquiryService. This class builds the enquiry
 * Lead for each channel and hands it to LeadEnquiryService.processEnquiries().
 * MCUBE, Meta and manual inserts are handled by LeadTrigger -> LeadEnquiryService.
 *
 * Integration_Log__c rows record the class and method that handled the request in
 * Apex_Class__c, e.g. LeadIntakeService.housing, so each failure shows the channel.
 */
public without sharing class LeadIntakeService {

    // ---------------------------------------------------------------------
    // Shared types
    // ---------------------------------------------------------------------

    /** Neutral result handed back to the Website and AajNeeti wrappers. */
    public class Result {
        public Integer statusCode;
        public Boolean success;
        public String  leadId;
        public String  message;
        public String  leadType;
        public Result(Integer code, Boolean s, String id, String msg) {
            statusCode = code; success = s; leadId = id; message = msg;
        }
    }

    /** Union of the Website and AajNeeti form fields (JSON.deserialize is lenient). */
    private class FormRequest {
        public String name;
        public String mobileNo;
        public String email;
        public String projectName;
        public String message;
        public String intent;
        public String timelineToBuy;
        public String budget;
        public String city;
        public String lookingFor;
        public String preferredTimeToCall;
        public String source;
        public String preferences;
    }

    private static final String CLS_WEBSITE  = 'LeadIntakeService.website';
    private static final String CLS_AAJNEETH = 'LeadIntakeService.aajNeeti';
    private static final String CLS_HOUSING  = 'LeadIntakeService.housing';
    private static final String CLS_CLOVE    = 'LeadIntakeService.cloveBuild';
    private static final String CLS_GALLABOX = 'LeadIntakeService.gallabox';
    private static final String CLS_PARTNER  = 'LeadIntakeService.partner';

    private static final Integer LOG_MAX_LONG  = 131072;
    private static final Integer LOG_MAX_SHORT = 32768;

    // ---------------------------------------------------------------------
    // Channel settings (Lead_Channel_Setting__mdt)
    // Lead Source, Lead Sub Source, Company, Round Robin and API key hash per
    // channel are read from custom metadata, so they can change without code.
    // A blank setting keeps the value the vendor sends (or the customer last
    // name for Company).
    // ---------------------------------------------------------------------
    private static final String CH_WEBSITE  = 'Website';
    private static final String CH_AAJNEETI = 'AajNeeti';
    private static final String CH_HOUSING  = 'Housing';
    private static final String CH_CLOVE    = 'CloveBuild';
    private static final String CH_GALLABOX = 'Gallabox';

    /** Test seam: replaces the deployed records (a missing key = record not found). */
    @TestVisible
    private static Map<String, Lead_Channel_Setting__mdt> channelOverride;

    /**
     * Safety net used only if a channel record is missing (for example deleted
     * by mistake), so vendors never start failing. Mirrors the shipped records.
     */
    private static Lead_Channel_Setting__mdt defaultChannel(String ch) {
        if (ch == CH_WEBSITE)  return new Lead_Channel_Setting__mdt(Lead_Source__c = 'Website', Round_Robin__c = true);
        if (ch == CH_AAJNEETI) return new Lead_Channel_Setting__mdt(Lead_Source__c = 'Third Party Agency',
                                          Lead_Sub_Source__c = 'Aajneeti', Round_Robin__c = true);
        if (ch == CH_HOUSING)  return new Lead_Channel_Setting__mdt(Lead_Source__c = 'Property Portal',
                                          Lead_Sub_Source__c = 'Housing', Company__c = 'Housing Lead', Round_Robin__c = true);
        if (ch == CH_CLOVE)    return new Lead_Channel_Setting__mdt(Lead_Source__c = 'Property Portal',
                                          Lead_Sub_Source__c = 'CloveBuild', Company__c = 'CloveBuild', Round_Robin__c = true);
        return new Lead_Channel_Setting__mdt(Lead_Source__c = 'WhatsApp', Company__c = 'Gallabox', Round_Robin__c = false);
    }

    @TestVisible
    private static Lead_Channel_Setting__mdt channel(String ch) {
        Lead_Channel_Setting__mdt s = channelOverride != null
            ? channelOverride.get(ch) : Lead_Channel_Setting__mdt.getInstance(ch);
        return s != null ? s : defaultChannel(ch);
    }

    /** Applies the channel settings; blank settings keep the vendor values passed in. */
    private static void applyChannel(Lead ld, Lead_Channel_Setting__mdt s,
                                     String vendorSource, String vendorSubSource, String defaultCompany) {
        ld.LeadSource         = String.isNotBlank(s.Lead_Source__c)     ? s.Lead_Source__c     : vendorSource;
        ld.Lead_Sub_Source__c = String.isNotBlank(s.Lead_Sub_Source__c) ? s.Lead_Sub_Source__c : vendorSubSource;
        // Sub Source fixed by the setting: keep the vendor's own wording (e.g. "Housing Premium") in Other Sub Source
        if (String.isNotBlank(s.Lead_Sub_Source__c) && String.isNotBlank(vendorSubSource)
                && squash(vendorSubSource) != squash(s.Lead_Sub_Source__c) && String.isBlank(ld.Other_Sub_Source__c)) {
            ld.Other_Sub_Source__c = truncate(vendorSubSource.trim(), Lead.Other_Sub_Source__c.getDescribe().getLength());
        }
        ld.Company            = String.isNotBlank(s.Company__c)         ? s.Company__c         : defaultCompany;
        ld.Round_Robin__c     = s.Round_Robin__c == true;
    }

    /** Channel API key hash from the setting; falls back to the Custom Label until the setting holds a real hash. */
    private static String channelKeyHash(String ch, String labelHash) {
        String h = channel(ch).API_Key_Hash__c;
        return (h != null && Pattern.matches('[0-9a-fA-F]{64}', h)) ? h : labelHash;
    }

    // =====================================================================
    // 1. WEBSITE  (/lead/website)  - x-api-key, 201 / 400 / 401 / 500
    // =====================================================================
    public static Result website(String expectedKeyHash) {
        return formChannel(CLS_WEBSITE,
            expectedKeyHash != null ? expectedKeyHash : channelKeyHash(CH_WEBSITE, System.Label.Website_API_Key),
            'Website');
    }

    // =====================================================================
    // 2. AAJNEETI (/lead/aajneeth) - x-api-key, 201 / 400 / 401 / 500
    // =====================================================================
    public static Result aajNeeti(String expectedKeyHash) {
        return formChannel(CLS_AAJNEETH,
            expectedKeyHash != null ? expectedKeyHash : channelKeyHash(CH_AAJNEETI, System.Label.AajNeeth_API_Key),
            'AajNeeth');
    }

    /** Website and AajNeeti share validation, enquiry handling and response contract. */
    private static Result formChannel(String logClass, String expectedKeyHash, String channel) {
        RestResponse res = RestContext.response;
        String body = RestContext.request.requestBody != null
            ? RestContext.request.requestBody.toString() : null;
        try {
            String apiKey = RestContext.request.headers.get('x-api-key');
            if (!isValidKey(apiKey, expectedKeyHash)) {
                return formFail(res, 401, 'Unauthorized: invalid API key', logClass, body);
            }
            if (String.isBlank(body)) {
                return formFail(res, 400, 'Empty request body', logClass, body);
            }
            FormRequest req;
            try {
                req = (FormRequest) JSON.deserialize(body, FormRequest.class);
            } catch (Exception parseEx) {
                res.statusCode = 400;
                logFailure(logClass, body, buildErrorMessage(parseEx), 400, LOG_MAX_LONG, true);
                return new Result(400, false, null, 'Invalid JSON: ' + parseEx.getMessage());
            }
            if (String.isBlank(req.name)) {
                return formFail(res, 400, 'name is required', logClass, body);
            }
            if (String.isBlank(req.mobileNo)) {
                return formFail(res, 400, 'mobileNo is required', logClass, body);
            }

            String[] nm = splitName(req.name);
            Project__c proj = findProject(req.projectName, true);
            String projectNameForField = proj != null ? proj.Name
                : (String.isNotBlank(req.projectName) ? req.projectName.trim() : null);

            Lead ld = new Lead(
                FirstName           = nm[0],
                LastName            = nm[1],
                Phone               = req.mobileNo.trim(),
                Email               = trimOrNull(req.email),
                Primary_Phone_No__c = req.mobileNo.trim(),
                Primary_Email_Id__c = trimOrNull(req.email),
                Project__c          = proj != null ? proj.Id : null,
                Project_Name__c     = projectNameForField,
                Status              = 'New'
            );

            if (channel == 'Website') {
                List<String> descParts = new List<String>();
                if (String.isNotBlank(req.message)) descParts.add(req.message.trim());
                if (String.isNotBlank(req.intent))  descParts.add('Intent: ' + req.intent.trim());
                ld.Description            = descParts.isEmpty() ? null : String.join(descParts, '\n');
                ld.Timeline_to_Buy__c     = resolvePicklist(String.valueOf(Lead.Timeline_to_Buy__c), req.timelineToBuy);
                ld.Price_Range__c         = trimOrNull(req.budget);
                ld.City__c                = trimOrNull(req.city);
                ld.Preferred_time_call__c = trimOrNull(req.preferredTimeToCall);
                applyChannel(ld, channel(CH_WEBSITE), null, trimOrNull(req.source), nm[1]);
                ld.Lead_Generated_Date_Time__c = LeadCaptureService.fromPayload(bodyMap(body), channel(CH_WEBSITE).Lead_Date_Keys__c);
            } else {
                ld.City__c            = trimOrNull(req.city);
                ld.Interested_to_buy_property_in_Mysore__c = trimOrNull(req.preferences);
                ld.Price_Range__c     = trimOrNull(req.budget);
                applyChannel(ld, channel(CH_AAJNEETI), null, null, nm[1]);
                ld.Lead_Generated_Date_Time__c = LeadCaptureService.fromPayload(bodyMap(body), channel(CH_AAJNEETI).Lead_Date_Keys__c);
            }

            completeLead(ld, bodyMap(body), proj);

            // One Lead per customer: a matching enquiry updates the existing Lead
            // and is recorded as a Re-Enquiry instead of a new Lead.
            LeadEnquiryService.EnquiryResult er =
                LeadEnquiryService.processEnquiries(new List<Lead>{ ld }, channel)[0];

            res.statusCode = 201;
            Result r = new Result(201, true, er.leadId, enquiryMessage(er));
            r.leadType = er.leadType;
            return r;

        } catch (Exception e) {
            res.statusCode = 500;
            logFailure(logClass, body, buildErrorMessage(e), 500, LOG_MAX_LONG, true);
            return new Result(500, false, null, 'Error: ' + e.getMessage());
        }
    }

    /** Raw JSON body as a map (for optional fields like the enquiry time); null when not an object. */
    private static Map<String, Object> bodyMap(String body) {
        try { return (Map<String, Object>) JSON.deserializeUntyped(body); } catch (Exception e) { return null; }
    }

    private static Result formFail(RestResponse res, Integer code, String msg, String logClass, String body) {
        res.statusCode = code;
        logFailure(logClass, body, msg, code, LOG_MAX_LONG, true);
        return new Result(code, false, null, msg);
    }

    // =====================================================================
    // 3. HOUSING.COM (/housingleads) - no key, 200 / 500, returns JSON string
    // =====================================================================
    public static String housing() {
        RestRequest  req = RestContext.request;
        RestResponse res = RestContext.response;
        String requestBody = '';
        try {
            requestBody = req.requestBody.toString();
            Map<String, Object> data = (Map<String, Object>) JSON.deserializeUntyped(requestBody);

            String firstName   = (String) data.get('FirstName');
            String lastName    = (String) data.get('LastName');
            String email       = (String) data.get('Email');
            String phone       = (String) data.get('Phone__c');
            String leadSource  = (String) data.get('LeadSource');
            String projectName = (String) data.get('Interested_Project__c');

            String fullName = '';
            if (String.isNotBlank(firstName)) fullName += firstName;
            if (String.isNotBlank(lastName))  fullName += (fullName != '' ? ' ' : '') + lastName;
            if (String.isBlank(fullName))     fullName = 'Housing Lead';

            Lead ld = new Lead();
            ld.LastName            = fullName;
            ld.FirstName           = null;
            ld.Email               = email;
            ld.Phone               = phone;
            ld.Primary_Email_Id__c = email;
            ld.Primary_Phone_No__c = phone;
            applyChannel(ld, channel(CH_HOUSING), null, leadSource, fullName);
            ld.Lead_Generated_Date_Time__c = LeadCaptureService.fromPayload(data, channel(CH_HOUSING).Lead_Date_Keys__c);
            Project__c proj = findProject(projectName, false);
            if (proj != null) ld.Project__c = proj.Id;
            ld.Status         = 'New';
            completeLead(ld, data, proj);

            LeadEnquiryService.EnquiryResult er =
                LeadEnquiryService.processEnquiries(new List<Lead>{ ld }, 'Housing.com')[0];

            res.statusCode = 200;
            return JSON.serialize(new Map<String, Object>{
                'status'   => 'success',
                'leadId'   => er.leadId,
                'leadType' => er.leadType,
                'message'  => enquiryMessage(er)
            });
        } catch (Exception e) {
            logFailure(CLS_HOUSING, requestBody,
                e.getMessage() + '\nLine: ' + e.getLineNumber() + '\nStack: ' + e.getStackTraceString(),
                500, null, false);
            res.statusCode = 500;
            return JSON.serialize(new Map<String, Object>{
                'status'  => 'error',
                'message' => e.getMessage()
            });
        }
    }

    // =====================================================================
    // 4. CLOVEBUILD (/createLead) - no key, 200 / 500, writes response body
    // =====================================================================
    public static void cloveBuild() {
        RestRequest  req = RestContext.request;
        RestResponse res = RestContext.response;
        String requestBody = '';
        try {
            requestBody = req.requestBody.toString();
            Map<String, Object> payload = (Map<String, Object>) JSON.deserializeUntyped(requestBody);

            String customerName = (String) payload.get('CustomerName');
            String mobile       = (String) payload.get('MobileNumber');
            String email        = (String) payload.get('EmailId');
            String projectName  = (String) payload.get('ProjectName');
            String city         = (String) payload.get('City');
            String source       = (String) payload.get('Source');
            String subSource    = (String) payload.get('SubSource');
            String typeVal      = (String) payload.get('Type');
            String sizeVal      = (String) payload.get('Size');
            String plotNo       = (String) payload.get('PlotNo');
            String facing       = (String) payload.get('Facing');

            Project__c proj = findProject(projectName, false);
            Id projectId = proj != null ? proj.Id : null;

            Lead ld = new Lead();
            ld.LastName            = String.isBlank(customerName) ? 'Unknown' : customerName;
            ld.Phone               = mobile;
            ld.Email               = email;
            ld.Primary_Phone_No__c = mobile;
            ld.Primary_Email_Id__c = email;
            ld.City                = city;
            applyChannel(ld, channel(CH_CLOVE), source, subSource, ld.LastName);
            ld.Lead_Generated_Date_Time__c = LeadCaptureService.fromPayload(payload, channel(CH_CLOVE).Lead_Date_Keys__c);
            if (String.isNotBlank(typeVal)) ld.Property_Type__c = typeVal;
            if (String.isNotBlank(sizeVal)) ld.Size__c          = sizeVal;
            if (String.isNotBlank(plotNo))  ld.Plot_No__c       = plotNo;
            if (String.isNotBlank(facing))  ld.Facing__c        = matchPicklist(String.valueOf(Lead.Facing__c), facing);
            if (projectId != null)          ld.Project__c       = projectId;
            completeLead(ld, payload, proj);

            LeadEnquiryService.EnquiryResult er;
            try {
                er = LeadEnquiryService.processEnquiries(new List<Lead>{ ld }, 'CloveBuild')[0];
            } catch (DmlException dmlEx) {
                String dmlErrors = dmlErrorText(dmlEx, false);
                logFailure(CLS_CLOVE, requestBody, 'DML Failed on Lead Insert:\n' + dmlErrors, 500, LOG_MAX_SHORT, false);
                res.statusCode = 500;
                res.responseBody = Blob.valueOf(JSON.serialize(new Map<String, Object>{
                    'status'  => 'error',
                    'message' => 'Lead insert failed: ' + dmlErrors
                }));
                return;
            }
            res.statusCode = 200;
            res.responseBody = Blob.valueOf(JSON.serialize(new Map<String, Object>{
                'status'         => 'success',
                'leadId'         => er.leadId,
                'leadType'       => er.leadType,
                'projectMatched' => projectId != null
            }));
        } catch (Exception e) {
            logFailure(CLS_CLOVE, requestBody, buildErrorMessage(e), 500, LOG_MAX_SHORT, false);
            res.statusCode = 500;
            res.responseBody = Blob.valueOf(JSON.serialize(new Map<String, Object>{
                'status'  => 'error',
                'message' => e.getMessage()
            }));
        }
    }

    // =====================================================================
    // 5. GALLABOX WHATSAPP (/gallabox/lead) - no key, 200 / 400 / 500
    //    Alias field names, project recommendation, AgentEmail ownership.
    // =====================================================================
    private static Map<String, Schema.DescribeFieldResult> DFR_CACHE =
        new Map<String, Schema.DescribeFieldResult>();
    private static final Pattern BUDGET_PATTERN = Pattern.compile(
        '([0-9]+(?:\\.[0-9]+)?)\\s*(CR|CRORE|CRORES|L|LAC|LAKH|LAKHS)?'
    );
    private static final Pattern EMAIL_PATTERN = Pattern.compile(
        '^[A-Za-z0-9._%+\\-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$'
    );
    private static final String  CTRL_CHARS = '[\\x00-\\x09\\x0B-\\x1F\\x7F]';
    private static final Integer DESC_MAX   = 32000;

    public static void gallabox() {
        RestRequest  req = RestContext.request;
        RestResponse res = RestContext.response;
        String requestBody = '';
        Id savedLeadId   = null;
        Id primaryLeadId = null;

        try {
            requestBody = req.requestBody != null ? req.requestBody.toString() : '';
            if (String.isBlank(requestBody)) {
                gbError(res, 400, 'Empty request body', requestBody);
                return;
            }
            Object parsed;
            try {
                parsed = JSON.deserializeUntyped(requestBody);
            } catch (Exception je) {
                gbError(res, 400, 'Malformed JSON body: ' + je.getMessage(), requestBody);
                return;
            }
            if (!(parsed instanceof Map<String, Object>)) {
                gbError(res, 400, 'Body must be a JSON object', requestBody);
                return;
            }
            Map<String, Object> p = normalizeKeys((Map<String, Object>) parsed);

            String customerName = pick(p, 'name,customername,fullname,leadname');
            String mobile       = pick(p, 'phonenumber,phone,mobile,mobilenumber,whatsappnumber,contactnumber');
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
            String agentEmail   = pick(p, 'agentemail,agent,agentmail,assignto,assignedto,owneremail,ownermail,salesagentemail,rmemail');

            email      = stripAllWhitespace(email);
            agentEmail = stripAllWhitespace(agentEmail);

            List<String> missing = new List<String>();
            if (String.isBlank(customerName)) missing.add('Name');
            if (String.isBlank(mobile))       missing.add('PhoneNumber');
            if (!missing.isEmpty()) {
                gbError(res, 400, 'Missing required field(s): ' + String.join(missing, ', '), requestBody);
                return;
            }

            mobile = mobile.trim();
            String digits = mobile.replaceAll('[^0-9]', '');
            if (digits.length() < 10) {
                gbError(res, 400, 'PhoneNumber must contain at least 10 digits', requestBody);
                return;
            }

            Lead ld = new Lead();
            String[] nm = splitName(customerName);
            ld.FirstName           = truncate(nm[0], 40);
            ld.LastName            = truncate(nm[1], 80);
            ld.Phone               = truncate(mobile, 40);
            ld.Primary_Phone_No__c = truncate(mobile, 40);
            ld.Status              = 'New';
            // Round robin off in the shipped setting: owner comes from AgentEmail or /LeadOwnerUpdate
            Lead_Channel_Setting__mdt gbSetting = channel(CH_GALLABOX);
            applyChannel(ld, gbSetting, null, null, ld.LastName);
            ld.Lead_Generated_Date_Time__c = LeadCaptureService.fromPayload(p, gbSetting.Lead_Date_Keys__c);

            List<String> unmapped = new List<String>();
            if (String.isNotBlank(email)) {
                ld.Email               = truncate(email, 80);
                ld.Primary_Email_Id__c = truncate(email, 80);
            }
            if (String.isNotBlank(altPhone)) {
                ld.MobilePhone           = truncate(altPhone.trim(), 40);
                ld.Secondary_Phone_No__c = truncate(altPhone.trim(), 40);
            }
            if (String.isNotBlank(city))   ld.City__c        = truncate(city.trim(), 50);
            if (String.isNotBlank(budget)) ld.Price_Range__c = truncate(budget.trim(), 255);
            String range = budgetRange(budget);
            if (range != null) ld.Budget_Ranges__c = range;

            String cleanType = stripEmoji(propertyType);
            if (String.isNotBlank(cleanType)) ld.Property_Type__c = truncate(cleanType, 255);
            if (String.isNotBlank(cleanType) && cleanType.toLowerCase().contains('plot')
                && String.isNotBlank(budget)) {
                ld.Plot_Range__c = truncate(budget.trim(), 255);
            }

            String v = resolvePicklist('Timeline_to_Buy__c', timeline);
            if (v != null) ld.Timeline_to_Buy__c = v;
            else if (String.isNotBlank(timeline)) unmapped.add('Timeline: ' + timeline.trim());

            v = resolvePicklist('Purpose_of_Purchase__c', purpose);
            if (v != null) ld.Purpose_of_Purchase__c = v;
            else if (String.isNotBlank(purpose)) unmapped.add('Purpose: ' + purpose.trim());

            if (String.isBlank(gbSetting.Lead_Sub_Source__c)) {
                v = resolvePicklist('Lead_Sub_Source__c', subSource);
                if (v != null) ld.Lead_Sub_Source__c = v;
                else if (String.isNotBlank(subSource)) unmapped.add('Heard from: ' + subSource.trim());
            } else if (String.isNotBlank(subSource)) {
                unmapped.add('Heard from: ' + subSource.trim());
            }

            Boolean ownerAssigned = false;
            String  agentResolved = null;
            if (String.isNotBlank(agentEmail)) {
                String ae = agentEmail;
                List<User> agents = [
                    SELECT Id, Name, Email FROM User
                    WHERE IsActive = true AND (Email = :ae OR Username = :ae)
                    ORDER BY LastModifiedDate DESC LIMIT 1
                ];
                if (!agents.isEmpty()) {
                    ld.OwnerId      = agents[0].Id;
                    ld.Assign_To__c = agents[0].Id;
                    ownerAssigned   = true;
                    agentResolved   = agents[0].Email;
                } else {
                    unmapped.add('Agent email not found, owner update pending: ' + ae);
                }
            }

            Decimal budgetCr = budgetInCr(budget);
            Boolean recommended = false;
            if (String.isBlank(projectName)) {
                projectName = recommendProject(cleanType, budgetCr);
                recommended = String.isNotBlank(projectName);
            }
            Id projectId;
            if (String.isNotBlank(projectName)) {
                String pn = projectName.trim();
                Project__c proj = findProject(pn, false);
                if (proj != null) { projectId = proj.Id; pn = proj.Name; }
                interestFromProject(ld, proj);
                ld.Project_Name__c = truncate(pn, 255);
                if (projectId != null) ld.Project__c = projectId;
                projectName = pn;
            }

            List<String> noteLines = new List<String>();
            if (String.isNotBlank(notes)) noteLines.add(notes.trim());
            noteLines.addAll(unmapped);
            if (!noteLines.isEmpty()) {
                String stamp = '[' + String.valueOf(System.now()) + ' | Gallabox AI chat]\n';
                ld.Description = keepTail(stamp + String.join(noteLines, '\n'), DESC_MAX);
            }

            completeLead(ld, p, null);

            LeadEnquiryService.EnquiryResult er;
            try {
                er = LeadEnquiryService.processEnquiries(new List<Lead>{ ld }, 'WhatsApp')[0];
            } catch (DmlException dmlEx) {
                String dmlErrors = dmlErrorText(dmlEx, true);
                logFailure(CLS_GALLABOX, requestBody, 'DML failed on Lead save:\n' + dmlErrors, 500, LOG_MAX_SHORT, false);
                gbRespond(res, 500, new Map<String, Object>{
                    'status'    => 'error',
                    'retryable' => true,
                    'message'   => 'Lead save failed: ' + dmlErrors
                });
                return;
            }

            savedLeadId   = er.leadId;
            primaryLeadId = er.isNewLead ? null : er.leadId;
            // Existing Lead: owner kept (Re-Engaged) or set by round robin (Re-Opened).
            Boolean newLeadOwnerSet = er.isNewLead && ownerAssigned;

            gbRespond(res, 200, new Map<String, Object>{
                'status'             => 'success',
                'action'             => er.isNewLead ? 'created' : 'enquiry_added',
                'leadType'           => er.leadType,
                'leadId'             => er.leadId,
                'createdLeadId'      => er.isNewLead ? er.leadId : null,
                'primaryLeadId'      => primaryLeadId,
                'isDuplicate'        => !er.isNewLead,
                'matchedLeadCount'   => er.isNewLead ? 0 : 1,
                'project'            => projectName,
                'projectMatched'     => projectId != null,
                'projectRecommended' => recommended,
                'roundRobin'         => ld.Round_Robin__c,
                'ownerAssigned'      => newLeadOwnerSet,
                'ownerUpdatePending' => er.isNewLead && !ownerAssigned,
                'agentEmail'         => newLeadOwnerSet ? agentResolved : null,
                'unmapped'           => unmapped
            });

        } catch (Exception e) {
            logFailure(CLS_GALLABOX, requestBody, buildErrorMessage(e),
                savedLeadId == null ? 500 : 200, LOG_MAX_SHORT, false);
            if (savedLeadId != null) {
                gbRespond(res, 200, new Map<String, Object>{
                    'status'        => 'success_with_warning',
                    'action'        => 'created',
                    'leadId'        => primaryLeadId != null ? primaryLeadId : savedLeadId,
                    'createdLeadId' => savedLeadId,
                    'primaryLeadId' => primaryLeadId,
                    'isDuplicate'   => primaryLeadId != null,
                    'message'       => 'Lead saved. Post-save step failed: ' + e.getMessage() + ' Do not retry.'
                });
            } else {
                gbRespond(res, 500, new Map<String, Object>{
                    'status'    => 'error',
                    'retryable' => true,
                    'message'   => e.getMessage()
                });
            }
        }
    }

    private static void gbRespond(RestResponse res, Integer code, Map<String, Object> payload) {
        res.statusCode = code;
        res.addHeader('Content-Type', 'application/json; charset=UTF-8');
        try {
            res.responseBody = Blob.valueOf(JSON.serialize(payload));
        } catch (Exception se) {
            Object lid = payload.get('leadId');
            res.responseBody = Blob.valueOf(
                '{"status":"unknown","leadId":' + (lid == null ? 'null' : '"' + lid + '"')
                + ',"message":"Response could not be serialized."}'
            );
        }
    }

    private static void gbError(RestResponse res, Integer code, String msg, String body) {
        logFailure(CLS_GALLABOX, body, msg, code, LOG_MAX_SHORT, false);
        gbRespond(res, code, new Map<String, Object>{
            'status'    => 'error',
            'retryable' => false,
            'message'   => msg
        });
    }

    // =====================================================================
    // 6. THIRD-PARTY PARTNER (/lead/partner) - x-api-key per partner,
    //    201 / 400 / 401 / 500. Partners and their key hashes live in
    //    Lead_API_Partner__mdt, so a new partner needs no code change.
    // =====================================================================
    private class PartnerRequest {
        public String name;
        public String mobileNo;
        public String email;
        public String projectName;
        public String city;
        public String message;
        public String budget;
        public String timelineToBuy;
        public String lookingFor;
        public String preferredTimeToCall;
        public String campaign;
        public String partnerLeadId;
    }

    /** Test seam: in-memory partner records (custom metadata cannot be inserted in tests). */
    @TestVisible
    private static List<Lead_API_Partner__mdt> partnersOverride;

    public static Result partner() {
        RestResponse res = RestContext.response;
        String body = RestContext.request.requestBody != null
            ? RestContext.request.requestBody.toString() : null;
        try {
            Lead_API_Partner__mdt p = findPartner(RestContext.request.headers.get('x-api-key'));
            if (p == null) {
                return formFail(res, 401, 'Unauthorized: invalid API key', CLS_PARTNER, body);
            }
            String logClass = CLS_PARTNER + ' (' + p.Partner_Name__c + ')';
            if (String.isBlank(body)) {
                return formFail(res, 400, 'Empty request body', logClass, body);
            }
            PartnerRequest req;
            try {
                req = (PartnerRequest) JSON.deserialize(body, PartnerRequest.class);
            } catch (Exception parseEx) {
                res.statusCode = 400;
                logFailure(logClass, body, buildErrorMessage(parseEx), 400, LOG_MAX_LONG, true);
                return new Result(400, false, null, 'Invalid JSON: ' + parseEx.getMessage());
            }
            if (req == null || String.isBlank(req.name)) {
                return formFail(res, 400, 'name is required', logClass, body);
            }
            if (String.isBlank(req.mobileNo)) {
                return formFail(res, 400, 'mobileNo is required', logClass, body);
            }
            if (req.mobileNo.replaceAll('[^0-9]', '').length() < 10) {
                return formFail(res, 400, 'mobileNo must contain at least 10 digits', logClass, body);
            }

            String[] nm = splitName(req.name);
            Project__c proj = findProject(req.projectName, true);

            List<String> descLines = new List<String>();
            if (String.isNotBlank(req.message))       descLines.add(req.message.trim());
            descLines.add('Partner: ' + p.Partner_Name__c);
            if (String.isNotBlank(req.campaign))      descLines.add('Campaign: ' + req.campaign.trim());
            if (String.isNotBlank(req.partnerLeadId)) descLines.add('Partner Lead Id: ' + req.partnerLeadId.trim());

            Lead ld = new Lead(
                FirstName              = truncate(nm[0], 40),
                LastName               = truncate(nm[1], 80),
                Phone                  = req.mobileNo.trim(),
                Primary_Phone_No__c    = req.mobileNo.trim(),
                Email                  = trimOrNull(req.email),
                Primary_Email_Id__c    = trimOrNull(req.email),
                Project__c             = proj != null ? proj.Id : null,
                Project_Name__c        = proj != null ? proj.Name : trimOrNull(req.projectName),
                Company                = truncate(nm[1], 255),
                City__c                = trimOrNull(req.city),
                Price_Range__c         = trimOrNull(req.budget),
                Timeline_to_Buy__c     = resolvePicklist(String.valueOf(Lead.Timeline_to_Buy__c), req.timelineToBuy),
                Preferred_time_call__c = trimOrNull(req.preferredTimeToCall),
                Description            = String.join(descLines, '\n'),
                LeadSource             = String.isNotBlank(p.Lead_Source__c) ? p.Lead_Source__c : 'Third Party Agency',
                Lead_Sub_Source__c     = String.isNotBlank(p.Lead_Sub_Source__c) ? p.Lead_Sub_Source__c : p.Partner_Name__c,
                Status                 = 'New',
                Round_Robin__c         = true
            );
            completeLead(ld, bodyMap(body), proj);

            LeadEnquiryService.EnquiryResult er =
                LeadEnquiryService.processEnquiries(new List<Lead>{ ld }, p.Partner_Name__c)[0];

            res.statusCode = 201;
            Result r = new Result(201, true, er.leadId, enquiryMessage(er));
            r.leadType = er.leadType;
            return r;

        } catch (Exception e) {
            res.statusCode = 500;
            logFailure(CLS_PARTNER, body, buildErrorMessage(e), 500, LOG_MAX_LONG, true);
            return new Result(500, false, null, 'Error: ' + e.getMessage());
        }
    }

    /** Active partner whose stored hash matches the incoming key, else null. */
    private static Lead_API_Partner__mdt findPartner(String incomingKey) {
        if (String.isBlank(incomingKey)) return null;
        String h = EncodingUtil.convertToHex(
            Crypto.generateDigest('SHA-256', Blob.valueOf(incomingKey.trim())));
        List<Lead_API_Partner__mdt> partners = partnersOverride != null
            ? partnersOverride : Lead_API_Partner__mdt.getAll().values();
        for (Lead_API_Partner__mdt p : partners) {
            if (p.Active__c && String.isNotBlank(p.API_Key_Hash__c)
                && p.API_Key_Hash__c.equalsIgnoreCase(h)) {
                return p;
            }
        }
        return null;
    }

    // =====================================================================
    // 7. MCUBE INBOUND CALL - new caller with no matching record
    //    Built from MCUBE_Object_Api__c settings exactly as before. The insert
    //    goes through LeadTrigger, where LeadEnquiryService flags and merges a
    //    caller who already exists under another number format.
    // =====================================================================
    public static SObject createCallRecord(MCUBE_Object_Api__c cfg, String callFrom, Id ownerId,
                                           String campaign, String source) {
        SObject rec = Schema.getGlobalDescribe().get(cfg.Name).newSObject();
        if (cfg.Name == 'Lead') {
            rec.put('LeadSource', 'Calls');
            rec.put('Round_Robin__c', false);   // owner = executive who took the call
        }
        if (cfg.field__c  != null && cfg.value__c  != null) rec.put(cfg.field__c,  cfg.value__c);
        if (cfg.field1__c != null && cfg.value1__c != null) rec.put(cfg.field1__c, cfg.value1__c);
        if (cfg.field2__c != null && cfg.value2__c != null) rec.put(cfg.field2__c, cfg.value2__c);
        rec.put('OwnerId', ownerId);
        rec.put(cfg.Field_to_Compare_Mobile_Incoming_Number__c, callFrom);
        if (cfg.Campaign_Field_API__c != null) rec.put(cfg.Campaign_Field_API__c, campaign);
        if (cfg.Source_Field_API__c   != null) rec.put(cfg.Source_Field_API__c,   source);
        insert rec;
        return rec;
    }

    // =====================================================================
    // Shared helpers
    // =====================================================================

    private static String enquiryMessage(LeadEnquiryService.EnquiryResult er) {
        return er.isNewLead ? 'Lead created successfully'
                            : 'Enquiry added to existing Lead (' + er.leadType + ')';
    }

    /** "First Rest of name" -> [first, last]; single word -> [null, word]. */
    @TestVisible
    private static String[] splitName(String fullName) {
        String nm = fullName == null ? '' : fullName.trim();
        Integer spaceIdx = nm.indexOf(' ');
        if (spaceIdx > 0) {
            return new String[]{ nm.substring(0, spaceIdx), nm.substring(spaceIdx + 1).trim() };
        }
        return new String[]{ null, nm };
    }

    /** Project by exact name, else the only project containing it; trimName mirrors each channel's original behaviour. */
    @TestVisible
    private static Project__c findProject(String projectName, Boolean trimName) {
        if (String.isBlank(projectName)) return null;
        String pn = trimName ? projectName.trim() : projectName;
        // System mode: the public-site guest user must resolve the project exactly as the
        // original channel classes did (reference data lookup, no data is exposed).
        List<Project__c> projects = [SELECT Id, Name, Property_Type__c FROM Project__c WHERE Name = :pn WITH SYSTEM_MODE LIMIT 1];
        if (!projects.isEmpty()) return projects[0];
        // "Curve" -> "The Curve": a partial name is accepted only when exactly one project contains it.
        String likeName = '%' + pn.trim() + '%';
        if (pn.trim().length() < 3) return null;
        projects = [SELECT Id, Name, Property_Type__c FROM Project__c WHERE Name LIKE :likeName WITH SYSTEM_MODE LIMIT 2];
        return projects.size() == 1 ? projects[0] : null;
    }

    private static Boolean isValidKey(String incomingKey, String expectedHash) {
        if (String.isBlank(incomingKey) || String.isBlank(expectedHash)) return false;
        String incomingHash = EncodingUtil.convertToHex(
            Crypto.generateDigest('SHA-256', Blob.valueOf(incomingKey.trim())));
        return incomingHash.equalsIgnoreCase(expectedHash);
    }

    private static String trimOrNull(String s) {
        return String.isNotBlank(s) ? s.trim() : null;
    }

    private static String buildErrorMessage(Exception e) {
        return 'Type: ' + e.getTypeName()
             + '\nMessage: ' + e.getMessage()
             + '\nLine: ' + e.getLineNumber()
             + '\nStack: ' + e.getStackTraceString();
    }

    private static String dmlErrorText(DmlException dmlEx, Boolean dashWhenNoFields) {
        String out = '';
        for (Integer i = 0; i < dmlEx.getNumDml(); i++) {
            List<String> flds = dmlEx.getDmlFieldNames(i);
            String f = (flds == null || flds.isEmpty())
                ? (dashWhenNoFields ? '-' : '') : String.join(flds, ',');
            out += 'StatusCode: ' + dmlEx.getDmlType(i)
                +  ' | Message: ' + dmlEx.getDmlMessage(i)
                +  ' | Fields: '  + f + '\n';
        }
        return out;
    }

    /**
     * One Integration_Log__c writer for every channel. Never throws.
     * maxLen null = no truncation; abbreviate = true uses String.abbreviate.
     */
    private static void logFailure(String apexClass, String jsonBody, String errorMessage,
                                   Integer statusCode, Integer maxLen, Boolean abbreviate) {
        try {
            Integration_Log__c log = new Integration_Log__c(
                Apex_Class__c    = apexClass,
                JSON__c          = fit(jsonBody, maxLen, abbreviate),
                Error_Message__c = fit(errorMessage, maxLen, abbreviate),
                Status_Code__c   = String.valueOf(statusCode)
            );
            Database.insert(log, AccessLevel.SYSTEM_MODE);
        } catch (Exception logEx) {
            System.debug(LoggingLevel.ERROR, 'Integration log insert failed: ' + logEx.getMessage()
                + '\nOriginal Error: ' + errorMessage);
        }
    }

    private static String fit(String s, Integer maxLen, Boolean abbreviate) {
        if (s == null || maxLen == null) return s;
        return abbreviate ? s.abbreviate(maxLen) : truncate(s, maxLen);
    }

    private static String truncate(String s, Integer max) {
        if (s == null) return null;
        return s.length() > max ? s.substring(0, max) : s;
    }

    private static String keepTail(String s, Integer max) {
        if (s == null) return null;
        return s.length() > max ? s.substring(s.length() - max) : s;
    }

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

    /** Matches incoming text to an active picklist value by value, label or squashed form. */
    @TestVisible
    private static String resolvePicklist(String fieldApi, String incoming) {
        String v = matchPicklist(fieldApi, incoming);
        if (v != null) return v;
        String t = stripEmoji(incoming);
        if (String.isBlank(t)) return null;
        Schema.DescribeFieldResult dfr = fieldDescribe(fieldApi);
        if (dfr != null && !dfr.isRestrictedPicklist()) return truncate(t, 255);
        return null;
    }

    /**
     * Active picklist value for the incoming text, or null: exact value / label, then the
     * squashed form, then the longest value contained in the text ("Immediately" ->
     * "Immediate", "Plotted Developement" -> "Plot", "Within 3 months" -> "3 months").
     */
    @TestVisible
    private static String matchPicklist(String fieldApi, String incoming) {
        if (String.isBlank(incoming)) return null;
        String t = stripEmoji(incoming);
        if (String.isBlank(t)) return null;
        Schema.DescribeFieldResult dfr = fieldDescribe(fieldApi);
        if (dfr == null) return null;
        List<Schema.PicklistEntry> entries = dfr.getPicklistValues();
        for (Schema.PicklistEntry pe : entries) {
            if (!pe.isActive()) continue;
            if (pe.getValue().equalsIgnoreCase(t) || pe.getLabel().equalsIgnoreCase(t)) return pe.getValue();
        }
        String key = squash(t);
        if (String.isBlank(key)) return null;
        for (Schema.PicklistEntry pe : entries) {
            if (!pe.isActive()) continue;
            if (squash(pe.getValue()).equals(key) || squash(pe.getLabel()).equals(key)) return pe.getValue();
        }
        String best;
        Integer bestLen = 2;
        for (Schema.PicklistEntry pe : entries) {
            if (!pe.isActive()) continue;
            for (String s : new List<String>{ squash(pe.getValue()), squash(pe.getLabel()) }) {
                if (s.length() > bestLen && key.contains(s)) { best = pe.getValue(); bestLen = s.length(); }
            }
        }
        return best;
    }

    /**
     * Fills blank Lead fields from the payload keys in Lead Intake Field Map (custom
     * metadata). Values are converted to the field's type; anything that does not fit
     * (bad email, unknown restricted picklist value, text that is not a number) is skipped
     * so the lead is never rejected for an optional field.
     */
    @TestVisible
    private static void applyFieldMap(Lead ld, Map<String, Object> rawPayload) {
        if (rawPayload == null) return;
        Map<String, Object> p = normalizeKeys(rawPayload);
        for (Lead_Intake_Field_Map__mdt m : intakeFieldMap()) {
            Schema.DescribeFieldResult dfr = fieldDescribe(m.Lead_Field__c);
            // Skip only fields that can never be written. Not isCreateable(): that checks the
            // running user, and the public site guest has no field rights on Lead.
            if (dfr == null || dfr.isCalculated() || dfr.isAutoNumber() || ld.get(dfr.getName()) != null) continue;
            String keys = m.Payload_Keys__c.toLowerCase().replaceAll('[^a-z0-9,]', '');
            String raw = pick(p, keys);
            if (raw == null) continue;
            Object v = convertTo(dfr, raw);
            if (v != null) ld.put(dfr.getName(), v);
        }
    }

    @TestVisible
    private static List<Lead_Intake_Field_Map__mdt> intakeFieldMapOverride;

    private static List<Lead_Intake_Field_Map__mdt> intakeFieldMap() {
        if (intakeFieldMapOverride != null) return intakeFieldMapOverride;
        return [SELECT Lead_Field__c, Payload_Keys__c FROM Lead_Intake_Field_Map__mdt
                WHERE Active__c = true ORDER BY DeveloperName];
    }

    @TestVisible
    private static Object convertTo(Schema.DescribeFieldResult dfr, String raw) {
        Schema.DisplayType t = dfr.getType();
        if (t == Schema.DisplayType.PICKLIST || t == Schema.DisplayType.MULTIPICKLIST) {
            return resolvePicklist(dfr.getName(), raw);
        }
        if (t == Schema.DisplayType.EMAIL) {
            String e = stripAllWhitespace(raw);
            return e != null && EMAIL_PATTERN.matcher(e).matches() ? truncate(e, dfr.getLength()) : null;
        }
        if (t == Schema.DisplayType.BOOLEAN) {
            return new Set<String>{ 'true', 'yes', 'y', '1' }.contains(raw.trim().toLowerCase());
        }
        try {
            if (t == Schema.DisplayType.DOUBLE || t == Schema.DisplayType.CURRENCY
                || t == Schema.DisplayType.PERCENT || t == Schema.DisplayType.INTEGER) {
                Decimal d = Decimal.valueOf(raw.replaceAll('[^0-9.\\-]', ''));
                return t == Schema.DisplayType.INTEGER ? (Object) d.intValue() : (Object) d;
            }
            if (t == Schema.DisplayType.DATE) return Date.valueOf(raw.trim());
        } catch (Exception e) {
            return null;
        }
        if (t == Schema.DisplayType.STRING || t == Schema.DisplayType.TEXTAREA
            || t == Schema.DisplayType.PHONE || t == Schema.DisplayType.URL) {
            return truncate(raw.trim(), dfr.getLength());
        }
        return null;
    }

    /** Interested In from the project's property type when the payload gave none. */
    private static void interestFromProject(Lead ld, Project__c proj) {
        if (proj == null || ld.Interested_In__c != null || String.isBlank(proj.Property_Type__c)) return;
        ld.Interested_In__c = matchPicklist(String.valueOf(Lead.Interested_In__c), proj.Property_Type__c);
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
                      .replaceAll('\\s+', ' ').trim();
        return String.isBlank(out) ? null : out;
    }

    /**
     * Shared last step for every channel (Website, AajNeeti, Partner, Gallabox, Housing,
     * CloveBuild), run before the Lead is saved. Only blank fields are filled:
     *   - every key in Lead Intake Field Map (custom metadata),
     *   - WhatsApp Number from the mobile when the payload has none,
     *   - "lookingFor": Purpose of Purchase (Self Use / Investment / Just Exploring), else
     *     Interested In (Plot / Villa / Apartment), else "What are you looking for?" (Size__c),
     *   - Budget Range from the budget text,
     *   - Project Name and Interested In from the matched project.
     */
    @TestVisible
    private static void completeLead(Lead ld, Map<String, Object> rawPayload, Project__c proj) {
        applyFieldMap(ld, rawPayload);
        // no WhatsApp number sent: the enquiry's mobile is used (Gallabox: it is the WhatsApp sender)
        if (String.isBlank(ld.WhatsApp_Number__c)) ld.WhatsApp_Number__c = ld.Primary_Phone_No__c;
        if (rawPayload != null) {
            mapLookingFor(ld, pick(normalizeKeys(rawPayload), 'lookingfor,whatareyoulookingfor'));
        }
        if (ld.Budget_Ranges__c == null) ld.Budget_Ranges__c = budgetRange(ld.Price_Range__c);
        if (proj != null && String.isBlank(ld.Project_Name__c)) ld.Project_Name__c = proj.Name;
        interestFromProject(ld, proj);
        alignSubSource(ld);
    }

    /**
     * Keeps Lead Sub Source valid for Lead Source, using the field dependency itself (no values
     * in code). Matching: exact value, then an allowed value inside the text, then the words in
     * Lead Sub Source Alias (e.g. fb / instagram -> Facebook / Instagram Ads). Text that matches
     * nothing moves to Other Sub Source (unless it just repeats the source, e.g. Website / Website)
     * and the Fallback alias (Others) is set when allowed; a source with a single allowed sub
     * source gets it. No dependency -> unchanged.
     */
    @TestVisible
    private static void alignSubSource(Lead ld) {
        if (String.isBlank(ld.LeadSource)) return;
        List<String> allowed = allowedSubSources(ld.LeadSource);
        if (allowed == null) return;
        String incoming = ld.Lead_Sub_Source__c;
        String match = null;
        if (String.isNotBlank(incoming)) {
            String key = squash(incoming);
            for (String a : allowed) if (squash(a) == key) match = a;
            if (match == null) {
                Integer bestLen = 2;
                for (String a : allowed) {
                    String sa = squash(a);
                    if (sa.length() > bestLen && key.contains(sa)) { match = a; bestLen = sa.length(); }
                }
            }
            if (match == null) match = aliasMatch(key, allowed);
            String src = squash(ld.LeadSource);
            Boolean repeatsSource = key == src || (key.length() > 2 && (src.contains(key) || key.contains(src)));
            if (match == null && !repeatsSource) {
                if (String.isBlank(ld.Other_Sub_Source__c)) {
                    ld.Other_Sub_Source__c = truncate(incoming.trim(), Lead.Other_Sub_Source__c.getDescribe().getLength());
                }
                match = fallbackSubSource(allowed);
            }
        }
        if (match == null && allowed.size() == 1) match = allowed[0];
        ld.Lead_Sub_Source__c = match;
    }

    @TestVisible private static List<Lead_Sub_Source_Alias__mdt> aliasOverride;

    private static List<Lead_Sub_Source_Alias__mdt> aliases() {
        return aliasOverride != null ? aliasOverride : Lead_Sub_Source_Alias__mdt.getAll().values();
    }

    /** Lead Sub Source Alias words: short words (3 letters or less) exact, longer ones inside the text; longest wins. */
    private static String aliasMatch(String key, List<String> allowed) {
        Set<String> ok = new Set<String>(allowed);
        String match = null;
        Integer bestLen = 0;
        for (Lead_Sub_Source_Alias__mdt a : aliases()) {
            if (!ok.contains(a.Sub_Source__c) || String.isBlank(a.Aliases__c)) continue;
            for (String w : a.Aliases__c.split(',')) {
                String sw = squash(w);
                if (String.isBlank(sw)) continue;
                Boolean hit = sw.length() <= 3 ? key == sw : key.contains(sw);
                if (hit && sw.length() > bestLen) { match = a.Sub_Source__c; bestLen = sw.length(); }
            }
        }
        return match;
    }

    /** The Fallback alias (Others) when the source allows it. */
    private static String fallbackSubSource(List<String> allowed) {
        Set<String> ok = new Set<String>(allowed);
        for (Lead_Sub_Source_Alias__mdt a : aliases()) {
            if (a.Is_Fallback__c == true && ok.contains(a.Sub_Source__c)) return a.Sub_Source__c;
        }
        return null;
    }

    private static Map<String, List<String>> subSourceBySource;

    /** Active Sub Source values allowed for this Lead Source; null when the field has no dependency. */
    @TestVisible
    private static List<String> allowedSubSources(String leadSource) {
        if (subSourceBySource == null) {
            subSourceBySource = new Map<String, List<String>>();
            Schema.DescribeFieldResult dep = Lead.Lead_Sub_Source__c.getDescribe();
            Schema.SObjectField ctrl = dep.getController();
            if (ctrl == null) return null;
            List<Schema.PicklistEntry> ctrlValues = ctrl.getDescribe().getPicklistValues();
            for (Schema.PicklistEntry c : ctrlValues) subSourceBySource.put(c.getValue().toLowerCase(), new List<String>());
            for (Schema.PicklistEntry pe : dep.getPicklistValues()) {
                if (!pe.isActive()) continue;
                Map<String, Object> m = (Map<String, Object>) JSON.deserializeUntyped(JSON.serialize(pe));
                String validFor = (String) m.get('validFor');
                if (String.isBlank(validFor)) continue;
                String hex = EncodingUtil.convertToHex(EncodingUtil.base64Decode(validFor));
                for (Integer i = 0; i < ctrlValues.size(); i++) {
                    Integer byteIdx = i / 8;
                    if (byteIdx * 2 + 2 > hex.length()) break;
                    Integer b = hexToInt(hex.substring(byteIdx * 2, byteIdx * 2 + 2));
                    if ((b & (128 >> Math.mod(i, 8))) != 0) {
                        subSourceBySource.get(ctrlValues[i].getValue().toLowerCase()).add(pe.getValue());
                    }
                }
            }
        }
        if (subSourceBySource.isEmpty()) return null;
        List<String> out = subSourceBySource.get(leadSource.toLowerCase());
        return out == null ? new List<String>() : out;
    }

    private static Integer hexToInt(String h) {
        String digits = '0123456789abcdef';
        h = h.toLowerCase();
        return digits.indexOf(h.substring(0, 1)) * 16 + digits.indexOf(h.substring(1, 2));
    }

    @TestVisible
    private static void mapLookingFor(Lead ld, String lookingFor) {
        if (String.isBlank(lookingFor)) return;
        String purpose = matchPicklist(String.valueOf(Lead.Purpose_of_Purchase__c), lookingFor);
        if (purpose != null) {
            if (ld.Purpose_of_Purchase__c == null) ld.Purpose_of_Purchase__c = purpose;
            return;
        }
        String interest = matchPicklist(String.valueOf(Lead.Interested_In__c), lookingFor);
        if (interest != null) {
            if (ld.Interested_In__c == null) ld.Interested_In__c = interest;
            return;
        }
        if (ld.Size__c == null) ld.Size__c = truncate(lookingFor.trim(), Lead.Size__c.getDescribe().getLength());
    }

    /**
     * Budget text to a Budget Range value: an exact picklist match, else the first active
     * range whose bounds (read from the value's own label) hold the highest amount in the
     * text, e.g. "Below 50 lakh" -> "₹25 Lakh – ₹50 Lakh". Null when nothing fits.
     */
    @TestVisible
    private static String budgetRange(String budget) {
        String field = String.valueOf(Lead.Budget_Ranges__c);
        String exact = resolvePicklist(field, budget);
        if (exact != null || String.isBlank(budget)) return exact;
        List<Decimal> incoming = amountsInCr(budget);
        if (incoming.isEmpty()) return null;
        Decimal top = incoming[0];
        for (Decimal a : incoming) top = a > top ? a : top;
        Schema.DescribeFieldResult dfr = fieldDescribe(field);
        if (dfr == null) return null;
        for (Schema.PicklistEntry pe : dfr.getPicklistValues()) {
            if (!pe.isActive()) continue;
            List<Decimal> b = amountsInCr(pe.getLabel());
            if (b.size() == 2 && top >= b[0] && top <= b[1]) return pe.getValue();
        }
        return null;
    }

    /**
     * Every amount in the text, in crore. A number without a unit takes the next unit
     * after it ("25-50 lakh"), else the one before it; with no unit at all, 10 and above
     * is read as lakh (same rule as budgetInCr).
     */
    @TestVisible
    private static List<Decimal> amountsInCr(String text) {
        List<Decimal> values = new List<Decimal>();
        List<String> units = new List<String>();
        List<Decimal> out = new List<Decimal>();
        if (String.isBlank(text)) return out;
        Matcher m = BUDGET_PATTERN.matcher(text.toUpperCase().replaceAll(',', ''));
        while (m.find()) {
            values.add(Decimal.valueOf(m.group(1)));
            units.add(m.group(2));
        }
        for (Integer i = 0; i < values.size(); i++) {
            String unit = null;
            for (Integer j = i; j < units.size() && unit == null; j++) unit = units[j];
            for (Integer j = i - 1; j >= 0 && unit == null; j--) unit = units[j];
            Decimal v = values[i];
            if (String.isBlank(unit)) out.add(v >= 10 ? v / 100 : v);
            else out.add(unit.startsWith('CR') ? v : v / 100);
        }
        return out;
    }

    @TestVisible
    private static Decimal budgetInCr(String budget) {
        if (String.isBlank(budget)) return null;
        String s = budget.toUpperCase().replaceAll(',', '');
        Matcher m = BUDGET_PATTERN.matcher(s);
        if (!m.find()) return null;
        Decimal val;
        try { val = Decimal.valueOf(m.group(1)); } catch (Exception e) { return null; }
        String unit = m.group(2);
        if (String.isBlank(unit)) return val >= 10 ? val / 100 : val;
        return unit.startsWith('CR') ? val : val / 100;
    }

    @TestVisible
    private static String recommendProject(String propertyType, Decimal budgetCr) {
        if (String.isBlank(propertyType)) return null;
        String t = propertyType.toLowerCase();
        if (t.contains('plot')) return 'Rare Earth';
        if (t.contains('villa')) return (budgetCr == null || budgetCr >= 2) ? 'H4' : null;
        if (t.contains('apartment') || t.contains('flat')) {
            if (budgetCr == null) return null;
            return budgetCr >= 1.25 ? 'V4' : 'Curve';
        }
        return null;
    }
}