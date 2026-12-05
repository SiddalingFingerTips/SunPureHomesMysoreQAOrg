@isTest
private class LeadWhatsappTest {

    /* ------------------------- harness ------------------------- */

    private static void setRest(String uri, Map<String, String> params, String body) {
        RestRequest req = new RestRequest();
        req.requestURI = uri;
        req.httpMethod = body == null ? 'GET' : 'POST';
        if (params != null) req.params.putAll(params);
        if (body != null) req.requestBody = Blob.valueOf(body);
        RestContext.request  = req;
        RestContext.response = new RestResponse();
    }

    private static Integer status() {
        return RestContext.response == null ? null : RestContext.response.statusCode;
    }

    private static Id projectId(String nm) {
        return [SELECT Id FROM Project__c WHERE Name = :nm LIMIT 1].Id;
    }

    private static Lead leadNamed(String lastName) {
        return [SELECT Id, Name, Status, Phone, MobilePhone, OwnerId
                FROM Lead WHERE LastName = :lastName LIMIT 1];
    }

    @TestSetup
    static void seed() {
        insert new Project__c(Name = 'Rare Earth');
        Id proj = [SELECT Id FROM Project__c WHERE Name = 'Rare Earth' LIMIT 1].Id;

        // All phones are stored WITHOUT spaces. The class pre-filters with
        // Phone LIKE '%<last10>', which matches the raw stored string, so an
        // embedded space defeats the query before last10Equals() ever runs.
        //
        // Every seeded number has a DISTINCT final 10 digits. Matching is by
        // last-10-digit equality, so a longer stored value ending in another
        // lead's 10 digits would legitimately match both.
        insert new List<Lead>{
            // Lead only, no site visit. Country code prefix, no spaces.
            new Lead(Primary_Phone_No__c = '+919876500021', LastName = 'LeadOnly', Company = 'Gallabox',
                     Phone = '+919876500021', Round_Robin__c = false),
            // Same digits in both Phone and MobilePhone -> matchedPhoneField 'Both'
            new Lead(Primary_Phone_No__c = '9876500022', LastName = 'BothFields', Company = 'Gallabox',
                     Phone = '9876500022', MobilePhone = '+919876500022',
                     Round_Robin__c = false),
            // Digits only on MobilePhone
            new Lead(Primary_Phone_No__c = '9876500023', LastName = 'MobileOnly', Company = 'Gallabox',
                     MobilePhone = '9876500023', Round_Robin__c = false),
            // Will get site visits attached below
            new Lead(Primary_Phone_No__c = '9876500024', LastName = 'HasVisits', Company = 'Gallabox',
                     Phone = '9876500024', Round_Robin__c = false),
            // Differs from HasVisits in the final 10 digits, so a search for
            // 9876500024 must never return it.
            new Lead(Primary_Phone_No__c = '9876500025', LastName = 'DifferentTail', Company = 'Gallabox',
                     Phone = '9876500025', Round_Robin__c = false)
        };

        Id hasVisits = [SELECT Id FROM Lead WHERE LastName = 'HasVisits' LIMIT 1].Id;
        insert new List<Site_Visit__c>{
            new Site_Visit__c(Lead__c = hasVisits, Project__c = proj,
                              Scheduled_Date_Time__c = Datetime.newInstanceGmt(Date.today().year() + 1, 9, 1, 6, 0, 0),
                              Status__c = 'Scheduled', Visit_Type__c = 'First Visit'),
            new Site_Visit__c(Lead__c = hasVisits, Project__c = proj,
                              Scheduled_Date_Time__c = Datetime.newInstanceGmt(Date.today().year() + 1, 9, 8, 6, 0, 0),
                              Status__c = 'Scheduled', Visit_Type__c = 'Revisit')
        };
    }

    /* ------------------------- site visit stage ------------------------- */

