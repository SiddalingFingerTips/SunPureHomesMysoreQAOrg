@isTest
private class GallaboxSiteVisitCreateTest {

    /* ------------------------- harness ------------------------- */

    private static void setRest(String body) {
        RestRequest req = new RestRequest();
        req.requestURI  = '/services/apexrest/gallabox/sitevisit';
        req.httpMethod  = 'POST';
        req.requestBody = body == null ? null : Blob.valueOf(body);
        RestContext.request  = req;
        RestContext.response = new RestResponse();
    }

    private static Map<String, Object> call(Object body) {
        setRest(body instanceof String ? (String) body : JSON.serialize(body));
        GallaboxSiteVisitCreate.createSiteVisit();
        return (Map<String, Object>) JSON.deserializeUntyped(
            RestContext.response.responseBody.toString());
    }

    private static Integer status() {
        return RestContext.response.statusCode;
    }

    /** Assert messages must never be null. Success responses carry no 'message' key. */
    private static String msg(Map<String, Object> r) {
        Object m = r.get('message');
        return m == null ? '(no message in response)' : String.valueOf(m);
    }

    /** Test visit year: next year, so visit dates are never in the past (validation rule). */
    private static final String Y = String.valueOf(Date.today().year() + 1);

    /** Expected UTC instant for an IST wall-clock time. */
    private static Datetime istUtc(Integer y, Integer mo, Integer d, Integer h, Integer mi) {
        return Datetime.newInstanceGmt(y, mo, d, h, mi, 0).addMinutes(-330);
    }

    private static User newAgent() {
        Id pid = UserInfo.getProfileId();
        for (Profile p : [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1]) {
            pid = p.Id;
        }
        String uq = 'gsv' + String.valueOf(Datetime.now().getTime());
        User u = new User(
            FirstName         = 'Visit',
            LastName          = 'Agent',
            Alias             = 'vagt',
            Email             = uq + '@bcstest.com',
            Username          = uq + '@bcstest.com.invalid',
            ProfileId         = pid,
            TimeZoneSidKey    = 'Asia/Kolkata',
            LocaleSidKey      = 'en_US',
            EmailEncodingKey  = 'UTF-8',
            LanguageLocaleKey = 'en_US'
        );
        insert u;
        return u;
    }

    private static Id projectId(String nm) {
        return [SELECT Id FROM Project__c WHERE Name = :nm LIMIT 1].Id;
    }

    private static Lead leadNamed(String lastName) {
        return [SELECT Id, Phone, Email FROM Lead WHERE LastName = :lastName LIMIT 1];
    }

    @TestSetup
    static void seed() {
        insert new List<Project__c>{
            new Project__c(Name = 'Rare Earth'),
            new Project__c(Name = 'H4')
        };

        List<Lead> lds = new List<Lead>{
            // no Project__c — must be told which project to visit
            new Lead(LastName = 'NoProject', Company = 'Gallabox',
                     Phone = '9876500011', Email = 'noproject@example.com',
                     Round_Robin__c = false),
            // carries a project — the visit can inherit it
            new Lead(LastName = 'WithProject', Company = 'Gallabox',
                     Phone = '9876500012', Email = 'withproject@example.com',
                     Round_Robin__c = false),
            // Stored unspaced: the lookup builds keys like '+919876500013' and
            // falls back to LIKE '%9876500013'. Embedded spaces defeat both.
            new Lead(LastName = 'PhoneOnly', Company = 'Gallabox',
                     Phone = '+919876500013', Round_Robin__c = false)
        };
        insert lds;

        update new Lead(Id = lds[1].Id,
                        Project__c = [SELECT Id FROM Project__c WHERE Name = 'Rare Earth' LIMIT 1].Id);
    }

    /* ------------------------- happy paths ------------------------- */

