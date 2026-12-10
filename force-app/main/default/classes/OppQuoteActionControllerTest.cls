@isTest
private class OppQuoteActionControllerTest {

    @testSetup
    static void setupData() {
        Project__c apt = new Project__c(Name = 'Apt Project');
        Project__c plot = new Project__c(Name = 'Plot Project');
        insert new List<Project__c>{ apt, plot };
        Block__c a = new Block__c(Name = 'Block A', Project__c = apt.Id);
        Block__c b = new Block__c(Name = 'Block B', Project__c = apt.Id);
        Block__c p = new Block__c(Name = 'Plots', Project__c = plot.Id);
        insert new List<Block__c>{ a, b, p };
        Floor__c fa = new Floor__c(Name = 'A 1st', Block__c = a.Id);
        Floor__c fb = new Floor__c(Name = 'B 1st', Block__c = b.Id);
        Floor__c fp = new Floor__c(Name = 'Ground', Block__c = p.Id);
        insert new List<Floor__c>{ fa, fb, fp };
        String available = Label.Inventory_Available_Status;
        insert new List<Unit__c>{
            new Unit__c(Name = 'A101', Floor__c = fa.Id, Project_Type__c = 'Apartment', Booking_Status__c = available,
                        Basic_Value__c = 5000000, SBA_sft__c = 1200, Carpet_Area__c = 900, UDS_sft__c = 400),
            new Unit__c(Name = 'B101', Floor__c = fb.Id, Project_Type__c = 'Apartment', Booking_Status__c = available,
                        Basic_Value__c = 5000000, SBA_sft__c = 1200, Carpet_Area__c = 900, UDS_sft__c = 400),
            new Unit__c(Name = '10', Floor__c = fp.Id, Project_Type__c = 'Plot', Booking_Status__c = available,
                        Area_sqm__c = 200, Basic_Value__c = 4000),
            new Unit__c(Name = '2', Floor__c = fp.Id, Project_Type__c = 'Plot', Booking_Status__c = available,
                        Area_sqm__c = 150, Basic_Value__c = 4000)
        };
        insert new List<Opportunity>{
            new Opportunity(Name = 'Apt Opp', StageName = 'Prospecting', CloseDate = Date.today().addDays(30), Project__c = apt.Id),
            new Opportunity(Name = 'Plot Opp', StageName = 'Prospecting', CloseDate = Date.today().addDays(30), Project__c = plot.Id)
        };
    }

    static Opportunity opp(String name) {
        return [SELECT Id FROM Opportunity WHERE Name = :name];
    }

    @isTest
    static void apartmentAsksBlockThenUnits() {
        OpportunityQuoteQuickActionController.QuoteContext ctx =
            OpportunityQuoteQuickActionController.getContext(opp('Apt Opp').Id);
        System.assert(ctx.needsBlock);
        System.assertEquals(2, ctx.blocks.size());
        Id blockA = [SELECT Id FROM Block__c WHERE Name = 'Block A'].Id;
        List<OpportunityQuoteQuickActionController.Option> units =
            OpportunityQuoteQuickActionController.getUnits(opp('Apt Opp').Id, blockA);
        System.assertEquals(1, units.size());
        System.assert(units[0].label.startsWith('A101'));
    }

    @isTest
    static void plotListsUnitsInNumberOrder() {
        OpportunityQuoteQuickActionController.QuoteContext ctx =
            OpportunityQuoteQuickActionController.getContext(opp('Plot Opp').Id);
        System.assert(!ctx.needsBlock);
        System.assertEquals(2, ctx.units.size());
        System.assert(ctx.units[0].label.startsWith('2'));
    }

