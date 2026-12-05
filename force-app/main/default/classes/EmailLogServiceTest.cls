@isTest
private class EmailLogServiceTest {

    @isTest
    static void apexEmailsAreLoggedWithResult() {
        Messaging.SingleEmailMessage a = new Messaging.SingleEmailMessage();
        a.setTargetObjectId(UserInfo.getUserId()); a.setSubject('SLA reminder'); a.setPlainTextBody('x');
        Messaging.SingleEmailMessage b = new Messaging.SingleEmailMessage();
        b.setToAddresses(new List<String>{ 'customer@example.com' }); b.setCcAddresses(new List<String>{ 'cc@example.com' });
        b.setSubject('Visit rescheduled'); b.setPlainTextBody('x');
        Test.startTest();
        EmailLogService.record(new List<Messaging.SingleEmailMessage>{ a, b }, new List<Id>{ null, null }, null, 'SLA', null);
        EmailLogService.record(new List<Messaging.SingleEmailMessage>{ a }, null, null, 'Site Visit', 'Boom');
        Test.stopTest();
        System.assertEquals(3, [SELECT COUNT() FROM Email_Log__c]);
        Email_Log__c failed = [SELECT Error__c, Source__c FROM Email_Log__c WHERE Status__c = 'Failed'];
        System.assertEquals('Boom', failed.Error__c);
        System.assertEquals('Site Visit', failed.Source__c);
        Email_Log__c cust = [SELECT To__c, To_Email__c, Status__c FROM Email_Log__c WHERE Subject__c = 'Visit rescheduled'];
        System.assertEquals('customer@example.com, cc@example.com', cust.To_Email__c);
        System.assertEquals('Sent', cust.Status__c);
        System.assert(cust.To__c.contains('customer@example.com') && cust.To__c.contains('cc cc@example.com'), cust.To__c);
    }

    @isTest
    static void savedEmailsAreLoggedButNotOurCopies() {
        insert new EmailMessage(Subject = 'Flow mail', HtmlBody = '<p>x</p>', Status = '3', Incoming = false, ToAddress = 'c@example.com');
        EmailActivityLogger.creatingCopies = true;
        insert new EmailMessage(Subject = 'Copy', HtmlBody = '<p>x</p>', Status = '3', Incoming = false, ToAddress = 'c@example.com');
        EmailActivityLogger.creatingCopies = false;
        System.assertEquals(1, [SELECT COUNT() FROM Email_Log__c WHERE Subject__c = 'Flow mail']);
        System.assertEquals(0, [SELECT COUNT() FROM Email_Log__c WHERE Subject__c = 'Copy']);
    }
}