    @isTest
    static void testCreateFirstVisit() {
        Lead ld = leadNamed('NoProject');

        Map<String, Object> r = call(new Map<String, Object>{
            'LeadId'        => ld.Id,
            'ProjectName'   => 'Rare Earth',
            'ScheduledDate' => '' + Y + '-08-05 11:30',
            'Remarks'       => 'customer prefers morning'
        });

        System.assertEquals(200, status(), 'status');
        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals('created', r.get('action'), 'action');
        System.assertEquals('First Visit', r.get('visitType'), 'no prior visits');
        System.assertEquals('Scheduled', r.get('visitStatus'), 'status hardcoded');
        System.assertEquals('Rare Earth', r.get('project'), 'project echoed');
        System.assertEquals('' + Y + '-08-05 11:30 IST', r.get('scheduled'), 'IST echo');
        System.assertEquals(0, r.get('priorVisits'), 'prior visit count');
        System.assertNotEquals(null, r.get('siteVisitId'), 'id returned');

        Site_Visit__c sv = [SELECT Lead__c, Project__c, Status__c, Visit_Type__c, OwnerId,
                                   Scheduled_Date_Time__c, Phone__c, Email__c, Site_Visit_Remarks__c
                            FROM Site_Visit__c WHERE Id = :(Id) r.get('siteVisitId')];
        System.assertEquals(ld.Id, sv.Lead__c, 'parent lead');
        System.assertEquals(projectId('Rare Earth'), sv.Project__c, 'project lookup');
        System.assertEquals('Scheduled', sv.Status__c, 'status');
        System.assertEquals('First Visit', sv.Visit_Type__c, 'visit type');
        System.assertEquals(istUtc(Integer.valueOf(Y), 8, 5, 11, 30), sv.Scheduled_Date_Time__c,
            'IST converted to the right UTC instant');
        System.assertEquals('9876500011', sv.Phone__c, 'phone copied from lead');
        System.assertEquals('noproject@example.com', sv.Email__c, 'email copied from lead');
        System.assertEquals('customer prefers morning', sv.Site_Visit_Remarks__c, 'remarks');
    }

    @isTest
    static void testProjectInheritedFromLead() {
        Lead ld = leadNamed('WithProject');

        Map<String, Object> r = call(new Map<String, Object>{
            'LeadId'        => ld.Id,
            'ScheduledDate' => '' + Y + '-08-06 15:00'
        });

        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals('Rare Earth', r.get('project'), 'inherited from lead');
        System.assertEquals(projectId('Rare Earth'),
            [SELECT Project__c FROM Site_Visit__c
             WHERE Id = :(Id) r.get('siteVisitId')].Project__c,
            'project written');
    }

    @isTest
    static void testLeadFoundByPhone() {
        Map<String, Object> r = call(new Map<String, Object>{
            'PhoneNumber'   => '9876500013',
            'ProjectName'   => 'H4',
            'ScheduledDate' => '' + Y + '-08-07 10:00'
        });

        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals(leadNamed('PhoneOnly').Id, (Id) r.get('leadId'),
            'lead matched on last 10 digits');
        System.assertEquals('9876500013', r.get('phone'), 'payload phone used');
    }

       @isTest
    static void testOwnerFromAgentEmail() {
        User agent = newAgent();
        Lead ld = leadNamed('NoProject');

        Map<String, Object> r = call(new Map<String, Object>{
            'LeadId'        => ld.Id,
            'ProjectName'   => 'H4',
            'ScheduledDate' => '' + Y + '-08-08 09:00',
            'AgentEmail'    => ' ' + agent.Email + ' '
        });

        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals('agent_email', r.get('ownerSource'), 'owner source');
        System.assertEquals(agent.Id, (Id) r.get('ownerId'), 'owner id resolved from agent email');
        System.assertEquals(agent.Email, r.get('agentEmail'), 'agent echoed');
        // The final OwnerId on the record is not asserted: org automation
        // (assignment rule / trigger on Site_Visit__c) may reassign it after
        // insert. What this test verifies is that the API resolved and set the
        // agent as the owner at insert time.
    }

