public class GallaboxBirthdayEmailHelper {

    // Sender: the company address in Org Email Setting (OrgEmailSender.apply below).

    public static List<Booking__c> sendBirthdayEmails(
        List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo> applicants,
        Set<String> processedEmails,
        Integer currentYear
    ) {
        List<Booking__c> bookingsToUpdate = new List<Booking__c>();
        List<Messaging.SingleEmailMessage> emails = new List<Messaging.SingleEmailMessage>();

        if (applicants == null || applicants.isEmpty()) {
            return bookingsToUpdate;
        }

       Date todayIst = DateTime.now().addHours(5) .addMinutes(30).dateGmt();
    
   
    

        for (GallaboxBirthdayReminderBookingBatch.ApplicantInfo applicant : applicants) {

            if (applicant.dateOfBirth == null) {
                continue;
            }

           if (applicant.dateOfBirth.month() != todayIst.month() ||
   			 applicant.dateOfBirth.day() != todayIst.day()) {
	 		   continue;
			}

            if (String.isBlank(applicant.email)) {
                continue;
            }

            String normalizedEmail = normalizeEmail(applicant.email);

            if (String.isBlank(normalizedEmail)) {
                continue;
            }

            /*
             * Same email can exist on:
             * Applicant 1
             * Applicant 2
             * Applicant 3
             * Multiple bookings
             *
             * Send only once.
             */
            if (processedEmails.contains(normalizedEmail)) {
                continue;
            }

            /*
             * If this applicant position has already received
             * birthday email in the current year, skip it.
             */
            if (applicant.lastBirthdayEmailMsgYear != null &&
                applicant.lastBirthdayEmailMsgYear.intValue() == currentYear) {
                processedEmails.add(normalizedEmail);
                continue;
            }

            processedEmails.add(normalizedEmail);

            String customerName = String.isNotBlank(applicant.fullName)
                ? applicant.fullName
                : 'Customer';

            Messaging.SingleEmailMessage email = new Messaging.SingleEmailMessage();

            email.setToAddresses(new List<String>{
                normalizedEmail
            });

            /*
             * Link the email activity to the Booking.
             */
            email.setWhatId(applicant.bookingId);
            email.setSaveAsActivity(false);   // logged on Activity Log below, never as a Task

            email.setSubject('🎉 Happy Birthday, ' + customerName + '! 🎂');

            email.setHtmlBody(
                '<html>' +
                '<body>' +
                '<p>🎉 <strong>Happy Birthday, ' + escapeHtml(customerName) + '!</strong> 🎂</p>' +

                '<p>' +
                'Wishing you a wonderful birthday and a year ahead filled with ' +
                'happiness, good health, peace, and many cherished moments with your loved ones.' +
                '</p>' +

                '<p>' +
                'May your home continue to be filled with love, laughter, and beautiful memories.' +
                '</p>' +

                '<p>Have a fantastic day!</p>' +

                '<p>' +
                'Warm wishes,<br/>' +
                '<strong>Team Sunpure Homes 🌿</strong>' +
                '</p>' +

                '</body>' +
                '</html>'
            );

            emails.add(email);
        }

        if (emails.isEmpty()) {
            return bookingsToUpdate;
        }

        OrgEmailSender.apply(emails);   // company sender (Org Email Setting)
        Messaging.SendEmailResult[] results = Messaging.sendEmail(emails, false);
        ActivityLogService.fromEmails(emails, results);

        for (Integer i = 0; i < results.size(); i++) {

            Messaging.SendEmailResult result = results[i];

            if (result.isSuccess()) {

                GallaboxBirthdayReminderBookingBatch.ApplicantInfo applicant =
                    getApplicantForEmailIndex(applicants, i, currentYear, processedEmails);

                /*
                 * We cannot reliably use the original index here after
                 * duplicate filtering, so updates are handled below.
                 */
            }
        }

        /*
         * Rebuild successful updates based on the exact email addresses
         * that were included in the email list.
         */
        Integer emailIndex = 0;

        for (GallaboxBirthdayReminderBookingBatch.ApplicantInfo applicant : applicants) {

            if (applicant.dateOfBirth == null ||
                String.isBlank(applicant.email)) {
                continue;
            }

            if (applicant.dateOfBirth.month() != todayIst.month() ||
   			 applicant.dateOfBirth.day() != todayIst.day()) {
		      continue;
			}

            String normalizedEmail = normalizeEmail(applicant.email);

            if (String.isBlank(normalizedEmail)) {
                continue;
            }

            /*
             * This applicant was not necessarily part of the email list.
             */
            if (applicant.lastBirthdayEmailMsgYear != null &&
                applicant.lastBirthdayEmailMsgYear.intValue() == currentYear) {
                continue;
            }

            /*
             * Find the email result corresponding to this applicant.
             */
            if (emailIndex >= results.size()) {
                break;
            }

            /*
             * Only the first occurrence of an email is sent.
             */
            boolean isFirstOccurrence = true;

            for (Integer previousIndex = 0; previousIndex < applicants.indexOf(applicant); previousIndex++) {
                GallaboxBirthdayReminderBookingBatch.ApplicantInfo previousApplicant =
                    applicants[previousIndex];

                if (String.isNotBlank(previousApplicant.email) &&
                    normalizeEmail(previousApplicant.email) == normalizedEmail) {
                    isFirstOccurrence = false;
                    break;
                }
            }

            if (!isFirstOccurrence) {
                continue;
            }

            Messaging.SendEmailResult result = results[emailIndex];
            emailIndex++;

            if (!result.isSuccess()) {
                continue;
            }

            Booking__c bookingUpdate = new Booking__c(
                Id = applicant.bookingId
            );

            if (applicant.applicantNumber == 1) {
                bookingUpdate.Last_Birthday_Email_Msg_Year_Applicant_1__c = currentYear;
            } else if (applicant.applicantNumber == 2) {
                bookingUpdate.Last_Birthday_Email_Msg_Year_Applicant_2__c = currentYear;
            } else if (applicant.applicantNumber == 3) {
                bookingUpdate.Last_Birthday_Email_Msg_Year_Applicant_3__c = currentYear;
            }

            bookingsToUpdate.add(bookingUpdate);
        }

        return bookingsToUpdate;
    }

    private static String normalizeEmail(String email) {
        if (String.isBlank(email)) {
            return null;
        }

        return email.trim().toLowerCase();
    }

    private static String escapeHtml(String value) {
        if (value == null) {
            return '';
        }

        return value
            .replace('&', '&amp;')
            .replace('<', '&lt;')
            .replace('>', '&gt;')
            .replace('"', '&quot;')
            .replace('\'', '&#39;');
    }

    private static GallaboxBirthdayReminderBookingBatch.ApplicantInfo getApplicantForEmailIndex(
        List<GallaboxBirthdayReminderBookingBatch.ApplicantInfo> applicants,
        Integer indexNumber,
        Integer currentYear,
        Set<String> processedEmails
    ) {
        return null;
    }
}