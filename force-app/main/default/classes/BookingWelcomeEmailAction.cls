public class BookingWelcomeEmailAction {

    @InvocableMethod(label='Send Welcome Email with Brochure'
                     description='Sends welcome email with Rare Earth PDF brochure')
    public static void sendWelcomeEmail(List<Request> requests) {

        List<ContentVersion> cvList = [
            SELECT VersionData, Title
            FROM ContentVersion
            WHERE Title = 'Rare Earth-Final Brochure (Compressed)'
            AND IsLatest = true
            LIMIT 1
        ];
        ContentVersion cv = cvList.isEmpty() ? null : cvList[0];

        for (Request req : requests) {

            if (String.isBlank(req.recipientEmail)) continue;

            Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
            mail.setToAddresses(new List<String>{ req.recipientEmail });
            mail.setSubject('Rare Earth Booking Confirmed');
            mail.setHtmlBody(buildEmailBody(req.customerName)); // ← uses customerName now

            if (cv != null) {
                Messaging.EmailFileAttachment attachment = new Messaging.EmailFileAttachment();
                attachment.setFileName('Rare_Earth_Brochure.pdf');
                attachment.setBody(cv.VersionData);
                attachment.setContentType('application/pdf');
                mail.setFileAttachments(
                    new List<Messaging.EmailFileAttachment>{ attachment }
                );
            }

            if (req.ownerUserId != null) {
                mail.setTargetObjectId(req.ownerUserId);
            }
            mail.setSaveAsActivity(false);

            OrgEmailSender.apply(mail);   // company sender (Org Email Setting)
            Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ mail });
        }
    }

    private static String buildEmailBody(String customerName) {
        String name = String.isBlank(customerName) ? 'Valued Customer' : customerName;
        return '<div style="font-family: Arial, sans-serif; max-width: 600px; color: #333;">'
            + '<h2 style="color: #5a7a5a;">Rare Earth Booking Confirmed</h2>'
            + '<p>Dear ' + name + ',</p>'
            + '<p>Thank you for your booking! We are thrilled to welcome you to '
            + '<strong>Rare Earth by Sunpure Homes</strong> — Exclusive Premium Plots in Mysuru.</p>'
            + '<p>Please find our brochure attached to explore everything Rare Earth has to offer.</p>'
            + '<br/>'
            + '<p style="color: #888; font-size: 12px;">— Team Sunpure Homes</p>'
            + '</div>';
    }

    public class Request {
        @InvocableVariable(required=true  label='Recipient Email')
        public String recipientEmail;

        // ✅ Renamed to customerName, mapped to Full_Name__c in Flow
        // required=false because auto-number Name field is null at Flow trigger time
        @InvocableVariable(required=false label='Customer Name')
        public String customerName;

        @InvocableVariable(required=false label='Booking Record Id')
        public Id bookingId;

        @InvocableVariable(required=false label='Owner User Id')
        public Id ownerUserId;
    }
}