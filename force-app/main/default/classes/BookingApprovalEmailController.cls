public class BookingApprovalEmailController {

    @InvocableMethod(label='Send Booking Approval Email' description='Sends approval email with PDFs')
    public static void sendApprovalEmailInvocable(List<Id> bookingIds) {
        List<Booking__c> bookings = [
            SELECT Id, Name, Full_Name__c, Email_ID__c,
                   Quote__c, Unit__r.Name, Unit__r.Project_Type__c,
                   Project__r.Name, Booking_Form_Submitted__c
            FROM Booking__c
            WHERE Id IN :bookingIds
        ];
        sendApprovalEmail(bookings);
    }

    public static void sendApprovalEmail(List<Booking__c> bookings) {

        for (Booking__c booking : bookings) {

            List<Messaging.EmailFileAttachment> attachments = 
                new List<Messaging.EmailFileAttachment>();

            // 1. Booking Form PDF from ContentVersion
            List<ContentVersion> cvs = [
                SELECT Id, Title, VersionData
                FROM ContentVersion
                WHERE FirstPublishLocationId = :booking.Id
                AND Title LIKE 'BookingForm_%'
                ORDER BY CreatedDate DESC
                LIMIT 1
            ];

            if (!cvs.isEmpty()) {
                Messaging.EmailFileAttachment bookingAttach = 
                    new Messaging.EmailFileAttachment();
                bookingAttach.setFileName(cvs[0].Title);
                bookingAttach.setBody(cvs[0].VersionData);
                bookingAttach.setContentType('application/pdf');
                attachments.add(bookingAttach);
            }

            // 2. Quote PDF — Project Type based VF page
         // 2. Quote PDF — from ContentVersion (saved via Save Quote button)
if (booking.Quote__c != null) {
    List<ContentVersion> quoteCvs = [
        SELECT Id, Title, VersionData
        FROM ContentVersion
        WHERE FirstPublishLocationId = :booking.Quote__c
        AND Title LIKE 'Quote_%'
        ORDER BY CreatedDate DESC
        LIMIT 1
    ];

    if (!quoteCvs.isEmpty()) {
        Messaging.EmailFileAttachment quoteAttach = 
            new Messaging.EmailFileAttachment();
        quoteAttach.setFileName(quoteCvs[0].Title + '.pdf');
        quoteAttach.setBody(quoteCvs[0].VersionData);
        quoteAttach.setContentType('application/pdf');
        attachments.add(quoteAttach);
    }
}

            // 3. Send Approval Email
            Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
            // mail.setToAddresses(new List<String>{ 'yashaswinibudalmat@gmail.com' });
                        mail.setToAddresses(new List<String>{ 'yashaswinibudalmat@gmail.com','srinivasa@sunpure.in' });

            mail.setSubject('Booking Form Submitted – Approval Required | ' + booking.Name);
            mail.setHtmlBody(
                '<div style="font-family: Arial, sans-serif; max-width: 600px; margin: 0 auto; padding: 20px;">' +

                '<div style="background-color: #C9A44A; padding: 15px; text-align: center;">' +
                '<h2 style="color: #4E3320; margin: 0;">SUNPURE HOMES</h2>' +
                '<p style="color: #4E3320; margin: 5px 0 0 0;">Booking Approval Request</p>' +
                '</div>' +

                '<div style="padding: 30px; background-color: #ffffff; border: 1px solid #DDD5C8;">' +
                '<p style="color: #2C1A0E; font-size: 15px;">Dear Srinivasa,</p>' +

                '<p style="color: #2C1A0E;">A new booking form has been submitted and requires your approval.</p>' +

                '<div style="background-color: #F4EDE3; padding: 15px; border-left: 4px solid #C9A44A; margin: 20px 0;">' +
                '<h3 style="color: #4E3320; margin: 0 0 10px 0;">Booking Details</h3>' +
                '<table style="width: 100%; border-collapse: collapse;">' +
                '<tr><td style="color: #786450; padding: 5px 0; width: 40%;"><b>Booking Number</b></td>' +
                '<td style="color: #2C1A0E; padding: 5px 0;">: ' + booking.Name + '</td></tr>' +
                '<tr><td style="color: #786450; padding: 5px 0;"><b>Applicant Name</b></td>' +
                '<td style="color: #2C1A0E; padding: 5px 0;">: ' + booking.Full_Name__c + '</td></tr>' +
                '<tr><td style="color: #786450; padding: 5px 0;"><b>Project</b></td>' +
                '<td style="color: #2C1A0E; padding: 5px 0;">: ' + (booking.Project__r != null ? booking.Project__r.Name : '') + '</td></tr>' +
                '<tr><td style="color: #786450; padding: 5px 0;"><b>Unit</b></td>' +
                '<td style="color: #2C1A0E; padding: 5px 0;">: ' + (booking.Unit__r != null ? booking.Unit__r.Name : '') + '</td></tr>' +
                '</table>' +
                '</div>' +

                '<p style="color: #2C1A0E;">Please find attached:</p>' +
                '<ul style="color: #2C1A0E;">' +
                '<li>&#128196; Booking Application Form</li>' +
                '<li>&#128196; Quote Details</li>' +
                '</ul>' +

                '<p style="color: #2C1A0E;">Kindly review and approve at the earliest.</p>' +

                '<br/>' +
                '<p style="color: #2C1A0E;">Regards,<br/>' +
                '<b>Sunpure Homes</b><br/>' +
                '<span style="color: #786450;">www.sunpurehomes.com</span></p>' +
                '</div>' +

                '<div style="background-color: #4E3320; padding: 10px; text-align: center;">' +
                '<p style="color: #C9A44A; margin: 0; font-size: 12px;">&#169; Sunpure Homes | www.sunpurehomes.com</p>' +
                '</div>' +

                '</div>'
            );
            mail.setFileAttachments(attachments);
            OrgEmailSender.apply(mail);   // company sender (Org Email Setting)
            Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ mail });
        }
    }
}