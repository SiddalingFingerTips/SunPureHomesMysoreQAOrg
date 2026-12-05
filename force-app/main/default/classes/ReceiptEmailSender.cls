public class ReceiptEmailSender {
    
    public Id receiptId { get; set; }
    public Boolean emailSent { get; set; }
    
    public ReceiptEmailSender() {
        receiptId = ApexPages.currentPage().getParameters().get('id');
        emailSent = false;
    }
    
    public PageReference sendEmail() {
        
        Receipt__c receipt = [
            SELECT Id, Name, Booking__r.Email_ID__c
            FROM Receipt__c
            WHERE Id = :receiptId
            LIMIT 1
        ];
        
        // Email Template fetch
        EmailTemplate template = [
            SELECT Id, Subject, HtmlValue, Body
            FROM EmailTemplate
            WHERE Name = 'Payment Receipt Template'
            LIMIT 1
        ];
        
        // PDF Generate
        PageReference pdfPage = new PageReference('/apex/ReceiptPage?id=' + receiptId);
        pdfPage.setRedirect(false);
        
        Blob pdfBlob;
        if (Test.isRunningTest()) {
            pdfBlob = Blob.valueOf('Test PDF');
        } else {
            pdfBlob = pdfPage.getContentAsPDF();
        }
        
        // Attachment
        Messaging.EmailFileAttachment attachment = new Messaging.EmailFileAttachment();
        attachment.setFileName('Receipt_' + receipt.Name + '.pdf');
        attachment.setBody(pdfBlob);
        attachment.setContentType('application/pdf');
        
        // Email
        Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
        mail.setToAddresses(new List<String>{ receipt.Booking__r.Email_ID__c });
        mail.setSubject(template.Subject);
        
        String emailBody = String.isNotBlank(template.HtmlValue) ? template.HtmlValue : template.Body;
        mail.setHtmlBody(emailBody);
        mail.setFileAttachments(new List<Messaging.EmailFileAttachment>{ attachment });
        
        OrgEmailSender.apply(mail);   // company sender (Org Email Setting)
        Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ mail });
        
        emailSent = true;
        return null;
    }
}