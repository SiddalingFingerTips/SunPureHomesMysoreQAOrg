public with sharing class DemandNoteService {

    /**
     * Wrapper exposed to LWC datatable.
     */
    public class MilestoneWrapper {
        @AuraEnabled public Id   id           { get; set; }
        @AuraEnabled public String name       { get; set; }
        @AuraEnabled public Decimal amount    { get; set; }
        @AuraEnabled public Decimal interest  { get; set; }
        @AuraEnabled public Date    dueDate   { get; set; }
        @AuraEnabled public String  status    { get; set; }
    }

    /**
     * Returns milestones for a booking that have NOT been clubbed
     * into a demand note yet (Milestone_Phase_Completed__c = false).
     */
    @AuraEnabled(cacheable=true)
    public static List<MilestoneWrapper> getEligibleMilestones(Id bookingId) {
        if (bookingId == null) {
            throw new AuraHandledException('Booking Id is required.');
        }

        List<MilestoneWrapper> result = new List<MilestoneWrapper>();

        for (Booking_Milestone__c m : [
            SELECT Id, Name, Amount__c, Amount_with_Interest__c,
                   Due_Date__c, Payment_Status__c
            FROM Booking_Milestone__c
            WHERE Booking__c = :bookingId
              AND Milestone_Phase_Completed__c = false
        ]) {
            MilestoneWrapper w = new MilestoneWrapper();
            w.id       = m.Id;
            w.name     = m.Name;
            w.amount   = m.Amount__c;
            w.interest = m.Amount_with_Interest__c;
            w.dueDate  = m.Due_Date__c;
            w.status   = m.Payment_Status__c;
            result.add(w);
        }

        return result;
    }

    /**
     * Generates the clubbed Demand Note PDF, emails it to the customer,
     * saves it as a File on the Booking, and marks selected milestones
     * as phase completed — but ONLY if the email is sent successfully.
     *
     * If the email fails, NOTHING is persisted (no file, no flag flip).
     * The caller (LWC) shows an error toast.
     */
    @AuraEnabled
    public static String generateAndSendDemandNote(Id bookingId, List<Id> milestoneIds) {

        if (bookingId == null) {
            throw new AuraHandledException('Booking Id is required.');
        }
        if (milestoneIds == null || milestoneIds.isEmpty()) {
            throw new AuraHandledException('Please select at least one milestone.');
        }

        // 1. Validate booking + email
        Booking__c booking = [
            SELECT Id, Booking_Form_No__c, Email_ID__c, Full_Name__c,
                   Project__r.Name, Unit__r.Name
            FROM Booking__c
            WHERE Id = :bookingId
            LIMIT 1
        ];

        if (String.isBlank(booking.Email_ID__c)) {
            throw new AuraHandledException(
                'Customer email is missing on the booking. Cannot send demand note.'
            );
        }

        // 2. Render the PDF via the existing VF page
        //    URL pattern: /apex/DemandNote?bookingId=<id>&milestoneIds=<csv>
        String csv = String.join(milestoneIds, ',');

        PageReference pdfPage = Page.DemandNote;
        pdfPage.getParameters().put('bookingId', bookingId);
        pdfPage.getParameters().put('milestoneIds', csv);

        Blob pdfBlob;
        try {
            pdfBlob = Test.isRunningTest()
                ? Blob.valueOf('TEST PDF CONTENT')
                : pdfPage.getContentAsPDF();
        } catch (Exception ex) {
            throw new AuraHandledException(
                'Failed to render Demand Note PDF: ' + ex.getMessage()
            );
        }

        String pdfFileName = 'DemandNote_' +
            (booking.Booking_Form_No__c != null ? booking.Booking_Form_No__c : booking.Id) +
            '_' + Datetime.now().format('yyyyMMdd_HHmmss') + '.pdf';

        // 3. Build email — DO NOT save anything yet.
        Messaging.EmailFileAttachment att = new Messaging.EmailFileAttachment();
        att.setFileName(pdfFileName);
        att.setBody(pdfBlob);
        att.setContentType('application/pdf');

        Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
        mail.setToAddresses(new List<String>{ booking.Email_ID__c });
        mail.setSubject(
            'Demand Note — ' +
            (booking.Project__r != null ? booking.Project__r.Name : '') +
            (booking.Unit__r    != null ? ' / Unit ' + booking.Unit__r.Name : '')
        );
        mail.setPlainTextBody(
            'Dear ' + (String.isNotBlank(booking.Full_Name__c) ? booking.Full_Name__c : 'Customer') + ',\n\n' +
            'Please find attached the demand note for ' +
            (booking.Project__r != null ? booking.Project__r.Name : 'your project') +
            (booking.Unit__r    != null ? ' — Unit ' + booking.Unit__r.Name : '') + '.\n\n' +
            'Kindly process the payment on or before the due date mentioned in the attached document.\n\n' +
            'For any clarification, please reach out to your CRM executive.\n\n' +
            'Regards,\nM K Infra Holdings Private Limited'
        );
        mail.setFileAttachments(new List<Messaging.EmailFileAttachment>{ att });
        mail.setSaveAsActivity(false);

        // 4. Send. If this fails, throw — nothing else has been written.
        Messaging.SendEmailResult[] results;
        try {
            OrgEmailSender.apply(mail);   // company sender (Org Email Setting)
            results = Messaging.sendEmail(
                new List<Messaging.SingleEmailMessage>{ mail },
                false   // allOrNothing = false so we can read the error
            );
        } catch (Exception ex) {
            throw new AuraHandledException(
                'Email send failed: ' + ex.getMessage()
            );
        }

        if (results == null || results.isEmpty() || !results[0].isSuccess()) {
            String reason = 'Unknown error';
            if (results != null && !results.isEmpty() && results[0].getErrors() != null
                && !results[0].getErrors().isEmpty()) {
                reason = results[0].getErrors()[0].getMessage();
            }
            throw new AuraHandledException('Email send failed: ' + reason);
        }

        // 5. Email sent successfully — NOW persist:
        //    a) Save PDF as a File linked to the Booking
        //    b) Mark milestones as phase completed
        //    Wrap in a savepoint so partial failure rolls back.
        Savepoint sp = Database.setSavepoint();
        try {
            ContentVersion cv = new ContentVersion();
            cv.Title         = pdfFileName.replace('.pdf', '');
            cv.PathOnClient  = pdfFileName;
            cv.VersionData   = pdfBlob;
            cv.Origin        = 'H';
            insert cv;

            Id contentDocumentId = [
                SELECT ContentDocumentId
                FROM ContentVersion
                WHERE Id = :cv.Id
                LIMIT 1
            ].ContentDocumentId;

            ContentDocumentLink link = new ContentDocumentLink();
            link.ContentDocumentId = contentDocumentId;
            link.LinkedEntityId    = bookingId;
            link.ShareType         = 'V';
            link.Visibility        = 'AllUsers';
            insert link;

            List<Booking_Milestone__c> toUpdate = new List<Booking_Milestone__c>();
            for (Id mid : milestoneIds) {
                toUpdate.add(new Booking_Milestone__c(
                    Id = mid,
                    Milestone_Phase_Completed__c = true
                ));
            }
            update toUpdate;

        } catch (Exception ex) {
            Database.rollback(sp);
            throw new AuraHandledException(
                'Email was sent but saving the file / updating milestones failed: ' +
                ex.getMessage()
            );
        }

        return 'Demand Note sent successfully to ' + booking.Email_ID__c;
    }
}