    @isTest
    static void testUnknownAgentFallsBackToLeadOwner() {
        Lead ld = leadNamed('NoProject');

        Map<String, Object> r = call(new Map<String, Object>{
            'LeadId'        => ld.Id,
            'ProjectName'   => 'H4',
            'ScheduledDate' => '' + Y + '-08-09 09:00',
            'AgentEmail'    => 'ghost@nowhere.invalid'
        });

        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals('lead_owner', r.get('ownerSource'), 'fell back to lead owner');
        System.assertEquals(null, r.get('agentEmail'), 'agent not resolved');
        System.assertEquals(UserInfo.getUserId(), (Id) r.get('ownerId'), 'lead owner');
    }

    @isTest
    static void testPayloadPhoneAndEmailOverrideLead() {
        Lead ld = leadNamed('NoProject');

        Map<String, Object> r = call(new Map<String, Object>{
            'LeadId'        => ld.Id,
            'ProjectName'   => 'H4',
            'ScheduledDate' => '' + Y + '-08-10 09:00',
            'PhoneNumber'   => '9000011111',
            'EmailId'       => ' override@example.com '
        });

        System.assertEquals('success', r.get('status'), msg(r));
        Site_Visit__c sv = [SELECT Phone__c, Email__c FROM Site_Visit__c
                            WHERE Id = :(Id) r.get('siteVisitId')];
        System.assertEquals('9000011111', sv.Phone__c, 'payload phone wins');
        System.assertEquals('override@example.com', sv.Email__c, 'email whitespace stripped');
    }

    /* ------------------------- idempotency / visit type ------------------------- */

    @isTest
    static void testSameSlotSameProjectIsExisting() {
        Lead ld = leadNamed('NoProject');

        Map<String, Object> first = call(new Map<String, Object>{
            'LeadId'        => ld.Id,
            'ProjectName'   => 'Rare Earth',
            'ScheduledDate' => '' + Y + '-08-11 11:30'
        });
        System.assertEquals('created', first.get('action'), msg(first));

        // Same minute, different seconds — still the same appointment.
        Map<String, Object> second = call(new Map<String, Object>{
            'LeadId'        => ld.Id,
            'ProjectName'   => 'Rare Earth',
            'ScheduledDate' => '' + Y + '-08-11 11:30:45'
        });

        System.assertEquals(200, status(), 'status');
        System.assertEquals('success', second.get('status'), msg(second));
        System.assertEquals('existing', second.get('action'), 'duplicate detected');
        System.assertEquals(first.get('siteVisitId'), second.get('siteVisitId'),
            'same record returned');
        System.assertEquals(1, [SELECT COUNT() FROM Site_Visit__c WHERE Lead__c = :ld.Id],
            'no second row inserted');
    }

    @isTest
    static void testSameSlotDifferentProjectIsNewRecord() {
        Lead ld = leadNamed('NoProject');

        Map<String, Object> a = call(new Map<String, Object>{
            'LeadId' => ld.Id, 'ProjectName' => 'Rare Earth',
            'ScheduledDate' => '' + Y + '-08-12 11:30'
        });
        Map<String, Object> b = call(new Map<String, Object>{
            'LeadId' => ld.Id, 'ProjectName' => 'H4',
            'ScheduledDate' => '' + Y + '-08-12 11:30'
        });

        System.assertEquals('created', a.get('action'), msg(a));
        System.assertEquals('created', b.get('action'), msg(b));
        System.assertEquals('Revisit', b.get('visitType'), 'second visit is a revisit');
        System.assertEquals(2, [SELECT COUNT() FROM Site_Visit__c WHERE Lead__c = :ld.Id],
            'two rows for two projects');
    }

    @isTest
    static void testSecondVisitIsRevisit() {
        Lead ld = leadNamed('NoProject');

        call(new Map<String, Object>{
            'LeadId' => ld.Id, 'ProjectName' => 'Rare Earth',
            'ScheduledDate' => '' + Y + '-08-13 10:00'
        });
        Map<String, Object> r = call(new Map<String, Object>{
            'LeadId' => ld.Id, 'ProjectName' => 'Rare Earth',
            'ScheduledDate' => '' + Y + '-08-20 10:00'
        });

        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals('Revisit', r.get('visitType'), 'visit type');
        System.assertEquals(1, r.get('priorVisits'), 'prior visit counted');
    }

