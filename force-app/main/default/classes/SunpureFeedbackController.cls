public without sharing class SunpureFeedbackController {
    // ══════════════════════════════════════════════════════════════════════
    //  SITE VISIT FEEDBACK FORM (LWC siteVisitFeedbackForm, public Experience site)
    //  One form for First Visit and Revisit. The link carries the Site Visit Id
    //  (?recordId=...). Question texts are Custom Labels (SV_FB_*); the options are
    //  the active values of the Feedback__c picklist fields, so nothing is hardcoded.
    //  Runs for the site guest user, so every query / DML is explicitly system mode;
    //  the record Id from the link is validated on every call.
    // ══════════════════════════════════════════════════════════════════════

    @TestVisible static final String FORM_OPEN = 'OPEN';
    @TestVisible static final String FORM_SUBMITTED = 'SUBMITTED';
    @TestVisible static final String FORM_NOT_AVAILABLE = 'NOT_AVAILABLE';
    @TestVisible static final String LOG_SUCCESS = 'SUCCESS';
    @TestVisible static final String LOG_REJECTED = 'REJECTED';
    @TestVisible static final String LOG_ERROR = 'ERROR';
    /** Tests only: fails the save after the Feedback insert, to prove the rollback and the ERROR log. */
    @TestVisible private static Boolean failAfterInsertForTest = false;

    /** Single-choice questions in form order (Q1, Q2, Q3, Q5, Q7, Q7 second part, Q8). */
    private static final List<Schema.SObjectField> SINGLE_CHOICE = new List<Schema.SObjectField>{
        Feedback__c.What_s_your_current_buying_stage__c,
        Feedback__c.Budget__c,
        Feedback__c.Rating__c,
        Feedback__c.Expected_Timeline_to_Book__c,
        Feedback__c.Sales_Team_Satisfaction__c,
        Feedback__c.Questions_Answered__c,
        Feedback__c.Next_Step_Assistance__c
    };
    /** Multiple-choice questions (Q4 up to SV_FB_Max_Factors, Q6 any number). */
    private static final List<Schema.SObjectField> MULTI_CHOICE = new List<Schema.SObjectField>{
        Feedback__c.Purchase_Decision_Factors__c,
        Feedback__c.Key_factors_preventing_you_from_booking__c
    };
    /** Optional free-text answers (Q6 Other Concerns, Q8 Additional Feedback). */
    private static final List<Schema.SObjectField> FREE_TEXT = new List<Schema.SObjectField>{
        Feedback__c.Any_other_blocker_not_listed_above__c,
        Feedback__c.Feedback__c
    };

    /** Loads the form: link state, visitor details (pre-filled) and the options of every question. */
    @AuraEnabled
    public static FeedbackForm getFeedbackForm(String siteVisitId) {
        FeedbackForm f = new FeedbackForm();
        f.maxFactors = maxFactors();
        f.noConcernValue = Label.SV_FB_No_Concern_Value;
        Site_Visit__c v = findVisit(siteVisitId, false);
        f.state = stateOf(v);
        if (f.state == FORM_OPEN) {
            f.visitor = visitorOf(v);
            f.options = new Map<String, List<Option>>();
            for (Schema.SObjectField fld : SINGLE_CHOICE) f.options.put(apiName(fld), optionsOf(fld));
            for (Schema.SObjectField fld : MULTI_CHOICE) f.options.put(apiName(fld), optionsOf(fld));
        }
        return f;
    }

    /**
     * Saves one submission: a new Feedback__c record linked from the Site Visit, and the Site Visit
     * Feedback fields (Feedback, Feedback Submitted, Feedback Completed Date; Feedback Sent Date only if empty).
     * Every answer is checked again here. Never throws: the result says what happened, and one
     * Integration_Log__c (SUCCESS / REJECTED / ERROR) is written per call.
     */
    @AuraEnabled
    public static SubmitResult submitFeedback(String siteVisitId, Map<String, Object> visitorDetails, Map<String, Object> answers) {
        Id visitId = siteVisitIdOf(siteVisitId);
        Map<String, Object> details = new Map<String, Object>{ 'visitor' => visitorDetails, 'answers' => answers };
        Savepoint sp = Database.setSavepoint();
        try {
            Site_Visit__c v = findVisit(siteVisitId, true);
            String state = stateOf(v);
            if (state != FORM_OPEN) {
                String msg = state == FORM_SUBMITTED ? Label.SV_FB_Already_Text : Label.SV_FB_Invalid_Text;
                return rejected(visitId, state, msg, details);
            }
            Map<String, Object> visitor = visitorDetails == null ? new Map<String, Object>() : visitorDetails;
            answers = answers == null ? new Map<String, Object>() : answers;

            Feedback__c fb = new Feedback__c();
            String problem = fillVisitor(fb, visitor, v);
            if (problem == null) problem = fillAnswers(fb, answers);
            if (problem != null) return rejected(visitId, FORM_OPEN, problem, details);

            fb.Name = (fb.Customer_name__c + ' - ' + System.today().format()).left(80);
            Database.insert(fb, AccessLevel.SYSTEM_MODE);
            if (Test.isRunningTest() && failAfterInsertForTest) throw new DmlException('Forced test failure');

            Datetime now = System.now();
            Site_Visit__c upd = new Site_Visit__c(Id = v.Id, Feedback__c = fb.Id,
                Feedback_Submitted__c = true, Feedback_Completed_Date__c = now);
            if (v.Feedback_Sent_Date__c == null) upd.Feedback_Sent_Date__c = now;
            Database.update(upd, AccessLevel.SYSTEM_MODE);

            details.put('feedbackId', fb.Id);
            feedbackLog('submitFeedback', visitId, LOG_SUCCESS, null, details);
            SubmitResult r = new SubmitResult();
            r.ok = true;
            r.state = FORM_SUBMITTED;
            return r;
        } catch (Exception e) {
            Database.rollback(sp);
            details.put('exception', e.getTypeName());
            details.put('stackTrace', e.getStackTraceString());
            feedbackLog('submitFeedback', visitId, LOG_ERROR, e.getMessage(), details);
            SubmitResult r = new SubmitResult();
            r.ok = false;
            r.state = FORM_OPEN;
            r.message = Label.SV_FB_Submit_Error;
            return r;
        }
    }

    private static SubmitResult rejected(Id visitId, String state, String message, Map<String, Object> details) {
        feedbackLog('submitFeedback', visitId, LOG_REJECTED, message, details);
        SubmitResult r = new SubmitResult();
        r.ok = false;
        r.state = state;
        r.message = message;
        return r;
    }

    /**
     * Visitor Details: Name and Phone are required; Email is optional but must be valid.
     * Project, Date of Visit and Sales Manager are read-only on the form, so they are
     * always taken from the Site Visit record; any value sent by the browser is ignored.
     */
    private static String fillVisitor(Feedback__c fb, Map<String, Object> visitor, Site_Visit__c v) {
        String name = text(visitor.get('name'));
        String phone = text(visitor.get('phone'));
        String email = text(visitor.get('email'));
        if (name == null || phone == null) return Label.SV_FB_Fix_Errors;
        if (email != null && !Pattern.matches('^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$', email)) return Label.SV_FB_Fix_Errors;
        fb.Customer_name__c = name.left(255);
        fb.Phone__c = phone.left(40);
        fb.Email__c = email;
        fb.Project__c = String.isBlank(v.Project__r?.Name) ? null : v.Project__r.Name.left(244);
        fb.Date__c = visitDateOf(v);
        fb.Sales_Executive__c = salesManagerIdOf(v);
        return null;
    }

    /** Q1-Q8: every choice question is required and must be an active picklist value. */
    private static String fillAnswers(Feedback__c fb, Map<String, Object> answers) {
        for (Schema.SObjectField fld : SINGLE_CHOICE) {
            String value = text(answers.get(apiName(fld)));
            if (value == null) return Label.SV_FB_Fix_Errors;
            if (!activeValues(fld).contains(value)) return Label.SV_FB_Invalid_Answer;
            fb.put(fld, value);
        }
        for (Schema.SObjectField fld : MULTI_CHOICE) {
            List<String> values = textList(answers.get(apiName(fld)));
            if (values.isEmpty()) return Label.SV_FB_Fix_Errors;
            if (!activeValues(fld).containsAll(values)) return Label.SV_FB_Invalid_Answer;
            if (fld == Feedback__c.Purchase_Decision_Factors__c && values.size() > maxFactors()) {
                return String.format(Label.SV_FB_Max_Factors_Error, new List<Object>{ maxFactors() });
            }
            if (fld == Feedback__c.Key_factors_preventing_you_from_booking__c && values.size() > 1
                && values.contains(Label.SV_FB_No_Concern_Value)) {
                return Label.SV_FB_Invalid_Answer;
            }
            fb.put(fld, String.join(values, ';'));
        }
        for (Schema.SObjectField fld : FREE_TEXT) {
            String value = text(answers.get(apiName(fld)));
            fb.put(fld, value == null ? null : value.left(fld.getDescribe().getLength()));
        }
        return null;
    }

    /** OPEN when the link was issued (Feedback URL set) and not answered yet. */
    private static String stateOf(Site_Visit__c v) {
        if (v == null || String.isBlank(v.Feedback_URL__c)) return FORM_NOT_AVAILABLE;
        return v.Feedback_Submitted__c == true ? FORM_SUBMITTED : FORM_OPEN;
    }

    private static Site_Visit__c findVisit(String siteVisitId, Boolean forUpdate) {
        Id visitId = siteVisitIdOf(siteVisitId);
        if (visitId == null) return null;
        List<Site_Visit__c> rows = forUpdate
            ? [SELECT Id, Feedback_URL__c, Feedback_Submitted__c, Feedback_Sent_Date__c,
                      Completed_Date_Time__c, Scheduled_Date_Time__c, Project__r.Name, OwnerId
               FROM Site_Visit__c WHERE Id = :visitId WITH SYSTEM_MODE LIMIT 1 FOR UPDATE]
            : [SELECT Id, Customer_Name__c, Lead__r.Name, Phone__c, Email__c, Completed_Date_Time__c,
                      Scheduled_Date_Time__c, Project__r.Name, OwnerId, Owner.Name,
                      Feedback_URL__c, Feedback_Submitted__c, Feedback_Sent_Date__c
               FROM Site_Visit__c WHERE Id = :visitId WITH SYSTEM_MODE LIMIT 1];
        return rows.isEmpty() ? null : rows[0];
    }

    private static VisitorInfo visitorOf(Site_Visit__c v) {
        VisitorInfo x = new VisitorInfo();
        x.name = String.isNotBlank(v.Customer_Name__c) ? v.Customer_Name__c.trim() : v.Lead__r?.Name;
        x.phone = v.Phone__c;
        x.email = v.Email__c;
        x.visitDate = String.valueOf(visitDateOf(v));
        x.projectId = v.Project__c;
        x.projectName = v.Project__r?.Name;
        x.salesExecutiveId = salesManagerIdOf(v);
        x.salesExecutiveName = fullNameOf(x.salesExecutiveId, v.Owner?.Name);
        return x;
    }

    /**
     * Full name (First + Last Name) of the Sales Manager. Read from User directly: the
     * site shows nicknames for User.Name, and the polymorphic Owner relationship does
     * not return the name fields for the guest user.
     */
    private static String fullNameOf(Id userId, String fallback) {
        if (userId == null) return null;
        List<User> users = [SELECT FirstName, LastName FROM User WHERE Id = :userId WITH SYSTEM_MODE LIMIT 1];
        if (users.isEmpty()) return fallback;
        String fullName = ((users[0].FirstName == null ? '' : users[0].FirstName.trim()) + ' '
            + (users[0].LastName == null ? '' : users[0].LastName.trim())).trim();
        return String.isNotBlank(fullName) ? fullName : fallback;
    }

    /** Date of Visit: completed date, else scheduled date, else today. */
    private static Date visitDateOf(Site_Visit__c v) {
        Datetime visitAt = v.Completed_Date_Time__c != null ? v.Completed_Date_Time__c : v.Scheduled_Date_Time__c;
        return visitAt == null ? System.today() : visitAt.date();
    }

    /** Sales Manager: the Site Visit owner when the owner is a user (not a queue). */
    private static Id salesManagerIdOf(Site_Visit__c v) {
        return v.OwnerId != null && v.OwnerId.getSObjectType() == User.SObjectType ? v.OwnerId : null;
    }

    private static List<Option> optionsOf(Schema.SObjectField fld) {
        List<Option> out = new List<Option>();
        for (Schema.PicklistEntry e : fld.getDescribe().getPicklistValues()) {
            if (e.isActive()) out.add(new Option(e.getValue(), e.getLabel()));
        }
        return out;
    }

    private static Set<String> activeValues(Schema.SObjectField fld) {
        Set<String> out = new Set<String>();
        for (Option o : optionsOf(fld)) out.add(o.value);
        return out;
    }

    /** Custom Label SV_FB_Max_Factors (Q4 limit); 3 when the label is not a number. */
    @TestVisible
    private static Integer maxFactors() {
        try {
            return Integer.valueOf(Label.SV_FB_Max_Factors.trim());
        } catch (Exception e) {
            return 3;
        }
    }

    private static Id siteVisitIdOf(String value) {
        return idOf(value, Site_Visit__c.SObjectType);
    }

    /** The Id when the text is a valid Id of the given object, else null. */
    private static Id idOf(String value, Schema.SObjectType type) {
        if (String.isBlank(value)) return null;
        try {
            Id x = Id.valueOf(value.trim());
            return x.getSObjectType() == type ? x : null;
        } catch (Exception e) {
            return null;
        }
    }

    private static String apiName(Schema.SObjectField fld) {
        return fld.getDescribe().getName();
    }

    private static String text(Object value) {
        if (value == null) return null;
        String s = String.valueOf(value).trim();
        return String.isBlank(s) ? null : s;
    }

    private static List<String> textList(Object value) {
        List<String> out = new List<String>();
        if (value instanceof List<Object>) {
            for (Object o : (List<Object>) value) {
                String s = text(o);
                if (s != null && !out.contains(s)) out.add(s);
            }
        } else if (text(value) != null) {
            for (String s : text(value).split(';')) {
                if (String.isNotBlank(s) && !out.contains(s.trim())) out.add(s.trim());
            }
        }
        return out;
    }

    /** One Integration_Log__c per submit (Apex Class = SunpureFeedbackController.<action>). Never breaks the submit. */
    @TestVisible
    private static void feedbackLog(String action, Id visitId, String statusCode, String message, Map<String, Object> details) {
        try {
            Map<String, Object> d = details == null ? new Map<String, Object>() : details.clone();
            d.put('action', action);
            d.put('visitId', visitId);
            d.put('userName', UserInfo.getName());
            d.put('time', System.now());
            Database.insert(new Integration_Log__c(
                Apex_Class__c = ('SunpureFeedbackController.' + action).left(255),
                Status_Code__c = statusCode,
                Error_Message__c = message == null ? null : message.abbreviate(32000),
                JSON__c = JSON.serializePretty(d, true).abbreviate(32000)), false, AccessLevel.SYSTEM_MODE);
        } catch (Exception ignore) {
            System.debug(LoggingLevel.ERROR, 'Feedback log failed: ' + ignore.getMessage() + ' / ' + message);
        }
    }

    public class FeedbackForm {
        @AuraEnabled public String state;
        @AuraEnabled public VisitorInfo visitor;
        @AuraEnabled public Map<String, List<Option>> options;
        @AuraEnabled public Integer maxFactors;
        @AuraEnabled public String noConcernValue;
    }

    public class VisitorInfo {
        @AuraEnabled public String name;
        @AuraEnabled public String phone;
        @AuraEnabled public String email;
        @AuraEnabled public String visitDate;
        @AuraEnabled public Id projectId;
        @AuraEnabled public String projectName;
        @AuraEnabled public Id salesExecutiveId;
        @AuraEnabled public String salesExecutiveName;
    }

    public class Option {
        @AuraEnabled public String value;
        @AuraEnabled public String label;
        public Option(String value, String label) {
            this.value = value;
            this.label = label;
        }
    }

    public class SubmitResult {
        @AuraEnabled public Boolean ok;
        @AuraEnabled public String state;
        @AuraEnabled public String message;
    }
}