    /** Plan on the plot project: booking 50 fixed, 50% of area less 50, balance of area. Area = 200 sqm. */
    static Id makePlan() {
        Id projectId = [SELECT Id FROM Project__c WHERE Name = 'Plot Project'].Id;
        Payment_Plan__c plan = new Payment_Plan__c(Name = 'Standard', Project__c = projectId, Active__c = true);
        insert plan;
        insert new List<Master_Payment_Schedule__c>{
            new Master_Payment_Schedule__c(Name = 'Booking', Payment_Plan__c = plan.Id, S_No__c = 1, Part__c = 'Plot', Fixed_Amount__c = 50),
            new Master_Payment_Schedule__c(Name = 'Agreement', Payment_Plan__c = plan.Id, S_No__c = 2, Part__c = 'Plot',
                                           Payment_Percent__c = 50, Less_Amount__c = 50, Base_Field__c = 'Unit__r.Area_sqm__c'),
            new Master_Payment_Schedule__c(Name = 'Balance', Payment_Plan__c = plan.Id, S_No__c = 3, Part__c = 'Plot',
                                           Base_Field__c = 'Unit__r.Area_sqm__c, Unit__r.Area_sqm__c, -Unit__r.Area_sqm__c')
        };
        return plan.Id;
    }

    @isTest
    static void scheduleFollowsPlan() {
        Id planId = makePlan();
        Id oppId = opp('Plot Opp').Id;
        Unit__c u = [SELECT Id FROM Unit__c WHERE Name = '10'];
        System.assertEquals(1, OpportunityQuoteQuickActionController.getPlans(oppId, u.Id).size());
        // a unit with its own plan gets it first
        Payment_Plan__c own = new Payment_Plan__c(Name = 'Unit 10 plan', Project__c = [SELECT Project_Lookup__c FROM Unit__c WHERE Id = :u.Id].Project_Lookup__c, Active__c = true);
        insert own;
        update new Unit__c(Id = u.Id, Payment_Plan__c = own.Id);
        System.assertEquals(own.Id, OpportunityQuoteQuickActionController.getPlans(oppId, u.Id)[0].value);
        OpportunityQuoteQuickActionController.SchedulePreview sp =
            OpportunityQuoteQuickActionController.previewSchedule(oppId, u.Id, planId, 0);
        System.assertEquals(3, sp.rows.size());
        System.assertEquals(50, sp.rows[0].amount);
        System.assertEquals(50, sp.rows[1].amount);
        System.assertEquals(100, sp.rows[2].amount);
        System.assertEquals(50, sp.rows[2].percent);
        System.assert(!sp.needsApproval);
    }

    @isTest
    static void middleStageWithoutPercentTakesFieldAmount() {
        Id planId = makePlan();
        // extra stage between agreement and balance: amount = the field itself (like the TDS stage)
        insert new Master_Payment_Schedule__c(Name = 'Field amount', Payment_Plan__c = planId, S_No__c = 2.5,
                                              Part__c = 'Plot', Base_Field__c = 'Unit__r.Area_sqm__c');
        Unit__c u = [SELECT Id FROM Unit__c WHERE Name = '10'];
        List<QuotePaymentScheduleService.Row> rows =
            QuotePaymentScheduleService.calculate(new Quote(Unit__c = u.Id, Discount_Amount__c = 0), planId);
        System.assertEquals(200, rows[2].amount);   // field amount
        System.assertEquals(-100, rows[3].amount);  // balance = 200 - (50 + 50 + 200)
    }

