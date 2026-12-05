@isTest
private class GallaboxLeadCreationTest {

    private class GallaboxMockSuccess implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setBody('{"status":"success"}');
            return res;
        }
    }

    private class GallaboxMockFailure implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(400);
            res.setBody('{"error":"Invalid template"}');
            return res;
        }
    }

    @isTest
    static void testNormalizePhone() {
        System.assertEquals('919964188719', GallaboxAPIHelper.normalizePhone('9964188719'));
        System.assertEquals('919620165999', GallaboxAPIHelper.normalizePhone('+919620165999'));
        System.assertEquals('971556749601', GallaboxAPIHelper.normalizePhone('+971556749601'));
        System.assertEquals('46723944661',  GallaboxAPIHelper.normalizePhone('46723944661'));
        System.assertEquals('919964188719', GallaboxAPIHelper.normalizePhone('09964188719'));
        System.assertEquals(null, GallaboxAPIHelper.normalizePhone('+'));
        System.assertEquals(null, GallaboxAPIHelper.normalizePhone('876215762'));
        System.assertEquals(null, GallaboxAPIHelper.normalizePhone(''));
        System.assertEquals(null, GallaboxAPIHelper.normalizePhone(null));
    }

    @isTest
    static void testWelcomeMessageSent() {
        Test.setMock(HttpCalloutMock.class, new GallaboxMockSuccess());

        Test.startTest();
        insert new Lead(Primary_Phone_No__c = '9964188719', FirstName='Test', LastName='Customer', Company='Test',
                        LeadSource='Facebook', MobilePhone='9964188719');
        Test.stopTest();

        // Success -> no error logs
        System.assertEquals(0, [SELECT COUNT() FROM Whatsapp_Log__c]);
    }

    @isTest
    static void testFailureLogged() {
        Test.setMock(HttpCalloutMock.class, new GallaboxMockFailure());

        Test.startTest();
        insert new Lead(Primary_Phone_No__c = '9964188719', FirstName='Test', LastName='Customer', Company='Test',
                        LeadSource='Facebook', MobilePhone='9964188719');
        Test.stopTest();

        List<Whatsapp_Log__c> logs = [SELECT Status_Code__c, Error_Message__c, Template_Name__c
                                      FROM Whatsapp_Log__c];
        System.assertEquals(1, logs.size());
        System.assertEquals(400, logs[0].Status_Code__c);
        System.assertEquals('lead_welcome_message', logs[0].Template_Name__c);
        System.assert(logs[0].Error_Message__c.contains('RESPONSE'));
    }

    @isTest
    static void testInvalidPhoneLogged() {
        Test.setMock(HttpCalloutMock.class, new GallaboxMockSuccess());

        Test.startTest();
        insert new Lead(Primary_Phone_No__c = '876215762', FirstName='Junk', LastName='Phone', Company='Test',
                        LeadSource='Facebook', MobilePhone='876215762');
        Test.stopTest();

        List<Whatsapp_Log__c> logs = [SELECT Error_Message__c FROM Whatsapp_Log__c];
        System.assertEquals(1, logs.size());
        System.assert(logs[0].Error_Message__c.contains('Blank/invalid phone'));
    }

    @isTest
    static void testWhatsAppSourceSkipped() {
        Test.setMock(HttpCalloutMock.class, new GallaboxMockFailure()); // would log if callout happened

        Test.startTest();
        insert new Lead(Primary_Phone_No__c = '9964188719', FirstName='WA', LastName='Lead', Company='Test',
                        LeadSource='WhatsApp', MobilePhone='9964188719');
        Test.stopTest();

        System.assertEquals(0, [SELECT COUNT() FROM Whatsapp_Log__c]); // no callout, no log
    }

    @isTest
    static void testDuplicateLeadSkipped() {
        Test.setMock(HttpCalloutMock.class, new GallaboxMockFailure()); // would log if callout happened

        Test.startTest();
        insert new Lead(Primary_Phone_No__c = '9964188719', FirstName='Dup', LastName='Lead', Company='Test',
                        LeadSource='Facebook', MobilePhone='9964188719',
                        Is_Duplicate__c=true);
        Test.stopTest();

        System.assertEquals(0, [SELECT COUNT() FROM Whatsapp_Log__c]);
    }

    @isTest
    static void testBlankPhoneSkipped() {
        Test.setMock(HttpCalloutMock.class, new GallaboxMockFailure());

        Test.startTest();
        insert new Lead(Primary_Phone_No__c = TestLeadData.mobile(), FirstName='No', LastName='Phone', Company='Test',
                        LeadSource='Facebook');
        Test.stopTest();

        System.assertEquals(0, [SELECT COUNT() FROM Whatsapp_Log__c]);
    }
}