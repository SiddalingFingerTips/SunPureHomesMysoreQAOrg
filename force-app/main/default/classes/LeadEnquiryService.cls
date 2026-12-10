/**
 * LeadEnquiryService
 * ------------------
 * One primary Lead per customer. Every enquiry (including the first) is kept as
 * a Re_Enquiry__c history record linked to that Lead through Lead__c.
 *
 * MATCHING
 *   An enquiry matches an existing Lead when any of its phones (Primary /
 *   Secondary Phone No, WhatsApp Number) equals any phone of the Lead, or any of its emails
 *   (Primary / Secondary Email Id, standard Email) equals any email of the Lead.
 *   Phones are compared in normalised form (GallaboxAPIHelper.normalizePhone),
 *   stored in Primary_Phone_Key__c / Secondary_Phone_Key__c /
 *   WhatsApp_Phone_Key__c (indexed).
 *   Converted Leads and Leads still flagged Is_Duplicate__c are never primaries.
 *   When several Leads match, the oldest one is the primary.
 *
 * LEAD TYPE (Lead_Type__c on Lead and Re_Enquiry__c)
 *   Fresh       - no match: a new Lead is created (existing round robin).
 *   Re-Engaged  - match, Lead active: owner and status unchanged. If the Lead
 *                 has an OPEN Opportunity, the bell goes to the Opportunity
 *                 owner (Lead owner if that user is inactive) and the
 *                 Re-Enquiry is linked to the Opportunity.
 *   Re-Opened   - match, Lead status in Custom Label Lead_Inactive_Statuses
 *                 (Unqualified, Lost) OR its Opportunity is lost (closed, not
 *                 won): status reset to New and owner reassigned by the
 *                 existing round robin (Walk-in / Referral / Other keep the
 *                 current owner, as the round robin already does for new
 *                 Leads). The Opportunity is re-opened later, when the Lead
 *                 is qualified again (LeadOpportunityService).
 *   Booked      - match, Lead Status Booked (Opportunity won): Re-Opened for a new sale -
 *                 Status New, owner and Sales Manager kept (no Round Robin), the Opportunity
 *                 reset to the default stage (owner kept, LeadOpportunityService
 *                 .resetBookedOpportunities). Until a NEW site visit is completed
 *                 (Lead.Reopened_From_Booking_On__c) repeat enquiries are not linked to the
 *                 Opportunity and the bell goes to the Lead owner, not the Opportunity owner.
 *   New Lead form by a Sales Co-ordinator: the new Lead (or a Re-Opened one) is owned by that
 *                 Co-ordinator, no Round Robin turn (role from Site Visit Setting).
 *
 * ENTRY POINTS
 *   processEnquiries() - used by entry points we own (New Lead form, APIs,
 *                        WhatsApp). A matching enquiry never creates a Lead.
 *   LeadTrigger        - for direct inserts we cannot route (New button,
 *                        Lead Capture package, Data Import, MCUBE): a matching
 *                        insert is flagged Is_Duplicate__c, then MergeJob copies
 *                        its details to the primary, records the Re-Enquiry,
 *                        sends the same bell as above and merges it into the
 *                        primary. (New_Lead_Notification skips flagged duplicates.)
 *                        Editing a phone / email of an existing Lead to one of
 *                        another Lead is blocked (guardDuplicateContacts).
 */