    @isTest
    static void testMatchesSiteVisitStage() {
        Lead ld = leadNamed('HasVisits');

        LeadWhatsapp.LookupResponse r = LeadWhatsapp.lookup('9876500024');

        System.assertEquals('Existing', r.status, r.message);
        System.assertEquals('Site Visit', r.matchedOn, 'site visit outranks lead');
        System.assertEquals(ld.Id, (Id) r.leadId, 'lead context populated');
        System.assertEquals(ld.Status, r.leadStatus, 'lead status');
        System.assertEquals(1, r.totalLeadsMatched, 'only the exact-tail lead');
        System.assertEquals(2, r.totalSiteVisits, 'both visits counted');
        System.assertNotEquals(null, r.siteVisitId, 'site visit id');
        System.assertEquals(r.siteVisitId, r.recordId, 'recordId is the visit');
        System.assertEquals(r.siteVisitCreatedDate, r.recordCreatedDate, 'record timestamps');
        System.assertNotEquals(null, r.leadCreatedDate, 'lead created date');
    }

    @isTest
    static void testAllSiteVisitsReturnedNewestFirst() {
        LeadWhatsapp.LookupResponse r = LeadWhatsapp.lookup('9876500024');

        System.assertNotEquals(null, r.siteVisits, 'visit list populated');
        System.assertEquals(2, r.siteVisits.size(), 'both visits listed');
        System.assertEquals(r.siteVisitId, r.siteVisits[0].id, 'first entry is the matched visit');
        System.assert(r.siteVisits[0].createdDate >= r.siteVisits[1].createdDate,
            'newest first');

        LeadWhatsapp.SiteVisitInfo info = r.siteVisits[0];
        System.assertEquals(projectId('Rare Earth'), (Id) info.projectId, 'project id');
        System.assertEquals('Rare Earth', info.projectName, 'project name');
        System.assertEquals('Scheduled', info.status, 'visit status');
        System.assertNotEquals(null, info.name, 'auto-number name');
        System.assertNotEquals(null, info.scheduledDateTime, 'scheduled datetime');
    }

    @isTest
    static void testOwnerCopiedFromSiteVisit() {
        LeadWhatsapp.LookupResponse r = LeadWhatsapp.lookup('9876500024');

        Site_Visit__c sv = [SELECT OwnerId, Owner.Name, Owner.Email
                            FROM Site_Visit__c WHERE Id = :(Id) r.siteVisitId];
        System.assertEquals(sv.OwnerId, (Id) r.ownerId, 'owner from the visit');
        System.assertEquals(sv.Owner.Name, r.ownerName, 'owner name');
        System.assertEquals(sv.Owner.Email, r.ownerEmail, 'owner email');
    }

    /* ------------------------- lead-only stage ------------------------- */

    @isTest
    static void testMatchesLeadOnly() {
        Lead ld = leadNamed('LeadOnly');

        LeadWhatsapp.LookupResponse r = LeadWhatsapp.lookup('9876500021');

        System.assertEquals('Existing', r.status, r.message);
        System.assertEquals('Lead', r.matchedOn, 'no site visit yet');
        System.assertEquals(ld.Id, (Id) r.recordId, 'recordId is the lead');
        System.assertEquals(ld.Id, (Id) r.leadId, 'lead id');
        System.assertEquals('Phone', r.matchedPhoneField, 'matched on Phone');
        System.assertEquals(1, r.totalLeadsMatched, 'one lead');
        System.assertEquals(0, r.totalSiteVisits, 'no visits');
        System.assertEquals(null, r.siteVisitId, 'no visit id');
        System.assertEquals(null, r.siteVisits, 'visit list stays null for lead-only');
        System.assertEquals(ld.OwnerId, (Id) r.ownerId, 'owner from the lead');
    }

    @isTest
    static void testMatchedPhoneFieldVariants() {
        System.assertEquals('Both', LeadWhatsapp.lookup('9876500022').matchedPhoneField,
            'digits in Phone and MobilePhone');
        // Primary Phone is required and a mobile-only lead gets Phone filled from Mobile
        // (LeadEnquiryService.prepareContactFields), so the number is in both fields.
        System.assertEquals('Both', LeadWhatsapp.lookup('9876500023').matchedPhoneField,
            'mobile-only lead: Phone is filled from Mobile');
    }