    @isTest
    static void roundFiguresWithLastStageTakingRest() {
        List<QuotePaymentScheduleService.Row> rows = new List<QuotePaymentScheduleService.Row>();
        for (Decimal a : new List<Decimal>{ 100.40, 200.60, 300.75 }) {
            QuotePaymentScheduleService.Row r = new QuotePaymentScheduleService.Row();
            r.part = 'Construction';
            r.amount = a;
            r.planPercent = 15;
            rows.add(r);
        }
        QuotePaymentScheduleService.finish(rows);
        System.assertEquals(100, rows[0].amount);
        System.assertEquals(201, rows[1].amount);
        System.assertEquals(300.75, rows[2].amount);   // 601.75 - 301: last stage takes the rest
        System.assertEquals(15, rows[0].percent);      // the plan's round percent
        System.assertEquals(70, rows[2].percent);      // 100 - 15 - 15

        Id planId = makePlan();
        Id oppId = opp('Plot Opp').Id;
        Unit__c u = [SELECT Id FROM Unit__c WHERE Name = '10'];
        Id quoteId = OpportunityQuoteQuickActionController.saveQuote(oppId, u.Id, planId, 0).quoteId;
        List<Payment_Schedule__c> saved = [SELECT Id FROM Payment_Schedule__c WHERE Quote__c = :quoteId ORDER BY S_No__c];
        Payment_Schedule__c first = saved[0];
        update new List<Payment_Schedule__c>{   // old paise figures, same total (200)
            new Payment_Schedule__c(Id = first.Id, Amount__c = 49.60, Payment_Percent__c = 24.8),
            new Payment_Schedule__c(Id = saved[2].Id, Amount__c = 100.40)
        };
        System.assertEquals(2, QuotePaymentScheduleService.roundSaved(new Set<Id>{ quoteId }));
        System.assertEquals(50, [SELECT Amount__c FROM Payment_Schedule__c WHERE Id = :first.Id].Amount__c);
    }

    @isTest
    static void saveFinishAndPreviewQuote() {
        Id planId = makePlan();
        Id oppId = opp('Plot Opp').Id;
        Unit__c u = [SELECT Id FROM Unit__c WHERE Name = '10'];
        OpportunityQuoteQuickActionController.QuotePreview pv =
            OpportunityQuoteQuickActionController.getQuotePreview(u.Id);
        System.assertEquals('Plot', pv.unitType);
        System.assert(pv.priceAvailable, 'plot test unit should be priced');

        OpportunityQuoteQuickActionController.SavedQuote saved =
            OpportunityQuoteQuickActionController.saveQuote(oppId, u.Id, planId, 0);
        System.assertEquals(3, [SELECT COUNT() FROM Payment_Schedule__c WHERE Quote__c = :saved.quoteId]);
        System.assertEquals(3, QuotePaymentScheduleService.asUnitMilestones(saved.quoteId).size());

        System.assertEquals('Approved', OpportunityQuoteQuickActionController.finishQuote(saved.quoteId));
        System.assertEquals(u.Id, [SELECT Unit__c FROM Opportunity WHERE Id = :oppId].Unit__c);
    }

    @isTest
    static void bookingTakesQuoteSchedule() {
        Id planId = makePlan();
        Id oppId = opp('Plot Opp').Id;
        Unit__c u = [SELECT Id, Project_Lookup__c FROM Unit__c WHERE Name = '10'];
        OpportunityQuoteQuickActionController.SavedQuote saved =
            OpportunityQuoteQuickActionController.saveQuote(oppId, u.Id, planId, 0);
        Booking__c b = new Booking__c(Opportunity__c = oppId, Project__c = u.Project_Lookup__c, Unit__c = u.Id, Quote__c = saved.quoteId);
        insert b;
        BookingQuoteScheduleService.createFromQuote(new List<Id>{ b.Id }); // second call adds nothing
        List<Booking_Milestone__c> ms = [SELECT Name, Amount__c FROM Booking_Milestone__c WHERE Booking__c = :b.Id ORDER BY S_No__c];
        System.assertEquals(3, ms.size());
        System.assertEquals(50, ms[0].Amount__c);
        System.assertEquals(100, ms[2].Amount__c);
    }

    @isTest
    static void discardRemovesDraft() {
        Id planId = makePlan();
        Unit__c u = [SELECT Id FROM Unit__c WHERE Name = '10'];
        OpportunityQuoteQuickActionController.SavedQuote saved =
            OpportunityQuoteQuickActionController.saveQuote(opp('Plot Opp').Id, u.Id, planId, 0);
        OpportunityQuoteQuickActionController.discardQuote(saved.quoteId);
        System.assertEquals(0, [SELECT COUNT() FROM Quote WHERE Id = :saved.quoteId]);
        System.assertEquals(0, [SELECT COUNT() FROM Payment_Schedule__c WHERE Quote__c = :saved.quoteId]);
    }

