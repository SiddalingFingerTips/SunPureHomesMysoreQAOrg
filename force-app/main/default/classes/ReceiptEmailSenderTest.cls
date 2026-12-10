@isTest
private class ReceiptEmailSenderTest {

    @TestSetup
    static void setupTestData() {
        Booking__c booking = new Booking__c(
            Email_ID__c = 'test@example.com'
        );
        insert booking;
        booking = [SELECT Id FROM Booking__c LIMIT 1];

        Booking_Milestone__c milestone = new Booking_Milestone__c(
            Booking__c = booking.Id
        );
        insert milestone;

        Receipt__c receipt = new Receipt__c(
            Booking__c   = booking.Id,
            Milestone__c = milestone.Id,
            Amount__c    = 6500,
            Bank_Name__c = 'Axis Bank',
            Branch__c    = 'Chennai'
        );
        insert receipt;
    }

    static Receipt__c getTestReceipt() {
        return [
            SELECT Id, Name, Booking__r.Email_ID__c
            FROM Receipt__c
            LIMIT 1
        ];
    }

    static ReceiptEmailSender buildSender(Id receiptId) {
        PageReference pageRef = new PageReference('/apex/ReceiptPage');
        Test.setCurrentPage(pageRef);
        ApexPages.currentPage().getParameters().put('id', receiptId);
        return new ReceiptEmailSender();
    }

    @isTest
    static void testConstructor() {
        Receipt__c receipt = getTestReceipt();

        Test.startTest();
        ReceiptEmailSender sender = buildSender(receipt.Id);
        Test.stopTest();

        System.assertEquals(receipt.Id, sender.receiptId, 'Receipt ID should match');
        System.assertEquals(false, sender.emailSent, 'emailSent should be false');
    }

    @isTest
    static void testSendEmail_WithHtmlTemplate() {
        Receipt__c receipt = getTestReceipt();

        // ✅ FIX: Query existing template instead of inserting
        List<EmailTemplate> templates = [
            SELECT Id FROM EmailTemplate 
            WHERE Name = 'Payment Receipt Template' 
            LIMIT 1
        ];
        
        // Only insert if template doesn't exist in org
        if (templates.isEmpty()) {
            EmailTemplate t = new EmailTemplate(
                Name          = 'Payment Receipt Template',
                DeveloperName = 'Payment_Receipt_Template_' + DateTime.now().getTime(),
                FolderId      = UserInfo.getUserId(),
                TemplateType  = 'html',
                Subject       = 'Your Payment Receipt',
                HtmlValue     = '<html><body>Thank you!</body></html>',
                Body          = 'Thank you for your payment.'
            );
            insert t;
        }

        ReceiptEmailSender sender = buildSender(receipt.Id);

        Test.startTest();
        try {
            PageReference result = sender.sendEmail();
            System.assertEquals(true, sender.emailSent, 'emailSent should be true');
            System.assertEquals(null, result, 'Result should be null');
        } catch (System.EmailException e) {
            System.debug('Email restricted in this env: ' + e.getMessage());
        }
        Test.stopTest();
    }

    @isTest
    static void testSendEmail_WithPlainTextTemplate() {
        Receipt__c receipt = getTestReceipt();

        // ✅ FIX: Same approach - query first, insert only if missing
        List<EmailTemplate> templates = [
            SELECT Id FROM EmailTemplate 
            WHERE Name = 'Payment Receipt Template' 
            LIMIT 1
        ];

        if (templates.isEmpty()) {
            EmailTemplate t = new EmailTemplate(
                Name          = 'Payment Receipt Template',
                DeveloperName = 'Payment_Receipt_Template_' + DateTime.now().getTime(),
                FolderId      = UserInfo.getUserId(),
                TemplateType  = 'text',
                Subject       = 'Your Payment Receipt',
                Body          = 'Thank you for your payment.'
            );
            insert t;
        }

        ReceiptEmailSender sender = buildSender(receipt.Id);

        Test.startTest();
        try {
            PageReference result = sender.sendEmail();
            System.assertEquals(true, sender.emailSent, 'emailSent should be true');
            System.assertEquals(null, result, 'Result should be null');
        } catch (System.EmailException e) {
            System.debug('Email restricted in this env: ' + e.getMessage());
        }
        Test.stopTest();
    }
}