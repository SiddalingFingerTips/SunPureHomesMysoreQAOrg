@isTest
private class LeadOpportunityServiceTest {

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
        insert new Project__c(Name = 'Qualify Project');
    }

    private static Lead newLead() {
        Lead l = new Lead(Salutation = 'Mr.', FirstName = 'Ravi', LastName = 'Kumar', Company = 'N/A',
                          Primary_Phone_No__c = '9876512345', Round_Robin__c = false,
                          Project__c = [SELECT Id FROM Project__c LIMIT 1].Id);
        // Picklist values taken from the org (nothing hard-coded)
        l.Interested_In__c = firstValue(Lead.Interested_In__c);
        l.Budget_Ranges__c = firstValue(Lead.Budget_Ranges__c);
        insert l;
        return l;
    }

    private static String firstValue(Schema.SObjectField f) {
        for (Schema.PicklistEntry e : f.getDescribe().getPicklistValues()) {
            if (e.isActive()) return e.getValue();
        }
        return null;
    }

    private static Map<String, Object> asMap(LeadOpportunityService.Defaults d) {
        Map<String, Object> m = new Map<String, Object>();
        for (LeadOpportunityService.FieldValue fv : d.fields) m.put(fv.name, fv.value);
        return m;
    }

    private static List<String> fieldSetPaths(Schema.SObjectType t, String name) {
        List<String> paths = new List<String>();
        Schema.FieldSet fs = t.getDescribe().fieldSets.getMap().get(name);
        if (fs == null) return paths;
        for (Schema.FieldSetMember m : fs.getFields()) paths.add(m.getFieldPath());
        return paths;
    }

    @isTest
    static void defaultsArePrefilledFromLeadAndVisit() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead();
        String closure = firstValue(Site_Visit__c.Expected_Closure__c);
        insert new Site_Visit__c(Lead__c = l.Id, Project__c = l.Project__c, Status__c = 'Completed',
                                 Completed_Date_Time__c = System.now(), Expected_Closure__c = closure,
                                 Scheduled_Date_Time__c = System.now());

        Test.startTest();
        Map<String, Object> v = asMap(LeadOpportunityService.getDefaults(l.Id));
        Test.stopTest();

        System.assertEquals('Mr. Ravi Kumar', v.get('Name'));
        System.assertEquals(l.Project__c, v.get('Project__c'));
        LeadOpportunityService.Defaults d = LeadOpportunityService.getDefaults(l.Id);
        System.assertEquals('Mr. Ravi Kumar', d.customerName, 'Header shows the customer name.');
        System.assertEquals([SELECT Lead_Id__c FROM Lead WHERE Id = :l.Id].Lead_Id__c, d.leadNumber);
        // Sections: Opportunity field set (editable) then Lead field set (read-only), per section
        System.assertEquals(LeadOpportunityService.SECTIONS.size(), d.sections.size());
        List<String> expected = new List<String>();
        List<String> actual = new List<String>();
        for (Integer i = 0; i < d.sections.size(); i++) {
            List<String> def = LeadOpportunityService.SECTIONS[i];
            for (String p : fieldSetPaths(Opportunity.SObjectType, def[0])) expected.add('Opportunity.' + p + '.false');
            for (String p : fieldSetPaths(Lead.SObjectType, def[1])) expected.add('Lead.' + p + '.true');
            for (LeadOpportunityService.WindowField f : d.sections[i].fields) {
                actual.add(f.objectApiName + '.' + f.name + '.' + f.readOnly);
            }
        }
        System.assertEquals(expected, actual, 'Window layout comes from the field sets.');
        System.assertNotEquals(null, v.get('StageName'), 'Default stage from the picklist.');
        System.assertNotEquals(null, v.get('CloseDate'));
        System.assertEquals(l.Interested_In__c, v.get('Property_Type__c'), 'Mapped by Custom Metadata.');
        System.assertEquals(closure, v.get('Expected_Closure_Time__c'), 'Expected closure from the last visit.');
    }

    @isTest
    static void createOpportunityQualifiesLeadAndLinksVisits() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead();
        Site_Visit__c visit = new Site_Visit__c(Lead__c = l.Id, Project__c = l.Project__c, Status__c = 'Scheduled',
                                                Scheduled_Date_Time__c = System.now().addDays(2));
        insert visit;
        Map<String, Object> v = asMap(LeadOpportunityService.getDefaults(l.Id));

        Test.startTest();
        Id oppId = LeadOpportunityService.createOpportunity(l.Id, JSON.serialize(v));
        Test.stopTest();

        Opportunity o = [SELECT Name, Lead__c, AccountId, Project__c, Phone__c FROM Opportunity WHERE Id = :oppId];
        System.assertEquals(l.Id, o.Lead__c);
        System.assertEquals('9876512345', o.Phone__c,
            'Mapped field not in the window (Phone) is still copied from the Primary Phone.');
        System.assertEquals(null, o.AccountId, 'No Account is created.');
        System.assertEquals('Mr. Ravi Kumar', o.Name);
        System.assertEquals(LeadOpportunityService.qualifiedStatus(), [SELECT Status FROM Lead WHERE Id = :l.Id].Status);
        System.assertEquals(oppId, [SELECT Opportunity__c FROM Site_Visit__c WHERE Id = :visit.Id].Opportunity__c,
            'Lead site visits move to the Opportunity.');

        LeadOpportunityService.Defaults info = LeadOpportunityService.getQualificationInfo(l.Id);
        System.assertEquals(oppId, info.existingOpportunityId);

        Boolean blocked = false;
        try {
            LeadOpportunityService.createOpportunity(l.Id, JSON.serialize(v));
        } catch (AuraHandledException e) {
            blocked = e.getMessage().contains('already exists');
        }
        System.assert(blocked, 'Only one Opportunity per Lead.');
    }

    @isTest
    static void failedOpportunityChangesNothing() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead();
        String before = [SELECT Status FROM Lead WHERE Id = :l.Id].Status;
        Map<String, Object> v = asMap(LeadOpportunityService.getDefaults(l.Id));
        v.put('Project__c', null);   // user cleared it in the window (required on Opportunity)

        Boolean failed = false;
        try {
            LeadOpportunityService.createOpportunity(l.Id, JSON.serialize(v));
        } catch (AuraHandledException e) {
            failed = true;
        }
        System.assert(failed, 'Error returned to the window.');
        System.assertEquals(0, [SELECT COUNT() FROM Opportunity WHERE Lead__c = :l.Id]);
        System.assertEquals(before, [SELECT Status FROM Lead WHERE Id = :l.Id].Status, 'Rolled back.');
    }

    @isTest
    static void qualifiedWithoutOpportunityIsBlocked() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead();
        String qualified = LeadOpportunityService.qualifiedStatus();
        if (qualified == null) return;   // no converted status in this org

        Boolean blocked = false;
        try {
            update new Lead(Id = l.Id, Status = qualified);
        } catch (DmlException e) {
            blocked = e.getMessage().contains('Lead path');
        }
        System.assert(blocked, 'Qualified needs an Opportunity.');

        List<Lead> many = new List<Lead>();
        for (Integer i = 0; i < 200; i++) many.add(new Lead(LastName = 'Bulk ' + lettersOf(i), Company = 'N/A',
                                                            Primary_Phone_No__c = '90000' + String.valueOf(10000 + i),
                                                            Round_Robin__c = false));
        insert many;
        for (Lead b : many) b.Status = qualified;
        List<Database.SaveResult> results = Database.update(many, false);
        for (Database.SaveResult r : results) System.assert(!r.isSuccess(), 'Bulk: each one blocked.');
    }

    @isTest
    static void customerNameSkipsBlanks() {
        System.assertEquals('Kumar', LeadOpportunityService.customerName(new Lead(LastName = 'Kumar')));
    }

    // ------------------------------------------------------------------
    //  Lead <-> Opportunity lifecycle (stages / values read from the org)
    // ------------------------------------------------------------------

    private static String lostStage() {
        List<OpportunityStage> s = [SELECT ApiName FROM OpportunityStage
                                    WHERE IsActive = true AND IsClosed = true AND IsWon = false LIMIT 1];
        return s.isEmpty() ? null : s[0].ApiName;
    }

    private static String reason() {
        return Opportunity.Lost_Unqualified_Reason__c.getDescribe().getPicklistValues()[0].getValue();
    }

    /** Lead qualified through the service, with its Opportunity. */
    private static Id qualify(Lead l) {
        return LeadOpportunityService.createOpportunity(l.Id, JSON.serialize(asMap(LeadOpportunityService.getDefaults(l.Id))));
    }

    @isTest
    static void lostOpportunitySetsLeadLostWithReason() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead();
        Id oppId = qualify(l);
        String lost = lostStage();
        if (lost == null) return;

        Test.startTest();
        update new Opportunity(Id = oppId, StageName = lost, Lost_Unqualified_Reason__c = reason(),
                               Lost_Reason__c = 'Budget is lower than the project price');
        Test.stopTest();

        Lead after = [SELECT Status, Lost_Unqualified_Reason__c, Not_Interested_Reason__c FROM Lead WHERE Id = :l.Id];
        System.assertEquals(System.Label.Lead_Lost_Status, after.Status, 'Lead follows the lost Opportunity.');
        System.assertEquals(reason(), after.Lost_Unqualified_Reason__c);
        System.assertEquals('Budget is lower than the project price', after.Not_Interested_Reason__c);
    }

    @isTest
    static void lostOpportunityNeedsReason() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead();
        Id oppId = qualify(l);
        String lost = lostStage();
        if (lost == null) return;
        Boolean blocked = false;
        try {
            update new Opportunity(Id = oppId, StageName = lost);
        } catch (DmlException e) {
            blocked = true;
        }
        System.assert(blocked, 'Validation rule: Lost/Unqualified Reason required.');
    }

    @isTest
    static void reopenedByHandLeadBackToQualified() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead();
        Id oppId = qualify(l);
        String lost = lostStage();
        if (lost == null) return;
        update new Opportunity(Id = oppId, StageName = lost, Lost_Unqualified_Reason__c = reason());

        Test.startTest();
        update new Opportunity(Id = oppId, StageName = LeadOpportunityService.defaultStageForTest());
        Test.stopTest();

        System.assertEquals(LeadOpportunityService.qualifiedStatus(), [SELECT Status FROM Lead WHERE Id = :l.Id].Status);
    }

    /** 0 -> 'a', 27 -> 'bb' ... (Lead names may contain letters only). */
    private static String lettersOf(Integer n) {
        String s = '';
        do { s = String.fromCharArray(new List<Integer>{ 97 + Math.mod(n, 26) }) + s; n = n / 26 - 1; } while (n >= 0);
        return s;
    }

    @isTest
    static void requalifyReopensTheSameOpportunity() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead();
        Id oppId = qualify(l);
        String lost = lostStage();
        if (lost == null) return;
        update new Opportunity(Id = oppId, StageName = lost, Lost_Unqualified_Reason__c = reason(), Lost_Reason__c = 'x');

        // Customer comes back: Lead re-opened (status New), a new visit is recorded
        update new Lead(Id = l.Id, Status = 'New');
        Site_Visit__c comeBack = new Site_Visit__c(Lead__c = l.Id, Project__c = l.Project__c, Status__c = 'Scheduled',
                                 Scheduled_Date_Time__c = System.now().addDays(1));
        Test.startTest();
        insert comeBack;
        System.assertEquals(true, [SELECT IsClosed FROM Opportunity WHERE Id = :oppId].IsClosed, 'A scheduled visit does not re-open it.');
        SiteVisitTestData.complete(comeBack.Id);
        Test.stopTest();

        // One Opportunity per Lead: the completed site visit RE-OPENS the lost one
        System.assertEquals(false, [SELECT IsClosed FROM Opportunity WHERE Id = :oppId].IsClosed, 'Lost Opportunity re-opened by the visit.');
        System.assertEquals(1, [SELECT COUNT() FROM Opportunity WHERE Lead__c = :l.Id], 'Still one Opportunity.');
        System.assertNotEquals(LeadOpportunityService.qualifiedStatus(), [SELECT Status FROM Lead WHERE Id = :l.Id].Status,
            'Lead not qualified by the visit.');
        LeadOpportunityService.Defaults d = LeadOpportunityService.getDefaults(l.Id);
        System.assertEquals(LeadOpportunityService.STATE_OPEN, d.opportunityState);
        System.assertEquals(null, d.blockedMessage, 'Qualifying uses the new Opportunity.');

        Id again = LeadOpportunityService.createOpportunity(l.Id, JSON.serialize(asMap(d)));

        System.assertEquals(oppId, again, 'The same Opportunity is qualified.');
        System.assertEquals(1, [SELECT COUNT() FROM Opportunity WHERE Lead__c = :l.Id]);
        Opportunity o = [SELECT IsClosed, StageName, Lost_Unqualified_Reason__c FROM Opportunity WHERE Id = :again];
        System.assertEquals(false, o.IsClosed);
        String visitStage = SiteVisitNotificationService.setting().Opportunity_Stage_Completed__c;
        System.assertEquals(String.isBlank(visitStage) ? LeadOpportunityService.defaultStageForTest() : visitStage, o.StageName,
            'Re-opened, then moved on by its completed visit.');
        System.assertEquals(null, o.Lost_Unqualified_Reason__c);
        System.assertEquals(again, [SELECT Opportunity__c FROM Site_Visit__c WHERE Lead__c = :l.Id ORDER BY CreatedDate DESC LIMIT 1].Opportunity__c,
            'New visit linked to the same Opportunity.');
        System.assertEquals(LeadOpportunityService.qualifiedStatus(), [SELECT Status FROM Lead WHERE Id = :l.Id].Status);
    }

    @isTest
    static void leadWithLostOpportunityCannotBeQualifiedByHand() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead();
        Id oppId = qualify(l);
        String lost = lostStage();
        if (lost == null) return;
        update new Opportunity(Id = oppId, StageName = lost, Lost_Unqualified_Reason__c = reason());
        Boolean blocked = false;
        try {
            update new Lead(Id = l.Id, Status = LeadOpportunityService.qualifiedStatus());
        } catch (DmlException e) {
            blocked = e.getMessage().contains('Lead path');
        }
        System.assert(blocked, 'Re-qualifying goes through the window (re-open).');
    }

    @isTest
    static void leadStatusFollowsOpenOpportunity() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead();
        qualify(l);
        String qualified = [SELECT Status FROM Lead WHERE Id = :l.Id].Status;
        update new Lead(Id = l.Id, Status = 'New');   // inline edit / older flow
        System.assertEquals(qualified, [SELECT Status FROM Lead WHERE Id = :l.Id].Status,
            'Status kept while the Opportunity is open.');
    }

    @isTest
    static void secondOpenOpportunityIsBlocked() {
        Test.setMock(HttpCalloutMock.class, new OkMock());
        Lead l = newLead();
        qualify(l);
        Opportunity second = new Opportunity(Name = 'Second', Lead__c = l.Id, Project__c = l.Project__c,
                                             StageName = LeadOpportunityService.defaultStageForTest(),
                                             CloseDate = Date.today().addDays(10));
        Database.SaveResult r = Database.insert(second, false);
        System.assert(!r.isSuccess(), 'Only one open Opportunity per Lead.');
        System.assert(r.getErrors()[0].getMessage().contains('already has an open Opportunity'));

        // Bulk: 200 Opportunities for one Lead in one insert -> all blocked
        List<Opportunity> many = new List<Opportunity>();
        for (Integer i = 0; i < 200; i++) {
            many.add(new Opportunity(Name = 'Bulk ' + i, Lead__c = l.Id, Project__c = l.Project__c,
                                     StageName = LeadOpportunityService.defaultStageForTest(),
                                     CloseDate = Date.today().addDays(10)));
        }
        for (Database.SaveResult res : Database.insert(many, false)) System.assert(!res.isSuccess());
    }

    @isTest
    static void stateAndBlockedMessage() {
        Opportunity open = (Opportunity) JSON.deserialize('{"Name":"A","IsClosed":false,"IsWon":false}', Opportunity.class);
        Opportunity won = (Opportunity) JSON.deserialize('{"Name":"B","IsClosed":true,"IsWon":true}', Opportunity.class);
        Opportunity lost = (Opportunity) JSON.deserialize('{"Name":"C","IsClosed":true,"IsWon":false}', Opportunity.class);
        System.assertEquals(LeadOpportunityService.STATE_NONE, LeadOpportunityService.stateOf(null));
        System.assertEquals(LeadOpportunityService.STATE_OPEN, LeadOpportunityService.stateOf(open));
        System.assertEquals(LeadOpportunityService.STATE_WON, LeadOpportunityService.stateOf(won));
        System.assertEquals(LeadOpportunityService.STATE_LOST, LeadOpportunityService.stateOf(lost));
        System.assert(LeadOpportunityService.blockedMessage(won).contains('booked'));
        System.assertEquals(null, LeadOpportunityService.blockedMessage(lost));
        System.assertEquals(new List<String>{ 'Unqualified', 'Lost' }, LeadOpportunityService.labelList(' Unqualified, Lost ,'));
    }

    /** Save errors that name a field go to the window as {"field","message"}; others stay plain. */
    @isTest
    static void saveErrorsNameTheirField() {
        DmlException dml;
        try { insert new Lead(); } catch (DmlException e) { dml = e; }
        String field = LeadOpportunityService.dmlField(dml);
        System.assertNotEquals(null, field);
        Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(
            LeadOpportunityService.auraError('Fix it', field).getMessage());
        System.assertEquals(field, body.get('field'));
        System.assertEquals('Fix it', body.get('message'));
        System.assertEquals(null, LeadOpportunityService.dmlField(new MathException('x')));
        System.assertEquals('plain', LeadOpportunityService.auraError('plain', null).getMessage());
    }
}