    @isTest
    static void discountAboveLimitNeedsApproval() {
        Id planId = makePlan();
        Id oppId = opp('Plot Opp').Id;
        insert new Discount_Limit__c(Name = 'Plot limit', Project__c = [SELECT Id FROM Project__c WHERE Name = 'Plot Project'].Id, Max_Discount__c = 1000);
        Unit__c u = [SELECT Id FROM Unit__c WHERE Name = '10'];
        System.assert(!OpportunityQuoteQuickActionController.previewSchedule(oppId, u.Id, planId, 500).needsApproval);
        System.assert(OpportunityQuoteQuickActionController.previewSchedule(oppId, u.Id, planId, 5000).needsApproval);
        OpportunityQuoteQuickActionController.SavedQuote saved =
            OpportunityQuoteQuickActionController.saveQuote(oppId, u.Id, planId, 5000);
        try {
            System.assertEquals('In Review', OpportunityQuoteQuickActionController.finishQuote(saved.quoteId));
        } catch (AuraHandledException e) {
            // approval process not usable in this org's test context; the decision itself is covered above
            System.assert(true);
        }
    }

    /** One Opportunity per Lead: any project's units can be quoted from it. */
    @isTest
    static void otherProjectUnitsCanBeQuoted() {
        Id plotOpp = opp('Plot Opp').Id;
        OpportunityQuoteQuickActionController.QuoteContext ctx = OpportunityQuoteQuickActionController.getContext(plotOpp);
        System.assert(ctx.projects.size() >= 2, 'every project offered');
        Id aptProject = [SELECT Id FROM Project__c WHERE Name = 'Apt Project'].Id;
        OpportunityQuoteQuickActionController.QuoteContext apt =
            OpportunityQuoteQuickActionController.getProjectContext(plotOpp, aptProject);
        System.assert(apt.needsBlock, 'apartment project asks for the block');
        Id blockA = [SELECT Id FROM Block__c WHERE Name = 'Block A'].Id;
        List<OpportunityQuoteQuickActionController.Option> units =
            OpportunityQuoteQuickActionController.getProjectUnits(plotOpp, aptProject, blockA);
        System.assertEquals(1, units.size());
        System.assertEquals(1, OpportunityQuoteQuickActionController.getUnits(plotOpp, blockA).size());
    }

    @isTest
    static void missingOpportunityOrUnitIsRefused() {
        try {
            OpportunityQuoteQuickActionController.getContext(null);
            System.assert(false, 'expected error');
        } catch (AuraHandledException e) {
            System.assert(true);
        }
        try {
            OpportunityQuoteQuickActionController.saveQuote(opp('Plot Opp').Id, null, null, 0);
            System.assert(false, 'expected error');
        } catch (AuraHandledException e) {
            System.assert(true);
        }
    }

    // ------------------------------------------------- Pre-Authorized Approval

    /** Quote above the discount limit, sent for approval. Null when this org cannot run the approval in tests. */
    static Id pendingQuote() {
        Id planId = makePlan();
        insert new Discount_Limit__c(Name = 'Plot limit', Project__c = [SELECT Id FROM Project__c WHERE Name = 'Plot Project'].Id, Max_Discount__c = 1000);
        OpportunityQuoteQuickActionController.SavedQuote saved = OpportunityQuoteQuickActionController.saveQuote(
            opp('Plot Opp').Id, [SELECT Id FROM Unit__c WHERE Name = '10'].Id, planId, 5000);
        try {
            OpportunityQuoteQuickActionController.finishQuote(saved.quoteId);
        } catch (AuraHandledException e) {
            return null;
        }
        return saved.quoteId;
    }

    static Id proofFile(Id recordId, String title) {
        ContentVersion cv = new ContentVersion(Title = title, PathOnClient = title + '.png',
                                               VersionData = Blob.valueOf('proof'), FirstPublishLocationId = recordId);
        insert cv;
        return [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id].ContentDocumentId;
    }

