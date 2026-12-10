/**
 * Create Quote action on the Opportunity (LWC createQuoteFromOpportunity).
 *
 * The Opportunity does not need a Unit beforehand: the user picks it in the action.
 *  - Apartment projects: Block / Building first, then the Unit of that block.
 *  - Plot / Villa projects: the Unit directly.
 * Units offered = Available units of the Opportunity's project (plus the Opportunity's current Unit).
 * Step 1: unit + pricing + discount. Step 2: payment plan -> schedule (QuotePaymentScheduleService).
 * Step 3: the Quote is saved as Draft with its Payment_Schedule__c rows and the cost sheet page is previewed;
 * Finish -> Approved (discount within Discount_Limit__c) or In Review + approval process; Back -> Draft deleted.
 * Pre-Authorized Approval (Aura PreAuthorizedApproval): an In Review Quote already approved by the Sales Head
 * outside Salesforce is recalled with proof and set to Approved.
 * Generate Cost Sheet (Aura GenerateCostSheet): preview of the project's cost sheet page and Send Email to the
 * Opportunity's Customer Email with the PDF, logged in the Quote's Activity.
 */
public with sharing class OpportunityQuoteQuickActionController {

  public class Option {
    @AuraEnabled public String label { get; set; }
    @AuraEnabled public String value { get; set; }
    Option(String label, String value) { this.label = label; this.value = value; }
  }

  public class QuoteContext {
    @AuraEnabled public String opportunityName { get; set; }
    @AuraEnabled public Id projectId { get; set; }
    @AuraEnabled public String projectName { get; set; }
    @AuraEnabled public String propertyType { get; set; }
    @AuraEnabled public Boolean needsBlock { get; set; }
    @AuraEnabled public List<Option> blocks { get; set; }
    @AuraEnabled public List<Option> units { get; set; }
    @AuraEnabled public Id selectedBlockId { get; set; }
    @AuraEnabled public Id selectedUnitId { get; set; }
    @AuraEnabled public List<Option> projects { get; set; }   // any project: one Opportunity per Lead, quotes for any project
  }

  public class QuotePreview {
    @AuraEnabled public Unit__c unit { get; set; }
    @AuraEnabled public String unitType { get; set; }
    @AuraEnabled public String projectName { get; set; }
    @AuraEnabled public String blockName { get; set; }
    @AuraEnabled public Decimal finalPrice { get; set; }
    @AuraEnabled public Boolean priceAvailable { get; set; }
  }

  /**
   * Step 1. One Opportunity per Lead: the user picks ANY project (the Opportunity's project is only
   * the default), then block (apartments) and unit.
   */
  @AuraEnabled
  public static QuoteContext getContext(Id opportunityId) {
    Opportunity opp = getOpportunity(opportunityId);
    QuoteContext ctx = getProjectContext(opportunityId, opp.Project__c);
    ctx.projects = new List<Option>();
    for (Project__c p : [SELECT Id, Name FROM Project__c ORDER BY Name LIMIT 500]) ctx.projects.add(new Option(p.Name, p.Id));
    return ctx;
  }

  /** Blocks / units of the chosen project. */
  @AuraEnabled
  public static QuoteContext getProjectContext(Id opportunityId, Id projectId) {
    Opportunity opp = getOpportunity(opportunityId);
    QuoteContext ctx = new QuoteContext();
    ctx.opportunityName = opp.Name;
    if (projectId == null) return ctx;
    ctx.projectId = projectId;
    ctx.projectName = [SELECT Name FROM Project__c WHERE Id = :projectId].Name;
    ctx.propertyType = projectType(projectId);
    ctx.needsBlock = isApartment(ctx.propertyType);
    Boolean sameProject = projectId == opp.Project__c;
    ctx.selectedUnitId = sameProject ? opp.Unit__c : null;
    if (ctx.needsBlock) {
      ctx.blocks = new List<Option>();
      for (Block__c b : [SELECT Id, Name FROM Block__c WHERE Project__c = :projectId ORDER BY Name]) {
        ctx.blocks.add(new Option(b.Name, b.Id));
      }
      ctx.selectedBlockId = sameProject ? opp.Block__c : null;
      if (ctx.selectedBlockId == null && ctx.blocks.size() == 1) ctx.selectedBlockId = ctx.blocks[0].value;
      if (ctx.selectedBlockId != null) ctx.units = unitOptions(projectId, ctx.selectedBlockId, opp.Unit__c);
    } else {
      ctx.units = unitOptions(projectId, null, opp.Unit__c);
    }
    return ctx;
  }

  @AuraEnabled
  public static List<Option> getUnits(Id opportunityId, Id blockId) {
    Opportunity opp = getOpportunity(opportunityId);
    Id projectId = blockId == null ? opp.Project__c : [SELECT Project__c FROM Block__c WHERE Id = :blockId].Project__c;
    return unitOptions(projectId, blockId, opp.Unit__c);
  }

  /** Units of any project (block for apartments). */
  @AuraEnabled
  public static List<Option> getProjectUnits(Id opportunityId, Id projectId, Id blockId) {
    Opportunity opp = getOpportunity(opportunityId);
    return unitOptions(projectId, blockId, opp.Unit__c);
  }

  @AuraEnabled
  public static QuotePreview getQuotePreview(Id unitId) {
    Unit__c unitRec = getUnit(unitId);
    String unitType = resolveUnitType(unitRec);
    Decimal finalPrice = resolveFinalPrice(unitRec, unitType);
    QuotePreview preview = new QuotePreview();
    preview.unit = unitRec;
    preview.unitType = unitType;
    preview.projectName = unitRec.Project_Lookup__r?.Name;
    preview.blockName = unitRec.Floor__r?.Block__r?.Name;
    preview.finalPrice = finalPrice;
    preview.priceAvailable = finalPrice != null && finalPrice > 0;
    return preview;
  }

  // ------------------------------------------------ step 2: payment plan + schedule

  public class SchedulePreview {
    @AuraEnabled public List<QuotePaymentScheduleService.Row> rows { get; set; }
    @AuraEnabled public Decimal finalPrice { get; set; }
    @AuraEnabled public Decimal discountLimit { get; set; }
    @AuraEnabled public Boolean needsApproval { get; set; }
  }

  /** Active plans of the project; the unit's own plan (Unit.Payment_Plan__c) comes first so it is pre-selected. */
  @AuraEnabled
  public static List<Option> getPlans(Id opportunityId, Id unitId) {
    Opportunity opp = getOpportunity(opportunityId);
    Id projectId = opp.Project__c;
    Id unitPlanId;
    if (unitId != null) {
      // plans of the UNIT's project (a quote can be for any project)
      List<Unit__c> us = [SELECT Payment_Plan__c, Project_Lookup__c FROM Unit__c WHERE Id = :unitId WITH SYSTEM_MODE];
      if (!us.isEmpty()) { unitPlanId = us[0].Payment_Plan__c; projectId = us[0].Project_Lookup__c; }
    }
    List<Payment_Plan__c> rows = [SELECT Id, Name FROM Payment_Plan__c
                                  WHERE Project__c = :projectId AND Active__c = true WITH SYSTEM_MODE ORDER BY Name];
    List<Option> plans = new List<Option>();
    for (Payment_Plan__c p : rows) {
      if (p.Id == unitPlanId) plans.add(0, new Option(p.Name, p.Id));
      else plans.add(new Option(p.Name, p.Id));
    }
    return plans;
  }

  @AuraEnabled
  public static SchedulePreview previewSchedule(Id opportunityId, Id unitId, Id planId, Decimal discount) {
    Opportunity opp = getOpportunity(opportunityId);
    if (planId == null) throw fail(Label.Quote_No_Plan);
    Quote q = new Quote(Unit__c = unitId, Discount_Amount__c = nvl(discount));
    SchedulePreview sp = new SchedulePreview();
    sp.rows = QuotePaymentScheduleService.calculate(q, planId);
    sp.finalPrice = (Decimal) q.get('Final_Price_after_disc__c');
    sp.discountLimit = discountLimit(unitProject(unitId, opp.Project__c));
    sp.needsApproval = nvl(discount) > sp.discountLimit;
    return sp;
  }

  // ------------------------------------------------ step 3: save, preview, finish

  public class SavedQuote {
    @AuraEnabled public Id quoteId { get; set; }
    @AuraEnabled public String previewUrl { get; set; }
  }

  /** Saves the Quote (Draft) with its payment schedule so the cost sheet can be previewed. */
  @AuraEnabled
  public static SavedQuote saveQuote(Id opportunityId, Id unitId, Id planId, Decimal discount) {
    Opportunity opp = getOpportunity(opportunityId);
    if (unitId == null) throw fail(Label.Quote_Choose_Unit_First);
    if (planId == null) throw fail(Label.Quote_No_Plan);
    if (nvl(discount) < 0) throw fail(Label.Quote_Discount_Negative);
    Unit__c unitRec = getUnit(unitId);
    // one Opportunity per Lead: a quote can be for any project's unit
    if (unitRec.Booking_Status__c != Label.Inventory_Available_Status && unitRec.Id != opp.Unit__c) {
      throw fail(Label.Quote_Unit_Not_Available);
    }
    String unitType = resolveUnitType(unitRec);
    Decimal finalPrice = resolveFinalPrice(unitRec, unitType);
    if (finalPrice == null || finalPrice <= 0) {
      throw fail(Label.Quote_Unit_No_Price);
    }

    Integer version = [SELECT COUNT() FROM Quote WHERE OpportunityId = :opp.Id] + 1;
    String baseName = String.isNotBlank(opp.Lead__r?.LastName) ? opp.Lead__r.LastName : opp.Name;
    Quote quoteRec = new Quote(
      Name = (baseName + ' ' + unitRec.Name + ' V' + version).left(80),
      OpportunityId = opp.Id,
      ContactId = opp.ContactId,
      OwnerId = opp.OwnerId,
      Email = opp.Lead__r?.Email,
      Phone = opp.Phone__c,
      Project__c = unitRec.Project_Lookup__c,
      Block__c = unitRec.Floor__r.Block__c,
      Floor__c = unitRec.Floor__c,
      Unit__c = unitRec.Id,
      Discount_Amount__c = nvl(discount),
      ExpirationDate = Date.today().addDays(10),
      Status = STATUS_DRAFT
    );
    List<QuotePaymentScheduleService.Row> rows =
      QuotePaymentScheduleService.calculate(new Quote(Unit__c = unitRec.Id, Discount_Amount__c = nvl(discount)), planId);
    Savepoint sp = Database.setSavepoint();
    try {
      insert quoteRec;
      QuotePaymentScheduleService.save(quoteRec.Id, rows);
    } catch (DmlException e) {
      Database.rollback(sp);
      throw fail(e.getDmlMessage(0));
    }
    SavedQuote saved = new SavedQuote();
    saved.quoteId = quoteRec.Id;
    Unit_Price_Setting__mdt setting = settingFor(unitType);
    if (setting != null && String.isNotBlank(setting.Cost_Sheet_Page__c)) {
      saved.previewUrl = '/apex/' + setting.Cost_Sheet_Page__c + '?id=' + quoteRec.Id;
    }
    return saved;
  }

  /**
   * Finish: discount within the project's Discount Limit -> Approved; above it -> In Review and sent to the
   * discount approval process. The Opportunity gets the Unit, Block and Floor. Returns the new Status.
   */
  @AuraEnabled
  public static String finishQuote(Id quoteId) {
    Quote q = [SELECT Id, OpportunityId, Project__c, Unit__c, Block__c, Floor__c, Discount_Amount__c
               FROM Quote WHERE Id = :quoteId];
    Boolean needsApproval = nvl(q.Discount_Amount__c) > discountLimit(q.Project__c);
    Savepoint sp = Database.setSavepoint();
    try {
      update new Quote(Id = q.Id, Status = needsApproval ? STATUS_IN_REVIEW : STATUS_APPROVED);
      update new Opportunity(Id = q.OpportunityId, Unit__c = q.Unit__c, Block__c = q.Block__c, Floor__c = q.Floor__c);
      if (needsApproval) {
        Approval.ProcessSubmitRequest req = new Approval.ProcessSubmitRequest();
        req.setObjectId(q.Id);
        req.setProcessDefinitionNameOrId(Label.Quote_Approval_Process_Name);
        req.setComments(Label.Quote_Approval_Comment);
        Approval.process(req);
      }
    } catch (Exception e) {
      Database.rollback(sp);
      throw fail(e.getMessage());
    }
    return needsApproval ? STATUS_IN_REVIEW : STATUS_APPROVED;
  }

  /** Back from the preview: removes the Draft Quote and its schedule. */
  @AuraEnabled
  public static void discardQuote(Id quoteId) {
    List<Quote> qs = [SELECT Id, Status FROM Quote WHERE Id = :quoteId];
    if (qs.isEmpty() || qs[0].Status != STATUS_DRAFT) return;
    Database.delete([SELECT Id FROM Payment_Schedule__c WHERE Quote__c = :quoteId WITH SYSTEM_MODE], AccessLevel.SYSTEM_MODE);
    delete qs;
  }

  // ------------------------------------------------- Pre-Authorized Approval (Aura PreAuthorizedApproval)
  // The Sales Head has already approved the discount by phone / WhatsApp / email. The submitter records it:
  // the pending approval request is recalled with an audit comment (no new request), the Quote becomes
  // Approved and the uploaded proof stays in the Quote's Files. Who may recall is enforced by Salesforce.

  public class PreAuthorization {
    @AuraEnabled public String quoteNumber { get; set; }
    @AuraEnabled public String quoteName { get; set; }
    @AuraEnabled public String unitName { get; set; }
    @AuraEnabled public Decimal discountAmount { get; set; }
    @AuraEnabled public Decimal finalPrice { get; set; }
    @AuraEnabled public String status { get; set; }
    @AuraEnabled public Boolean pending { get; set; }
    @AuraEnabled public String approverName { get; set; }
    @AuraEnabled public String submittedByName { get; set; }
    @AuraEnabled public Datetime submittedDate { get; set; }
    @AuraEnabled public List<Option> channels { get; set; }
  }

  @AuraEnabled
  public static PreAuthorization getPreAuthorization(Id quoteId) {
    Quote q = preAuthQuote(quoteId);
    PreAuthorization info = new PreAuthorization();
    info.quoteNumber = q.QuoteNumber;
    info.quoteName = q.Name;
    info.unitName = q.Unit__r?.Name;
    info.discountAmount = q.Discount_Amount__c;
    info.finalPrice = q.Final_Price_after_disc__c;
    info.status = q.Status;
    info.channels = new List<Option>();
    for (String c : channelValues()) info.channels.add(new Option(c, c));
    List<ProcessInstanceWorkitem> items = pendingWorkitems(quoteId);
    info.pending = !items.isEmpty();
    if (info.pending) {
      ProcessInstanceWorkitem w = items[0];
      Map<Id, String> names = namesOf(new Set<Id>{ w.ActorId, w.ProcessInstance.SubmittedById });
      info.approverName = names.get(w.ActorId);
      info.submittedByName = names.get(w.ProcessInstance.SubmittedById);
      info.submittedDate = w.ProcessInstance.CreatedDate;
    }
    return info;
  }

  @AuraEnabled
  public static String preAuthorizeQuote(Id quoteId, String receivedVia, String remarks, List<Id> documentIds) {
    if (String.isBlank(receivedVia) || !channelValues().contains(receivedVia.trim())) throw fail(Label.Quote_PreAuth_Channel_Required);
    if (String.isBlank(remarks)) throw fail(Label.Quote_PreAuth_Remarks_Required);
    Set<Id> requested = documentIds == null ? new Set<Id>() : new Set<Id>(documentIds);
    requested.remove(null);
    Set<Id> linked = linkedDocuments(quoteId, requested);
    if (requested.isEmpty() || linked.size() != requested.size()) throw fail(Label.Quote_PreAuth_Proof_Required);
    Quote q = preAuthQuote(quoteId);
    List<ProcessInstanceWorkitem> items = pendingWorkitems(quoteId);
    if (items.isEmpty()) throw fail(Label.Quote_PreAuth_No_Pending);

    List<ContentVersion> versions = [SELECT Id, Title FROM ContentVersion
                                     WHERE ContentDocumentId IN :linked AND IsLatest = true ORDER BY CreatedDate];
    List<String> fileNames = new List<String>();
    for (ContentVersion v : versions) fileNames.add(v.Title);
    String approver = namesOf(new Set<Id>{ items[0].ActorId }).get(items[0].ActorId);
    String comment = String.format(Label.Quote_PreAuth_History_Comment, new List<Object>{
      approver, receivedVia.trim(), System.now().format(), remarks.trim(), String.join(fileNames, ', ')
    }).left(MAX_APPROVAL_COMMENT);

    // Notice to the Sales Head, rendered before any DML (template rendering is not allowed after it).
    List<Id> versionIds = new List<Id>();
    for (ContentVersion v : versions) versionIds.add(v.Id);
    Messaging.SingleEmailMessage notice = preAuthNotice(q, preAuthRecipient(items[0]), receivedVia.trim(),
                                                        remarks.trim(), fileNames, versionIds);

    Savepoint sp = Database.setSavepoint();
    try {
      for (ProcessInstanceWorkitem w : items) {
        Approval.ProcessWorkitemRequest req = new Approval.ProcessWorkitemRequest();
        req.setWorkitemId(w.Id);
        req.setAction(APPROVAL_RECALL);
        req.setComments(comment);
        Approval.process(req);
      }
      update new Quote(Id = q.Id, Status = STATUS_APPROVED);
      for (ContentVersion v : versions) {
        v.Title = String.format(Label.Quote_PreAuth_File_Title, new List<Object>{ q.QuoteNumber, v.Title })
          .left(ContentVersion.Title.getDescribe().getLength());
        v.Description = comment.left(ContentVersion.Description.getDescribe().getLength());
      }
      update versions;

      if (notice != null) {
        // Activity on the Quote (Activity Log, no Task): the notice with the proof files, like the cost sheet email.
        Activity_Log__c logged = emailLog(q.Id, notice.getSubject(), String.join(notice.getToAddresses(), ';'),
          String.join(notice.getCcAddresses(), ';'),
          notice.getOrgWideEmailAddressId() != null ? OrgEmailSender.address() : UserInfo.getUserEmail(),
          notice.getPlainTextBody(), notice.getHtmlBody());
        insert logged;
        List<ContentDocumentLink> links = new List<ContentDocumentLink>();
        for (Id docId : linked) {
          links.add(new ContentDocumentLink(ContentDocumentId = docId, LinkedEntityId = logged.Id, ShareType = SHARE_VIEWER));
        }
        insert links;
        // Sent only when this transaction commits: the Quote is approved only together with the notice.
        Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ notice });
      }
    } catch (Exception e) {
      Database.rollback(sp);
      throw fail(e.getMessage());
    }
    return STATUS_APPROVED;
  }

  /** Email row on the Quote's Activity tab (files of the email are linked to it). */
  private static Activity_Log__c emailLog(Id quoteId, String subject, String toAddress, String ccAddress, String fromAddress,
                                          String textBody, String htmlBody) {
    List<String> lines = new List<String>{ 'From: ' + UserInfo.getName() + ' <' + fromAddress + '>', 'To: ' + toAddress };
    if (String.isNotBlank(ccAddress)) lines.add('Cc: ' + ccAddress);
    String text = String.isNotBlank(textBody) ? textBody
      : (htmlBody == null ? '' : htmlBody.replaceAll('<br\\s*/?>', '\n').replaceAll('</(p|div|tr|li)>', '\n').stripHtmlTags());
    lines.add('\n' + text);
    return ActivityLogService.mail(ActivityLogService.row(quoteId, ActivityLogService.EMAIL, subject, String.join(lines, '\n'), null),
      UserInfo.getName() + ' <' + fromAddress + '>', toAddress, ccAddress, htmlBody, textBody);
  }

  /**
   * The Sales Head to inform: the running user's Manager; when no Manager is set, the approver the request was
   * waiting for (when that is a user). Null when there is nobody to inform.
   */
  private static User preAuthRecipient(ProcessInstanceWorkitem item) {
    Id managerId = [SELECT ManagerId FROM User WHERE Id = :UserInfo.getUserId()].ManagerId;
    List<Id> candidates = new List<Id>{ managerId, item.ActorId };
    for (Id candidate : candidates) {
      if (candidate == null || candidate.getSObjectType() != User.SObjectType) continue;
      for (User u : [SELECT Id, FirstName, Name, Email FROM User WHERE Id = :candidate AND IsActive = true]) {
        if (String.isNotBlank(u.Email)) return u;
      }
    }
    return null;
  }

  /** The notice email from the template in Label.Quote_PreAuth_Notice_Template, with the window's details filled in. */
  private static Messaging.SingleEmailMessage preAuthNotice(Quote q, User salesHead, String receivedVia, String remarks,
                                                            List<String> fileNames, List<Id> versionIds) {
    if (salesHead == null) return null;
    List<EmailTemplate> templates = [SELECT Id FROM EmailTemplate WHERE DeveloperName = :Label.Quote_PreAuth_Notice_Template LIMIT 1];
    if (templates.isEmpty()) throw fail(Label.Quote_PreAuth_Error);
    Messaging.SingleEmailMessage rendered = Messaging.renderStoredEmailTemplate(templates[0].Id, null, q.Id);

    Map<String, String> values = new Map<String, String>{
      TOKEN_SALES_HEAD => String.isNotBlank(salesHead.FirstName) ? salesHead.FirstName : salesHead.Name,
      TOKEN_RECEIVED_VIA => receivedVia,
      TOKEN_REMARKS => remarks,
      TOKEN_PROOF_FILES => String.join(fileNames, ', '),
      TOKEN_RECORDED_ON => System.now().format(),
      TOKEN_QUOTE_LINK => Url.getOrgDomainUrl().toExternalForm() + '/' + q.Id
    };
    Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
    mail.setToAddresses(new List<String>{ salesHead.Email });
    mail.setCcAddresses(new List<String>{ UserInfo.getUserEmail() });
    mail.setSubject(rendered.getSubject());
    mail.setHtmlBody(fillTokens(rendered.getHtmlBody(), values, true));
    mail.setPlainTextBody(fillTokens(rendered.getPlainTextBody(), values, false));
    mail.setEntityAttachments(versionIds);
    mail.setSaveAsActivity(false);
    OrgEmailSender.apply(mail);
    return mail;
  }

  /** Replaces the [[...]] values of a rendered template; HTML values are escaped, line breaks kept. */
  private static String fillTokens(String body, Map<String, String> values, Boolean html) {
    if (body == null) return null;
    for (String token : values.keySet()) {
      String value = values.get(token) == null ? '' : values.get(token);
      if (html && token != TOKEN_QUOTE_LINK) value = value.escapeHtml4().replace('\n', '<br/>');
      body = body.replace(token, value);
    }
    return body;
  }

  /** Cancel / remove in the window: deletes only the given files of this Quote, with the user's own file rights. */
  @AuraEnabled
  public static void discardPreAuthFiles(Id quoteId, List<Id> documentIds) {
    Set<Id> requested = documentIds == null ? new Set<Id>() : new Set<Id>(documentIds);
    Set<Id> linked = linkedDocuments(quoteId, requested);
    if (linked.isEmpty()) return;
    try {
      Database.delete([SELECT Id FROM ContentDocument WHERE Id IN :linked], AccessLevel.USER_MODE);
    } catch (Exception e) {
      throw fail(e.getMessage());
    }
  }

  private static Quote preAuthQuote(Id quoteId) {
    List<Quote> qs = quoteId == null ? new List<Quote>() : [
      SELECT Id, QuoteNumber, Name, toLabel(Status), Unit__r.Name, Discount_Amount__c, Final_Price_after_disc__c,
             Opportunity.Name, Project__r.Name
      FROM Quote WHERE Id = :quoteId LIMIT 1
    ];
    if (qs.isEmpty()) throw fail(Label.Quote_PreAuth_No_Pending);
    return qs[0];
  }

  private static List<ProcessInstanceWorkitem> pendingWorkitems(Id quoteId) {
    return [SELECT Id, ActorId, ProcessInstance.SubmittedById, ProcessInstance.CreatedDate
            FROM ProcessInstanceWorkitem
            WHERE ProcessInstance.TargetObjectId = :quoteId AND ProcessInstance.Status = :APPROVAL_PENDING
            ORDER BY CreatedDate DESC];
  }

  private static Set<Id> linkedDocuments(Id quoteId, Set<Id> documentIds) {
    Set<Id> linked = new Set<Id>();
    if (quoteId == null || documentIds == null || documentIds.isEmpty()) return linked;
    for (ContentDocumentLink l : [SELECT ContentDocumentId FROM ContentDocumentLink
                                  WHERE LinkedEntityId = :quoteId AND ContentDocumentId IN :documentIds]) {
      linked.add(l.ContentDocumentId);
    }
    return linked;
  }

  /** "Approval received via" choices, from the Custom Label (semicolon separated). */
  private static List<String> channelValues() {
    List<String> values = new List<String>();
    for (String v : Label.Quote_PreAuth_Channels.split(';')) {
      if (String.isNotBlank(v)) values.add(v.trim());
    }
    return values;
  }

  /** Names of users / queues, read directly (the polymorphic Actor relationship can return no name). */
  private static Map<Id, String> namesOf(Set<Id> ids) {
    Map<Id, String> names = new Map<Id, String>();
    for (User u : [SELECT Id, Name FROM User WHERE Id IN :ids]) names.put(u.Id, u.Name);
    for (Group g : [SELECT Id, Name FROM Group WHERE Id IN :ids]) names.put(g.Id, g.Name);
    return names;
  }

  // Platform values of the approval API (not business data).
  private static final String APPROVAL_PENDING = 'Pending';
  private static final String APPROVAL_RECALL = 'Removed';
  private static final Integer MAX_APPROVAL_COMMENT = 4000;
  // Placeholders in the notice template (Quote_PreAuth_Notice) for the details entered in the window.
  private static final String TOKEN_SALES_HEAD = '[[SALES_HEAD]]';
  private static final String TOKEN_RECEIVED_VIA = '[[RECEIVED_VIA]]';
  private static final String TOKEN_REMARKS = '[[REMARKS]]';
  private static final String TOKEN_PROOF_FILES = '[[PROOF_FILES]]';
  private static final String TOKEN_RECORDED_ON = '[[RECORDED_ON]]';
  private static final String TOKEN_QUOTE_LINK = '[[QUOTE_LINK]]';
  // Platform value: file shared with view access.
  private static final String SHARE_VIEWER = 'V';

  // ------------------------------------------------- Generate Cost Sheet (Aura GenerateCostSheet)
  // The email to the Opportunity's Customer Email, filled from the stored template (Label.Quote_CostSheet_Template)
  // and editable in the window, with the project's cost sheet page (Unit_Price_Setting__mdt.Cost_Sheet_Page__c,
  // matched on the Project's Property Type, as in saveQuote) attached as PDF. The email is logged as an
  // EmailMessage on the Quote (Activity) with the PDF attached.

  public class CostSheet {
    @AuraEnabled public String previewUrl { get; set; }
    @AuraEnabled public String htmlBody { get; set; }
    @AuraEnabled public String fileName { get; set; }
  }

  @AuraEnabled
  public static CostSheet getCostSheet(Id quoteId) {
    Quote q = costSheetQuote(quoteId);
    CostSheet cs = new CostSheet();
    cs.previewUrl = costSheetPage(q).getUrl();
    cs.fileName = costSheetFileName(q);
    cs.htmlBody = Messaging.renderStoredEmailTemplate(costSheetTemplateId(), null, q.Id).getHtmlBody();
    return cs;
  }

  /**
   * Sends the (edited) email with the cost sheet PDF to the Opportunity's Customer Email; the subject comes from
   * the template. Returns the address it was sent to.
   */
  @AuraEnabled
  public static String sendCostSheet(Id quoteId, String htmlBody) {
    Quote q = costSheetQuote(quoteId);
    if (String.isBlank(htmlBody) || String.isBlank(htmlBody.stripHtmlTags())) throw fail(Label.Quote_CostSheet_No_Message);
    String toAddress = q.Opportunity?.Customer_Email__c;
    if (!isEmailAddress(toAddress)) throw fail(Label.Quote_CostSheet_No_Email);
    toAddress = toAddress.trim();
    PageReference page = costSheetPage(q);
    Id templateId = costSheetTemplateId();

    // The PDF is rendered first: rendering is not allowed after a savepoint or DML.
    Blob pdf;
    try {
      pdf = Test.isRunningTest() ? Blob.valueOf(q.Name) : page.getContentAsPDF();
    } catch (Exception e) {
      throw fail(e.getMessage());
    }
    String fileName = costSheetFileName(q);
    String textBody = htmlBody.stripHtmlTags();
    htmlBody = costSheetMailHtml(htmlBody);

    Savepoint sp = Database.setSavepoint();
    try {
      String subject = Messaging.renderStoredEmailTemplate(templateId, null, q.Id).getSubject();
      Messaging.EmailFileAttachment att = new Messaging.EmailFileAttachment();
      att.setFileName(fileName);
      att.setBody(pdf);
      att.setContentType(PDF_CONTENT_TYPE);

      Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
      mail.setToAddresses(new List<String>{ toAddress });
      mail.setSubject(subject);
      mail.setHtmlBody(htmlBody);
      mail.setPlainTextBody(textBody);
      mail.setFileAttachments(new List<Messaging.EmailFileAttachment>{ att });
      mail.setSaveAsActivity(false);
      Boolean companySender = OrgEmailSender.apply(mail);

      // Activity on the Quote (Activity Log, no Task): the email with the PDF attached.
      Activity_Log__c logged = emailLog(q.Id, subject, toAddress, null,
        companySender ? OrgEmailSender.address() : UserInfo.getUserEmail(), textBody, htmlBody);
      insert logged;
      insert new ContentVersion(Title = fileName.removeEndIgnoreCase('.pdf'), PathOnClient = fileName,
                                VersionData = pdf, FirstPublishLocationId = logged.Id);
      // Mark the Quote as sent (rolled back with the email on any error).
      update new Quote(Id = q.Id, Cost_Sheet_Sent__c = true);

      // Sent only when this transaction commits: on any error nothing is sent or logged.
      Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ mail });
    } catch (Exception e) {
      Database.rollback(sp);
      throw fail(e.getMessage());
    }
    return toAddress;
  }

  /** The cost sheet email template (DeveloperName in Label.Quote_CostSheet_Template). */
  private static Id costSheetTemplateId() {
    List<EmailTemplate> templates = [SELECT Id FROM EmailTemplate WHERE DeveloperName = :Label.Quote_CostSheet_Template LIMIT 1];
    if (templates.isEmpty()) throw fail(Label.Quote_CostSheet_Error);
    return templates[0].Id;
  }

  /**
   * The editor's HTML as sent: email font, and paragraphs without extra margin so the blank lines from the editor
   * look the same in every mail client.
   */
  private static String costSheetMailHtml(String htmlBody) {
    return '<div style="' + MAIL_STYLE + '">' + htmlBody.replace('<p>', '<p style="margin:0;">') + '</div>';
  }

  private static String costSheetFileName(Quote q) {
    return String.format(Label.Quote_CostSheet_File_Name, new List<Object>{ q.QuoteNumber, q.Name });
  }

  private static Quote costSheetQuote(Id quoteId) {
    List<Quote> qs = quoteId == null ? new List<Quote>() : [
      SELECT Id, QuoteNumber, Name, Opportunity.Name, Opportunity.Customer_Email__c, Project__r.Property_Type__c
      FROM Quote WHERE Id = :quoteId LIMIT 1
    ];
    if (qs.isEmpty()) throw fail(Label.Quote_CostSheet_Error);
    return qs[0];
  }

  /** Cost sheet page of the Project's Property Type (Unit_Price_Setting__mdt.Cost_Sheet_Page__c). */
  private static PageReference costSheetPage(Quote q) {
    Unit_Price_Setting__mdt setting = settingFor(q.Project__r?.Property_Type__c);
    if (setting == null || String.isBlank(setting.Cost_Sheet_Page__c)) throw fail(Label.Quote_CostSheet_No_Page);
    PageReference page = new PageReference('/apex/' + setting.Cost_Sheet_Page__c);
    page.getParameters().put('id', q.Id);
    page.getParameters().put(PDF_PARAM, PDF_FORMAT);
    return page;
  }

  private static Boolean isEmailAddress(String value) {
    return String.isNotBlank(value) && Pattern.matches('^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$', value.trim());
  }

  // Platform values (not business data).
  private static final String EMAIL_STATUS_SENT = '3';
  private static final String PDF_CONTENT_TYPE = 'application/pdf';
  // URL parameter that makes the cost sheet pages render as PDF (preview and attachment).
  private static final String PDF_PARAM = 'renderAs';
  private static final String PDF_FORMAT = 'pdf';
  private static final String MAIL_STYLE = 'font-family:Arial, Helvetica, sans-serif; font-size:14px; line-height:1.5; color:#2b2620;';

  private static final String STATUS_DRAFT = 'Draft';
  private static final String STATUS_IN_REVIEW = 'In Review';
  private static final String STATUS_APPROVED = 'Approved';

  private static Decimal discountLimit(Id projectId) {
    List<Discount_Limit__c> limits = [SELECT Max_Discount__c FROM Discount_Limit__c
                                      WHERE Project__c = :projectId WITH SYSTEM_MODE ORDER BY Max_Discount__c DESC NULLS LAST LIMIT 1];
    return limits.isEmpty() ? 0 : nvl(limits[0].Max_Discount__c);
  }

  private static Unit_Price_Setting__mdt settingFor(String unitType) {
    for (Unit_Price_Setting__mdt s : Unit_Price_Setting__mdt.getAll().values()) {
      if (s.Property_Type__c != null && unitType != null && unitType.startsWithIgnoreCase(s.Property_Type__c)) return s;
    }
    return null;
  }

  private static Decimal nvl(Decimal d) {
    return d == null ? 0 : d;
  }

  /** AuraHandledException whose message also shows in Apex (tests, logs). */
  private static AuraHandledException fail(String message) {
    AuraHandledException e = new AuraHandledException(message);
    e.setMessage(message);
    return e;
  }

  // ---------------------------------------------------------------- helpers

  private static Opportunity getOpportunity(Id opportunityId) {
    List<Opportunity> opps = opportunityId == null ? new List<Opportunity>() : [
      SELECT Id, Name, Project__c, Project__r.Name, Property_Type__c, Unit__c, Block__c,
             ContactId, OwnerId, Phone__c, Lead__r.LastName, Lead__r.Email
      FROM Opportunity WHERE Id = :opportunityId LIMIT 1
    ];
    if (opps.isEmpty()) throw fail(Label.Quote_Opportunity_Not_Found);
    return opps[0];
  }

  /** Property type of a project, from its units. */
  private static String projectType(Id projectId) {
    for (Unit__c u : [SELECT Project_Type__c FROM Unit__c
                      WHERE Project_Lookup__c = :projectId AND Project_Type__c != null LIMIT 1]) {
      return u.Project_Type__c;
    }
    return null;
  }

  private static Id unitProject(Id unitId, Id fallback) {
    if (unitId == null) return fallback;
    List<Unit__c> us = [SELECT Project_Lookup__c FROM Unit__c WHERE Id = :unitId WITH SYSTEM_MODE];
    return us.isEmpty() || us[0].Project_Lookup__c == null ? fallback : us[0].Project_Lookup__c;
  }


  private static Boolean isApartment(String propertyType) {
    Unit_Price_Setting__mdt apt = Unit_Price_Setting__mdt.getInstance('Apartment');
    return apt != null && propertyType != null && propertyType.equalsIgnoreCase(apt.Property_Type__c);
  }

  private static List<Option> unitOptions(Id projectId, Id blockId, Id currentUnitId) {
    String available = Label.Inventory_Available_Status;
    List<UnitSort> rows = new List<UnitSort>();
    for (Unit__c u : [SELECT Id, Name, Booking_Status__c, Floor__r.Name, Floor__r.Block__c FROM Unit__c
                      WHERE Project_Lookup__c = :projectId
                        AND (Booking_Status__c = :available OR Id = :currentUnitId)]) {
      if (blockId != null && u.Floor__r.Block__c != blockId) continue;
      rows.add(new UnitSort(u, blockId != null));
    }
    rows.sort();
    List<Option> options = new List<Option>();
    for (UnitSort r : rows) options.add(r.option);
    return options;
  }

  /** Sorts unit numbers naturally (2 before 10); shows the floor only when a block was chosen (apartments). */
  private class UnitSort implements Comparable {
    Option option;
    String key;
    UnitSort(Unit__c u, Boolean showFloor) {
      String label = u.Name;
      if (showFloor && u.Floor__r != null && u.Floor__r.Name != null && u.Floor__r.Name != u.Name) label += ' · ' + u.Floor__r.Name;
      option = new Option(label, u.Id);
      String digits = u.Name.replaceAll('[^0-9]', '');
      key = (digits.length() > 0 && digits.length() <= 9 ? digits.leftPad(9, '0') : '999999999') + '|' + u.Name;
    }
    public Integer compareTo(Object other) {
      return key.compareTo(((UnitSort) other).key);
    }
  }

  private static Unit__c getUnit(Id unitId) {
    List<Unit__c> units = [
      SELECT Id, Name, Booking_Status__c, Project_Lookup__c, Project_Lookup__r.Name,
        Floor__c, Floor__r.Name, Floor__r.Block__c, Floor__r.Block__r.Name,
        Project_Type__c, Unit_Type__c, Facing__c, Area_sqm__c, Area_Sqft__c, Basic_Value__c,
        East_Face__c, East_Face_Price__c, Park_Face__c, Park_Face_Price__c, Corner__c, Corner_Price__c,
        X12M_Road__c, X12M_Road_Price__c, Plot_Rate_Sq_Ft__c, Basic_Value_of_Plot__c,
        Maintenance_Charges_plot__c, Corpus_Rs_60_Per_Sq_ft_on_Plot_area__c, Total_Unit_Cost_plot__c,
        Total_TDS_Plot__c, Plot_Cost__c, Basic_Construction_Price__c, Total_Construction_Cost__c,
        GST_on_Construction_Cost_5__c, Site_Area__c, Maintenance_Charges_For_2yrs__c,
        GST_on_Maintenance_Charge_18__c, Total_Maintenance_Charge_For_2yr__c, Corpus__c, Total_Value__c,
        Total_TDS__c, TDS_Remittance_before_execution_of_Sale__c, SBA_sft__c, Carpet_Area__c,
        Apartment_Basic_Value__c, Basic_Value_for_GST__c, X1_3_Land_Component__c,
        Goods_Service_Tax_5_on_Total_Value__c, Total_Value_with_GST__c, GST__c,
        Maint_Charges_for_2_years_Apartment__c, GST_18_on_Maintenance_Charges_Apartment__c,
        Total_Maintenance_Charges_for_2yrs_Apt__c, Total_Value_ex_Registration_stamp_duty__c, TDS_Apartment__c
      FROM Unit__c WHERE Id = :unitId LIMIT 1
    ];
    if (units.isEmpty()) throw fail(Label.Quote_Unit_Not_Found);
    return units[0];
  }

  private static String resolveUnitType(Unit__c unitRec) {
    String unitType = String.isNotBlank(unitRec.Project_Type__c) ? unitRec.Project_Type__c : unitRec.Unit_Type__c;
    if (String.isBlank(unitType)) throw fail(Label.Quote_Unit_No_Type);
    String t = unitType.toLowerCase();
    if (t.contains('plot')) return 'Plot';
    if (t.contains('villa')) return 'Villa';
    if (t.contains('apartment')) return 'Apartment';
    throw fail(Label.Quote_Unit_No_Type);
  }

  private static Decimal resolveFinalPrice(Unit__c unitRec, String unitType) {
    if (unitType == 'Plot') return unitRec.Total_Unit_Cost_plot__c;
    if (unitType == 'Villa') return unitRec.Total_Value__c;
    return unitRec.Total_Value_ex_Registration_stamp_duty__c;
  }
}