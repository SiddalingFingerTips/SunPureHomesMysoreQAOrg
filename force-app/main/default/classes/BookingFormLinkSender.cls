/**
 * BRD 9.4: the CRM Executive sends the Booking Form link to the customer from the Booking.
 *
 * Each call creates a Booking_Form_Link__c with a new random token and emails the customer a
 * public link. The link works once: it closes when the customer submits the form. Sending a
 * new link cancels any earlier link for the Booking that was not used.
 *
 * Internal users only. The public site uses BookingFormPublicController.
 */
public with sharing class BookingFormLinkSender {

    public static final String SITE_NAME = 'Integrations';
    public static final String PAGE_NAME = 'BookingApplicantForm';

    @TestVisible
    private static String testSiteUrl;

    @AuraEnabled
    public static String sendLink(Id bookingId) {
        try {
            return send(bookingId);
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw error('Could not send the Booking Form link: ' + e.getMessage());
        }
    }

    private static String send(Id bookingId) {
        List<Booking__c> bookings = [
            SELECT Id, Name, Stage__c, Full_Name__c, Email_ID__c,
                   Project__r.Name, Unit__r.Name
            FROM Booking__c WHERE Id = :bookingId LIMIT 1
        ];
        if (bookings.isEmpty()) {
            throw error('Booking not found.');
        }
        Booking__c bk = bookings[0];
        if (bk.Stage__c != 'Booked') {
            throw error('The Booking Form link can be sent only when the Booking stage is Booked.');
        }
        if (String.isBlank(bk.Email_ID__c)) {
            throw error('Enter the customer Email ID on the Booking before sending the link.');
        }

        String baseUrl = siteBaseUrl();

        // A new link replaces any earlier link that was not used.
        List<Booking_Form_Link__c> open = [
            SELECT Id FROM Booking_Form_Link__c
            WHERE Booking__c = :bk.Id AND Status__c = 'Sent'
        ];
        for (Booking_Form_Link__c l : open) {
            l.Status__c = 'Cancelled';
        }
        update open;

        String token = EncodingUtil.convertToHex(Crypto.generateAesKey(256));
        insert new Booking_Form_Link__c(
            Booking__c = bk.Id,
            Token__c = token,
            Status__c = 'Sent',
            Sent_To__c = bk.Email_ID__c
        );

        String url = baseUrl + '/' + PAGE_NAME + '?t=' + token;
        sendEmail(bk, url);
        return url;
    }

    private static String siteBaseUrl() {
        if (Test.isRunningTest() && testSiteUrl != null) {
            return testSiteUrl;
        }
        List<Site> sites = [SELECT Id FROM Site WHERE Name = :SITE_NAME AND Status = 'Active' LIMIT 1];
        if (sites.isEmpty()) {
            throw error('The public site that hosts the Booking Form (Integrations) is not active. Ask your administrator to activate it.');
        }
        List<SiteDetail> details = [SELECT SecureUrl FROM SiteDetail WHERE DurableId = :sites[0].Id LIMIT 1];
        if (details.isEmpty() || String.isBlank(details[0].SecureUrl)) {
            throw error('The public Booking Form site has no address yet.');
        }
        return details[0].SecureUrl.removeEnd('/');
    }

    private static void sendEmail(Booking__c bk, String url) {
        String name = String.isBlank(bk.Full_Name__c) ? 'Customer' : bk.Full_Name__c.escapeHtml4();
        String project = bk.Project__r == null ? '' : bk.Project__r.Name;
        String unit = bk.Unit__r == null ? '' : bk.Unit__r.Name;
        String about = '';
        if (String.isNotBlank(project)) {
            about = ' for ' + project.escapeHtml4() + (String.isBlank(unit) ? '' : ', unit ' + unit.escapeHtml4());
        }

        String body = '<p>Dear ' + name + ',</p>'
            + '<p>Thank you for your booking' + about + '. Please fill in the applicant details '
            + 'and upload your KYC documents using the link below.</p>'
            + '<p><a href="' + url + '">Open the Booking Form</a></p>'
            + '<p>This link can be used only once. If it does not open, copy this address into '
            + 'your browser:<br/>' + url + '</p>'
            + '<p>Regards,<br/>Sunpure Homes</p>';

        Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
        mail.setToAddresses(new List<String>{ bk.Email_ID__c });
        mail.setSubject('Sunpure Homes - Booking Form for ' + bk.Name);
        mail.setHtmlBody(body);
        mail.setSaveAsActivity(false);
        Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ mail });
    }

    private static AuraHandledException error(String message) {
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }
}