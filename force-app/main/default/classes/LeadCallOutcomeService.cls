/**
 * LeadCallOutcomeService (BRD 5 - Tele-calling and Lead Qualification)
 * ----------------------------------------------------------------------
 * Backs the Lead "Call Customer" popup (lwc leadCallCustomer). The call itself is placed
 * through MCUBE (mCubeController.getPhoneFields / clickToCallMultiple - unchanged; MCUBE logs
 * the Call Detail). Connected or not, the executive then records the outcome here:
 *  - Customer Response + detail option (Call Response Option custom metadata). Lead Status and
 *    Rating then follow the response through the flow "Lead Rating from Customer Response"
 *    (BRD 5.4 - the single place for that mapping); Not Interested / Invalid also set the
 *    Lost/Unqualified Reason from the detail,
 *  - call remarks, next follow-up date/time, and the BRD 5.1 qualification fields (Lead field
 *    set Call_Outcome_Fields).
 * Save (one transaction, the user's own access): open follow-ups already due are completed
 * with this call's response; the Lead is updated; a completed Call
 * activity is logged on the lead (counts as the first call for the SLA); a planned Follow-Up
 * is created for the next follow-up date (before the Lead update, so the flow can move a
 * Contacted lead on to Follow-Up); "Interested in site visit" options with Schedules Site Visit
 * create the Site Visit for the date entered (not when the lead already has an open visit);
 * closing responses (Cancels Open Plans - Not Interested / Invalid) cancel the open follow-ups
 * and site visits; the Opportunity stays open for its Sales Manager to update (bell to them).
 * Direct Purchase (an option whose Lead Status is the qualified / Converted status): the Lead is
 * qualified and its Opportunity for the chosen project is created / moved to the option's stage
 * (Create Quote), Hot, with a Round Robin Sales Manager (LeadOpportunityService.qualifyFromCall).
 */
