@isTest
public class SunpureFeedbackControllerTest {
    
@TestSetup
static void setupData() {
    Project__c project = new Project__c(Name = 'Test Project');
    insert project;

    Block__c block = new Block__c(Name = 'Test Block', Project__c = project.Id);
    insert block;

    Floor__c floor = new Floor__c(Name = 'Test Floor', Block__c = block.Id);
    insert floor;

    Unit__c unitRecord = new Unit__c(Name = 'Test Unit', Floor__c = floor.Id, Booking_Status__c = 'Available');
    insert unitRecord;

    Lead leadRecord = new Lead(FirstName = 'Test Lead', Company = 'Test Company', LastName = 'Test Lead', Phone = '9876543210', LeadSource = 'Website');
    insert leadRecord;

    Opportunity opp = new Opportunity(Name = 'Test Opportunity', StageName = 'Prospecting', CloseDate = Date.today().addDays(30), Project__c = project.Id, Unit__c = unitRecord.Id);
    insert opp;

    Site_Visit__c siteVisit = new Site_Visit__c(Lead__c = leadRecord.Id, Phone__c = '9876543210', Project__c = project.Id, Opportunity__c = opp.Id);
    insert siteVisit;
}

    // ══════════════════════════════════════════════════════════════════
    //  Site Visit Feedback Form (getFeedbackForm / submitFeedback)
    // ══════════════════════════════════════════════════════════════════

    private static Site_Visit__c issuedVisit() {
        Site_Visit__c v = [SELECT Id FROM Site_Visit__c LIMIT 1];
        v.Feedback_URL__c = 'https://example.com/customerfeedbackform/?recordId=' + v.Id;
        update v;
        return v;
    }

    /** Completed date, else scheduled date, else today (the rule used by the form). */
    private static Date expectedVisitDate(Id visitId) {
        Site_Visit__c sv = [SELECT Completed_Date_Time__c, Scheduled_Date_Time__c FROM Site_Visit__c WHERE Id = :visitId];
        Datetime at = sv.Completed_Date_Time__c != null ? sv.Completed_Date_Time__c : sv.Scheduled_Date_Time__c;
        return at == null ? Date.today() : at.date();
    }

    private static Map<String, Object> visitorData() {
        return new Map<String, Object>{
            'name' => 'Asha Rao', 'phone' => '9876543210', 'email' => 'asha@example.com',
            // Read-only on the form; tampered values must be ignored by the server.
            'visitDate' => '2000-01-01', 'projectName' => 'Tampered Project',
            'salesExecutiveId' => '005000000000000AAA'
        };
    }

    /** A valid answer for every question, taken from the options the form offers. */
    private static Map<String, Object> validAnswers(SunpureFeedbackController.FeedbackForm f) {
        Map<String, Object> a = new Map<String, Object>();
        for (String key : f.options.keySet()) {
            List<SunpureFeedbackController.Option> opts = f.options.get(key);
            if (key == 'Purchase_Decision_Factors__c') {
                a.put(key, new List<Object>{ opts[0].value, opts[1].value });
            } else if (key == 'Key_factors_preventing_you_from_booking__c') {
                a.put(key, new List<Object>{ opts[0].value });
            } else {
                a.put(key, opts[0].value);
            }
        }
        a.put('Any_other_blocker_not_listed_above__c', 'Parking near the tower');
        a.put('Feedback__c', 'Very helpful team');
        return a;
    }

    private static Integer logs(String code) {
        return [SELECT COUNT() FROM Integration_Log__c
                WHERE Apex_Class__c = 'SunpureFeedbackController.submitFeedback' AND Status_Code__c = :code];
    }

    @isTest
    static void formNotAvailableWithoutLinkOrForBadId() {
        Site_Visit__c v = [SELECT Id FROM Site_Visit__c LIMIT 1];
        Lead l = [SELECT Id FROM Lead LIMIT 1];
        Test.startTest();
        String noLink = SunpureFeedbackController.getFeedbackForm(v.Id).state;
        String badText = SunpureFeedbackController.getFeedbackForm('not-an-id').state;
        String otherObject = SunpureFeedbackController.getFeedbackForm(l.Id).state;
        String blank = SunpureFeedbackController.getFeedbackForm(null).state;
        Test.stopTest();
        System.assertEquals(SunpureFeedbackController.FORM_NOT_AVAILABLE, noLink);
        System.assertEquals(SunpureFeedbackController.FORM_NOT_AVAILABLE, badText);
        System.assertEquals(SunpureFeedbackController.FORM_NOT_AVAILABLE, otherObject);
        System.assertEquals(SunpureFeedbackController.FORM_NOT_AVAILABLE, blank);
    }

