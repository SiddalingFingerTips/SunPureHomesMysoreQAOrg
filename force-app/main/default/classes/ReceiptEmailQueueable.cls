public without sharing class ReceiptEmailQueueable implements Queueable, Database.AllowsCallouts {
    
    private List<Id> receiptIds;
    
    public ReceiptEmailQueueable(List<Id> receiptIds) {
        this.receiptIds = receiptIds;
    }
    
    public void execute(QueueableContext context) {
        
        List<Receipt__c> receiptList = [
            SELECT Id, Name, Booking__r.Email_ID__c
            FROM Receipt__c
            WHERE Id IN :receiptIds
        ];
        
        List<Messaging.SingleEmailMessage> emails = new List<Messaging.SingleEmailMessage>();
        
        for (Receipt__c receipt : receiptList) {
            
            System.debug('Email: ' + receipt.Booking__r.Email_ID__c);
            
            PageReference pdfPage = new PageReference('/apex/ReceiptPage?id=' + receipt.Id);
            pdfPage.setRedirect(false);
            
            Blob pdfBlob;
            try {
                pdfBlob = pdfPage.getContent(); // getContentAsPDF -> getContent
                System.debug('PDF size: ' + (pdfBlob != null ? pdfBlob.size() : 0));
            } catch (Exception e) {
                System.debug('PDF Error: ' + e.getMessage());
                pdfBlob = Blob.valueOf('PDF Generation Failed');
            }
            
            if (pdfBlob == null) {
                System.debug('PDF is null - skipping');
                continue;
            }
            
            Messaging.EmailFileAttachment attachment = new Messaging.EmailFileAttachment();
            attachment.setFileName('Receipt_' + receipt.Name + '.pdf');
            attachment.setBody(pdfBlob);
            attachment.setContentType('application/pdf');
            
            Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
            mail.setToAddresses(new List<String>{ receipt.Booking__r.Email_ID__c });
            mail.setSubject('Your Receipt - ' + receipt.Name);
            mail.setPlainTextBody('Please find your receipt attached.');
            mail.setFileAttachments(new List<Messaging.EmailFileAttachment>{ attachment });
            
            emails.add(mail);
        }
        
        if (!emails.isEmpty()) {
            OrgEmailSender.apply(emails);   // company sender (Org Email Setting)
            Messaging.SendEmailResult[] results = Messaging.sendEmail(emails);
            for (Messaging.SendEmailResult r : results) {
                System.debug('Email success: ' + r.isSuccess());
                if (!r.isSuccess()) {
                    for (Messaging.SendEmailError e : r.getErrors()) {
                        System.debug('Email error: ' + e.getMessage());
                    }
                }
            }
        }
    }
}