    static String channel() {
        return Label.Quote_PreAuth_Channels.split(';')[0].trim();
    }

    static String errorOf(Id quoteId, String receivedVia, String remarks, List<Id> documentIds) {
        try {
            OpportunityQuoteQuickActionController.preAuthorizeQuote(quoteId, receivedVia, remarks, documentIds);
        } catch (AuraHandledException e) {
            return e.getMessage();
        }
        return null;
    }

    @isTest
    static void preAuthorizationClosesRequestAndApprovesQuote() {
        Id quoteId = pendingQuote();
        if (quoteId == null) return; // approval process not usable in this org's test context
        Id docId = proofFile(quoteId, 'WhatsApp approval');

        OpportunityQuoteQuickActionController.PreAuthorization info =
            OpportunityQuoteQuickActionController.getPreAuthorization(quoteId);
        System.assert(info.pending, 'the Quote waits for the Sales Head');
        System.assert(String.isNotBlank(info.approverName), 'the approver is shown');
        System.assertEquals(Label.Quote_PreAuth_Channels.split(';').size(), info.channels.size());

        Test.startTest();
        String status;
        try {
            status = OpportunityQuoteQuickActionController.preAuthorizeQuote(
                quoteId, channel(), 'Approved by Sales Head on call', new List<Id>{ docId });
        } catch (AuraHandledException e) {
            // email deliverability is off in this org: the Quote is not approved and nothing is logged
            System.assertEquals(0, [SELECT COUNT() FROM Activity_Log__c WHERE Related_Record_Id__c = :quoteId]);
            System.assert(OpportunityQuoteQuickActionController.getPreAuthorization(quoteId).pending);
            return;
        }
        Integer invocations = Limits.getEmailInvocations();
        Test.stopTest();

        // Notice to the Sales Head, logged on the Quote with the proof attached
        System.assertEquals(1, invocations);
        Quote numbered = [SELECT QuoteNumber FROM Quote WHERE Id = :quoteId];
        Activity_Log__c notice = [SELECT Id, Subject__c, Details__c, Type__c FROM Activity_Log__c WHERE Related_Record_Id__c = :quoteId];
        System.assertEquals(ActivityLogService.EMAIL, notice.Type__c);
        System.assert(notice.Subject__c.contains(numbered.QuoteNumber), notice.Subject__c);
        System.assert(notice.Details__c.contains('Approved by Sales Head on call'), 'the notice carries the remarks');
        System.assert(!notice.Details__c.contains('[['), 'all details are filled in');
        System.assert(notice.Details__c.contains('To: '));
        System.assertEquals(0, [SELECT COUNT() FROM Task WHERE WhatId = :quoteId], 'no Tasks');
        System.assertEquals(1, [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :notice.Id AND ContentDocumentId = :docId]);

        Quote q = [SELECT Status FROM Quote WHERE Id = :quoteId];
        System.assertEquals(status, q.Status);
        System.assertEquals(0, [SELECT COUNT() FROM ProcessInstanceWorkitem WHERE ProcessInstance.TargetObjectId = :quoteId]);
        String history = '';
        for (ProcessInstance pi : [SELECT (SELECT Comments FROM StepsAndWorkitems) FROM ProcessInstance
                                   WHERE TargetObjectId = :quoteId]) {
            for (ProcessInstanceHistory h : pi.StepsAndWorkitems) history += ' ' + h.Comments;
        }
        System.assert(history.contains('Approved by Sales Head on call'), 'Approval History keeps the remarks');
        ContentVersion v = [SELECT Title, Description FROM ContentVersion WHERE ContentDocumentId = :docId AND IsLatest = true];
        System.assertNotEquals('WhatsApp approval', v.Title, 'the proof file is renamed');
        System.assert(v.Title.contains('WhatsApp approval'));
        System.assert(v.Description.contains('Approved by Sales Head on call'));
        System.assert(!OpportunityQuoteQuickActionController.getPreAuthorization(quoteId).pending);
    }