    /* ------------------------- normalization ------------------------- */

    @isTest
    static void testFormattingAndCountryCodeTolerated() {
        // The SEARCH term is normalized by digitsOnly(), so any formatting the
        // caller sends is fine as long as the final 10 digits are present.
        Id expected = leadNamed('LeadOnly').Id;

        for (String input : new List<String>{
                '9876500021', '+91 98765 00021', '919876500021',
                '09876500021', '+919876500021', '98765-00021',
                '(98765) 00021'
        }) {
            LeadWhatsapp.LookupResponse r = LeadWhatsapp.lookup(input);
            System.assertEquals('Existing', r.status, input + ' -> ' + r.message);
            System.assertEquals(expected, (Id) r.leadId, 'matched ' + input);
        }
    }

    @isTest
    static void testDifferentTailNotMatched() {
        // 9876500025 differs from 9876500024 in the final digit. Matching is
        // last-10-digit EQUALITY, so each number resolves to its own lead only.
        LeadWhatsapp.LookupResponse r = LeadWhatsapp.lookup('9876500025');

        System.assertEquals('Existing', r.status, r.message);
        System.assertEquals(leadNamed('DifferentTail').Id, (Id) r.leadId, 'its own lead');
        System.assertEquals('Lead', r.matchedOn, 'that lead has no visits');
        System.assertEquals(1, r.totalLeadsMatched, 'HasVisits not pulled in');
        System.assertEquals(0, r.totalSiteVisits, 'no visits under it');
    }

    @isTest
    static void testCountryCodePrefixResolvesToSameLead() {
        // A stored value and a search term that share the same final 10 digits
        // are the same number, whatever prefix either carries.
        LeadWhatsapp.LookupResponse r = LeadWhatsapp.lookup('919876500025');

        System.assertEquals('Existing', r.status, r.message);
        System.assertEquals(leadNamed('DifferentTail').Id, (Id) r.leadId,
            'prefix ignored on both sides');
    }

    /* ------------------------- fresh / error ------------------------- */

    @isTest
    static void testFreshWhenNoMatch() {
        LeadWhatsapp.LookupResponse r = LeadWhatsapp.lookup('9000000099');

        System.assertEquals('Fresh', r.status, r.message);
        System.assertEquals(0, r.totalLeadsMatched, 'no leads');
        System.assertEquals(0, r.totalSiteVisits, 'no visits');
        System.assertEquals(null, r.recordId, 'no record');
        System.assertEquals(null, r.ownerId, 'no owner');
        System.assertEquals(null, r.siteVisits, 'visit list null');
    }

    @isTest
    static void testBlankNumberRejected() {
        setRest('/services/apexrest/leadwhatsapp/', null, null);
        LeadWhatsapp.LookupResponse r = LeadWhatsapp.lookup(null);

        System.assertEquals('Error', r.status, 'blank rejected');
        System.assertEquals('Mobile number parameter is required.', r.message, 'message');
        System.assertEquals(400, status(), 'status');
    }

    @isTest
    static void testShortNumberRejected() {
        setRest('/services/apexrest/leadwhatsapp/', null, null);
        LeadWhatsapp.LookupResponse r = LeadWhatsapp.lookup('507025728');

        System.assertEquals('Error', r.status, 'partial number rejected');
        System.assert(r.message.startsWith('Mobile number must contain at least 10 digits'),
            r.message);
        System.assertEquals(400, status(), 'status');
    }

    @isTest
    static void testNonNumericRejected() {
        setRest('/services/apexrest/leadwhatsapp/', null, null);
        LeadWhatsapp.LookupResponse r = LeadWhatsapp.lookup('not-a-number');

        System.assertEquals('Error', r.status, 'no digits at all');
        System.assertEquals(400, status(), 'status');
    }

    /* ------------------------- GET entry point ------------------------- */