    /* ------------------------- date parsing ------------------------- */

    /** Runs a small batch of date-format cases. Keep to 3 cases per test method:
     *  each successful call costs ~7 queries plus org trigger overhead, so more
     *  than that trips the 100-query governor limit. */
    private static void assertFormats(Map<String, String> cases) {
        Lead ld = leadNamed('NoProject');
        for (String input : cases.keySet()) {
            Map<String, Object> r = call(new Map<String, Object>{
                'LeadId' => ld.Id, 'ProjectName' => 'Rare Earth', 'ScheduledDate' => input
            });
            System.assertEquals('success', r.get('status'), input + ' -> ' + msg(r));
            System.assertEquals(cases.get(input), r.get('scheduled'), 'parsed ' + input);
        }
    }

    @isTest
    static void testDateFormatsIsoAndSeconds() {
        assertFormats(new Map<String, String>{
            '' + Y + '-09-01 11:30'    => '' + Y + '-09-01 11:30 IST',
            '' + Y + '-09-02 11:30:00' => '' + Y + '-09-02 11:30 IST',
            '' + Y + '-09-03T11:30:00' => '' + Y + '-09-03 11:30 IST'
        });
    }

    @isTest
    static void testDateFormatsDayFirstAndAmPm() {
        assertFormats(new Map<String, String>{
            '04-09-' + Y + ' 11:30'    => '' + Y + '-09-04 11:30 IST',
            '' + Y + '-09-05 11:30 AM' => '' + Y + '-09-05 11:30 IST',
            '' + Y + '-09-06 03:30 PM' => '' + Y + '-09-06 15:30 IST'
        });
    }

    @isTest
    static void testDateFormatsSlashZoneAndDateOnly() {
        assertFormats(new Map<String, String>{
            '' + Y + '/09/07 11:30'  => '' + Y + '-09-07 11:30 IST',
            '' + Y + '-09-08 11:30Z' => '' + Y + '-09-08 11:30 IST',
            '' + Y + '-09-09'        => '' + Y + '-09-09 00:00 IST'
        });
    }

    @isTest
    static void testSeparateDateAndTimeParts() {
        Lead ld = leadNamed('NoProject');

        Map<String, Object> r = call(new Map<String, Object>{
            'LeadId'        => ld.Id,
            'ProjectName'   => 'Rare Earth',
            'ScheduledDate' => '' + Y + '-09-10',
            'ScheduledTime' => '16:45'
        });

        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals('' + Y + '-09-10 16:45 IST', r.get('scheduled'), 'time part applied');
    }

    @isTest
    static void testMidnightAmPmEdges() {
        Lead ld = leadNamed('NoProject');

        Map<String, Object> am = call(new Map<String, Object>{
            'LeadId' => ld.Id, 'ProjectName' => 'Rare Earth',
            'ScheduledDate' => '' + Y + '-09-11 12:15 AM'
        });
        System.assertEquals('success', am.get('status'), msg(am));
        System.assertEquals('' + Y + '-09-11 00:15 IST', am.get('scheduled'), '12 AM is midnight');

        Map<String, Object> pm = call(new Map<String, Object>{
            'LeadId' => ld.Id, 'ProjectName' => 'Rare Earth',
            'ScheduledDate' => '' + Y + '-09-12 12:15 PM'
        });
        System.assertEquals('' + Y + '-09-12 12:15 IST', pm.get('scheduled'), '12 PM is noon');
    }

    @isTest
    static void testRolloverDateRejected() {
        Lead ld = leadNamed('NoProject');

        // Date.newInstance(2026, 2, 30) silently rolls to 2 March — must be caught.
        Map<String, Object> r = call(new Map<String, Object>{
            'LeadId' => ld.Id, 'ProjectName' => 'Rare Earth',
            'ScheduledDate' => '' + Y + '-02-30 11:30'
        });

        System.assertEquals(400, status(), 'status');
        System.assertEquals('error', r.get('status'), msg(r));
        System.assert(msg(r).startsWith('ScheduledDate could not be parsed'), msg(r));
        System.assertEquals(0, [SELECT COUNT() FROM Site_Visit__c WHERE Lead__c = :ld.Id],
            'nothing inserted');
    }