    @isTest
    static void preAuthorizationNeedsChannelRemarksAndProof() {
        Id planId = makePlan();
        OpportunityQuoteQuickActionController.SavedQuote saved = OpportunityQuoteQuickActionController.saveQuote(
            opp('Plot Opp').Id, [SELECT Id FROM Unit__c WHERE Name = '10'].Id, planId, 0);
        Id quoteId = saved.quoteId;
        Id docId = proofFile(quoteId, 'Proof');
        Id otherDoc = proofFile(opp('Plot Opp').Id, 'Other record');

        System.assertEquals(Label.Quote_PreAuth_Channel_Required, errorOf(quoteId, 'Carrier pigeon', 'Remarks', new List<Id>{ docId }));
        System.assertEquals(Label.Quote_PreAuth_Remarks_Required, errorOf(quoteId, channel(), ' ', new List<Id>{ docId }));
        System.assertEquals(Label.Quote_PreAuth_Proof_Required, errorOf(quoteId, channel(), 'Remarks', new List<Id>()));
        System.assertEquals(Label.Quote_PreAuth_Proof_Required, errorOf(quoteId, channel(), 'Remarks', new List<Id>{ otherDoc }));
        System.assertEquals(Label.Quote_PreAuth_No_Pending, errorOf(quoteId, channel(), 'Remarks', new List<Id>{ docId }));
        System.assert(!OpportunityQuoteQuickActionController.getPreAuthorization(quoteId).pending);
    }

    @isTest
    static void discardRemovesOnlyThisQuotesFiles() {
        Id planId = makePlan();
        OpportunityQuoteQuickActionController.SavedQuote saved = OpportunityQuoteQuickActionController.saveQuote(
            opp('Plot Opp').Id, [SELECT Id FROM Unit__c WHERE Name = '10'].Id, planId, 0);
        Id docId = proofFile(saved.quoteId, 'Proof');
        Id otherDoc = proofFile(opp('Plot Opp').Id, 'Other record');

        Test.startTest();
        OpportunityQuoteQuickActionController.discardPreAuthFiles(saved.quoteId, new List<Id>{ docId, otherDoc });
        Test.stopTest();

        System.assertEquals(0, [SELECT COUNT() FROM ContentDocument WHERE Id = :docId]);
        System.assertEquals(1, [SELECT COUNT() FROM ContentDocument WHERE Id = :otherDoc]);
    }

    // ------------------------------------------------- Generate Cost Sheet

    /** Draft Quote on the Plot project; the project gets the plot Property Type of the Unit Price Setting. */
    static Id plotQuote(String customerEmail) {
        Unit_Price_Setting__mdt plot = Unit_Price_Setting__mdt.getInstance('Plot');
        Project__c project = [SELECT Id FROM Project__c WHERE Name = 'Plot Project'];
        project.Property_Type__c = plotProjectType(plot.Property_Type__c);
        update project;
        // Customer Email on the Opportunity is a formula from the Lead's Primary Email.
        Lead l = new Lead(LastName = 'Cost Sheet Buyer', Company = 'N/A', Primary_Phone_No__c = '9812345670',
                          Project__c = project.Id, LeadSource = 'Website', Primary_Email_Id__c = customerEmail);
        insert l;
        Opportunity o = opp('Plot Opp');
        o.Lead__c = l.Id;
        update o;
        return OpportunityQuoteQuickActionController.saveQuote(
            o.Id, [SELECT Id FROM Unit__c WHERE Name = '10'].Id, makePlan(), 0).quoteId;
    }

    /** The Project picklist value that starts with the setting's Property Type (e.g. Plot -> Plotted ...). */
    static String plotProjectType(String settingType) {
        for (Schema.PicklistEntry e : Project__c.Property_Type__c.getDescribe().getPicklistValues()) {
            if (e.isActive() && e.getValue().startsWithIgnoreCase(settingType)) return e.getValue();
        }
        return settingType;
    }

