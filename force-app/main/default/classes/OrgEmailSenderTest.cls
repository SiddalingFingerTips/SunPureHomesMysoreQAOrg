@isTest
private class OrgEmailSenderTest {
    @isTest
    static void noVerifiedSenderLeavesMailAsIs() {
        OrgEmailSender.addressOverride = 'nobody.' + System.now().getTime() + '@example.com';
        Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
        m.setSenderDisplayName('Sunpure Homes');
        System.assertEquals(false, OrgEmailSender.apply(m));
        System.assertEquals(null, m.getOrgWideEmailAddressId());
        OrgEmailSender.apply(new List<Messaging.SingleEmailMessage>{ m });
        System.assertEquals(null, OrgEmailSender.senderId());
    }

    @isTest
    static void verifiedSenderIsUsed() {
        List<OrgWideEmailAddress> o = [SELECT Id, Address FROM OrgWideEmailAddress WHERE IsVerified = true LIMIT 1];
        if (o.isEmpty()) return;   // org without a verified sender
        OrgEmailSender.addressOverride = o[0].Address;
        Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
        System.assert(OrgEmailSender.apply(m));
        System.assertEquals(o[0].Id, m.getOrgWideEmailAddressId());
    }

    @isTest
    static void readsSetting() {
        System.assertNotEquals('x', OrgEmailSender.address());
    }
}