    @isTest
    static void testInvalidTimeAndMissingDateRejected() {
        Lead ld = leadNamed('NoProject');

        Map<String, Object> badHour = call(new Map<String, Object>{
            'LeadId' => ld.Id, 'ProjectName' => 'Rare Earth',
            'ScheduledDate' => '' + Y + '-09-13 25:00'
        });
        System.assertEquals(400, status(), 'hour out of range');
        System.assert(msg(badHour).startsWith('ScheduledDate could not be parsed'), msg(badHour));

        Map<String, Object> junk = call(new Map<String, Object>{
            'LeadId' => ld.Id, 'ProjectName' => 'Rare Earth',
            'ScheduledDate' => 'next tuesday'
        });
        System.assertEquals(400, status(), 'unparseable date');

        Map<String, Object> none = call(new Map<String, Object>{
            'LeadId' => ld.Id, 'ProjectName' => 'Rare Earth'
        });
        System.assertEquals(400, status(), 'date missing entirely');
        System.assert(msg(none).startsWith('ScheduledDate could not be parsed'), msg(none));
    }

    /* ------------------------- parent / project failures ------------------------- */

    @isTest
    static void testLeadNotFoundById() {
        Lead throwaway = new Lead(LastName = 'Gone', Company = 'Gallabox', Primary_Phone_No__c = '9876500019', Round_Robin__c = false);
        insert throwaway;
        Id gone = throwaway.Id;
        delete throwaway;
        Database.emptyRecycleBin(new List<Id>{ gone });

        Map<String, Object> r = call(new Map<String, Object>{
            'LeadId' => gone, 'ProjectName' => 'Rare Earth',
            'ScheduledDate' => '' + Y + '-09-14 11:30'
        });

        System.assertEquals(404, status(), 'status');
        System.assertEquals('error', r.get('status'), msg(r));
        System.assert(msg(r).startsWith('Lead not found for Id'), msg(r));
    }

    @isTest
    static void testMalformedLeadIdTreatedAsNotFound() {
        Map<String, Object> r = call(new Map<String, Object>{
            'LeadId' => 'NOT_AN_ID', 'ProjectName' => 'Rare Earth',
            'ScheduledDate' => '' + Y + '-09-15 11:30'
        });
        System.assertEquals(404, status(), 'status');
        System.assert(msg(r).startsWith('Lead not found for Id'), msg(r));
    }

    @isTest
    static void testNonLeadIdRejected() {
        Map<String, Object> r = call(new Map<String, Object>{
            'LeadId' => UserInfo.getUserId(), 'ProjectName' => 'Rare Earth',
            'ScheduledDate' => '' + Y + '-09-16 11:30'
        });
        System.assertEquals(404, status(), 'status');
        System.assert(msg(r).startsWith('Lead not found for Id'), msg(r));
    }

    @isTest
    static void testNoLeadIdOrPhone() {
        Map<String, Object> r = call(new Map<String, Object>{
            'ProjectName' => 'Rare Earth', 'ScheduledDate' => '' + Y + '-09-17 11:30'
        });
        System.assertEquals(404, status(), 'status');
        System.assertEquals('Provide a valid LeadId (or PhoneNumber of an existing Lead)',
            r.get('message'), 'message');
    }

    @isTest
    static void testShortPhoneFindsNothing() {
        Map<String, Object> r = call(new Map<String, Object>{
            'PhoneNumber' => '98765', 'ProjectName' => 'Rare Earth',
            'ScheduledDate' => '' + Y + '-09-18 11:30'
        });
        System.assertEquals(404, status(), 'status');
        System.assertEquals('Provide a valid LeadId (or PhoneNumber of an existing Lead)',
            r.get('message'), 'message');
    }

    @isTest
    static void testUnknownPhoneFindsNothing() {
        Map<String, Object> r = call(new Map<String, Object>{
            'PhoneNumber' => '9999900099', 'ProjectName' => 'Rare Earth',
            'ScheduledDate' => '' + Y + '-09-19 11:30'
        });
        System.assertEquals(404, status(), 'both lookup passes miss');
    }