public without sharing class LeadEnquiryService {

    public static final String TYPE_FRESH      = 'Fresh';
    public static final String TYPE_RE_ENGAGED = 'Re-Engaged';
    public static final String TYPE_RE_OPENED  = 'Re-Opened';
    public static final String STATUS_NEW      = 'New';

    /**
     * Lead Status values that mean the Lead is inactive (Custom Label
     * Lead_Inactive_Statuses, comma separated). A matching enquiry on such a
     * Lead is Re-Opened; every other status is active (Re-Engaged).
     * Lower case: statuses are compared ignoring case.
     */
    @TestVisible
    private static Set<String> inactiveStatuses() {
        Set<String> result = new Set<String>();
        String value = System.Label.Lead_Inactive_Statuses;
        if (String.isBlank(value)) return result;
        for (String part : value.split(',')) {
            if (String.isNotBlank(part)) result.add(part.trim().toLowerCase());
        }
        return result;
    }

    // Set while this service updates / merges Leads, so the duplicate-edit
    // guard does not block the contact details it copies to the primary.
    private static Boolean serviceUpdate = false;

    /** Credit (SalesCreditService): primary Lead Id of each flagged duplicate of the current insert, by row. */
    private static Map<Integer, Id> primaryByNewRow = new Map<Integer, Id>();

    /** Primary Lead Id of the duplicate at this row of the current insert (null = not a duplicate of a saved lead). */
    public static Id primaryOfNew(Integer row) { return primaryByNewRow.get(row); }

    /** True while this service updates primary Leads with an enquiry (re-enquiry) - automation, not a user edit. */
    public static Boolean isServiceUpdate() { return serviceUpdate; }

    public static final String CHANNEL_DIRECT  = 'Direct Insert';
    public static final String CHANNEL_MERGED  = 'Auto-Merged';

    private static final Integer DESC_MAX      = 32000;
    private static final Integer MERGE_BATCH   = 100;   // merges per job (DML limit 150)

    /**
     * Enquiry details copied to the primary Lead when the new enquiry has a
     * value. LeadSource + Lead_Sub_Source__c are handled together (dependent
     * picklist) and contact fields are only filled when blank.
     */
    @TestVisible
    private static final List<String> LATEST_DETAIL_FIELDS = new List<String>{
        'Project__c', 'Project_Name__c', 'Projects_Requested__c', 'Interested_In__c', 'Property_Type__c',
        'Price_Range__c', 'Budget_Ranges__c', 'Plot_Range__c', 'Plot_No__c', 'Size__c', 'Facing__c',
        'Timeline_to_Buy__c', 'Purpose_of_Purchase__c', 'City__c',
        'Preferred_time_call__c', 'Interested_to_buy_property_in_Mysore__c',
        'Campaign_Name__c', 'UTM_Source__c', 'UTM_Medium__c', 'UTM_Campaign__c',
        'Ad_Set_Name__c', 'Google_Form_Name__c', 'Referral_Name__c', 'Channel_Partner__c', 'Rating',
        'Street', 'City', 'PostalCode', 'State', 'Country'
    };

    // Contact fields have their own fill-only-when-blank rules below.
    private static final Set<String> CONTACT_FIELDS = new Set<String>{
        String.valueOf(Lead.Secondary_Phone_No__c).toLowerCase(),
        String.valueOf(Lead.Seconday_Email_Id__c).toLowerCase(),
        String.valueOf(Lead.WhatsApp_Number__c).toLowerCase()
    };
    private static List<String> detailFieldCache;

    /**
     * LATEST_DETAIL_FIELDS plus every Lead field in Lead Intake Field Map (custom
     * metadata), so a field mapped from a lead channel is also refreshed on a re-enquiry.
     */
    @TestVisible
    private static List<String> detailFields() {
        if (detailFieldCache != null) return detailFieldCache;
        List<String> out = new List<String>(LATEST_DETAIL_FIELDS);
        Set<String> seen = new Set<String>();
        for (String f : out) seen.add(f.toLowerCase());
        Map<String, Schema.SObjectField> leadFields = Lead.SObjectType.getDescribe().fields.getMap();
        for (Lead_Intake_Field_Map__mdt m : Lead_Intake_Field_Map__mdt.getAll().values()) {
            if (!m.Active__c || String.isBlank(m.Lead_Field__c)) continue;
            String key = m.Lead_Field__c.trim().toLowerCase();
            Schema.SObjectField f = leadFields.get(key);
            if (f == null || seen.contains(key) || CONTACT_FIELDS.contains(key)
                || !f.getDescribe().isUpdateable()) continue;
            seen.add(key);
            out.add(f.getDescribe().getName());
        }
        detailFieldCache = out;
        return out;
    }

    // Set while processEnquiries() inserts new Leads: they were already
    // matched, so the trigger must not match them again.
    private static Boolean serviceInsert = false;
    private static String  currentChannel;

    // Set by saveFromForm while a Sales Co-ordinator enters a Lead: a Lead re-opened by that
    // entry (Unqualified / Lost) is owned by that Co-ordinator, without a Round Robin turn.
    private static Id reopenOwner;

    // Bell recipients sent in this transaction (tests: recipient and one bell per Lead).
    @TestVisible
    private static List<Id> notifiedUsers = new List<Id>();

    // =====================================================================
    //  Result returned to entry points
    // =====================================================================
    public class EnquiryResult {
        @AuraEnabled public Id      leadId;
        @AuraEnabled public String  leadType;
        @AuraEnabled public Boolean isNewLead;
        @AuraEnabled public Boolean hasAccess;
        @AuraEnabled public String  ownerName;
    }

    // One enquiry matched to its primary Lead
    private class EnquiryMatch {
        Lead   enquiry;
        Lead   primary;
        String leadType;
        EnquiryMatch(Lead enquiry, Lead primary) {
            this.enquiry = enquiry;
            this.primary = primary;
        }
    }

    // =====================================================================
    //  1. ENTRY POINTS WE OWN
    // =====================================================================

    /**
     * Processes enquiries from the New Lead form, APIs and WhatsApp.
     * Returns one result per enquiry, in the same order. DML errors are thrown
     * (all-or-none), exactly like a normal insert, so callers keep their
     * existing error handling.
     */
    public static List<EnquiryResult> processEnquiries(List<Lead> enquiries, String channel) {
        List<EnquiryResult> results = new List<EnquiryResult>();
        if (enquiries == null || enquiries.isEmpty()) return results;

        for (Lead enquiry : enquiries) {
            prepareContactFields(enquiry);
        }

        // Existing Leads, locked so two enquiries for the same customer at the
        // same moment are applied one after the other.
        Map<Integer, Lead> primaryByIndex = findPrimaries(enquiries, new Set<Id>(), true);

        // Enquiries with no existing Lead: the first one per customer becomes a
        // new (Fresh) Lead; later ones in the same batch attach to it.
        List<Lead> toInsert = new List<Lead>();
        Map<Integer, Integer> leaderOf = new Map<Integer, Integer>();
        Map<String, Integer> leaderByKey = new Map<String, Integer>();

        for (Integer i = 0; i < enquiries.size(); i++) {
            if (primaryByIndex.containsKey(i)) continue;
            Lead enquiry = enquiries[i];
            Set<String> keys = matchKeys(enquiry);

            Integer leader = null;
            for (String key : keys) {
                if (leaderByKey.containsKey(key)) { leader = leaderByKey.get(key); break; }
            }
            if (leader != null) {
                leaderOf.put(i, leader);
                continue;
            }
            for (String key : keys) leaderByKey.put(key, i);

            enquiry.Lead_Type__c = TYPE_FRESH;
            if (String.isBlank(enquiry.Status)) enquiry.Status = STATUS_NEW;
            toInsert.add(enquiry);
        }

        if (!toInsert.isEmpty()) {
            serviceInsert  = true;
            currentChannel = channel;
            try {
                insert toInsert;   // LeadTrigger: round robin + Fresh Re-Enquiry
            } finally {
                serviceInsert  = false;
                currentChannel = null;
            }
        }

        // Same-batch followers attach to the Lead created for their leader.
        if (!leaderOf.isEmpty()) {
            Set<Id> leaderIds = new Set<Id>();
            for (Integer leader : leaderOf.values()) leaderIds.add(enquiries[leader].Id);
            Map<Id, Lead> leaders = new Map<Id, Lead>(queryPrimaryFields(leaderIds));
            for (Integer i : leaderOf.keySet()) {
                primaryByIndex.put(i, leaders.get(enquiries[leaderOf.get(i)].Id));
            }
        }

        // Matched enquiries update their primary Lead and add a Re-Enquiry.
        List<EnquiryMatch> matches = new List<EnquiryMatch>();
        Map<Integer, EnquiryMatch> matchByIndex = new Map<Integer, EnquiryMatch>();
        for (Integer i = 0; i < enquiries.size(); i++) {
            if (primaryByIndex.containsKey(i)) {
                EnquiryMatch m = new EnquiryMatch(enquiries[i], primaryByIndex.get(i));
                matches.add(m);
                matchByIndex.put(i, m);
            }
        }
        applyMatches(matches, channel, true);

        for (Integer i = 0; i < enquiries.size(); i++) {
            EnquiryResult r = new EnquiryResult();
            if (matchByIndex.containsKey(i)) {
                EnquiryMatch m = matchByIndex.get(i);
                r.leadId    = m.primary.Id;
                r.leadType  = m.leadType;
                r.isNewLead = false;
            } else {
                r.leadId    = enquiries[i].Id;
                r.leadType  = TYPE_FRESH;
                r.isNewLead = true;
            }
            results.add(r);
        }
        return results;
    }

    /**
     * New Lead form (Aura NewLeadForm). fieldsJson is the field map from
     * lightning:recordEditForm. Returns where the enquiry went and whether the
     * user can open that Lead (Leads are private).
     */
    @AuraEnabled
    public static EnquiryResult saveFromForm(String fieldsJson) {
        try {
            Lead enquiry = buildLeadFromFields(fieldsJson);
            EnquiryResult r;
            // A Sales Co-ordinator's own Lead stays with that Co-ordinator (no Round Robin turn).
            // Admin / Sales Manager / others: Round Robin as before. Role from Site Visit Setting.
            Id selfOwner = coordinatorSelfOwner();
            if (selfOwner != null) {
                enquiry.OwnerId = selfOwner;
                enquiry.Sales_Coordinator__c = selfOwner;
                Boolean keepBefore = RoundRobinService.keepPresetOwner;
                RoundRobinService.keepPresetOwner = true;
                reopenOwner = selfOwner;
                try {
                    r = processEnquiries(new List<Lead>{ enquiry }, 'Manual Entry')[0];
                } finally {
                    RoundRobinService.keepPresetOwner = keepBefore;
                    reopenOwner = null;
                }
            } else {
                r = processEnquiries(new List<Lead>{ enquiry }, 'Manual Entry')[0];
            }

            List<UserRecordAccess> access = [
                SELECT RecordId, HasReadAccess
                FROM UserRecordAccess
                WHERE UserId = :UserInfo.getUserId() AND RecordId = :r.leadId
            ];
            r.hasAccess = !access.isEmpty() && access[0].HasReadAccess;
            r.ownerName = ownerName([SELECT OwnerId FROM Lead WHERE Id = :r.leadId].OwnerId);
            return r;
        } catch (DmlException e) {
            throw auraError(e.getDmlMessage(0));
        } catch (Exception e) {
            throw auraError(e.getMessage());
        }
    }

    /**
     * New Lead form: projects whose Property Type matches the Lead's
     * Interested In value. Matched by prefix, so "Plot" finds "Plotted
     * Developement" and "Villa" finds "Villa". Returns label / value pairs.
     */
    @AuraEnabled(cacheable=true)
    public static List<Map<String, String>> getProjectsForType(String interestedIn) {
        List<Map<String, String>> options = new List<Map<String, String>>();
        if (String.isBlank(interestedIn)) return options;

        String prefix = interestedIn.trim() + '%';   // bind variable: no escaping needed
        for (Project__c p : [
            SELECT Id, Name FROM Project__c
            WHERE Property_Type__c LIKE :prefix
            WITH SYSTEM_MODE
            ORDER BY Name
            LIMIT 1000
        ]) {
            options.add(new Map<String, String>{ 'label' => p.Name, 'value' => p.Id });
        }
        return options;
    }

    // =====================================================================
    //  2. TRIGGER HANDLERS (LeadTrigger)
    // =====================================================================

    /** Before insert. Runs before RoundRobinService.assignLeads (duplicates use no turn). */
    public static void handleBeforeInsert(List<Lead> newLeads) {
        applyCountryAndCity(newLeads, null);
        for (Lead l : newLeads) {
            prepareContactFields(l);
        }
        if (serviceInsert) return;   // already matched by processEnquiries()

        // Direct insert: an enquiry matching an existing Lead (or an earlier
        // row of the same insert) is flagged and merged after insert.
        Map<Integer, Lead> primaryByIndex = findPrimaries(newLeads, new Set<Id>(), false);
        Map<String, Integer> firstByKey = new Map<String, Integer>();
        primaryByNewRow = new Map<Integer, Id>();

        for (Integer i = 0; i < newLeads.size(); i++) {
            Lead l = newLeads[i];
            if (primaryByIndex.containsKey(i)) {
                l.Is_Duplicate__c = true;
                l.Lead_Type__c    = null;
                l.OwnerId         = primaryByIndex.get(i).OwnerId;
                primaryByNewRow.put(i, primaryByIndex.get(i).Id);
                continue;
            }
            Boolean sameBatchDuplicate = false;
            Set<String> keys = matchKeys(l);
            for (String key : keys) {
                if (firstByKey.containsKey(key)) { sameBatchDuplicate = true; break; }
            }
            if (sameBatchDuplicate) {
                l.Is_Duplicate__c = true;
                l.Lead_Type__c    = null;
                continue;
            }
            for (String key : keys) firstByKey.put(key, i);
            if (String.isBlank(l.Lead_Type__c)) l.Lead_Type__c = TYPE_FRESH;
        }
    }

    /** Before update: keep standard and new contact fields in sync, refresh keys. */
    public static void handleBeforeUpdate(List<Lead> newLeads) {
        applyCountryAndCity(newLeads, Trigger.isExecuting ? (Map<Id, Lead>) Trigger.oldMap : null);
        for (Lead l : newLeads) {
            prepareContactFields(l);
        }
    }

    // =====================================================================
    //  COUNTRY CODE AND CITY (New Lead form, record page, API)
    // =====================================================================

    /** Country -> Country Code, read once per transaction from the field dependency. */
    private static Map<String, String> countryCodeCache;

    /**
     * New Lead form: Country -> Country Code (value, e.g. 91) for every active Country.
     * The mapping is the field dependency of Country_Code__c on Country__c (Setup),
     * so a new country needs no code change.
     */
    @AuraEnabled(cacheable=true)
    public static Map<String, String> getCountryCodes() {
        return countryCodes();
    }

    @TestVisible
    private static Map<String, String> countryCodes() {
        if (countryCodeCache != null) return countryCodeCache;
        Map<String, String> result = new Map<String, String>();
        List<Schema.PicklistEntry> countries = Lead.Country__c.getDescribe().getPicklistValues();
        for (Schema.PicklistEntry code : Lead.Country_Code__c.getDescribe().getPicklistValues()) {
            if (!code.isActive()) continue;
            // validFor: base64 bitmap, one bit per Country value (in describe order)
            Map<String, Object> raw = (Map<String, Object>) JSON.deserializeUntyped(JSON.serialize(code));
            String validFor = (String) raw.get('validFor');
            if (String.isBlank(validFor)) continue;
            String hex = EncodingUtil.convertToHex(EncodingUtil.base64Decode(validFor));
            for (Integer i = 0; i < countries.size(); i++) {
                Integer byteIndex = i / 8;
                if (byteIndex * 2 + 2 > hex.length()) break;
                Integer byteValue = hexValue(hex.substring(byteIndex * 2, byteIndex * 2 + 2));
                Integer bit = 7 - Math.mod(i, 8);
                if (((byteValue >> bit) & 1) == 1 && countries[i].isActive()) {
                    result.put(countries[i].getValue(), code.getValue());
                }
            }
        }
        countryCodeCache = result;
        return result;
    }

    /** The Country marked as default in Setup (India), or null when none is. */
    private static String defaultCountry() {
        for (Schema.PicklistEntry e : Lead.Country__c.getDescribe().getPicklistValues()) {
            if (e.isActive() && e.isDefaultValue()) return e.getValue();
        }
        return null;
    }

    private static Integer hexValue(String twoChars) {
        String digits = '0123456789abcdef';
        String h = twoChars.toLowerCase();
        return digits.indexOf(h.substring(0, 1)) * 16 + digits.indexOf(h.substring(1, 2));
    }

    /**
     * Before insert / update, every channel (form, record page, API, Data Loader,
     * web leads):
     *  - Country Code always matches Country (picklist dependencies are enforced
     *    only in the UI); a blank Country clears the code.
     *  - City (City__c) and the standard address City stay the same: the one that
     *    was changed wins (e.g. the address search on the record page fills the
     *    standard City, City__c follows).
     */
    @TestVisible
    private static void applyCountryAndCity(List<Lead> newLeads, Map<Id, Lead> oldMap) {
        Map<String, String> codes = null;
        Integer cityLength = Lead.City__c.getDescribe().getLength();
        Integer addressCityLength = Lead.City.getDescribe().getLength();
        for (Lead l : newLeads) {
            Lead old = oldMap == null || l.Id == null ? null : oldMap.get(l.Id);

            // A new Lead without Country (web, Gallabox, API) gets the field's default Country.
            if (old == null && String.isBlank(l.Country__c)) l.Country__c = defaultCountry();
            if (String.isBlank(l.Country__c)) {
                l.Country_Code__c = null;
            } else {
                if (codes == null) codes = countryCodes();
                if (codes.containsKey(l.Country__c)) l.Country_Code__c = codes.get(l.Country__c);
            }

            Boolean customChanged = old == null ? String.isNotBlank(l.City__c) : !same(l.City__c, old.City__c);
            Boolean standardChanged = old == null ? String.isNotBlank(l.City) : !same(l.City, old.City);
            if (standardChanged && !customChanged) {
                l.City__c = String.isBlank(l.City) ? null : l.City.trim().left(cityLength);
            } else if (customChanged && !standardChanged) {
                l.City = String.isBlank(l.City__c) ? null : l.City__c.trim().left(addressCityLength);
            }
        }
    }

    /** Case-sensitive, null-safe compare (Apex == ignores case). */
    private static Boolean same(String a, String b) {
        return a == null ? b == null : a.equals(b);
    }

    /**
     * Before update: a phone / WhatsApp / email changed by hand (or by an
     * integration) to one that already belongs to another Lead is blocked, so
     * an edit cannot create a duplicate customer. Only the changed values are
     * checked; this service's own updates and merges are skipped.
     */
    public static void guardDuplicateContacts(List<Lead> newLeads, Map<Id, Lead> oldMap) {
        if (serviceUpdate || serviceInsert) return;
        Map<Id, Set<String>> changedKeysByLead = new Map<Id, Set<String>>();
        Set<String> phoneKeys = new Set<String>();
        Set<String> emails = new Set<String>();
        for (Lead l : newLeads) {
            if (l.IsConverted || l.Is_Duplicate__c == true) continue;
            Set<String> changed = matchKeys(l);
            changed.removeAll(matchKeys(oldMap.get(l.Id)));
            if (changed.isEmpty()) continue;
            changedKeysByLead.put(l.Id, changed);
            for (String key : changed) {
                if (key.startsWith('P:')) phoneKeys.add(key.substring(2)); else emails.add(key.substring(2));
            }
        }
        if (changedKeysByLead.isEmpty()) return;

        Set<Id> selfIds = changedKeysByLead.keySet();
        Map<String, Lead> ownerOfKey = new Map<String, Lead>();
        for (Lead ex : [
            SELECT Id, Lead_Id__c, Owner.Name, Primary_Phone_No__c, Secondary_Phone_No__c, WhatsApp_Number__c,
                   Primary_Email_Id__c, Seconday_Email_Id__c, Email
            FROM Lead
            WHERE IsConverted = false AND Is_Duplicate__c = false AND Id NOT IN :selfIds
              AND (Primary_Phone_Key__c IN :phoneKeys OR Secondary_Phone_Key__c IN :phoneKeys
                   OR WhatsApp_Phone_Key__c IN :phoneKeys
                   OR Primary_Email_Id__c IN :emails OR Seconday_Email_Id__c IN :emails OR Email IN :emails)
            ORDER BY CreatedDate
        ]) {
            for (String key : matchKeys(ex)) {
                if (!ownerOfKey.containsKey(key)) ownerOfKey.put(key, ex);
            }
        }
        if (ownerOfKey.isEmpty()) return;

        for (Lead l : newLeads) {
            Set<String> changed = changedKeysByLead.get(l.Id);
            if (changed == null) continue;
            for (String key : changed) {
                Lead other = ownerOfKey.get(key);
                if (other == null) continue;
                String what = key.startsWith('P:') ? 'mobile number' : 'email';
                l.addError('This ' + what + ' already belongs to Lead ' + other.Lead_Id__c
                    + (other.Owner != null ? ' (' + other.Owner.Name + ')' : '') + '.');
                break;
            }
        }
    }

    /** After insert: Fresh enquiry history and merge of flagged duplicates. */
    public static void handleAfterInsert(List<Lead> newLeads) {
        createFreshEnquiries(newLeads);
        queueMerges(newLeads);
    }

    // =====================================================================
    //  3. MERGE OF DIRECT-INSERT DUPLICATES
    // =====================================================================

    public class MergeJob implements Queueable {
        private List<Id> duplicateIds;

        public MergeJob(List<Id> duplicateIds) {
            this.duplicateIds = duplicateIds;
        }

        public void execute(QueueableContext ctx) {
            List<Id> current = new List<Id>();
            List<Id> remaining = new List<Id>();
            for (Id dupId : duplicateIds) {
                if (current.size() < MERGE_BATCH) current.add(dupId); else remaining.add(dupId);
            }
            mergeDuplicates(current);
            if (!remaining.isEmpty() && !Test.isRunningTest()) {
                System.enqueueJob(new MergeJob(remaining));
            }
        }
    }

    @TestVisible
    private static void mergeDuplicates(List<Id> duplicateIds) {
        Set<Id> dupIdSet = new Set<Id>(duplicateIds);
        String soql = 'SELECT Id, Name, OwnerId, Status, LeadSource, Lead_Sub_Source__c, Description, Customer_On_Site__c, '
            + 'Phone, Email, Primary_Phone_No__c, Secondary_Phone_No__c, Primary_Phone_Key__c, '
            + 'Secondary_Phone_Key__c, Primary_Email_Id__c, Seconday_Email_Id__c, WhatsApp_Number__c, '
            + String.join(detailFields(), ', ')
            + ' FROM Lead WHERE Id IN :dupIdSet AND IsConverted = false AND Is_Duplicate__c = true';
        List<Lead> duplicates = Database.query(soql);
        if (duplicates.isEmpty()) return;

        Map<Integer, Lead> primaryByIndex = findPrimaries(duplicates, dupIdSet, true);

        List<EnquiryMatch> matches = new List<EnquiryMatch>();
        List<Lead> notDuplicates = new List<Lead>();
        for (Integer i = 0; i < duplicates.size(); i++) {
            if (primaryByIndex.containsKey(i)) {
                matches.add(new EnquiryMatch(duplicates[i], primaryByIndex.get(i)));
            } else {
                // The matching Lead is gone (merged, converted or deleted):
                // this enquiry is a customer of its own.
                notDuplicates.add(new Lead(Id = duplicates[i].Id, Is_Duplicate__c = false, Lead_Type__c = TYPE_FRESH));
            }
        }

        // Same bell as the form / API path (New_Lead_Notification skips
        // flagged duplicates): Repeat Enquiry / Lead Re-Opened / live deal.
        applyMatches(matches, CHANNEL_MERGED, true);

        List<String> errors = new List<String>();
        serviceUpdate = true;
        for (EnquiryMatch m : matches) {
            try {
                Database.MergeResult mr = Database.merge(new Lead(Id = m.primary.Id), m.enquiry.Id, false);
                if (!mr.isSuccess()) {
                    errors.add(m.enquiry.Id + ' -> ' + m.primary.Id + ': ' + mr.getErrors()[0].getMessage());
                }
            } catch (Exception e) {
                errors.add(m.enquiry.Id + ' -> ' + m.primary.Id + ': ' + e.getMessage());
            }
        }
        serviceUpdate = false;

        if (!notDuplicates.isEmpty()) {
            update notDuplicates;
            createFreshEnquiries(queryPrimaryFields(new Map<Id, Lead>(notDuplicates).keySet()));
        }
        if (!errors.isEmpty()) {
            log('Lead merge failed:\n' + String.join(errors, '\n'), null);
        }
    }

    // =====================================================================
    //  4. CORE LOGIC
    // =====================================================================

    /**
     * Updates each primary Lead with its enquiry (Lead Type, latest details,
     * Re-Opened status/owner) and records a Re_Enquiry__c per enquiry.
     * Several enquiries for the same Lead are applied in order.
     */
    private static void applyMatches(List<EnquiryMatch> matches, String channel, Boolean notify) {
        if (matches.isEmpty()) return;

        Set<String> inactive = inactiveStatuses();
        Set<Id> primaryIds = new Set<Id>();
        for (EnquiryMatch m : matches) primaryIds.add(m.primary.Id);
        Map<Id, Opportunity> oppByLead = LeadOpportunityService.currentOpportunities(primaryIds);
        Map<Id, Opportunity> liveOppByLead = new Map<Id, Opportunity>();
        Map<Id, Lead> updates = new Map<Id, Lead>();
        Map<Id, String> statusNow = new Map<Id, String>();
        Set<Id> reopened = new Set<Id>();
        List<Re_Enquiry__c> history = new List<Re_Enquiry__c>();
        List<EnquiryMatch> historyMatches = new List<EnquiryMatch>();
        List<Id> skippedNoProject = new List<Id>();
        // Booked customer enquires again (BRD): Lead reopened (Status New, owner kept, no Round Robin),
        // its booked Opportunity reset; until a NEW site visit is completed the Opportunity owner gets
        // no bell and repeat enquiries are not linked to the Opportunity (Reopened_From_Booking_On__c).
        String bookedStatus = System.Label.Lead_Booked_Status;
        Set<Id> bookedReopened = new Set<Id>();
        Set<Id> waitingVisit = new Set<Id>();
        List<Opportunity> resetOpps = new List<Opportunity>();

        for (EnquiryMatch m : matches) {
            Id leadId = m.primary.Id;
            String status = statusNow.containsKey(leadId) ? statusNow.get(leadId) : m.primary.Status;
            String oppState = LeadOpportunityService.stateOf(oppByLead.get(leadId));
            Boolean isInactive = !statusNow.containsKey(leadId)
                && ((status != null && inactive.contains(status.trim().toLowerCase()))
                    || oppState == LeadOpportunityService.STATE_LOST);
            if (statusNow.containsKey(leadId)) isInactive = false;   // already re-opened by an earlier enquiry
            Boolean bookedReopen = !statusNow.containsKey(leadId) && !isInactive
                && oppState == LeadOpportunityService.STATE_WON
                && String.isNotBlank(bookedStatus) && status == bookedStatus;
            if (!isInactive && (bookedReopen || m.primary.Reopened_From_Booking_On__c != null)) {
                waitingVisit.add(leadId);
            }
            m.leadType = (isInactive || bookedReopen) ? TYPE_RE_OPENED : TYPE_RE_ENGAGED;
            // Open deal: Re-Engaged, bell to the Opportunity owner, Re-Enquiry linked to that
            // Opportunity; owner and status unchanged. Not while a reopened booked customer waits
            // for a new site visit (waitingVisit).
            if (!isInactive && !waitingVisit.contains(leadId)
                    && (oppState == LeadOpportunityService.STATE_OPEN
                        || oppState == LeadOpportunityService.STATE_WON)) {
                liveOppByLead.put(leadId, oppByLead.get(leadId));
            }

            Lead upd = updates.get(leadId);
            if (upd == null) {
                upd = new Lead(Id = leadId);
                updates.put(leadId, upd);
            }
            upd.Lead_Type__c = m.leadType;   // latest enquiry wins
            if (isInactive) {
                upd.Status = STATUS_NEW;
                statusNow.put(leadId, STATUS_NEW);
                reopened.add(leadId);
            }
            if (bookedReopen) {
                // Owner and Sales Manager kept: not added to `reopened` (no Round Robin).
                upd.Status = STATUS_NEW;
                upd.Reopened_From_Booking_On__c = System.now();
                statusNow.put(leadId, STATUS_NEW);
                bookedReopened.add(leadId);
                resetOpps.add(oppByLead.get(leadId));
            }
            copyLatestDetails(m.enquiry, upd, m.primary, channel);

            Id projectId = m.enquiry.Project__c != null ? m.enquiry.Project__c
                         : (upd.Project__c != null ? upd.Project__c : m.primary.Project__c);
            if (projectId == null) {
                skippedNoProject.add(leadId);   // Re_Enquiry__c.Project__c is required
                continue;
            }
            Re_Enquiry__c re = buildEnquiry(leadId, m.leadType, projectId, m.enquiry, channel);
            if (liveOppByLead.containsKey(leadId)) re.Opportunity__c = liveOppByLead.get(leadId).Id;
            else if (bookedReopen) re.Opportunity__c = oppByLead.get(leadId).Id;   // why the deal was reset
            history.add(re);
            historyMatches.add(m);
        }

        // Re-Opened: a new Sales Coordinator by Round Robin (Owner + Sales Coordinator)
        // and the Sales Manager cleared, so the next Site Visit gets a new one.
        if (!reopened.isEmpty()) {
            List<Lead> rotate = new List<Lead>();
            Map<Id, Id> previousOwners = new Map<Id, Id>();
            for (EnquiryMatch m : matches) {
                Lead upd = updates.get(m.primary.Id);
                if (!reopened.contains(upd.Id) || previousOwners.containsKey(upd.Id)) continue;
                rotate.add(upd);
                previousOwners.put(upd.Id, m.primary.OwnerId);
            }
            if (reopenOwner != null) {
                // Entered by a Sales Co-ordinator in the New Lead form: owned by that Co-ordinator.
                RoundRobinService.assignReopenedTo(rotate, reopenOwner);
            } else {
                RoundRobinService.reassignReopened(rotate, previousOwners);
            }
        }

        // Booked customers: the Opportunity first (no longer booked), then the Lead can leave Booked.
        LeadOpportunityService.resetBookedOpportunities(resetOpps);

        serviceUpdate = true;
        try {
            update updates.values();
        } finally {
            serviceUpdate = false;
        }

        // Final owner of each Lead (unchanged unless Re-Opened was rotated).
        Map<Id, Id> ownerByLead = new Map<Id, Id>();
        Map<Id, String> nameByLead = new Map<Id, String>();
        Map<Id, String> mobileByLead = new Map<Id, String>();
        Map<Id, Id> projectByLead = new Map<Id, Id>();
        for (EnquiryMatch m : matches) {
            Lead upd = updates.get(m.primary.Id);
            ownerByLead.put(m.primary.Id, upd.OwnerId != null ? upd.OwnerId : m.primary.OwnerId);
            nameByLead.put(m.primary.Id, customerName(m.primary));
            mobileByLead.put(m.primary.Id, m.primary.Primary_Phone_No__c);
            projectByLead.put(m.primary.Id, upd.Project__c != null ? upd.Project__c : m.primary.Project__c);
        }

        for (Integer i = 0; i < history.size(); i++) {
            Id owner = ownerByLead.get(history[i].Lead__c);
            if (isUser(owner)) history[i].OwnerId = owner;
        }
        if (!history.isEmpty()) {
            insert history;
        }

        // on-site walk-in of an existing customer (Sales Manager, walk-in source): the project's open
        // visit is completed, else a Completed visit is added (SalesCreditService Q-10).
        // Auto-merged duplicates already got theirs in SalesCreditService.leadsAfterInsert.
        Map<Id, Lead> onSite = new Map<Id, Lead>();
        for (EnquiryMatch m : matches) {
            if (channel == CHANNEL_MERGED) break;
            if (SalesCreditService.isOnSiteEnquiry(m.enquiry) && !onSite.containsKey(m.primary.Id)) onSite.put(m.primary.Id, m.enquiry);
        }
        SalesCreditService.completeOnSiteVisits(onSite);

        if (notify) {
            Map<Id, String> typeByLead = new Map<Id, String>();
            for (EnquiryMatch m : matches) typeByLead.put(m.primary.Id, m.leadType);
            notifyOwners(ownerByLead, typeByLead, nameByLead, mobileByLead, projectByLead, liveOppByLead,
                         bookedReopened);
        }
        if (!skippedNoProject.isEmpty()) {
            // Expected (e.g. WhatsApp enquiries without a project): not an error.
            System.debug(LoggingLevel.INFO, 'Re-Enquiry not created (no Project on enquiry or Lead) for Lead(s): '
                + String.join(skippedNoProject, ', '));
        }
    }

    /**
     * Copies the enquiry onto the primary Lead update:
     *  - latest enquiry details (only values the enquiry actually has),
     *  - LeadSource with its dependent Sub Source,
     *  - new phone / email / WhatsApp only into blank contact fields,
     *  - the enquiry message appended to Description.
     */
    private static void copyLatestDetails(Lead enquiry, Lead upd, Lead primary, String channel) {
        // R-2: an on-site walk-in of an existing customer keeps the lead's Lead Source
        // (the Re-Enquiry still records Walkin); other channels: latest source wins.
        Boolean onSiteWalkIn = SalesCreditService.isOnSiteEnquiry(enquiry);
        if (String.isNotBlank(enquiry.LeadSource) && !onSiteWalkIn) {
            upd.LeadSource         = enquiry.LeadSource;
            upd.Lead_Sub_Source__c = enquiry.Lead_Sub_Source__c;   // dependent picklist
        }
        for (String field : detailFields()) {
            Object value = enquiry.get(field);
            if (value != null && String.isNotBlank(String.valueOf(value))) {
                upd.put(field, value);
            }
        }

        // Phones: a new number goes into Secondary Phone No if it is empty.
        Set<String> knownPhones = new Set<String>{
            primary.Primary_Phone_Key__c, primary.Secondary_Phone_Key__c, primary.WhatsApp_Phone_Key__c
        };
        for (String phone : new List<String>{ enquiry.Primary_Phone_No__c, enquiry.Secondary_Phone_No__c }) {
            String key = phoneKey(phone);
            if (key == null || knownPhones.contains(key)) continue;
            if (String.isBlank(primary.Secondary_Phone_No__c) && upd.Secondary_Phone_No__c == null) {
                upd.Secondary_Phone_No__c = phone;
            }
            knownPhones.add(key);
        }

        // Emails: a new address fills Primary Email Id if the Lead has no
        // email yet, otherwise Secondary Email Id if that is empty.
        Set<String> knownEmails = new Set<String>();
        for (String e : new List<String>{ primary.Primary_Email_Id__c, primary.Seconday_Email_Id__c, primary.Email }) {
            if (String.isNotBlank(e)) knownEmails.add(e.trim().toLowerCase());
        }
        Boolean hasPrimaryEmail = String.isNotBlank(primary.Primary_Email_Id__c) || String.isNotBlank(primary.Email);
        for (String email : new List<String>{ enquiry.Primary_Email_Id__c, enquiry.Seconday_Email_Id__c }) {
            if (String.isBlank(email) || knownEmails.contains(email.trim().toLowerCase())) continue;
            if (!hasPrimaryEmail && upd.Primary_Email_Id__c == null) {
                upd.Primary_Email_Id__c = email.trim();
                hasPrimaryEmail = true;
            } else if (String.isBlank(primary.Seconday_Email_Id__c) && upd.Seconday_Email_Id__c == null) {
                upd.Seconday_Email_Id__c = email.trim();
            }
            knownEmails.add(email.trim().toLowerCase());
        }

        if (String.isBlank(primary.WhatsApp_Number__c) && String.isNotBlank(enquiry.WhatsApp_Number__c)) {
            upd.WhatsApp_Number__c = enquiry.WhatsApp_Number__c;
        }

        if (String.isNotBlank(enquiry.Description)) {
            String base  = upd.Description != null ? upd.Description : primary.Description;
            String block = '[' + String.valueOf(System.now()) + ' | ' + channel + ' enquiry]\n'
                         + enquiry.Description.trim();
            String text  = String.isBlank(base) ? block : base + '\n\n' + block;
            upd.Description = text.length() > DESC_MAX ? text.substring(text.length() - DESC_MAX) : text;
        }
    }

    /** Fresh Re-Enquiry for every new Lead that is not a pending duplicate. */
    private static void createFreshEnquiries(List<Lead> leads) {
        List<Re_Enquiry__c> history = new List<Re_Enquiry__c>();
        List<Id> skippedNoProject = new List<Id>();
        String channel = currentChannel != null ? currentChannel : CHANNEL_DIRECT;

        for (Lead l : leads) {
            if (l.Is_Duplicate__c == true || l.Lead_Type__c != TYPE_FRESH) continue;
            if (l.Project__c == null) {
                skippedNoProject.add(l.Id);
                continue;
            }
            Re_Enquiry__c re = buildEnquiry(l.Id, TYPE_FRESH, l.Project__c, l, channel);
            if (isUser(l.OwnerId)) re.OwnerId = l.OwnerId;
            history.add(re);
        }
        if (!history.isEmpty()) {
            insert history;
        }
        if (!skippedNoProject.isEmpty()) {
            // Expected (e.g. WhatsApp enquiries without a project): not an error.
            System.debug(LoggingLevel.INFO, 'Fresh Re-Enquiry not created (no Project) for Lead(s): '
                + String.join(skippedNoProject, ', '));
        }
    }

    private static Re_Enquiry__c buildEnquiry(Id leadId, String leadType, Id projectId, Lead enquiry, String channel) {
        return new Re_Enquiry__c(
            Lead__c                 = leadId,
            Lead_Type__c            = leadType,
            Project__c              = projectId,
            Source__c               = enquiry.LeadSource,
            Sub_Source__c           = enquiry.Lead_Sub_Source__c,
            // not every enquiry row is queried with the partner (e.g. flagged duplicates)
            Channel_Partner__c      = (Id) enquiry.getPopulatedFieldsAsMap().get('Channel_Partner__c'),
            Source_Type__c          = channel,
            Re_Enquiry_Date_Time__c = System.now()
        );
    }

    /** Enqueues the merge of flagged duplicates, if a job slot is available. */
    private static void queueMerges(List<Lead> newLeads) {
        List<Id> duplicateIds = new List<Id>();
        for (Lead l : newLeads) {
            if (l.Is_Duplicate__c == true) duplicateIds.add(l.Id);
        }
        if (duplicateIds.isEmpty()) return;

        if (Limits.getQueueableJobs() < Limits.getLimitQueueableJobs()) {
            System.enqueueJob(new MergeJob(duplicateIds));
        } else {
            log('Merge not queued (no async job slot). Duplicate Lead(s) left flagged: '
                + String.join(duplicateIds, ', '), null);
        }
    }

    // =====================================================================
    //  5. MATCHING
    // =====================================================================

    /**
     * Returns, for each enquiry index, the oldest existing Lead it matches.
     * excludeIds: Leads that can never be the primary (e.g. the enquiries).
     */
    private static Map<Integer, Lead> findPrimaries(List<Lead> enquiries, Set<Id> excludeIds, Boolean lock) {
        Map<Integer, Lead> result = new Map<Integer, Lead>();

        Set<String> phoneKeys = new Set<String>();
        Set<String> emails = new Set<String>();
        for (Lead l : enquiries) {
            for (String key : matchKeys(l)) {
                if (key.startsWith('P:')) phoneKeys.add(key.substring(2));
                else emails.add(key.substring(2));
            }
        }
        if (phoneKeys.isEmpty() && emails.isEmpty()) return result;

        String soql = 'SELECT ' + PRIMARY_FIELDS + ' FROM Lead'
            + ' WHERE IsConverted = false AND Is_Duplicate__c = false AND Id NOT IN :excludeIds'
            + ' AND (Primary_Phone_Key__c IN :phoneKeys OR Secondary_Phone_Key__c IN :phoneKeys'
            + ' OR WhatsApp_Phone_Key__c IN :phoneKeys'
            + ' OR Primary_Email_Id__c IN :emails OR Seconday_Email_Id__c IN :emails OR Email IN :emails)';
        if (lock) soql += ' FOR UPDATE';
        List<Lead> existing = Database.query(soql);
        if (existing.isEmpty()) return result;

        // Oldest Lead per key
        Map<String, Lead> oldestByKey = new Map<String, Lead>();
        for (Lead ex : existing) {
            for (String key : matchKeys(ex)) {
                Lead current = oldestByKey.get(key);
                if (current == null || ex.CreatedDate < current.CreatedDate) {
                    oldestByKey.put(key, ex);
                }
            }
        }

        for (Integer i = 0; i < enquiries.size(); i++) {
            Lead best = null;
            for (String key : matchKeys(enquiries[i])) {
                Lead candidate = oldestByKey.get(key);
                if (candidate != null && (best == null || candidate.CreatedDate < best.CreatedDate)) {
                    best = candidate;
                }
            }
            if (best != null) result.put(i, best);
        }
        return result;
    }

    private static final String PRIMARY_FIELDS =
        'Id, Name, Salutation, FirstName, LastName, CreatedDate, OwnerId, Status, LeadSource, '
        + 'Lead_Sub_Source__c, Project__c, WhatsApp_Phone_Key__c, '
        + 'Description, Email, Primary_Phone_No__c, Secondary_Phone_No__c, Primary_Phone_Key__c, '
        + 'Secondary_Phone_Key__c, Primary_Email_Id__c, Seconday_Email_Id__c, WhatsApp_Number__c, '
        + 'Is_Duplicate__c, Lead_Type__c, Reopened_From_Booking_On__c';

    /** New Lead form: the running user when that user is a Sales Co-ordinator (SalesCreditService.roleOf), else null. */
    private static Id coordinatorSelfOwner() {
        Id me = UserInfo.getUserId();
        return SalesCreditService.roleOf(me) == SalesCreditService.ROLE_SC ? me : null;
    }

    private static List<Lead> queryPrimaryFields(Set<Id> leadIds) {
        return Database.query('SELECT ' + PRIMARY_FIELDS + ' FROM Lead WHERE Id IN :leadIds');
    }

    /** Match keys of a Lead: "P:" + normalised phone, "E:" + lower-case email. */
    @TestVisible
    private static Set<String> matchKeys(Lead l) {
        Set<String> keys = new Set<String>();
        for (String phone : new List<String>{ l.Primary_Phone_No__c, l.Secondary_Phone_No__c, l.WhatsApp_Number__c }) {
            String key = phoneKey(phone);
            if (key != null) keys.add('P:' + key);
        }
        for (String email : new List<String>{ l.Primary_Email_Id__c, l.Seconday_Email_Id__c, l.Email }) {
            if (String.isNotBlank(email)) keys.add('E:' + email.trim().toLowerCase());
        }
        return keys;
    }

    @TestVisible
    private static String phoneKey(String phone) {
        return String.isBlank(phone) ? null : GallaboxAPIHelper.normalizePhone(phone);
    }

    /**
     * Keeps the standard and new contact fields in step (fills whichever is
     * blank from the other) and refreshes the phone keys. Old Leads and
     * integrations that only set Phone / Email therefore still get the new
     * fields, and code that reads Phone / Email keeps working.
     */
    @TestVisible
    private static void prepareContactFields(Lead l) {
        if (String.isBlank(l.Primary_Phone_No__c) && String.isNotBlank(l.Phone)) {
            l.Primary_Phone_No__c = l.Phone;
        } else if (String.isBlank(l.Primary_Phone_No__c) && String.isNotBlank(l.MobilePhone)) {
            // channels that send only a mobile (e.g. lead forms, call systems): Primary Phone is required
            l.Primary_Phone_No__c = l.MobilePhone;
            if (String.isBlank(l.Phone)) l.Phone = l.MobilePhone;
        } else if (String.isBlank(l.Phone) && String.isNotBlank(l.Primary_Phone_No__c)) {
            l.Phone = l.Primary_Phone_No__c;
        }
        if (String.isBlank(l.Primary_Email_Id__c) && String.isNotBlank(l.Email)) {
            l.Primary_Email_Id__c = l.Email;
        } else if (String.isBlank(l.Email) && String.isNotBlank(l.Primary_Email_Id__c)) {
            l.Email = l.Primary_Email_Id__c;
        }
        l.Primary_Phone_Key__c   = phoneKey(l.Primary_Phone_No__c);
        l.Secondary_Phone_Key__c = phoneKey(l.Secondary_Phone_No__c);
        l.WhatsApp_Phone_Key__c  = phoneKey(l.WhatsApp_Number__c);
    }

    // =====================================================================
    //  6. HELPERS
    // =====================================================================

    /** Builds a Lead from the recordEditForm field map (createable fields only). */
    @TestVisible
    private static Lead buildLeadFromFields(String fieldsJson) {
        Lead l = new Lead();
        if (String.isBlank(fieldsJson)) return l;

        Map<String, Object> values = (Map<String, Object>) JSON.deserializeUntyped(fieldsJson);
        Map<String, Schema.SObjectField> fieldMap = Schema.SObjectType.Lead.fields.getMap();

        for (String name : values.keySet()) {
            Object value = values.get(name);
            Schema.SObjectField field = fieldMap.get(name);
            if (field == null || value == null || String.isBlank(String.valueOf(value))) continue;

            Schema.DescribeFieldResult d = field.getDescribe();
            if (!d.isCreateable()) continue;

            String text = String.valueOf(value);
            switch on d.getType() {
                when BOOLEAN {
                    l.put(name, Boolean.valueOf(text));
                }
                when DOUBLE, CURRENCY, PERCENT, INTEGER, LONG {
                    l.put(name, Decimal.valueOf(text));
                }
                when DATE {
                    l.put(name, Date.valueOf(text));
                }
                when DATETIME {
                    l.put(name, (Datetime) JSON.deserialize('"' + text + '"', Datetime.class));
                }
                when REFERENCE {
                    l.put(name, Id.valueOf(text));
                }
                when else {
                    l.put(name, text);
                }
            }
        }
        return l;
    }

    /**
     * Bell notification ("Lead Notification" type), formal and minimal:
     *   Re-Engaged, open Opportunity -> Opportunity owner (Lead owner if inactive),
     *       opens the Opportunity: "Repeat Enquiry – {Customer}"
     *       "The customer has enquired again. Opportunity: {name}. Mobile: …. Project: …."
     *   Re-Engaged, no open Opportunity -> Lead owner: "Repeat Enquiry – {Customer}"
     *   Re-Opened -> new Lead owner: "Lead Re-Opened – {Customer}"
     *       "This Lead has been reopened and assigned to you. Mobile: …. Project: …."
     * Only details that have a value are shown.
     */
    private static void notifyOwners(Map<Id, Id> ownerByLead, Map<Id, String> typeByLead,
                                     Map<Id, String> nameByLead, Map<Id, String> mobileByLead,
                                     Map<Id, Id> projectByLead, Map<Id, Opportunity> liveOppByLead,
                                     Set<Id> bookedReopened) {
        List<CustomNotificationType> types = [
            SELECT Id FROM CustomNotificationType WHERE DeveloperName = 'Lead_Notification' LIMIT 1
        ];
        if (types.isEmpty()) return;

        Map<Id, String> projectNames = new Map<Id, String>();
        Set<Id> projectIds = new Set<Id>(projectByLead.values());
        projectIds.remove(null);
        if (!projectIds.isEmpty()) {
            for (Project__c p : [SELECT Id, Name FROM Project__c WHERE Id IN :projectIds WITH SYSTEM_MODE]) {
                projectNames.put(p.Id, p.Name);
            }
        }

        for (Id leadId : ownerByLead.keySet()) {
            Boolean reopened = typeByLead.get(leadId) == TYPE_RE_OPENED;
            Opportunity live = reopened ? null : liveOppByLead.get(leadId);

            Id recipient = ownerByLead.get(leadId);
            Id target = leadId;
            if (live != null && live.Owner != null && live.Owner.IsActive) {
                recipient = live.OwnerId;
                target = live.Id;
            }
            if (!isUser(recipient)) continue;

            List<String> details = new List<String>();
            if (live != null) details.add('Opportunity: ' + live.Name);
            String mobile = mobileByLead.get(leadId);
            String project = projectNames.get(projectByLead.get(leadId));
            if (String.isNotBlank(mobile)) details.add('Mobile: ' + mobile);
            if (String.isNotBlank(project)) details.add('Project: ' + project);
            String detailText = details.isEmpty() ? '' : ' ' + String.join(details, '. ') + '.';

            String title = (reopened ? 'Lead Re-Opened – ' : 'Repeat Enquiry – ') + nameByLead.get(leadId);
            Boolean bookedCustomer = live != null && live.IsWon;
            String body = (reopened
                    ? 'This Lead has been reopened and assigned to you.'
                    : (bookedCustomer ? 'Your booked customer has enquired again.' : 'The customer has enquired again.'))
                + detailText;
            if (bookedReopened.contains(leadId)) {
                // Booked customer reopened: the Lead owner (owner kept), not the Opportunity owner.
                body = System.Label.Lead_Booked_Reopened_Notice + detailText;
            }
            try {
                Messaging.CustomNotification n = new Messaging.CustomNotification();
                n.setNotificationTypeId(types[0].Id);
                n.setTargetId(target);
                n.setTitle(title.abbreviate(250));
                n.setBody(body.abbreviate(750));
                n.send(new Set<String>{ recipient });
                notifiedUsers.add(recipient);
            } catch (Exception e) {
                log('Notification failed for Lead ' + leadId + ': ' + e.getMessage(), null);
            }
        }
    }

    /** Salutation + First Name + Last Name, blanks skipped. */
    @TestVisible
    private static String customerName(Lead l) {
        List<String> parts = new List<String>();
        for (String part : new List<String>{ l.Salutation, l.FirstName, l.LastName }) {
            if (String.isNotBlank(part)) parts.add(part.trim());
        }
        return parts.isEmpty() ? l.Name : String.join(parts, ' ');
    }

    /** Name of a Lead owner (user or queue), read directly from User / Group. */
    private static String ownerName(Id ownerId) {
        if (ownerId == null) return null;
        if (isUser(ownerId)) {
            for (User u : [SELECT Name FROM User WHERE Id = :ownerId LIMIT 1]) return u.Name;
        } else {
            for (Group g : [SELECT Name FROM Group WHERE Id = :ownerId LIMIT 1]) return g.Name;
        }
        return null;
    }

    private static Boolean isUser(Id ownerId) {
        return ownerId != null && ownerId.getSObjectType() == User.SObjectType;
    }

    private static AuraHandledException auraError(String message) {
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }

    /** Writes an Integration_Log__c row. Never throws. */
    private static void log(String message, String body) {
        try {
            insert new Integration_Log__c(
                Apex_Class__c    = 'LeadEnquiryService',
                Error_Message__c = message != null ? message.abbreviate(32000) : null,
                JSON__c          = body != null ? body.abbreviate(32000) : null,
                Status_Code__c   = 'WARN'
            );
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'LeadEnquiryService log failed: ' + e.getMessage());
        }
    }
}