@isTest
private class BookingFormLinkTest {

    private static final String SITE_URL = 'https://example.test/bookingform';

    @testSetup
    static void setupData() {
        insert new Booking__c(
            Floor__c = '1st Floor',
            Full_Name__c = 'Kumar',
            Aadhaar_No__c = '123456789012',
            Email_ID__c = 'test@example.com',
            Stage__c = 'Booked'
        );
    }

    private static Booking__c booking() {
        return [SELECT Id, Stage__c FROM Booking__c LIMIT 1];
    }

    private static String sendAndGetToken() {
        BookingFormLinkSender.testSiteUrl = SITE_URL;
        String url = BookingFormLinkSender.sendLink(booking().Id);
        return url.substringAfter('?t=');
    }

    private static String validValues() {
        return JSON.serialize(new Map<String, Object>{
            'Salutation__c' => 'Mr',
            'Full_Name__c' => 'Kumar Rao',
            'Date_of_Birth__c' => '1990-05-20',
            'PAN__c' => 'abcde1234f',
            'Mobile_No__c' => '9876543210',
            'Email_ID__c' => 'kumar@example.com',
            'Address_Line_1__c' => '12 MG Road',
            'City_Town__c' => 'Mysuru',
            'PIN__c' => '570001',
            'Source_of_Funding__c' => 'Self Funding',
            'Full_Name_secondbookingform__c' => 'Should Be Ignored'
        });
    }

    @isTest
    static void sendCreatesLinkAndEmail() {
        Test.startTest();
        BookingFormLinkSender.testSiteUrl = SITE_URL;
        String url = BookingFormLinkSender.sendLink(booking().Id);
        Integer emails = Limits.getEmailInvocations();
        Test.stopTest();

        System.assert(url.startsWith(SITE_URL + '/BookingApplicantForm?t='), url);
        System.assertEquals(1, emails);
        Booking_Form_Link__c link = [SELECT Token__c, Status__c, Sent_To__c FROM Booking_Form_Link__c];
        System.assertEquals('Sent', link.Status__c);
        System.assertEquals('test@example.com', link.Sent_To__c);
        System.assertEquals(64, link.Token__c.length());
    }

    @isTest
    static void sendAgainCancelsEarlierLink() {
        String first = sendAndGetToken();
        String second = sendAndGetToken();
        System.assertNotEquals(first, second);
        System.assertEquals('Cancelled', [SELECT Status__c FROM Booking_Form_Link__c WHERE Token__c = :first].Status__c);
        System.assertEquals('used', BookingFormPublicController.getForm(first).status);
        System.assertEquals('open', BookingFormPublicController.getForm(second).status);
    }

    @isTest
    static void sendBlockedWhenNotBookedOrNoEmail() {
        Booking__c bk = booking();
        bk.Stage__c = 'New';
        update bk;
        BookingFormLinkSender.testSiteUrl = SITE_URL;
        try {
            BookingFormLinkSender.sendLink(bk.Id);
            System.assert(false, 'Should not send when not Booked');
        } catch (AuraHandledException e) {
            System.assert(e.getMessage().contains('Booked'), e.getMessage());
        }
        bk.Stage__c = 'Booked';
        bk.Email_ID__c = null;
        update bk;
        try {
            BookingFormLinkSender.sendLink(bk.Id);
            System.assert(false, 'Should not send without email');
        } catch (AuraHandledException e) {
            System.assert(e.getMessage().contains('Email'), e.getMessage());
        }
        System.assertEquals(0, [SELECT COUNT() FROM Booking_Form_Link__c]);
    }

    @isTest
    static void getFormReturnsDefinitionForOpenLink() {
        String token = sendAndGetToken();
        BookingFormPublicController.FormWrapper form = BookingFormPublicController.getForm(token);
        System.assertEquals('open', form.status);
        System.assertEquals(5, form.sections.size());
        System.assertEquals('Kumar', form.values.get('Full_Name__c'));
        System.assertEquals(3, form.documentTypes.size());
        System.assertEquals('invalid', BookingFormPublicController.getForm('not-a-token').status);
        System.assertEquals('invalid', BookingFormPublicController.getForm('0'.repeat(64)).status);
        System.assertEquals('invalid', BookingFormPublicController.getForm(null).status);
    }

    @isTest
    static void submitSavesBookingAndClosesLink() {
        String token = sendAndGetToken();
        Test.startTest();
        BookingFormPublicController.submitForm(token, validValues(), new List<String>{ 'primary', 'address', 'funding' });
        Test.stopTest();

        Booking__c bk = [
            SELECT Full_Name__c, PAN__c, Date_of_Birth__c, City_Town__c, Source_of_Funding__c,
                   Full_Name_secondbookingform__c
            FROM Booking__c LIMIT 1
        ];
        System.assertEquals('Kumar Rao', bk.Full_Name__c);
        System.assertEquals('ABCDE1234F', bk.PAN__c);
        System.assertEquals(Date.newInstance(1990, 5, 20), bk.Date_of_Birth__c);
        System.assertEquals('Mysuru', bk.City_Town__c);
        System.assertEquals('Self Funding', bk.Source_of_Funding__c);
        System.assertEquals(null, bk.Full_Name_secondbookingform__c, 'Co-applicant section was not enabled');

        Booking_Form_Link__c link = [SELECT Status__c, Submitted_On__c FROM Booking_Form_Link__c];
        System.assertEquals('Submitted', link.Status__c);
        System.assertNotEquals(null, link.Submitted_On__c);
        System.assertEquals('used', BookingFormPublicController.getForm(token).status);

        // One-time: a second submit with the same link is refused.
        try {
            BookingFormPublicController.submitForm(token, validValues(), new List<String>());
            System.assert(false, 'Second submit should fail');
        } catch (AuraHandledException e) {
            System.assert(e.getMessage().contains('already been used'), e.getMessage());
        }
    }

