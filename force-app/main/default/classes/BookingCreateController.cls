public with sharing class BookingCreateController {

    public class ContextWrapper {
        @AuraEnabled public Id quoteId;
        @AuraEnabled public String quoteName;
        @AuraEnabled public String quoteStatus;
        @AuraEnabled public Boolean isApproved;
        @AuraEnabled public Boolean isBooked;
        @AuraEnabled public Id unitId;
        @AuraEnabled public String unitName;
        @AuraEnabled public Id projectId;
        @AuraEnabled public String projectName;
        @AuraEnabled public Id opportunityId;
        @AuraEnabled public String opportunityName;
        @AuraEnabled public Decimal totalPrice;
        @AuraEnabled public Decimal discountAmount;
        @AuraEnabled public Decimal amountAfterDiscount;
        @AuraEnabled public Decimal grandTotal;
        @AuraEnabled public List<String> paymentModes;
        @AuraEnabled public List<String> bankNames;
        @AuraEnabled public Decimal minBookingAmount;
    }

    public class BookingInput {
        @AuraEnabled public Id quoteId;
        @AuraEnabled public Date bookingDate;
        @AuraEnabled public Decimal amountPaid;
        @AuraEnabled public String paymentMode;
        @AuraEnabled public String bankName;
        @AuraEnabled public String branch;
        @AuraEnabled public String challanNo;
        @AuraEnabled public String ddChequeNo;
        @AuraEnabled public List<Id> contentDocumentIds;
    }

    @AuraEnabled(cacheable=true)
    public static ContextWrapper getContext(Id quoteId) {
        Quote q = [
            SELECT Id, Name, Status, Unit__c, Project__c, OpportunityId, Booking_Created__c,
                   IsBooked__c, Discount_Amount__c, Final_Price_after_disc__c,
                   Project__r.Name, Project__r.Booking_Amount__c, Opportunity.Name
            FROM Quote
            WHERE Id = :quoteId
            LIMIT 1
        ];
        Unit__c u = null;
        if (q.Unit__c != null) {
            u = [SELECT Id, Name FROM Unit__c WHERE Id = :q.Unit__c LIMIT 1];
        }
        ContextWrapper c = new ContextWrapper();
        c.quoteId = q.Id;
        c.quoteName = q.Name;
        c.quoteStatus = q.Status;
        c.isApproved = q.Status == 'Approved';
        c.isBooked = q.Booking_Created__c == true;
        c.unitId = q.Unit__c;
        c.unitName = u != null ? u.Name : null;
        c.projectId = q.Project__c;
        c.projectName = q.Project__r != null ? q.Project__r.Name : null;
        c.opportunityId = q.OpportunityId;
        c.opportunityName = q.Opportunity != null ? q.Opportunity.Name : null;
        // The Quote has no line items, so the standard Total Price and Grand Total are 0.
        // Final Price (Final_Price_after_disc__c) is the unit price after the discount.
        Decimal discount = q.Discount_Amount__c == null ? 0 : q.Discount_Amount__c;
        Decimal finalPrice = q.Final_Price_after_disc__c == null ? 0 : q.Final_Price_after_disc__c;
        c.totalPrice = (finalPrice + discount).setScale(0, System.RoundingMode.HALF_UP);
        c.discountAmount = discount.setScale(0, System.RoundingMode.HALF_UP);
        c.amountAfterDiscount = finalPrice.setScale(0, System.RoundingMode.HALF_UP);
        c.grandTotal = finalPrice.setScale(0, System.RoundingMode.HALF_UP);
        c.paymentModes = picklistValues(Booking__c.Payment_Mode__c);
        c.bankNames = picklistValues(Receipt__c.Bank_Name__c);
        // Project master booking amount: default and minimum for Booking Amount Paid.
        c.minBookingAmount = q.Project__r != null ? q.Project__r.Booking_Amount__c : null;
        return c;
    }

    @AuraEnabled
    public static Id createBooking(
        Id quoteId,
        Date bookingDate,
        Decimal amountPaid,
        String paymentMode,
        String ddChequeNo,
        String challanNo,
        String bankName,
        String branch,
        List<Id> contentDocumentIds
    ) {
        BookingInput input = new BookingInput();
        input.quoteId = quoteId;
        input.bookingDate = bookingDate;
        input.amountPaid = amountPaid;
        input.paymentMode = paymentMode;
        input.ddChequeNo = ddChequeNo;
        input.challanNo = challanNo;
        input.bankName = bankName;
        input.branch = branch;
        input.contentDocumentIds = contentDocumentIds;
        return saveBooking(input);
    }

    private static Id saveBooking(BookingInput input) {
        if (input.bookingDate == null) {
            throw new AuraHandledException('Booking Date is required.');
        }
        if (input.bookingDate > Date.today()) {
            throw new AuraHandledException('Booking Date cannot be a future date.');
        }
        if (input.amountPaid == null || input.amountPaid <= 0) {
            throw new AuraHandledException('Booking Amount Paid must be greater than 0.');
        }
        if (String.isBlank(input.ddChequeNo)) {
            throw new AuraHandledException('DD / Cheque / Transfer No is required.');
        }

        // Proof uploaded on the Quote by the current user in the last hour.
        // Used when the file IDs were not passed from the screen.
        List<Id> docIds = new List<Id>();
        if (input.contentDocumentIds != null) {
            for (Id docId : input.contentDocumentIds) {
                if (docId != null) {
                    docIds.add(docId);
                }
            }
        }
        if (docIds.isEmpty()) {
            Set<Id> linkedIds = new Set<Id>();
            for (ContentDocumentLink cdl : [
                SELECT ContentDocumentId
                FROM ContentDocumentLink
                WHERE LinkedEntityId = :input.quoteId
            ]) {
                linkedIds.add(cdl.ContentDocumentId);
            }
            if (!linkedIds.isEmpty()) {
                for (ContentDocument cd : [
                    SELECT Id
                    FROM ContentDocument
                    WHERE Id IN :linkedIds
                      AND CreatedById = :UserInfo.getUserId()
                      AND CreatedDate >= :DateTime.now().addHours(-1)
                ]) {
                    docIds.add(cd.Id);
                }
            }
        }
        if (docIds.isEmpty()) {
            throw new AuraHandledException('Please upload the proof of payment before saving.');
        }
        input.contentDocumentIds = docIds;

        Quote q = [
            SELECT Id, Status, Unit__c, Project__c, OpportunityId, Project__r.Finance_User__c, Booking_Created__c
            FROM Quote
            WHERE Id = :input.quoteId
            LIMIT 1
        ];
        if (q.Status != 'Approved') {
            throw new AuraHandledException('A Booking can be created only after the Quote is Approved.');
        }
        if (q.Unit__c == null) {
            throw new AuraHandledException('This Quote has no Unit.');
        }

        Unit__c unit = [
            SELECT Id, Booking_Status__c, Floor__r.Name, Floor__r.Block__r.Name
            FROM Unit__c
            WHERE Id = :q.Unit__c
            LIMIT 1
        ];
        if (unit.Booking_Status__c == 'Booked' || unit.Booking_Status__c == 'Not Open') {
            throw new AuraHandledException('This unit is not available for booking.');
        }
        List<Booking__c> existing = [
            SELECT Id FROM Booking__c
            WHERE Unit__c = :unit.Id AND Stage__c != 'Cancelled'
            LIMIT 1
        ];
        if (!existing.isEmpty()) {
            throw new AuraHandledException('A booking already exists for this unit.');
        }

        Opportunity opp = [SELECT Id, Name, Lead__c, Lead__r.Email FROM Opportunity WHERE Id = :q.OpportunityId LIMIT 1];
        Project__c proj = [SELECT Id, Finance_User__c, Booking_Amount__c FROM Project__c WHERE Id = :q.Project__c LIMIT 1];
        if (proj.Booking_Amount__c != null && input.amountPaid < proj.Booking_Amount__c) {
            throw new AuraHandledException('Booking Amount Paid cannot be less than the project booking amount of '
                + proj.Booking_Amount__c.setScale(0).format() + '.');
        }
        Id financeUserId = proj.Finance_User__c;
        if (financeUserId == null) {
            throw new AuraHandledException('Set the Finance User on the Project before creating a booking.');
        }

        Booking__c bk = new Booking__c(
            Bank_Name_ClubHouse__c = input.bankName,
            Block_Wing_Tower__c = unit.Floor__r != null && unit.Floor__r.Block__r != null ? unit.Floor__r.Block__r.Name : null,
            Booking_Amount__c = input.amountPaid,
            Booking_Date__c = input.bookingDate,
            Branch_ClubHouse__c = input.branch,
            Challan_No__c = input.challanNo,
            Customer_Name__c = opp.Name,
            DD_Cheque_Transfer_No__c = input.ddChequeNo,
            Floor__c = unit.Floor__r != null ? unit.Floor__r.Name : null,
            Opportunity__c = q.OpportunityId,
            Payment_Mode__c = input.paymentMode,
            Project__c = q.Project__c,
            Quote__c = q.Id,
            Referral_Customer_Name__c = opp.Name,
            Stage__c = 'New',
            Unit__c = unit.Id
        );
        // Email ID comes from the Lead on the Opportunity when the Lead has one.
        if (opp.Lead__r != null && String.isNotBlank(opp.Lead__r.Email)) {
            bk.Email_ID__c = opp.Lead__r.Email;
        }
        insert bk;

        // Booking milestones: copy the Quote payment schedule when present.
        // The Create_Booking_Milestone flow skips unit milestones in that case.
        List<Payment_Schedule__c> lines = [
            SELECT Id, Name, Amount__c, Payment_Percent__c, S_No__c, Master_Payment_Schedule__c
            FROM Payment_Schedule__c
            WHERE Quote__c = :q.Id AND Booking__c = null
            ORDER BY S_No__c ASC
        ];

        // Booking payment schedule: a new Payment_Schedule__c per Quote line, linked to the
        // Booking. Receipts are allocated against these lines (ReceiptAllocationService).
        // The Quote's own lines are left as they are.
        List<Payment_Schedule__c> bookingSchedules = new List<Payment_Schedule__c>();
        for (Payment_Schedule__c line : lines) {
            bookingSchedules.add(new Payment_Schedule__c(
                Booking__c = bk.Id,
                Name = line.Name,
                Amount__c = line.Amount__c,
                Payment_Percent__c = line.Payment_Percent__c,
                S_No__c = line.S_No__c,
                Master_Payment_Schedule__c = line.Master_Payment_Schedule__c,
                Payment_Status__c = 'Due'
            ));
        }
        if (!bookingSchedules.isEmpty()) {
            insert bookingSchedules;
        }
        List<Booking_Milestone__c> scheduleMilestones = new List<Booking_Milestone__c>();
        for (Payment_Schedule__c line : lines) {
            scheduleMilestones.add(new Booking_Milestone__c(
                Booking__c = bk.Id,
                Name = line.Name,
                Amount__c = line.Amount__c,
                Percentage__c = line.Payment_Percent__c,
                S_No__c = line.S_No__c
            ));
        }
        if (!scheduleMilestones.isEmpty()) {
            insert scheduleMilestones;
        }

        List<Booking_Milestone__c> onBooking = [
            SELECT Id FROM Booking_Milestone__c
            WHERE Booking__c = :bk.Id AND Name = 'ON BOOKING'
            LIMIT 1
        ];

        Receipt__c rc = new Receipt__c(
            Amount__c = input.amountPaid,
            Approval_Status__c = 'Pending Approval',
            Bank_Name__c = input.bankName,
            Booking__c = bk.Id,
            Branch__c = input.branch,
            Challen_No__c = input.challanNo,
            DD_Cheque_Transfer_No__c = input.ddChequeNo,
            Deposit_Date__c = Date.today(),
            Finance_User__c = financeUserId,
            Milestone__c = onBooking.isEmpty() ? null : onBooking[0].Id,
            Mode_of_Payment__c = input.paymentMode,
            Opportunity__c = q.OpportunityId,
            Project__c = q.Project__c,
            Receipt_Date__c = Date.today(),
            Remarks__c = 'Advance Draft Receipt',
            Status__c = 'Pending'
        );
        insert rc;

        // Link uploaded proof to the booking and the receipt.
        List<ContentDocumentLink> links = new List<ContentDocumentLink>();
        for (Id docId : input.contentDocumentIds) {
            links.add(new ContentDocumentLink(ContentDocumentId = docId, LinkedEntityId = bk.Id, ShareType = 'V'));
            links.add(new ContentDocumentLink(ContentDocumentId = docId, LinkedEntityId = rc.Id, ShareType = 'V'));
        }
        insert links;

        // Tag the proof so it shows in the Document Manager on the Booking under
        // Payment Proof > Booking Advance Amount Proof.
        if (!input.contentDocumentIds.isEmpty()) {
            List<ContentVersion> proofVersions = [
                SELECT Id FROM ContentVersion
                WHERE ContentDocumentId IN :input.contentDocumentIds AND IsLatest = true
            ];
            for (ContentVersion cv : proofVersions) {
                cv.Object_API_Name__c = 'Booking__c';
                cv.Document_Category__c = 'Payment Proof';
                cv.Document_Type__c = 'Booking Advance Amount Proof';
            }
            update proofVersions;
        }

        q.Booking_Created__c = true;
        q.First_Booking_Created__c = true;
        q.IsBooked__c = true;
        q.Status = 'Booked';
        update q;

        // The Opportunity and its Lead move to Booked with the Quote.
        new StatusUpdater().markBooked(opp.Id, opp.Lead__c);

        // Submit the receipt to Finance for approval.
        Approval.ProcessSubmitRequest req = new Approval.ProcessSubmitRequest();
        req.setObjectId(rc.Id);
        req.setProcessDefinitionNameOrId('Receipt_Approval_Process');
        req.setComments('Advance Draft Receipt submitted for Finance verification.');
        Approval.process(req);

        return bk.Id;
    }

    // The user creating the booking may not own the Opportunity or the Lead.
    private without sharing class StatusUpdater {
        public void markBooked(Id opportunityId, Id leadId) {
            update new Opportunity(Id = opportunityId, StageName = 'Booked');
            if (leadId != null) {
                update new Lead(Id = leadId, Status = 'Booked');
            }
        }
    }

    private static List<String> picklistValues(Schema.SObjectField field) {
        List<String> values = new List<String>();
        for (Schema.PicklistEntry e : field.getDescribe().getPicklistValues()) {
            if (e.isActive()) {
                values.add(e.getValue());
            }
        }
        return values;
    }
}