@isTest
private class LeadEnquiryServiceTest {

    // Lead inserts enqueue Gallabox (WhatsApp) jobs that call out.
    private class OkMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setBody('{}');
            return res;
        }
    }

    @testSetup
    static void setup() {
        insert new List<Project__c>{
            new Project__c(Name = 'Project A'),
            new Project__c(Name = 'Project B')
        };
    }

    private static Id projectId(String name) {
        return [SELECT Id FROM Project__c WHERE Name = :name LIMIT 1].Id;
    }

    private static Lead enquiry(String lastName, String phone, String email, String projectName, String source) {
        return new Lead(
            LastName            = lastName,
            Company             = 'N/A',
            Status              = 'New',
            Primary_Phone_No__c = phone,
            Primary_Email_Id__c = email,
            Project__c          = projectName == null ? null : projectId(projectName),
            LeadSource          = source,
            Round_Robin__c      = true
        );
    }

    private static List<Re_Enquiry__c> history(Id leadId) {
        return [
            SELECT Id, Lead_Type__c, Project__c, Source__c, Source_Type__c
            FROM Re_Enquiry__c
            WHERE Lead__c = :leadId
            ORDER BY CreatedDate ASC, Id ASC
        ];
    }

    private static Lead reload(Id leadId) {
        return [
            SELECT Id, OwnerId, Status, Lead_Type__c, LeadSource, Project__c, Description, Phone, Email,
                   Primary_Phone_No__c, Primary_Phone_Key__c, Secondary_Phone_No__c,
                   Primary_Email_Id__c, Seconday_Email_Id__c, Is_Duplicate__c
            FROM Lead WHERE Id = :leadId
        ];
    }

    @isTest
    static void freshEnquiryCreatesLeadAndHistory() {
        Test.setMock(HttpCalloutMock.class, new OkMock());

        LeadEnquiryService.EnquiryResult r = LeadEnquiryService.processEnquiries(
            new List<Lead>{ enquiry('Fresh', '9876543210', 'fresh@test.com', 'Project A', 'Website') },
            'Website')[0];

        System.assertEquals(true, r.isNewLead, 'A new Lead should be created.');
        System.assertEquals(LeadEnquiryService.TYPE_FRESH, r.leadType);

        Lead l = reload(r.leadId);
        System.assertEquals('Fresh', l.Lead_Type__c);
        System.assertEquals('New', l.Status);
        System.assertEquals('919876543210', l.Primary_Phone_Key__c, 'Phone key should be normalised.');
        System.assertEquals('9876543210', l.Phone, 'Standard Phone should be filled from Primary Phone No.');
        System.assertEquals('fresh@test.com', l.Email, 'Standard Email should be filled from Primary Email Id.');

        List<Re_Enquiry__c> h = history(r.leadId);
        System.assertEquals(1, h.size(), 'Fresh Lead gets exactly one enquiry record.');
        System.assertEquals('Fresh', h[0].Lead_Type__c);
        System.assertEquals(projectId('Project A'), h[0].Project__c);
        System.assertEquals('Website', h[0].Source_Type__c);
    }

    @isTest
    static void matchingEnquiryIsReEngagedOnSameLead() {
        Test.setMock(HttpCalloutMock.class, new OkMock());

        Id leadId = LeadEnquiryService.processEnquiries(
            new List<Lead>{ enquiry('Customer', '9876543210', null, 'Project A', 'Website') }, 'Website')[0].leadId;
        Lead before = reload(leadId);

        // Same number written differently, new project and source.
        Lead second = enquiry('Customer', '+91 98765-43210', 'customer@test.com', 'Project B', 'Facebook');
        second.Description = 'Please call after 6 pm';
        LeadEnquiryService.EnquiryResult r = LeadEnquiryService.processEnquiries(new List<Lead>{ second }, 'API')[0];

        System.assertEquals(leadId, r.leadId, 'Enquiry should go to the existing Lead.');
        System.assertEquals(false, r.isNewLead);
        System.assertEquals('Re-Engaged', r.leadType);
        System.assertEquals(1, [SELECT COUNT() FROM Lead], 'No second Lead should be created.');

        Lead after = reload(leadId);
        System.assertEquals('Re-Engaged', after.Lead_Type__c);
        System.assertEquals('New', after.Status, 'Status unchanged for Re-Engaged.');
        System.assertEquals(before.OwnerId, after.OwnerId, 'Owner unchanged for Re-Engaged.');
        System.assertEquals('Facebook', after.LeadSource, 'Latest source copied.');
        System.assertEquals(projectId('Project B'), after.Project__c, 'Latest project copied.');
        System.assertEquals('9876543210', after.Primary_Phone_No__c, 'Primary phone never overwritten.');
        System.assertEquals('customer@test.com', after.Primary_Email_Id__c, 'Blank email filled.');
        System.assert(after.Description.contains('Please call after 6 pm'), 'Message appended.');

        List<Re_Enquiry__c> h = history(leadId);
        System.assertEquals(2, h.size());
        System.assertEquals('Fresh', h[0].Lead_Type__c, 'Old history unchanged.');
        System.assertEquals('Re-Engaged', h[1].Lead_Type__c);
        System.assertEquals(projectId('Project B'), h[1].Project__c);
        System.assertEquals('Facebook', h[1].Source__c);
    }

    /** Enquiry from a Channel Partner for an existing lead: the partner is kept on the Re-Enquiry and on the Lead. */
    @isTest
    static void channelPartnerEnquiryMapsPartner() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Channel_Partner__c cp = new Channel_Partner__c(Name = 'Zz Partner', Channel_Partner_Name__c = 'Zz Partner',
            Channel_Partner_Type__c = 'Individual', Channel_Partner_Status__c = 'Active',
            Mobile__c = '9876543210', PAN__c = 'ABCDE1234F', RERA_Registration_No__c = 'RERA-1');
        insert cp;
        Id leadId = LeadEnquiryService.processEnquiries(
            new List<Lead>{ enquiry('Partner Customer', '9876543288', null, 'Project A', 'Website') }, 'Website')[0].leadId;

        Lead second = enquiry('Partner Customer', '9876543288', null, 'Project A', Label.Lead_Source_Channel_Partner);
        second.Channel_Partner__c = cp.Id;
        LeadEnquiryService.processEnquiries(new List<Lead>{ second }, 'Manual Entry');

        Re_Enquiry__c last = [SELECT Source__c, Channel_Partner__c FROM Re_Enquiry__c WHERE Lead__c = :leadId
                              ORDER BY CreatedDate DESC, Id DESC LIMIT 1];
        System.assertEquals(Label.Lead_Source_Channel_Partner, last.Source__c);
        System.assertEquals(cp.Id, last.Channel_Partner__c, 'Partner on the Re-Enquiry');
        System.assertEquals(cp.Id, [SELECT Channel_Partner__c FROM Lead WHERE Id = :leadId].Channel_Partner__c, 'Partner on the Lead');
    }

    @isTest
    static void crossFieldPhoneAndEmailMatch() {
        Test.setMock(HttpCalloutMock.class, new OkMock());

        Lead first = enquiry('Cross', '9000000001', 'primary@test.com', 'Project A', 'Website');
        first.Seconday_Email_Id__c = 'second@test.com';
        Id leadId = LeadEnquiryService.processEnquiries(new List<Lead>{ first }, 'Website')[0].leadId;

        // Incoming SECONDARY phone = existing PRIMARY phone.
        Lead byPhone = enquiry('Cross', '9111111111', null, 'Project A', 'Website');
        byPhone.Secondary_Phone_No__c = '09000000001';
        // Incoming PRIMARY email = existing SECONDARY email (different case).
        Lead byEmail = enquiry('Cross', null, 'SECOND@test.com', 'Project A', 'Website');

        LeadEnquiryService.EnquiryResult r1 = LeadEnquiryService.processEnquiries(new List<Lead>{ byPhone }, 'API')[0];
        LeadEnquiryService.EnquiryResult r2 = LeadEnquiryService.processEnquiries(new List<Lead>{ byEmail }, 'API')[0];

        System.assertEquals(leadId, r1.leadId, 'Secondary phone should match primary phone.');
        System.assertEquals(leadId, r2.leadId, 'Primary email should match secondary email.');
        System.assertEquals(1, [SELECT COUNT() FROM Lead]);
        System.assertEquals('9111111111', reload(leadId).Secondary_Phone_No__c, 'New number stored as secondary.');
        System.assertEquals(3, history(leadId).size());
    }

    @isTest
    static void inactiveLeadIsReOpened() {
        Test.setMock(HttpCalloutMock.class, new OkMock());

        Id leadId = LeadEnquiryService.processEnquiries(
            new List<Lead>{ enquiry('Lost Customer', '9222222222', null, 'Project A', 'Website') }, 'Website')[0].leadId;
        update new Lead(Id = leadId, Status = 'Unqualified', Lost_Unqualified_Reason__c = Lead.Lost_Unqualified_Reason__c.getDescribe().getPicklistValues()[0].getValue());

        LeadEnquiryService.EnquiryResult r = LeadEnquiryService.processEnquiries(
            new List<Lead>{ enquiry('Lost Customer', '9222222222', null, null, 'Facebook') }, 'WhatsApp')[0];

        System.assertEquals(leadId, r.leadId, 'Re-Opened reuses the same Lead.');
        System.assertEquals('Re-Opened', r.leadType);

        Lead after = reload(leadId);
        System.assertEquals('Re-Opened', after.Lead_Type__c);
        System.assertEquals('New', after.Status, 'Status reset to New.');

        List<Re_Enquiry__c> h = history(leadId);
        System.assertEquals(2, h.size());
        System.assertEquals('Re-Opened', h[1].Lead_Type__c);
        System.assertEquals(projectId('Project A'), h[1].Project__c, 'No project on enquiry: Lead project used.');
        System.assertEquals('WhatsApp', h[1].Source_Type__c);
    }

    @isTest
    static void unqualifiedLeadIsReOpened() {
        Test.setMock(HttpCalloutMock.class, new OkMock());

        Id leadId = LeadEnquiryService.processEnquiries(
            new List<Lead>{ enquiry('Unqualified Customer', '9232323232', null, 'Project A', 'Website') }, 'Website')[0].leadId;
        update new Lead(Id = leadId, Status = 'Unqualified', Lost_Unqualified_Reason__c = Lead.Lost_Unqualified_Reason__c.getDescribe().getPicklistValues()[0].getValue());

        LeadEnquiryService.EnquiryResult r = LeadEnquiryService.processEnquiries(
            new List<Lead>{ enquiry('Unqualified Customer', '+91 92323 23232', null, 'Project B', 'Website') }, 'API')[0];

        System.assertEquals(leadId, r.leadId, 'Re-Opened reuses the same Lead.');
        System.assertEquals('Re-Opened', r.leadType);
        Lead after = reload(leadId);
        System.assertEquals('New', after.Status, 'Status reset to New.');
        System.assertEquals('Re-Opened', after.Lead_Type__c);
        System.assertEquals(projectId('Project B'), after.Project__c);
    }

    @isTest
    static void activeStatusStaysUnchanged() {
        Test.setMock(HttpCalloutMock.class, new OkMock());

        Id leadId = LeadEnquiryService.processEnquiries(
            new List<Lead>{ enquiry('Interested Customer', '9242424242', null, 'Project A', 'Website') }, 'Website')[0].leadId;
        update new Lead(Id = leadId, Status = 'Interested');

        LeadEnquiryService.EnquiryResult r = LeadEnquiryService.processEnquiries(
            new List<Lead>{ enquiry('Interested Customer', '9242424242', null, 'Project A', 'Website') }, 'API')[0];

        System.assertEquals('Re-Engaged', r.leadType);
        System.assertEquals('Interested', reload(leadId).Status, 'Active status is not changed.');
    }

    @isTest
    static void sameBatchEnquiriesShareOneLead() {
        Test.setMock(HttpCalloutMock.class, new OkMock());

        List<LeadEnquiryService.EnquiryResult> results = LeadEnquiryService.processEnquiries(new List<Lead>{
            enquiry('Batch', '9333333333', 'batch@test.com', 'Project A', 'Website'),
            enquiry('Batch', null, 'batch@test.com', 'Project B', 'Website')
        }, 'API');

        System.assertEquals(true, results[0].isNewLead);
        System.assertEquals(false, results[1].isNewLead);
        System.assertEquals(results[0].leadId, results[1].leadId);
        System.assertEquals('Re-Engaged', results[1].leadType);
        System.assertEquals(1, [SELECT COUNT() FROM Lead]);
        System.assertEquals(2, history(results[0].leadId).size());
    }

    @isTest
    static void freshLeadWithoutProjectHasNoHistory() {
        Test.setMock(HttpCalloutMock.class, new OkMock());

        Id leadId = LeadEnquiryService.processEnquiries(
            new List<Lead>{ enquiry('No Project', '9444444444', null, null, 'Website') }, 'Website')[0].leadId;

        System.assertEquals(0, history(leadId).size(), 'Re-Enquiry needs a Project.');
        System.assertEquals(0, [SELECT COUNT() FROM Integration_Log__c WHERE Apex_Class__c = 'LeadEnquiryService'],
            'A missing project is expected, not logged as an error.');
    }

    @isTest
    static void directInsertDuplicateIsMergedIntoPrimary() {
        Test.setMock(HttpCalloutMock.class, new OkMock());

        Lead primary = enquiry('Primary', '9555555555', 'merge@test.com', 'Project A', 'Website');
        insert primary;   // direct insert, e.g. Data Import

        Lead duplicate = enquiry('Duplicate', '9666666666', 'merge@test.com', 'Project B', 'Facebook');

        Test.startTest();
        insert duplicate;
        Lead flagged = reload(duplicate.Id);
        System.assertEquals(true, flagged.Is_Duplicate__c, 'Matching insert should be flagged.');
        System.assertEquals(reload(primary.Id).OwnerId, flagged.OwnerId, 'Flagged duplicate takes primary owner.');
        Test.stopTest();   // MergeJob runs

        System.assertEquals(0, [SELECT COUNT() FROM Lead WHERE Id = :duplicate.Id], 'Duplicate merged away.');
        Lead after = reload(primary.Id);
        System.assertEquals('Re-Engaged', after.Lead_Type__c);
        System.assertEquals(projectId('Project B'), after.Project__c);
        System.assertEquals('9666666666', after.Secondary_Phone_No__c);

        List<Re_Enquiry__c> h = history(primary.Id);
        System.assertEquals(2, h.size());
        System.assertEquals('Fresh', h[0].Lead_Type__c);
        System.assertEquals('Re-Engaged', h[1].Lead_Type__c);
        System.assertEquals(LeadEnquiryService.CHANNEL_MERGED, h[1].Source_Type__c);
    }

    @isTest
    static void flaggedLeadWithoutPrimaryBecomesFresh() {
        Test.setMock(HttpCalloutMock.class, new OkMock());

        Lead l = enquiry('Alone', '9777777777', null, 'Project A', 'Website');
        insert l;
        update new Lead(Id = l.Id, Is_Duplicate__c = true);

        LeadEnquiryService.mergeDuplicates(new List<Id>{ l.Id });

        Lead after = reload(l.Id);
        System.assertEquals(false, after.Is_Duplicate__c);
        System.assertEquals('Fresh', after.Lead_Type__c);
    }

    @isTest
    static void saveFromFormCreatesThenMatches() {
        Test.setMock(HttpCalloutMock.class, new OkMock());

        Map<String, Object> fields = new Map<String, Object>{
            'LastName'            => 'Form Lead',
            'Company'             => 'N/A',
            'Status'              => 'New',
            'Rating'              => 'Hot',
            'Primary_Phone_No__c' => '9888888888',
            'Project__c'          => projectId('Project A'),
            'LeadSource'          => 'Website',
            'Name'                => 'not createable, ignored'
        };

        LeadEnquiryService.EnquiryResult first = LeadEnquiryService.saveFromForm(JSON.serialize(fields));
        System.assertEquals(true, first.isNewLead);
        System.assertEquals(true, first.hasAccess);
        System.assertNotEquals(null, first.ownerName);

        LeadEnquiryService.EnquiryResult second = LeadEnquiryService.saveFromForm(JSON.serialize(fields));
        System.assertEquals(first.leadId, second.leadId);
        System.assertEquals('Re-Engaged', second.leadType);

        Boolean failed = false;
        try {
            LeadEnquiryService.saveFromForm('{"Company":"N/A"}');   // LastName missing
        } catch (AuraHandledException e) {
            failed = true;
        }
        System.assert(failed, 'Save errors are returned to the form.');
    }

    @isTest
    static void projectsFilteredByInterestedIn() {
        insert new List<Project__c>{
            new Project__c(Name = 'Villa One', Property_Type__c = 'Villa'),
            new Project__c(Name = 'Plot One', Property_Type__c = 'Plotted Developement'),
            new Project__c(Name = 'Flat One', Property_Type__c = 'Apartment')
        };

        List<Map<String, String>> villas = LeadEnquiryService.getProjectsForType('Villa');
        System.assertEquals(1, villas.size());
        System.assertEquals('Villa One', villas[0].get('label'));

        List<Map<String, String>> plots = LeadEnquiryService.getProjectsForType('Plot');
        System.assertEquals(1, plots.size(), 'Plot matches Plotted Developement.');
        System.assertEquals('Plot One', plots[0].get('label'));

        System.assertEquals(0, LeadEnquiryService.getProjectsForType(null).size());
    }

    @isTest
    static void whatsAppNumberMatchesBothWays() {
        Test.setMock(HttpCalloutMock.class, new OkMock());

        // Existing Lead whose WhatsApp number differs from its primary phone
        Lead existing = enquiry('Wa Customer', '9811122201', null, 'Project A', 'Website');
        existing.WhatsApp_Number__c = '+91 98111 22299';
        Id leadId = LeadEnquiryService.processEnquiries(new List<Lead>{ existing }, 'Website')[0].leadId;
        System.assertEquals('919811122299',
            [SELECT WhatsApp_Phone_Key__c FROM Lead WHERE Id = :leadId].WhatsApp_Phone_Key__c, 'WhatsApp key set.');

        // New enquiry whose mobile is the existing WhatsApp number
        LeadEnquiryService.EnquiryResult r = LeadEnquiryService.processEnquiries(
            new List<Lead>{ enquiry('Wa Customer', '09811122299', null, 'Project B', 'Facebook') }, 'API')[0];
        System.assertEquals(leadId, r.leadId, 'Matched on WhatsApp number.');
        System.assertEquals(false, r.isNewLead);
        System.assertEquals('Re-Engaged', r.leadType);

        // New enquiry whose WhatsApp number is the existing primary phone
        Lead byWhatsApp = enquiry('Wa Customer', '9700000001', null, 'Project A', 'Website');
        byWhatsApp.WhatsApp_Number__c = '9811122201';
        System.assertEquals(leadId,
            LeadEnquiryService.processEnquiries(new List<Lead>{ byWhatsApp }, 'API')[0].leadId,
            'WhatsApp of the enquiry matched the primary phone.');

        // Key follows an update of the WhatsApp number
        update new Lead(Id = leadId, WhatsApp_Number__c = '9822233344');
        System.assertEquals('919822233344',
            [SELECT WhatsApp_Phone_Key__c FROM Lead WHERE Id = :leadId].WhatsApp_Phone_Key__c);
        System.assertEquals(1, [SELECT COUNT() FROM Lead WHERE LastName = 'Wa Customer'], 'Still one Lead.');
    }

    @isTest
    static void customerNameUsesSalutation() {
        System.assertEquals('Mr. Ravi Kumar', LeadEnquiryService.customerName(
            new Lead(Salutation = 'Mr.', FirstName = 'Ravi', LastName = 'Kumar')));
        System.assertEquals('Kumar', LeadEnquiryService.customerName(new Lead(LastName = 'Kumar')));
    }

    @isTest
    static void contactFieldsSyncOnInsertAndUpdate() {
        Test.setMock(HttpCalloutMock.class, new OkMock());

        // Old-style integration: only standard Phone.
        Lead l = new Lead(LastName = 'Legacy', Company = 'N/A', Phone = '+91 99999 00000', Round_Robin__c = false);
        insert l;
        Lead after = reload(l.Id);
        System.assertEquals('+91 99999 00000', after.Primary_Phone_No__c);
        System.assertEquals('919999900000', after.Primary_Phone_Key__c);

        update new Lead(Id = l.Id, Email = 'legacy@test.com');
        System.assertEquals('legacy@test.com', reload(l.Id).Primary_Email_Id__c);
    }

    @isTest
    static void matchKeysAndPhoneKey() {
        System.assertEquals('919876543210', LeadEnquiryService.phoneKey('098765 43210'));
        System.assertEquals(null, LeadEnquiryService.phoneKey('12345'));
        System.assertEquals(null, LeadEnquiryService.phoneKey(null));

        Lead l = new Lead(Primary_Phone_No__c = '9876543210', Email = ' Mixed@Case.com ');
        Set<String> keys = LeadEnquiryService.matchKeys(l);
        System.assert(keys.contains('P:919876543210'));
        System.assert(keys.contains('E:mixed@case.com'));
    }

    // ------------------------------------------------------------------
    //  Duplicate check with the Opportunity (stages / values from the org)
    // ------------------------------------------------------------------

    private static String openStage() {
        for (Schema.PicklistEntry e : Opportunity.StageName.getDescribe().getPicklistValues()) {
            if (e.isActive() && e.isDefaultValue()) return e.getValue();
        }
        return [SELECT ApiName FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1].ApiName;
    }

    private static String lostStage() {
        List<OpportunityStage> s = [SELECT ApiName FROM OpportunityStage
                                    WHERE IsActive = true AND IsClosed = true AND IsWon = false LIMIT 1];
        return s.isEmpty() ? null : s[0].ApiName;
    }

    private static Opportunity openDeal(Id leadId) {
        Opportunity o = new Opportunity(Name = 'Deal', Lead__c = leadId, Project__c = projectId('Project A'),
                                        StageName = openStage(), CloseDate = Date.today().addDays(30));
        insert o;
        return o;
    }

    @isTest
    static void enquiryOnLiveDealIsReEngagedAndLinkedToOpportunity() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Id leadId = LeadEnquiryService.processEnquiries(
            new List<Lead>{ enquiry('Deal Customer', '9333344444', null, 'Project A', 'Website') }, 'Website')[0].leadId;
        Opportunity deal = openDeal(leadId);
        String statusBefore = reload(leadId).Status;

        Test.startTest();
        LeadEnquiryService.EnquiryResult r = LeadEnquiryService.processEnquiries(
            new List<Lead>{ enquiry('Deal Customer', '9333344444', null, 'Project B', 'Facebook') }, 'API')[0];
        Test.stopTest();

        System.assertEquals('Re-Engaged', r.leadType);
        System.assertEquals(statusBefore, reload(leadId).Status, 'Status unchanged on a live deal.');
        Re_Enquiry__c last = [SELECT Opportunity__c FROM Re_Enquiry__c WHERE Lead__c = :leadId
                              ORDER BY CreatedDate DESC, Id DESC LIMIT 1];
        System.assertEquals(deal.Id, last.Opportunity__c, 'Repeat enquiry linked to the live Opportunity.');
    }

    @isTest
    static void liveDealBellGoesOnceToTheOpportunityOwner() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Id leadId = LeadEnquiryService.processEnquiries(
            new List<Lead>{ enquiry('Bell Customer', '9333355555', null, 'Project A', 'Website') }, 'Website')[0].leadId;
        Opportunity deal = openDeal(leadId);   // Site Visit Completed / Qualified: the deal is open
        Id dealOwner = [SELECT OwnerId FROM Opportunity WHERE Id = :deal.Id].OwnerId;
        Id leadOwner = reload(leadId).OwnerId;

        Test.startTest();
        LeadEnquiryService.notifiedUsers.clear();
        LeadEnquiryService.processEnquiries(new List<Lead>{
            enquiry('Bell Customer', '9333355555', null, 'Project A', 'Facebook'),
            enquiry('Bell Customer', '9333355555', null, 'Project A', 'Website')
        }, 'API');
        Test.stopTest();

        System.assertEquals(leadOwner, reload(leadId).OwnerId, 'Lead owner kept');
        System.assertEquals(dealOwner, [SELECT OwnerId FROM Opportunity WHERE Id = :deal.Id].OwnerId, 'Opportunity owner kept');
        System.assertEquals(1, [SELECT COUNT() FROM Opportunity WHERE Lead__c = :leadId], 'no new Opportunity');
        for (Re_Enquiry__c re : [SELECT Opportunity__c FROM Re_Enquiry__c WHERE Lead__c = :leadId AND Lead_Type__c = 'Re-Engaged']) {
            System.assertEquals(deal.Id, re.Opportunity__c, 'each repeat enquiry linked to the open Opportunity');
        }
        if (![SELECT Id FROM CustomNotificationType WHERE DeveloperName = 'Lead_Notification'].isEmpty()) {
            System.assertEquals(new List<Id>{ dealOwner }, LeadEnquiryService.notifiedUsers,
                'one bell per Lead, to the Opportunity owner');
        }
    }

    @isTest
    static void enquiryAfterLostOpportunityReOpensLead() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        String lost = lostStage();
        if (lost == null) return;
        Id leadId = LeadEnquiryService.processEnquiries(
            new List<Lead>{ enquiry('Lost Deal', '9333355555', null, 'Project A', 'Website') }, 'Website')[0].leadId;
        Opportunity deal = openDeal(leadId);
        update new Opportunity(Id = deal.Id, StageName = lost,
            Lost_Unqualified_Reason__c = Opportunity.Lost_Unqualified_Reason__c.getDescribe().getPicklistValues()[0].getValue());
        System.assertEquals(System.Label.Lead_Lost_Status, reload(leadId).Status, 'Lead follows the lost deal.');

        Test.startTest();
        LeadEnquiryService.EnquiryResult r = LeadEnquiryService.processEnquiries(
            new List<Lead>{ enquiry('Lost Deal', '9333355555', null, null, 'Facebook') }, 'API')[0];
        Test.stopTest();

        System.assertEquals('Re-Opened', r.leadType);
        System.assertEquals('New', reload(leadId).Status, 'Re-Opened: status New for the next Sales Co-ordinator.');
        System.assertEquals(lost, [SELECT StageName FROM Opportunity WHERE Id = :deal.Id].StageName,
            'Opportunity untouched until the Lead is qualified again.');
    }

    @isTest
    static void directInsertOnLiveDealIsMergedAndLinked() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead primary = enquiry('Live Primary', '9444455555', null, 'Project A', 'Website');
        insert primary;
        Opportunity deal = openDeal(primary.Id);

        Test.startTest();
        insert enquiry('Live Duplicate', '9444455555', null, 'Project B', 'Facebook');   // New button / Data Import
        Test.stopTest();   // MergeJob

        Re_Enquiry__c last = [SELECT Lead_Type__c, Opportunity__c FROM Re_Enquiry__c WHERE Lead__c = :primary.Id
                              ORDER BY CreatedDate DESC, Id DESC LIMIT 1];
        System.assertEquals('Re-Engaged', last.Lead_Type__c);
        System.assertEquals(deal.Id, last.Opportunity__c);
    }

    @isTest
    static void editingContactToAnotherLeadsIsBlocked() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead first = enquiry('First', '9777700001', 'first@test.com', 'Project A', 'Website');
        Lead second = enquiry('Second', '9777700002', 'second@test.com', 'Project A', 'Website');
        insert new List<Lead>{ first, second };

        Database.SaveResult phone = Database.update(new Lead(Id = second.Id, Primary_Phone_No__c = '+91 97777 00001'), false);
        System.assert(!phone.isSuccess(), 'Phone of another Lead is blocked.');
        System.assert(phone.getErrors()[0].getMessage().contains('already belongs to Lead'));

        Database.SaveResult email = Database.update(new Lead(Id = second.Id, Seconday_Email_Id__c = 'FIRST@test.com'), false);
        System.assert(!email.isSuccess(), 'Email of another Lead is blocked (case ignored).');

        Database.SaveResult other = Database.update(new Lead(Id = second.Id, Description = 'Unrelated edit'), false);
        System.assert(other.isSuccess(), 'Edits that do not change contact details are not checked.');
    }

    // ---------- Country / Country Code and City ----------

    private static Lead countryLead(String lastName) {
        // Primary Phone is required on a new lead (Primary_Phone_Required) - a unique valid mobile per lead
        return new Lead(LastName = lastName, Company = 'N/A', Round_Robin__c = false,
                        Primary_Phone_No__c = TestLeadData.mobile());
    }

    private static Lead geo(Id leadId) {
        return [SELECT Country__c, Country_Code__c, City, City__c FROM Lead WHERE Id = :leadId];
    }

    @isTest
    static void countryCodesComeFromTheFieldDependency() {
        Map<String, String> codes = LeadEnquiryService.getCountryCodes();
        System.assertEquals('91', codes.get('India'));
        System.assertEquals('971', codes.get('United Arab Emirates'));
        System.assertEquals('1', codes.get('United States'));
        System.assertEquals('1', codes.get('Canada'), 'a shared code is allowed');
        System.assertEquals(Lead.Country__c.getDescribe().getPicklistValues().size(), codes.size(),
            'every Country has exactly one Country Code');
    }

    @isTest
    static void countryCodeAlwaysFollowsCountry() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead noCountry = countryLead('NoCountry');
        Lead mismatch = countryLead('Mismatch');
        mismatch.Country__c = 'United Arab Emirates';
        mismatch.Country_Code__c = '91';
        insert new List<Lead>{ noCountry, mismatch };

        System.assertEquals('India', geo(noCountry.Id).Country__c, 'a Lead without Country gets the default Country');
        System.assertEquals('91', geo(noCountry.Id).Country_Code__c);
        System.assertEquals('971', geo(mismatch.Id).Country_Code__c, 'a wrong code is corrected from the Country');

        update new Lead(Id = mismatch.Id, Country__c = 'Qatar');
        System.assertEquals('974', geo(mismatch.Id).Country_Code__c);

        update new Lead(Id = mismatch.Id, Country_Code__c = '1');
        System.assertEquals('974', geo(mismatch.Id).Country_Code__c, 'the code cannot differ from the Country');

        update new Lead(Id = mismatch.Id, Country__c = null);
        System.assertEquals(null, geo(mismatch.Id).Country_Code__c, 'a cleared Country clears the code');
    }

    @isTest
    static void countryCodesInBulk() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        List<String> countries = new List<String>{ 'India', 'United Kingdom', 'Singapore', 'Saudi Arabia' };
        List<Lead> leads = new List<Lead>();
        for (Integer i = 0; i < 200; i++) {
            Lead l = countryLead('Bulk' + TestLeadData.letters(i));
            l.Country__c = countries[Math.mod(i, countries.size())];
            leads.add(l);
        }
        Test.startTest();
        insert leads;
        Test.stopTest();
        Map<String, String> expected = new Map<String, String>{
            'India' => '91', 'United Kingdom' => '44', 'Singapore' => '65', 'Saudi Arabia' => '966' };
        for (Lead l : [SELECT Country__c, Country_Code__c FROM Lead WHERE Id IN :leads]) {
            System.assertEquals(expected.get(l.Country__c), l.Country_Code__c);
        }
    }

    @isTest
    static void cityStaysInSyncBothWays() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead web = countryLead('WebCity');
        web.City__c = 'Mysuru';
        insert web;
        System.assertEquals('Mysuru', geo(web.Id).City, 'City from a web lead fills the address City');

        // Address search on the record page changes the standard City
        update new Lead(Id = web.Id, City = 'Mandya');
        System.assertEquals('Mandya', geo(web.Id).City__c);

        // Editing City (City__c) moves the address City too
        update new Lead(Id = web.Id, City__c = 'Bengaluru');
        System.assertEquals('Bengaluru', geo(web.Id).City);

        // A long address City is cut to the City field length
        // the standard City holds 40 characters (City__c 50): the longest value City accepts
        String longCity = 'Llanfairpwllgwyngyllgogerychwyrndrobwllllantysiliogogogoch'.left(Lead.City.getDescribe().getLength());
        update new Lead(Id = web.Id, City = longCity);
        System.assertEquals(longCity.left(Lead.City__c.getDescribe().getLength()), geo(web.Id).City__c);
    }

    @isTest
    static void reEnquiryCopiesIntakeMapFields() {
        Set<String> f = new Set<String>();
        for (String s : LeadEnquiryService.detailFields()) f.add(s.toLowerCase());
        System.assert(f.contains('project__c'), 'standard detail fields kept');
        for (Lead_Intake_Field_Map__mdt m : Lead_Intake_Field_Map__mdt.getAll().values()) {
            String k = m.Lead_Field__c.toLowerCase();
            if (!m.Active__c || k == 'whatsapp_number__c' || k == 'secondary_phone_no__c' || k == 'seconday_email_id__c') continue;
            System.assert(f.contains(k), 'intake field copied on re-enquiry: ' + k);
        }
        System.assert(!f.contains('whatsapp_number__c'), 'contact fields keep their own rule');
        System.assertEquals(LeadEnquiryService.detailFields().size(), f.size(), 'no duplicates');
    }
}