    @isTest
    static void submitRejectsBadInputAndKeepsLinkOpen() {
        String token = sendAndGetToken();
        Map<String, Object> values = (Map<String, Object>) JSON.deserializeUntyped(validValues());

        values.put('PAN__c', '12345');
        assertSubmitFails(token, values, 'PAN');
        values.put('PAN__c', 'ABCDE1234F');

        values.remove('Mobile_No__c');
        assertSubmitFails(token, values, 'required');
        values.put('Mobile_No__c', '9876543210');

        values.put('Date_of_Birth__c', String.valueOf(Date.today().addDays(5)));
        assertSubmitFails(token, values, 'future');
        values.put('Date_of_Birth__c', '1990-05-20');

        values.put('Salutation__c', 'Dr');
        assertSubmitFails(token, values, 'not allowed');
        values.put('Salutation__c', 'Mr');

        values.put('Aadhaar_No__c', '12');
        assertSubmitFails(token, values, '12 digits');
        values.remove('Aadhaar_No__c');

        values.put('Email_ID__c', 'not-an-email');
        assertSubmitFails(token, values, 'email');

        System.assertEquals('Sent', [SELECT Status__c FROM Booking_Form_Link__c].Status__c);
        System.assertEquals('Kumar', [SELECT Full_Name__c FROM Booking__c LIMIT 1].Full_Name__c);
    }

    private static void assertSubmitFails(String token, Map<String, Object> values, String expected) {
        try {
            BookingFormPublicController.submitForm(token, JSON.serialize(values), new List<String>{ 'primary' });
            System.assert(false, 'Expected failure containing: ' + expected);
        } catch (AuraHandledException e) {
            System.assert(e.getMessage().contains(expected), e.getMessage());
        }
    }

    @isTest
    static void coApplicantSavedWhenEnabled() {
        String token = sendAndGetToken();
        Map<String, Object> values = (Map<String, Object>) JSON.deserializeUntyped(validValues());
        values.put('Full_Name_secondbookingform__c', 'Asha Rao');
        values.put('PAN_secondbookingform__c', 'PQRSX9876Z');
        BookingFormPublicController.submitForm(token, JSON.serialize(values), new List<String>{ 'second' });
        Booking__c bk = [SELECT Full_Name_secondbookingform__c, PAN_secondbookingform__c FROM Booking__c LIMIT 1];
        System.assertEquals('Asha Rao', bk.Full_Name_secondbookingform__c);
        System.assertEquals('PQRSX9876Z', bk.PAN_secondbookingform__c);
    }

    @isTest
    static void uploadTagsDocumentOnBooking() {
        String token = sendAndGetToken();
        String data = EncodingUtil.base64Encode(Blob.valueOf('pan card scan'));
        Test.startTest();
        BookingFormPublicController.uploadDocument(token, 'PAN Card', 'my pan.pdf', data);
        Test.stopTest();

        ContentVersion cv = [
            SELECT Title, Document_Category__c, Document_Type__c, Object_API_Name__c, ContentDocumentId
            FROM ContentVersion WHERE Document_Type__c = 'PAN Card' LIMIT 1
        ];
        System.assertEquals('KYC Documents', cv.Document_Category__c);
        System.assertEquals('Booking__c', cv.Object_API_Name__c);
        System.assertEquals(1, [
            SELECT COUNT() FROM ContentDocumentLink
            WHERE LinkedEntityId = :booking().Id AND ContentDocumentId = :cv.ContentDocumentId
        ]);
    }

    @isTest
    static void uploadRejectsBadFilesAndClosedLinks() {
        String token = sendAndGetToken();
        String data = EncodingUtil.base64Encode(Blob.valueOf('x'));
        assertUploadFails(token, 'Driving Licence', 'a.pdf', data, 'not accepted');
        assertUploadFails(token, 'PAN Card', 'a.exe', data, 'PDF, JPG or PNG');
        assertUploadFails(token, 'PAN Card', 'a.pdf', '', 'Choose a file');
        assertUploadFails('bad', 'PAN Card', 'a.pdf', data, 'not valid');

        BookingFormPublicController.submitForm(token, validValues(), new List<String>());
        assertUploadFails(token, 'PAN Card', 'a.pdf', data, 'already been used');
        System.assertEquals(0, [SELECT COUNT() FROM ContentVersion]);
    }

    private static void assertUploadFails(String token, String type, String name, String data, String expected) {
        try {
            BookingFormPublicController.uploadDocument(token, type, name, data);
            System.assert(false, 'Expected failure containing: ' + expected);
        } catch (AuraHandledException e) {
            System.assert(e.getMessage().contains(expected), e.getMessage());
        }
    }
}