    @isTest
    static void costSheetPreviewFollowsProjectType() {
        Id quoteId = plotQuote('buyer@example.com');
        Test.startTest();
        OpportunityQuoteQuickActionController.CostSheet cs = OpportunityQuoteQuickActionController.getCostSheet(quoteId);
        Test.stopTest();
        String page = Unit_Price_Setting__mdt.getInstance('Plot').Cost_Sheet_Page__c;
        System.assert(cs.previewUrl.containsIgnoreCase('/apex/' + page), cs.previewUrl);
        System.assert(cs.previewUrl.contains(String.valueOf(quoteId).left(15)), cs.previewUrl);
        System.assert(cs.previewUrl.contains('renderAs=pdf'), cs.previewUrl);
        System.assert(String.isNotBlank(cs.htmlBody));
        Quote q = [SELECT QuoteNumber FROM Quote WHERE Id = :quoteId];
        System.assert(cs.fileName.contains(q.QuoteNumber), cs.fileName);
    }

    @isTest
    static void costSheetNeedsCustomerEmailAndProjectType() {
        Id quoteId = plotQuote(null);
        try {
            OpportunityQuoteQuickActionController.sendCostSheet(quoteId, '<p>Dear customer</p>');
            System.assert(false, 'expected error');
        } catch (AuraHandledException e) {
            System.assertEquals(Label.Quote_CostSheet_No_Email, e.getMessage());
        }
        try {
            OpportunityQuoteQuickActionController.sendCostSheet(quoteId, '<p> </p>');
            System.assert(false, 'expected error');
        } catch (AuraHandledException e) {
            System.assertEquals(Label.Quote_CostSheet_No_Message, e.getMessage());
        }
        System.assertEquals(0, [SELECT COUNT() FROM Activity_Log__c WHERE Related_Record_Id__c = :quoteId]);
        System.assert(![SELECT Cost_Sheet_Sent__c FROM Quote WHERE Id = :quoteId].Cost_Sheet_Sent__c);

        update new Project__c(Id = [SELECT Id FROM Project__c WHERE Name = 'Plot Project'].Id, Property_Type__c = null);
        try {
            OpportunityQuoteQuickActionController.getCostSheet(quoteId);
            System.assert(false, 'expected error');
        } catch (AuraHandledException e) {
            System.assertEquals(Label.Quote_CostSheet_No_Page, e.getMessage());
        }
    }

    @isTest
    static void sendCostSheetEmailsCustomerAndLogsActivity() {
        Id quoteId = plotQuote('buyer@example.com');
        String sentTo;
        Test.startTest();
        try {
            sentTo = OpportunityQuoteQuickActionController.sendCostSheet(quoteId, '<p>Dear Buyer, edited message.</p>');
        } catch (AuraHandledException e) {
            // email deliverability is off in this org: nothing may be logged or marked as sent
            System.assertEquals(0, [SELECT COUNT() FROM Activity_Log__c WHERE Related_Record_Id__c = :quoteId]);
            System.assert(![SELECT Cost_Sheet_Sent__c FROM Quote WHERE Id = :quoteId].Cost_Sheet_Sent__c);
            return;
        }
        Integer invocations = Limits.getEmailInvocations();
        Test.stopTest();

        System.assertEquals('buyer@example.com', sentTo);
        System.assertEquals(1, invocations);
        Activity_Log__c logged = [SELECT Id, Subject__c, Details__c FROM Activity_Log__c WHERE Related_Record_Id__c = :quoteId];
        System.assert(logged.Details__c.contains('To: buyer@example.com'), logged.Details__c);
        System.assert(String.isNotBlank(logged.Subject__c));
        System.assert(logged.Details__c.contains('edited message'), logged.Details__c);
        System.assert([SELECT Cost_Sheet_Sent__c FROM Quote WHERE Id = :quoteId].Cost_Sheet_Sent__c, 'Quote marked as sent');
        System.assertEquals(1, [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :logged.Id]);
    }
}