    @isTest
    static void formOpenWithVisitorAndActiveOptions() {
        Site_Visit__c v = issuedVisit();
        Test.startTest();
        SunpureFeedbackController.FeedbackForm f = SunpureFeedbackController.getFeedbackForm(v.Id);
        Test.stopTest();
        System.assertEquals(SunpureFeedbackController.FORM_OPEN, f.state);
        System.assertEquals('9876543210', f.visitor.phone);
        System.assertEquals('Test Project', f.visitor.projectName);
        System.assertEquals(String.valueOf(expectedVisitDate(v.Id)), f.visitor.visitDate);
        Id ownerId = [SELECT OwnerId FROM Site_Visit__c WHERE Id = :v.Id].OwnerId;
        User owner = [SELECT FirstName, LastName FROM User WHERE Id = :ownerId WITH SYSTEM_MODE];
        String fullName = ((owner.FirstName == null ? '' : owner.FirstName.trim()) + ' ' + owner.LastName.trim()).trim();
        System.assertEquals(ownerId, f.visitor.salesExecutiveId);
        System.assertEquals(fullName, f.visitor.salesExecutiveName, 'Sales Manager shows the full name');
        System.assertEquals(9, f.options.size(), 'Q1-Q8 choice questions incl. Q7 second part');
        System.assertEquals(3, f.maxFactors);
        System.assertEquals(Label.SV_FB_No_Concern_Value, f.noConcernValue);
        for (SunpureFeedbackController.Option o : f.options.get('Budget__c')) {
            System.assertNotEquals('Below 80 Lakhs', o.value, 'inactive values are not offered');
        }
    }

    @isTest
    static void submitSavesFeedbackAndSiteVisitOnce() {
        Site_Visit__c v = issuedVisit();
        SunpureFeedbackController.FeedbackForm f = SunpureFeedbackController.getFeedbackForm(v.Id);
        Map<String, Object> answers = validAnswers(f);
        Test.startTest();
        SunpureFeedbackController.SubmitResult r = SunpureFeedbackController.submitFeedback(v.Id, visitorData(), answers);
        SunpureFeedbackController.SubmitResult again = SunpureFeedbackController.submitFeedback(v.Id, visitorData(), answers);
        Test.stopTest();

        System.assert(r.ok, r.message);
        Site_Visit__c after = [SELECT Feedback__c, Feedback_Submitted__c, Feedback_Completed_Date__c, Feedback_Sent_Date__c
                               FROM Site_Visit__c WHERE Id = :v.Id];
        System.assert(after.Feedback_Submitted__c);
        System.assertNotEquals(null, after.Feedback__c);
        System.assertNotEquals(null, after.Feedback_Completed_Date__c);
        System.assertNotEquals(null, after.Feedback_Sent_Date__c);
        Feedback__c fb = [SELECT Customer_name__c, Phone__c, Email__c, Budget__c, Purchase_Decision_Factors__c,
                                 Key_factors_preventing_you_from_booking__c, Feedback__c, Sales_Executive__c, Date__c,
                                 Project__c
                          FROM Feedback__c WHERE Id = :after.Feedback__c];
        System.assertEquals('Asha Rao', fb.Customer_name__c);
        System.assertEquals(answers.get('Budget__c'), fb.Budget__c);
        System.assertEquals(2, fb.Purchase_Decision_Factors__c.split(';').size());
        System.assertEquals('Very helpful team', fb.Feedback__c);
        Id ownerId = [SELECT OwnerId FROM Site_Visit__c WHERE Id = :v.Id].OwnerId;
        System.assertEquals(ownerId, fb.Sales_Executive__c, 'Sales Manager comes from the Site Visit owner');
        System.assertEquals(expectedVisitDate(v.Id), fb.Date__c, 'Date of Visit comes from the Site Visit');
        System.assertEquals('Test Project', fb.Project__c, 'Project comes from the Site Visit');

        System.assert(!again.ok);
        System.assertEquals(SunpureFeedbackController.FORM_SUBMITTED, again.state);
        System.assertEquals(SunpureFeedbackController.FORM_SUBMITTED, SunpureFeedbackController.getFeedbackForm(v.Id).state);
        System.assertEquals(1, logs(SunpureFeedbackController.LOG_SUCCESS));
        System.assertEquals(1, logs(SunpureFeedbackController.LOG_REJECTED));
        System.assertEquals(1, [SELECT COUNT() FROM Feedback__c WHERE Customer_name__c = 'Asha Rao']);
    }