    @isTest
    static void testGetWithMobileParam() {
        setRest('/services/apexrest/leadwhatsapp/',
                new Map<String, String>{ 'mobile' => '9876500021' }, null);

        LeadWhatsapp.LookupResponse r = LeadWhatsapp.doGet();

        System.assertEquals('Existing', r.status, r.message);
        System.assertEquals(leadNamed('LeadOnly').Id, (Id) r.leadId, 'lead matched');
        System.assertEquals('9876500021', r.searchedNumber, 'number echoed');
    }

    @isTest
    static void testGetWithPhoneParamFallback() {
        setRest('/services/apexrest/leadwhatsapp/',
                new Map<String, String>{ 'phone' => '9876500021' }, null);

        LeadWhatsapp.LookupResponse r = LeadWhatsapp.doGet();
        System.assertEquals('Existing', r.status, r.message);
    }

    @isTest
    static void testGetWithNumberInPath() {
        setRest('/services/apexrest/leadwhatsapp/9876500021', null, null);

        LeadWhatsapp.LookupResponse r = LeadWhatsapp.doGet();

        System.assertEquals('Existing', r.status, r.message);
        System.assertEquals(leadNamed('LeadOnly').Id, (Id) r.leadId, 'path segment used');
    }

    @isTest
    static void testGetWithShortPathSegmentIgnored() {
        // Fewer than 6 digits in the path is not treated as a number, so the
        // request falls through to the missing-parameter error.
        setRest('/services/apexrest/leadwhatsapp/123', null, null);

        LeadWhatsapp.LookupResponse r = LeadWhatsapp.doGet();

        System.assertEquals('Error', r.status, 'short path ignored');
        System.assertEquals('Mobile number parameter is required.', r.message, 'message');
    }

    /* ------------------------- POST entry point ------------------------- */

    @isTest
    static void testPostWithJsonBody() {
        setRest('/services/apexrest/leadwhatsapp/', null, '{"mobile":"9876500024"}');

        LeadWhatsapp.LookupResponse r = LeadWhatsapp.doPost();

        System.assertEquals('Existing', r.status, r.message);
        System.assertEquals('Site Visit', r.matchedOn, 'visit stage');
        System.assertEquals('9876500024', r.searchedNumber, 'number from body');
    }

    @isTest
    static void testPostWithNumericJsonValue() {
        setRest('/services/apexrest/leadwhatsapp/', null, '{"mobile":9876500021}');

        LeadWhatsapp.LookupResponse r = LeadWhatsapp.doPost();

        System.assertEquals('Existing', r.status, r.message);
        System.assertEquals(leadNamed('LeadOnly').Id, (Id) r.leadId, 'unquoted number handled');
    }

    @isTest
    static void testPostParamWinsOverBody() {
        setRest('/services/apexrest/leadwhatsapp/',
                new Map<String, String>{ 'mobile' => '9876500021' },
                '{"mobile":"9876500024"}');

        LeadWhatsapp.LookupResponse r = LeadWhatsapp.doPost();

        System.assertEquals(leadNamed('LeadOnly').Id, (Id) r.leadId, 'param takes precedence');
    }

    @isTest
    static void testPostMalformedBodyFallsThroughToError() {
        setRest('/services/apexrest/leadwhatsapp/', null, '{"mobile":');

        LeadWhatsapp.LookupResponse r = LeadWhatsapp.doPost();

        System.assertEquals('Error', r.status, 'parse failure reported as missing number');
        System.assertEquals('Mobile number parameter is required.', r.message, 'message');
        System.assertEquals(400, status(), 'status');
    }

    @isTest
    static void testPostNullMobileInBody() {
        setRest('/services/apexrest/leadwhatsapp/', null, '{"mobile":null,"other":"x"}');

        LeadWhatsapp.LookupResponse r = LeadWhatsapp.doPost();

        System.assertEquals('Error', r.status, 'null value ignored');
        System.assertEquals(400, status(), 'status');
    }
}