public with sharing class LeadCallOutcomeService {

    public static final String FIELD_SET = 'Call_Outcome_Fields';

    public class Option {
        @AuraEnabled public String key;          // custom metadata DeveloperName
        @AuraEnabled public String visitCondition;   // Open Visit / No Open Visit / blank (Visit_Condition__c)
        @AuraEnabled public String response;
        @AuraEnabled public String detail;
        @AuraEnabled public String leadStatus;
        @AuraEnabled public Boolean needsFollowUp;
        @AuraEnabled public Boolean setsReason;   // detail saved as Lost/Unqualified Reason
        @AuraEnabled public Boolean schedulesVisit;   // asks for the site visit date and creates the visit
        @AuraEnabled public Boolean cancelsPlans;     // closing response: open follow-ups / visits are cancelled
        @AuraEnabled public Boolean createsOpportunity = false;   // Direct Purchase: qualifies the Lead, Opportunity at the option's stage
        String visitCancelReason;
        @AuraEnabled public String opportunityStage;   // open Opportunity moves here (forward only)
    }

    public class Form {
        @AuraEnabled public Boolean isOpportunity = false;   // popup opened from an Opportunity
        @AuraEnabled public String leadName;
        @AuraEnabled public String currentStatus;
        @AuraEnabled public Boolean statusWillChange;   // flow updates the status (lead not qualified)
        @AuraEnabled public List<String> forwardStages = new List<String>();   // Opportunity: option stages that are ahead
        @AuraEnabled public List<Map<String, String>> projects = new List<Map<String, String>>();   // label / value
        @AuraEnabled public Id defaultProjectId;      // Lead's project (Opportunity: its project, fixed)
        @AuraEnabled public Boolean projectLocked = false;
        @AuraEnabled public List<String> fields = new List<String>();
        @AuraEnabled public List<Option> options = new List<Option>();
        @AuraEnabled public Datetime openVisitAt;   // lead already has an open site visit (no new one)
        @AuraEnabled public Id openVisitId;
        @AuraEnabled public Integer openFollowUps = 0;   // open follow-ups not yet due
        @AuraEnabled public String openOpportunity;      // name of the lead's open Opportunity
    }

    @AuraEnabled
    public static Form getForm(Id leadId) {
        try {
            Lead l = [SELECT Name, Status, Project__c FROM Lead WHERE Id = :leadId WITH USER_MODE];
            Form f = new Form();
            f.defaultProjectId = l.Project__c;
            for (Project__c pr : [SELECT Id, Name FROM Project__c WITH USER_MODE ORDER BY Name LIMIT 500]) {
                f.projects.add(new Map<String, String>{ 'label' => pr.Name, 'value' => pr.Id });
            }
            f.leadName = l.Name;
            f.currentStatus = l.Status;
            f.statusWillChange = !convertedStatuses().contains(l.Status);
            Schema.FieldSet fs = Schema.SObjectType.Lead.fieldSets.getMap().get(FIELD_SET);
            if (fs != null) {
                for (Schema.FieldSetMember m : fs.getFields()) {
                    if (m.getSObjectField().getDescribe().isUpdateable()) f.fields.add(m.getFieldPath());
                }
            }
            Site_Visit__c v = openVisit(leadId);
            if (v != null) { f.openVisitId = v.Id; f.openVisitAt = v.Scheduled_Date_Time__c; }
            f.options = forVisitState(options(), v != null);
            // an already qualified Lead is not qualified again from the call (Direct Purchase hidden)
            if (!f.statusWillChange) f.options = withoutQualifying(f.options);
            f.forwardStages = leadStatusChanges(l.Status, f.options);
            List<String> openFu = new List<String>(LeadSlaService.csv(LeadSlaService.setting().Follow_Up_Open_Statuses__c));
            Datetime now = System.now();
            f.openFollowUps = [SELECT COUNT() FROM Follow_Up__c WHERE Lead__c = :leadId AND Status__c IN :openFu AND Scheduled_Date__c > :now];
            for (Opportunity opp : [SELECT Name FROM Opportunity WHERE Lead__c = :leadId AND IsClosed = false WITH SYSTEM_MODE LIMIT 1]) f.openOpportunity = opp.Name;
            return f;
        } catch (Exception e) {
            throw auraError(e.getMessage());
        }
    }

    /**
     * Opportunity popup: the Lead's form with the Opportunity call options; "status" = the
     * Opportunity stage (the preview shows the stage the option moves it to).
     */
    @AuraEnabled
    public static Form getOpportunityForm(Id opportunityId) {
        Opportunity opp = opportunityOf(opportunityId);
        Form f = getForm(opp.Lead__c);
        f.isOpportunity = true;
        // the Opportunity is one project's deal: its project is fixed in the popup
        f.defaultProjectId = opp.Project__c;
        f.projectLocked = true;
        // Customer Requirement is collected by the Sales Coordinator on the Lead: not asked again here
        f.fields = new List<String>();
        f.currentStatus = opp.StageName;
        f.statusWillChange = !opp.IsClosed;
        // this Opportunity's open visit (not another Opportunity's of the same lead)
        Site_Visit__c v = openVisit(opp.Lead__c, opp.Id);
        f.openVisitId = v == null ? null : v.Id;
        f.openVisitAt = v == null ? null : v.Scheduled_Date_Time__c;
        f.options = forVisitState(options(CONTEXT_OPPORTUNITY), f.openVisitId != null);
        // stages only move forward: the popup previews a change only for stages ahead of the current one
        Set<String> ahead = new Set<String>();
        for (Option x : f.options) {
            if (opp.IsClosed || !OpportunityStageService.movesForward(opp.StageName, x.opportunityStage)) continue;
            if (x.schedulesVisit && f.openVisitId != null) continue;   // open visit kept: its own stage stays
            ahead.add(x.opportunityStage);
        }
        f.forwardStages = new List<String>(ahead);
        return f;
    }

    /**
     * Opportunity call: same follow-up / visit / cancel handling as the Lead call, but the
     * response, remarks and stage go to the OPPORTUNITY (stage forward only; Lost with the
     * reason when the option says so - the Lead then follows the lost Opportunity). The Lead
     * keeps its own response; its requirement fields and next follow-up date are updated.
     */
    @AuraEnabled
    public static Id saveOpportunityCall(Id opportunityId, String optionKey, String remarks, Datetime nextFollowUp,
                                         Datetime siteVisitAt, String fieldsJson, String followUpSubject,
                                         Id followUpProject, Id visitProject) {
        Savepoint sp = Database.setSavepoint();
        try {
            Opportunity opp = opportunityOf(opportunityId);
            Id leadId = opp.Lead__c;
            Option o = null;
            for (Option x : options(CONTEXT_OPPORTUNITY)) if (x.key == optionKey) o = x;
            if (o == null) throw new CallOutcomeException(Label.Call_Outcome_Pick_Response);
            if (o.needsFollowUp && nextFollowUp == null) throw new CallOutcomeException(Label.Call_Outcome_Follow_Up_Required);
            if (nextFollowUp != null && nextFollowUp < System.now()) throw new CallOutcomeException(Label.Call_Outcome_Follow_Up_Past);
            // visit options: no open visit -> new visit; open visit + new date -> re-scheduled
            Site_Visit__c existingVisit = o.schedulesVisit ? openVisit(leadId, opp.Id) : null;
            Boolean createVisit = o.schedulesVisit && existingVisit == null;
            Boolean moveVisit = existingVisit != null && siteVisitAt != null
                && !sameMinute(siteVisitAt, existingVisit.Scheduled_Date_Time__c);
            if (o.visitCondition == VISIT_OPEN && existingVisit == null) throw new CallOutcomeException(Label.Call_Outcome_No_Open_Visit);
            if (o.visitCondition == VISIT_OPEN && !moveVisit) throw new CallOutcomeException(Label.Call_Outcome_Postpone_New_Date);
            if (createVisit && siteVisitAt == null) throw new CallOutcomeException(Label.Call_Outcome_Site_Visit_Required);
            if ((createVisit || moveVisit) && siteVisitAt < System.now()) throw new CallOutcomeException(Label.Call_Outcome_Site_Visit_Past);
            if (existingVisit != null && !moveVisit && existingVisit.Scheduled_Date_Time__c != null
                    && existingVisit.Scheduled_Date_Time__c < System.now()) {
                throw new CallOutcomeException(Label.Call_Outcome_Visit_Date_Passed);
            }

            List<String> open = new List<String>(LeadSlaService.csv(LeadSlaService.setting().Follow_Up_Open_Statuses__c));
            // a call on one deal settles / cancels only that deal's (project's) follow-ups and visits
            scopeOppId = opp.Id;
            scopeProjectId = opp.Project__c;
            closeDueFollowUps(leadId, open, o, remarks);
            if (o.cancelsPlans) cancelOpenPlans(leadId, open, o, remarks, false);
            scopeOppId = null;
            scopeProjectId = null;
            if (nextFollowUp != null) {
                Database.insert(new Follow_Up__c(Lead__c = leadId, Opportunity__c = opp.Id, Project__c = opp.Project__c,
                    Scheduled_Date__c = nextFollowUp,
                    Follow_Up_Type__c = SiteVisitNotificationService.setting().Follow_Up_Type__c, Status__c = open.isEmpty() ? SiteVisitNotificationService.setting().Follow_Up_Status__c : open[0],
                    Subject__c = followUpSubject(followUpSubject, opp.Name),
                    Remarks__c = (o.response + ' - ' + o.detail + (String.isBlank(remarks) ? '' : ': ' + remarks)).abbreviate(32000)),
                    AccessLevel.USER_MODE);
            }

            // the Lead: requirement fields + next follow-up date only (its response stays the Lead's own)
            Lead l = new Lead(Id = leadId);
            applyFields(l, fieldsJson);
            if (nextFollowUp != null) l.Next_Follow_Up_Date__c = nextFollowUp;
            l.Call_Remarks_History__c = remarksHistory(leadId, o, remarks, opp.Name);
            Database.update(l, AccessLevel.USER_MODE);

            // the Opportunity: response, remarks, stage
            Opportunity u = new Opportunity(Id = opp.Id, Customer_Response__c = o.response);
            if (String.isNotBlank(remarks)) u.Customer_Response_Description__c = remarks.abbreviate(32768);
            if (String.isNotBlank(o.opportunityStage) && stageIsClosed(o.opportunityStage)) {
                if (!opp.IsClosed) {
                    u.StageName = o.opportunityStage;
                    if (o.setsReason) u.Lost_Unqualified_Reason__c = o.detail;
                    u.Lost_Reason__c = (o.detail + (String.isBlank(remarks) ? '' : ': ' + remarks)).abbreviate(32768);
                }
            }
            Database.update(u, AccessLevel.USER_MODE);
            // visit options: the visit itself moves the stage (first visit / revisit stages)
            if (String.isNotBlank(o.opportunityStage) && !stageIsClosed(o.opportunityStage) && !o.schedulesVisit) {
                OpportunityStageService.advance(new Map<Id, String>{ opp.Id => o.opportunityStage });
            }

            String subject = String.format(Label.Call_Outcome_Task_Subject, new List<Object>{ o.response, o.detail });
            Task t = new Task(WhoId = leadId, Subject = subject.abbreviate(255), TaskSubtype = 'Call',
                              Status = 'Completed', Priority = 'Normal', ActivityDate = Date.today(), OwnerId = UserInfo.getUserId(),
                              Description = (String.isBlank(remarks) ? '' : remarks).abbreviate(32000));
            Database.insert(t, AccessLevel.USER_MODE);

            // revisit: the visit trigger links it to the Lead's one Opportunity (open: linked, lost:
            // re-opened, booked: linked) with the Lead's Sales Manager; an open visit already -> stage only
            if (createVisit) {
                Database.insert(new Site_Visit__c(Lead__c = leadId, Project__c = opp.Project__c, Scheduled_Date_Time__c = siteVisitAt), AccessLevel.USER_MODE);
            } else if (moveVisit) {
                rescheduleVisit(existingVisit, siteVisitAt, o, remarks);
            } else if (o.schedulesVisit && !opp.IsClosed) {
                OpportunityStageService.fromSiteVisits(
                    [SELECT Id, Opportunity__c, Status__c, Visit_Type__c FROM Site_Visit__c WHERE Lead__c = :leadId AND Opportunity__c = :opp.Id], null);
            }
            return t.Id;
        } catch (Exception e) {
            Database.rollback(sp);
            String message = e instanceof DmlException ? ((DmlException) e).getDmlMessage(0) : e.getMessage();
            throw auraError(message);
        }
    }

    public static final String CONTEXT_OPPORTUNITY = 'Opportunity';

    private static Opportunity opportunityOf(Id opportunityId) {
        Opportunity opp = [SELECT Id, Name, StageName, IsClosed, Lead__c, Project__c FROM Opportunity WHERE Id = :opportunityId WITH USER_MODE];
        if (opp.Lead__c == null) throw new CallOutcomeException(Label.Call_Outcome_No_Lead);
        return opp;
    }

    private static Map<String, Boolean> closedStage;
    private static Boolean stageIsClosed(String stage) {
        if (closedStage == null) {
            closedStage = new Map<String, Boolean>();
            for (OpportunityStage st : [SELECT ApiName, IsClosed FROM OpportunityStage]) closedStage.put(st.ApiName, st.IsClosed);
        }
        return closedStage.get(stage) == true;
    }

    /**
     * Saves the call outcome. fieldsJson = qualification field values from the popup
     * ({"Budget_Ranges__c": "...", ...}); nextFollowUp may be null when the option does not need one.
     */
    @AuraEnabled
    public static Id saveOutcome(Id leadId, String optionKey, String remarks, Datetime nextFollowUp, String fieldsJson) {
        return saveCall(leadId, optionKey, remarks, nextFollowUp, null, fieldsJson, null, null, null);
    }

    /** As saveOutcome, plus the site visit date for options that schedule a visit. */
    @AuraEnabled
    public static Id saveCall(Id leadId, String optionKey, String remarks, Datetime nextFollowUp, Datetime siteVisitAt, String fieldsJson,
                              String followUpSubject, Id followUpProject, Id visitProject) {
        Savepoint sp = Database.setSavepoint();
        try {
            Option o = null;
            for (Option x : options()) if (x.key == optionKey) o = x;
            if (o == null) throw new CallOutcomeException(Label.Call_Outcome_Pick_Response);
            if (o.needsFollowUp && nextFollowUp == null) throw new CallOutcomeException(Label.Call_Outcome_Follow_Up_Required);
            if (nextFollowUp != null && nextFollowUp < System.now()) throw new CallOutcomeException(Label.Call_Outcome_Follow_Up_Past);
            // visit options: no open visit -> new visit; open visit + new date -> re-scheduled
            Id leadProject = [SELECT Project__c FROM Lead WHERE Id = :leadId WITH SYSTEM_MODE].Project__c;
            Id visitProjectId = visitProject != null ? visitProject : leadProject;
            // Direct Purchase: the project of the deal (popup project, else the Lead's) is required
            if (o.createsOpportunity && visitProjectId == null) throw new CallOutcomeException(Label.Call_Outcome_Project_Required);
            Site_Visit__c existingVisit = o.schedulesVisit ? openVisitOfProject(leadId, visitProjectId) : null;
            Boolean createVisit = o.schedulesVisit && existingVisit == null;
            Boolean moveVisit = existingVisit != null && siteVisitAt != null
                && !sameMinute(siteVisitAt, existingVisit.Scheduled_Date_Time__c);
            if (o.visitCondition == VISIT_OPEN && existingVisit == null) throw new CallOutcomeException(Label.Call_Outcome_No_Open_Visit);
            if (o.visitCondition == VISIT_OPEN && !moveVisit) throw new CallOutcomeException(Label.Call_Outcome_Postpone_New_Date);
            if (createVisit && siteVisitAt == null) throw new CallOutcomeException(Label.Call_Outcome_Site_Visit_Required);
            if ((createVisit || moveVisit) && siteVisitAt < System.now()) throw new CallOutcomeException(Label.Call_Outcome_Site_Visit_Past);
            if (existingVisit != null && !moveVisit && existingVisit.Scheduled_Date_Time__c != null
                    && existingVisit.Scheduled_Date_Time__c < System.now()) {
                throw new CallOutcomeException(Label.Call_Outcome_Visit_Date_Passed);
            }

            Lead current = [SELECT Id, Name, Status FROM Lead WHERE Id = :leadId WITH USER_MODE];

            // this call settles the lead's open follow-ups that were already due
            List<String> open = new List<String>(LeadSlaService.csv(LeadSlaService.setting().Follow_Up_Open_Statuses__c));
            closeDueFollowUps(leadId, open, o, remarks);
            // closing response (Not Interested / Invalid): nothing stays planned for this lead
            if (o.cancelsPlans) cancelOpenPlans(leadId, open, o, remarks);

            // next follow-up for the executive (first: the flow checks for a planned follow-up)
            if (nextFollowUp != null) {
                Follow_Up__c f = new Follow_Up__c(Lead__c = leadId, Project__c = followUpProject != null ? followUpProject : leadProject,
                    Scheduled_Date__c = nextFollowUp, Follow_Up_Type__c = SiteVisitNotificationService.setting().Follow_Up_Type__c,
                    Status__c = open.isEmpty() ? SiteVisitNotificationService.setting().Follow_Up_Status__c : open[0],
                    Subject__c = followUpSubject(followUpSubject, current.Name),
                    Remarks__c = (o.response + ' - ' + o.detail + (String.isBlank(remarks) ? '' : ': ' + remarks)).abbreviate(32000));
                Database.insert(f, AccessLevel.USER_MODE);
            }

            // the lead: response (status + rating follow through the flow), remarks, qualification
            Lead l = new Lead(Id = leadId);
            applyFields(l, fieldsJson);
            l.Customer_Response__c = o.response;
            l.Customer_Response_Detail__c = o.detail;
            if (String.isNotBlank(remarks)) l.Customer_Response_Description__c = remarks.abbreviate(32768);
            if (nextFollowUp != null) l.Next_Follow_Up_Date__c = nextFollowUp;
            if (o.setsReason) l.Lost_Unqualified_Reason__c = o.detail;
            // Direct Purchase: a qualified Lead needs a project (rule Project_Required_To_Progress)
            if (o.createsOpportunity && leadProject == null) l.Project__c = visitProjectId;
            l.Call_Remarks_History__c = remarksHistory(leadId, o, remarks, null);
            Database.update(l, AccessLevel.USER_MODE);

            // the call on the lead's activity timeline (counts as the first call for the SLA)
            String subject = String.format(Label.Call_Outcome_Task_Subject, new List<Object>{ o.response, o.detail });
            Task t = new Task(WhoId = leadId, Subject = subject.abbreviate(255), TaskSubtype = 'Call',
                              Status = 'Completed', Priority = 'Normal', ActivityDate = Date.today(), OwnerId = UserInfo.getUserId(),
                              Description = (String.isBlank(remarks) ? '' : remarks).abbreviate(32000));
            Database.insert(t, AccessLevel.USER_MODE);

            if (o.createsOpportunity) {
                // Direct Purchase: Lead qualified, the project's Opportunity at the option's stage (Create Quote)
                LeadOpportunityService.qualifyFromCall(leadId, visitProjectId, o.opportunityStage, o.response);
            } else {
                // the lead's Opportunity moves forward for this outcome (e.g. Follow Up)
                OpportunityStageService.fromCall(leadId, o.opportunityStage);
            }

            // Interested in site visit: schedule it (visit automation: Sales Manager, Opportunity, emails)
            if (createVisit) {
                Database.insert(new Site_Visit__c(Lead__c = leadId, Project__c = visitProjectId, Scheduled_Date_Time__c = siteVisitAt),
                    AccessLevel.USER_MODE);
            } else {
                if (moveVisit) rescheduleVisit(existingVisit, siteVisitAt, o, remarks);
                if (o.schedulesVisit && String.isNotBlank(Label.Call_Outcome_Visit_Status)) {
                    // the lead already has an open visit: it is at the site visit stage, not just Interested
                    Database.update(new Lead(Id = leadId, Status = Label.Call_Outcome_Visit_Status), AccessLevel.USER_MODE);
                }
            }
            return t.Id;
        } catch (Exception e) {
            Database.rollback(sp);
            String message = e instanceof DmlException ? ((DmlException) e).getDmlMessage(0) : e.getMessage();
            throw auraError(message);
        }
    }

    // ---------------------------------------------------------------- helpers

    /**
     * Closing response: the lead's remaining open follow-ups -> Cancelled, and its open site
     * visits -> Cancelled with the option's Visit Cancellation Reason, the call remarks, date and
     * user (visit rules Cancelled_Requires_Reason / Cancelled_Other_Requires_Remarks). System
     * mode: visits belong to the Sales Manager.
     */
    @TestVisible
    private static void cancelOpenPlans(Id leadId, List<String> openStatuses, Option o, String remarks) {
        cancelOpenPlans(leadId, openStatuses, o, remarks, true);
    }

    /**
     * One Opportunity per Lead: a call (Lead or Opportunity) settles / cancels the whole customer's
     * follow-ups and visits, whatever their project.
     */
    private static Id scopeOppId;
    private static Id scopeProjectId;
    private static Boolean inScope(Id oppId, Id projectId) {
        return true;
    }

    /** notifyOwner = false: the Opportunity call closes the Opportunity itself, no "please update" bell. */
    private static void cancelOpenPlans(Id leadId, List<String> openStatuses, Option o, String remarks, Boolean notifyOwner) {
        String note = (String.format(Label.Call_Outcome_Cancelled_Note, new List<Object>{ o.response, o.detail, UserInfo.getName() })
                       + (String.isBlank(remarks) ? '' : ': ' + remarks)).abbreviate(32000);
        List<Follow_Up__c> fus = new List<Follow_Up__c>();
        if (!openStatuses.isEmpty()) {
            for (Follow_Up__c f : [SELECT Id, Opportunity__c, Project__c FROM Follow_Up__c WHERE Lead__c = :leadId AND Status__c IN :openStatuses WITH SYSTEM_MODE]) {
                if (!inScope(f.Opportunity__c, f.Project__c)) continue;
                fus.add(new Follow_Up__c(Id = f.Id, Status__c = Label.Call_Outcome_Follow_Up_Cancel_Status, Remarks__c = note));
            }
        }
        if (!fus.isEmpty()) Database.update(fus, AccessLevel.SYSTEM_MODE);

        Set<String> openVisit = LeadSlaService.csv(SiteVisitNotificationService.setting().Open_Visit_Statuses__c);
        List<Site_Visit__c> visits = new List<Site_Visit__c>();
        if (!openVisit.isEmpty()) {
            for (Site_Visit__c v : [SELECT Id, Opportunity__c, Project__c FROM Site_Visit__c WHERE Lead__c = :leadId AND Status__c IN :openVisit WITH SYSTEM_MODE]) {
                if (!inScope(v.Opportunity__c, v.Project__c)) continue;
                visits.add(new Site_Visit__c(Id = v.Id, Status__c = Label.PSR_Visit_Cancelled_Status,
                    Cancellation_Reason__c = o.visitCancelReason, Cancelled_Reason__c = note,
                    Cancelled_Date__c = Date.today(), Cancelled_By__c = UserInfo.getUserId()));
            }
        }
        if (!visits.isEmpty()) Database.update(visits, AccessLevel.SYSTEM_MODE);

        if (notifyOwner) notifyOpportunityOwner(leadId, o);
    }

    /**
     * Closing response: the lead's Opportunity is NOT closed - the Sales Manager decides
     * and updates it. Its owner gets a bell (Lead SLA Setting notification type) with the
     * call result. No bell when the caller is the owner.
     */
    private static void notifyOpportunityOwner(Id leadId, Option o) {
        String typeName = LeadSlaService.setting().Notification_Type__c;
        if (String.isBlank(typeName) || Test.isRunningTest()) return;
        List<Opportunity> opps = [SELECT Id, Name, OwnerId FROM Opportunity WHERE Lead__c = :leadId AND IsClosed = false WITH SYSTEM_MODE];
        if (opps.isEmpty()) return;
        List<CustomNotificationType> types = [SELECT Id FROM CustomNotificationType WHERE DeveloperName = :typeName LIMIT 1];
        if (types.isEmpty()) return;
        for (Opportunity opp : opps) {
            if (opp.OwnerId == UserInfo.getUserId() || opp.OwnerId.getSObjectType() != User.SObjectType) continue;
            try {
                Messaging.CustomNotification n = new Messaging.CustomNotification();
                n.setNotificationTypeId(types[0].Id);
                n.setTitle(String.format(Label.Call_Outcome_Opp_Closed_Title, new List<Object>{ opp.Name }).abbreviate(250));
                n.setBody(String.format(Label.Call_Outcome_Opp_Closed_Body, new List<Object>{ UserInfo.getName(), o.response, o.detail }).abbreviate(750));
                n.setTargetId(opp.Id);
                n.send(new Set<String>{ opp.OwnerId });
            } catch (Exception e) {
                System.debug(LoggingLevel.ERROR, 'Opportunity owner bell failed: ' + e.getMessage());
            }
        }
    }

    /**
     * New date for the open visit - same as the visit's "Re-schedule Site Visit" action: the current
     * visit is Cancelled (reason Customer Postponed) and a copy is created as Rescheduled on the new
     * date (the visit trigger links it to the Opportunity and moves the stage).
     */
    private static void rescheduleVisit(Site_Visit__c v, Datetime at, Option o, String remarks) {
        String reason = (o.response + ' - ' + o.detail + (String.isBlank(remarks) ? '' : ': ' + remarks)).abbreviate(255);
        LeadVisitProgressService.rescheduling = true;   // cancel + create: the Lead keeps its status
        Database.update(new Site_Visit__c(Id = v.Id, Status__c = Label.PSR_Visit_Cancelled_Status,
            Cancellation_Reason__c = Label.Call_Outcome_Reschedule_Cancel_Reason, Reason_for_Rescheduling__c = reason,
            Cancelled_Reason__c = reason, Cancelled_Date__c = Date.today(), Cancelled_By__c = UserInfo.getUserId()),
            AccessLevel.SYSTEM_MODE);
        Database.insert(new Site_Visit__c(Lead__c = v.Lead__c, Scheduled_Date_Time__c = at, Re_scheduled_Date_Time__c = at,
            Status__c = Label.Call_Outcome_Rescheduled_Status, Reason_for_Rescheduling__c = reason, Site_Visit_Remarks__c = reason,
            OwnerId = v.OwnerId, Project__c = v.Project__c, Lead_Source__c = v.Lead_Source__c, Email__c = v.Email__c,
            Phone__c = v.Phone__c, Visit_Type__c = v.Visit_Type__c), AccessLevel.SYSTEM_MODE);
        LeadVisitProgressService.rescheduling = false;
    }

    private static Boolean sameMinute(Datetime a, Datetime b) {
        if (a == null || b == null) return a == b;
        return Math.abs(a.getTime() - b.getTime()) < 60000L;
    }

    /**
     * Lead statuses the call would really set (popup preview), the same rule as the flow
     * Lead_Rating_from_Customer_Response: closing statuses (targets of options that cancel the
     * open plans - Lost / Unqualified) always apply; other statuses only move the lead forward
     * (LeadStatus order, a closed lead counts as the start); a converted lead never changes.
     */
    @TestVisible
    private static List<String> leadStatusChanges(String current, List<Option> opts) {
        List<String> out = new List<String>();
        if (convertedStatuses().contains(current)) return out;
        Set<String> closing = new Set<String>();
        for (Option o : opts) if (o.cancelsPlans && String.isNotBlank(o.leadStatus)) closing.add(o.leadStatus);
        Map<String, Integer> sortOf = new Map<String, Integer>();
        for (LeadStatus s : [SELECT ApiName, SortOrder FROM LeadStatus]) sortOf.put(s.ApiName, s.SortOrder);
        Integer now = closing.contains(current) ? 0 : (sortOf.containsKey(current) ? sortOf.get(current) : 0);
        Set<String> seen = new Set<String>();
        for (Option o : opts) {
            String t = o.leadStatus;
            if (String.isBlank(t) || t == current || seen.contains(t)) continue;
            Boolean moves = closing.contains(t) || (sortOf.containsKey(t) && sortOf.get(t) > now);
            if (moves) { out.add(t); seen.add(t); }
        }
        return out;
    }

    /** Follow-up subject: the one typed in the popup, else the automatic subject. */
    private static String followUpSubject(String typed, String name) {
        String s = String.isNotBlank(typed) ? typed.trim()
            : String.format(Label.Call_Outcome_Follow_Up_Subject, new List<Object>{ name });
        return s.abbreviate(255);
    }

    /**
     * Lead's call remarks history with this call added on top: every call is kept (not only the
     * latest remarks): "date time | user | response - detail [| Opportunity]: remarks".
     */
    @TestVisible
    private static String remarksHistory(Id leadId, Option o, String remarks, String opportunityName) {
        String old = [SELECT Call_Remarks_History__c FROM Lead WHERE Id = :leadId WITH SYSTEM_MODE].Call_Remarks_History__c;
        String line = String.format(Label.Call_Remarks_History_Line, new List<Object>{
            System.now().format('dd MMM yyyy, h:mm a'), UserInfo.getName(), o.response, o.detail,
            String.isBlank(opportunityName) ? '' : ' | ' + opportunityName,
            String.isBlank(remarks) ? '-' : remarks.trim() });
        String all = line + (String.isBlank(old) ? '' : '\n' + old);
        return all.length() > 131072 ? all.left(131072) : all;
    }

    public static final String VISIT_OPEN = 'Open Visit';
    public static final String VISIT_NONE = 'No Open Visit';

    /** Options for the lead's visit state: postpone only with an open visit, revisit only without one. */
    private static List<Option> forVisitState(List<Option> all, Boolean hasOpenVisit) {
        List<Option> out = new List<Option>();
        for (Option o : all) {
            if (o.visitCondition == VISIT_OPEN && !hasOpenVisit) continue;
            if (o.visitCondition == VISIT_NONE && hasOpenVisit) continue;
            out.add(o);
        }
        return out;
    }

    /** Options without the ones that qualify the Lead (Direct Purchase). */
    private static List<Option> withoutQualifying(List<Option> all) {
        List<Option> out = new List<Option>();
        for (Option o : all) if (!o.createsOpportunity) out.add(o);
        return out;
    }

    /** The Lead's open site visit, whatever its project (one open visit per Lead). */
    private static Site_Visit__c openVisitOfProject(Id leadId, Id projectId) {
        Set<String> open = LeadSlaService.csv(SiteVisitNotificationService.setting().Open_Visit_Statuses__c);
        if (open.isEmpty()) return null;
        List<Site_Visit__c> v = [SELECT Id, Lead__c, Scheduled_Date_Time__c, OwnerId, Project__c, Lead_Source__c, Email__c, Phone__c, Visit_Type__c
               FROM Site_Visit__c WHERE Lead__c = :leadId AND Status__c IN :open ORDER BY Scheduled_Date_Time__c DESC LIMIT 1];
        return v.isEmpty() ? null : v[0];
    }

    /** The lead's open site visit (Site Visit Setting open statuses), if any. */
    private static Site_Visit__c openVisit(Id leadId) {
        return openVisit(leadId, null);
    }

    /**
     * Open site visit; with an Opportunity only that Opportunity's visits (or the lead's not yet
     * linked ones) - an older lead may have more than one Opportunity.
     */
    private static Site_Visit__c openVisit(Id leadId, Id opportunityId) {
        Set<String> open = LeadSlaService.csv(SiteVisitNotificationService.setting().Open_Visit_Statuses__c);
        if (open.isEmpty()) return null;
        // one open visit per Lead, whatever its project
        List<Site_Visit__c> v = opportunityId == null
            ? [SELECT Id, Lead__c, Scheduled_Date_Time__c, OwnerId, Project__c, Lead_Source__c, Email__c, Phone__c, Visit_Type__c
               FROM Site_Visit__c WHERE Lead__c = :leadId AND Status__c IN :open
               ORDER BY Scheduled_Date_Time__c DESC LIMIT 1]
            : [SELECT Id, Lead__c, Scheduled_Date_Time__c, OwnerId, Project__c, Lead_Source__c, Email__c, Phone__c, Visit_Type__c
               FROM Site_Visit__c WHERE Status__c IN :open
               AND (Opportunity__c = :opportunityId OR (Lead__c = :leadId AND Opportunity__c = null))
               ORDER BY Scheduled_Date_Time__c DESC LIMIT 1];
        return v.isEmpty() ? null : v[0];
    }

    /**
     * Open follow-ups of the lead due before now -> Completed with this call's response and
     * remarks (follow-up rule Completed_Requires_Response_And_Remarks). System mode: an earlier
     * follow-up may belong to a previous owner. Future follow-ups stay open.
     */
    @TestVisible
    private static Integer closeDueFollowUps(Id leadId, List<String> openStatuses, Option o, String remarks) {
        if (openStatuses.isEmpty()) return 0;
        Datetime now = System.now();
        String note = String.format(Label.Call_Outcome_Follow_Up_Closed, new List<Object>{
            now.format('dd MMM yyyy, h:mm a'), o.response, o.detail, UserInfo.getName() })
            + (String.isBlank(remarks) ? '' : ': ' + remarks);
        List<Follow_Up__c> done = new List<Follow_Up__c>();
        for (Follow_Up__c f : [SELECT Id, Opportunity__c, Project__c FROM Follow_Up__c WHERE Lead__c = :leadId AND Status__c IN :openStatuses
                               AND Scheduled_Date__c <= :now WITH SYSTEM_MODE]) {
            if (!inScope(f.Opportunity__c, f.Project__c)) continue;
            done.add(new Follow_Up__c(Id = f.Id, Status__c = Label.Call_Outcome_Follow_Up_Done_Status,
                                      Completed_Date__c = now, Customer_Response__c = o.response, Remarks__c = note.abbreviate(32000)));
        }
        if (!done.isEmpty()) Database.update(done, AccessLevel.SYSTEM_MODE);
        return done.size();
    }

    /** Active Lead options in Sort Order. */
    @TestVisible
    private static List<Option> options() {
        return options(null);
    }

    /** Active options of a context (null / Lead = Lead popup; Opportunity = Opportunity popup). */
    @TestVisible
    private static List<Option> options(String context) {
        Boolean opp = context == CONTEXT_OPPORTUNITY;
        List<Call_Response_Option__mdt> rows = [SELECT DeveloperName, Response__c, Detail__c, Visit_Condition__c, Lead_Status__c, Needs_Follow_Up__c, Sets_Lost_Reason__c, Schedules_Site_Visit__c, Cancels_Open_Plans__c, Visit_Cancellation_Reason__c, Opportunity_Stage__c, Context__c, Sort_Order__c
                                                FROM Call_Response_Option__mdt WHERE Active__c = true ORDER BY Sort_Order__c, DeveloperName];
        List<Option> out = new List<Option>();
        Set<String> qualified = opp ? new Set<String>() : convertedStatuses();
        for (Call_Response_Option__mdt m : rows) {
            if ((m.Context__c == CONTEXT_OPPORTUNITY) != opp) continue;
            Option o = new Option();
            o.key = m.DeveloperName;
            o.response = m.Response__c;
            o.detail = m.Detail__c;
            o.leadStatus = m.Lead_Status__c;
            o.needsFollowUp = m.Needs_Follow_Up__c == true;
            o.setsReason = m.Sets_Lost_Reason__c == true;
            o.schedulesVisit = m.Schedules_Site_Visit__c == true;
            o.cancelsPlans = m.Cancels_Open_Plans__c == true;
            o.visitCancelReason = m.Visit_Cancellation_Reason__c;
            o.visitCondition = m.Visit_Condition__c;
            o.opportunityStage = m.Opportunity_Stage__c;
            // Lead option to the qualified (Converted) status = Direct Purchase: creates the Opportunity
            o.createsOpportunity = String.isNotBlank(m.Lead_Status__c) && qualified.contains(m.Lead_Status__c);
            if (opp) o.leadStatus = m.Opportunity_Stage__c;   // the popup previews the stage
            out.add(o);
        }
        return out;
    }

    /** Qualified (converted-flagged) statuses: the flow no longer changes the status there. */
    private static Set<String> convertedStatuses() {
        // read once per transaction (Lead Status setup cannot change meanwhile)
        if (convertedCache == null) {
            convertedCache = new Set<String>();
            for (LeadStatus ls : [SELECT ApiName FROM LeadStatus WHERE IsConverted = true]) convertedCache.add(ls.ApiName);
        }
        return new Set<String>(convertedCache);
    }
    private static Set<String> convertedCache;

    /** Field-set fields only, converted to the field type. */
    private static void applyFields(Lead l, String fieldsJson) {
        if (String.isBlank(fieldsJson)) return;
        Set<String> allowed = new Set<String>();
        Schema.FieldSet fs = Schema.SObjectType.Lead.fieldSets.getMap().get(FIELD_SET);
        if (fs != null) for (Schema.FieldSetMember m : fs.getFields()) allowed.add(m.getFieldPath().toLowerCase());
        Map<String, Schema.SObjectField> fieldMap = Schema.SObjectType.Lead.fields.getMap();
        Map<String, Object> values = (Map<String, Object>) JSON.deserializeUntyped(fieldsJson);
        for (String name : values.keySet()) {
            if (!allowed.contains(name.toLowerCase())) continue;
            Schema.DescribeFieldResult d = fieldMap.get(name.toLowerCase()).getDescribe();
            Object v = values.get(name);
            String text = v == null ? null : String.valueOf(v);
            if (String.isBlank(text)) { l.put(d.getName(), null); continue; }
            switch on d.getType() {
                when DOUBLE, CURRENCY, PERCENT { l.put(d.getName(), Decimal.valueOf(text)); }
                when INTEGER { l.put(d.getName(), Integer.valueOf(text)); }
                when BOOLEAN { l.put(d.getName(), Boolean.valueOf(text)); }
                when DATE { l.put(d.getName(), Date.valueOf(text)); }
                when DATETIME { l.put(d.getName(), (Datetime) JSON.deserialize('"' + text + '"', Datetime.class)); }
                when REFERENCE { l.put(d.getName(), Id.valueOf(text)); }
                when else { l.put(d.getName(), text); }
            }
        }
    }

    public class CallOutcomeException extends Exception {}

    private static AuraHandledException auraError(String message) {
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }
}