    @isTest
    static void submitRejectsMissingInvalidAndTooManyAnswers() {
        Site_Visit__c v = issuedVisit();
        SunpureFeedbackController.FeedbackForm f = SunpureFeedbackController.getFeedbackForm(v.Id);
        List<SunpureFeedbackController.Option> factors = f.options.get('Purchase_Decision_Factors__c');

        Map<String, Object> missing = validAnswers(f);
        missing.remove('Questions_Answered__c');
        Map<String, Object> invalid = validAnswers(f);
        invalid.put('Budget__c', 'Below 80 Lakhs');
        Map<String, Object> tooMany = validAnswers(f);
        tooMany.put('Purchase_Decision_Factors__c',
            new List<Object>{ factors[0].value, factors[1].value, factors[2].value, factors[3].value });
        Map<String, Object> noConcernMixed = validAnswers(f);
        noConcernMixed.put('Key_factors_preventing_you_from_booking__c',
            new List<Object>{ f.options.get('Key_factors_preventing_you_from_booking__c')[0].value, Label.SV_FB_No_Concern_Value });
        Map<String, Object> noName = visitorData();
        noName.put('name', '  ');
        Map<String, Object> badEmail = visitorData();
        badEmail.put('email', 'not-an-email');

        Test.startTest();
        SunpureFeedbackController.SubmitResult r1 = SunpureFeedbackController.submitFeedback(v.Id, visitorData(), missing);
        SunpureFeedbackController.SubmitResult r2 = SunpureFeedbackController.submitFeedback(v.Id, visitorData(), invalid);
        SunpureFeedbackController.SubmitResult r3 = SunpureFeedbackController.submitFeedback(v.Id, visitorData(), tooMany);
        SunpureFeedbackController.SubmitResult r4 = SunpureFeedbackController.submitFeedback(v.Id, visitorData(), noConcernMixed);
        SunpureFeedbackController.SubmitResult r5 = SunpureFeedbackController.submitFeedback(v.Id, noName, validAnswers(f));
        SunpureFeedbackController.SubmitResult r6 = SunpureFeedbackController.submitFeedback(v.Id, badEmail, validAnswers(f));
        Test.stopTest();

        System.assertEquals(Label.SV_FB_Fix_Errors, r1.message);
        System.assertEquals(Label.SV_FB_Invalid_Answer, r2.message);
        System.assertEquals(String.format(Label.SV_FB_Max_Factors_Error, new List<Object>{ 3 }), r3.message);
        System.assertEquals(Label.SV_FB_Invalid_Answer, r4.message);
        System.assertEquals(Label.SV_FB_Fix_Errors, r5.message);
        System.assertEquals(Label.SV_FB_Fix_Errors, r6.message);
        for (SunpureFeedbackController.SubmitResult r : new List<SunpureFeedbackController.SubmitResult>{ r1, r2, r3, r4, r5, r6 }) {
            System.assert(!r.ok);
            System.assertEquals(SunpureFeedbackController.FORM_OPEN, r.state);
        }
        System.assertEquals(6, logs(SunpureFeedbackController.LOG_REJECTED));
        System.assertEquals(false, [SELECT Feedback_Submitted__c FROM Site_Visit__c WHERE Id = :v.Id].Feedback_Submitted__c);
    }

    @isTest
    static void submitRejectedWhenLinkNotIssued() {
        Site_Visit__c v = [SELECT Id FROM Site_Visit__c LIMIT 1];
        Test.startTest();
        SunpureFeedbackController.SubmitResult r = SunpureFeedbackController.submitFeedback(v.Id, visitorData(), new Map<String, Object>());
        SunpureFeedbackController.SubmitResult bad = SunpureFeedbackController.submitFeedback('xyz', null, null);
        Test.stopTest();
        System.assertEquals(SunpureFeedbackController.FORM_NOT_AVAILABLE, r.state);
        System.assertEquals(Label.SV_FB_Invalid_Text, r.message);
        System.assertEquals(SunpureFeedbackController.FORM_NOT_AVAILABLE, bad.state);
    }

    @isTest
    static void submitErrorRollsBackAndLogs() {
        Site_Visit__c v = issuedVisit();
        SunpureFeedbackController.FeedbackForm f = SunpureFeedbackController.getFeedbackForm(v.Id);
        Integer before = [SELECT COUNT() FROM Feedback__c];
        SunpureFeedbackController.failAfterInsertForTest = true;
        Test.startTest();
        SunpureFeedbackController.SubmitResult r = SunpureFeedbackController.submitFeedback(v.Id, visitorData(), validAnswers(f));
        Test.stopTest();
        System.assert(!r.ok);
        System.assertEquals(Label.SV_FB_Submit_Error, r.message);
        System.assertEquals(before, [SELECT COUNT() FROM Feedback__c], 'the Feedback insert is rolled back');
        System.assertEquals(false, [SELECT Feedback_Submitted__c FROM Site_Visit__c WHERE Id = :v.Id].Feedback_Submitted__c);
        System.assertEquals(1, logs(SunpureFeedbackController.LOG_ERROR));
    }
}