    @isTest
    static void testProjectNotFound() {
        Lead ld = leadNamed('NoProject');
        Map<String, Object> r = call(new Map<String, Object>{
            'LeadId' => ld.Id,
            'ProjectName' => 'Ghost Tower ' + Datetime.now().getTime(),
            'ScheduledDate' => '' + Y + '-09-20 11:30'
        });

        System.assertEquals(404, status(), 'status');
        System.assert(msg(r).startsWith('Project not found'), msg(r));
        System.assertEquals(0, [SELECT COUNT() FROM Site_Visit__c WHERE Lead__c = :ld.Id],
            'nothing inserted');
    }

    @isTest
    static void testProjectRequiredWhenLeadHasNone() {
        Lead ld = leadNamed('NoProject');
        Map<String, Object> r = call(new Map<String, Object>{
            'LeadId' => ld.Id, 'ScheduledDate' => '' + Y + '-09-21 11:30'
        });

        System.assertEquals(400, status(), 'status');
        System.assertEquals('ProjectName is required (the Lead has no Project either)',
            r.get('message'), 'message');
    }

    /* ------------------------- body failures ------------------------- */

    @isTest
    static void testEmptyBody() {
        Map<String, Object> r = call('');
        System.assertEquals(400, status(), 'status');
        System.assertEquals('error', r.get('status'), 'error');
        System.assertEquals(false, r.get('retryable'), 'not retryable');
        System.assertEquals('Empty request body', r.get('message'), 'message');
        System.assertEquals(1,
            [SELECT COUNT() FROM Integration_Log__c
             WHERE Apex_Class__c = 'GallaboxSiteVisitCreate'],
            'error logged');
    }

    @isTest
    static void testMalformedJson() {
        Map<String, Object> r = call('{"LeadId":');
        System.assertEquals(400, status(), 'status');
        System.assert(msg(r).startsWith('Malformed JSON body'), msg(r));
    }

    @isTest
    static void testBodyNotAnObject() {
        Map<String, Object> r = call('["a","b"]');
        System.assertEquals(400, status(), 'status');
        System.assertEquals('Body must be a JSON object', r.get('message'), 'message');
    }

    @isTest
    static void testSentinelValuesIgnored() {
        Lead ld = leadNamed('WithProject');

        // 'skip' / 'n/a' / 'null' are treated as absent, so the project is
        // inherited and remarks stay empty.
        Map<String, Object> r = call(new Map<String, Object>{
            'LeadId'        => ld.Id,
            'ProjectName'   => 'skip',
            'ScheduledDate' => '' + Y + '-09-22 11:30',
            'Remarks'       => 'n/a',
            'AgentEmail'    => 'null'
        });

        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals('Rare Earth', r.get('project'), 'inherited, not "skip"');
        System.assertEquals(null,
            [SELECT Site_Visit_Remarks__c FROM Site_Visit__c
             WHERE Id = :(Id) r.get('siteVisitId')].Site_Visit_Remarks__c,
            'n/a ignored');
    }

    @isTest
    static void testControlCharactersInValuesStripped() {
        Lead ld = leadNamed('NoProject');

        // Doubled backslashes so the escapes reach the JSON parser as escapes
        // rather than raw control characters, which are illegal inside JSON.
        setRest('{"LeadId":"' + ld.Id + '",'
              + '"ProjectName":"Rare Earth\\u0001",'
              + '"ScheduledDate":"' + Y + '-09-23 11:30\\t"}');
        GallaboxSiteVisitCreate.createSiteVisit();
        Map<String, Object> r = (Map<String, Object>) JSON.deserializeUntyped(
            RestContext.response.responseBody.toString());

        System.assertEquals('success', r.get('status'), msg(r));
        System.assertEquals('Rare Earth', r.get('project'), 'control char stripped from name');
        System.assertEquals('' + Y + '-09-23 11:30 IST', r.get('scheduled'), 'trailing tab stripped');
    }
}