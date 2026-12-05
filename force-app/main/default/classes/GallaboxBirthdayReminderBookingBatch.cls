public class GallaboxBirthdayReminderBookingBatch implements Database.Batchable<SObject>, Database.AllowsCallouts, Database.Stateful {

    public class ApplicantInfo {
        public Integer applicantNumber;
        public String fullName;
        public String mobile;
        public String email;
        public Date dateOfBirth;
        public Decimal lastBirthdayMsgYear;
        public Decimal lastBirthdayEmailMsgYear;
        public Id bookingId;

        public ApplicantInfo(
            Integer applicantNumber,
            String fullName,
            String mobile,
            String email,
            Date dateOfBirth,
            Decimal lastBirthdayMsgYear,
            Decimal lastBirthdayEmailMsgYear,
            Id bookingId
        ) {
            this.applicantNumber = applicantNumber;
            this.fullName = fullName;
            this.mobile = mobile;
            this.email = email;
            this.dateOfBirth = dateOfBirth;
            this.lastBirthdayMsgYear = lastBirthdayMsgYear;
            this.lastBirthdayEmailMsgYear = lastBirthdayEmailMsgYear;
            this.bookingId = bookingId;
        }
    }

    private Set<String> processedMobiles = new Set<String>();
    private Set<String> processedEmails = new Set<String>();

    public Database.QueryLocator start(Database.BatchableContext bc) {
        Date todayIst = DateTime.now().addHours(5).addMinutes(30).dateGmt();
        Integer targetMonth = todayIst.month();
        Integer targetDay = todayIst.day();

        return Database.getQueryLocator([
            SELECT
                Id,
                CreatedDate,

                // 1st Applicant
                Full_Name__c,
                Mobile_No__c,
                Date_of_Birth__c,
                Last_Birthday_Msg_Year__c,
                Email_ID__c,
                Last_Birthday_Email_Msg_Year_Applicant_1__c,

                // 2nd Applicant
                Full_Name_secondbookingform__c,
                Mobile_No_secondbookingform__c,
                Date_of_Birth_secondbookingform__c,
                Last_Birthday_Msg_Year_Secondbookingform__c,
                E_mail_ID_secondbookingform__c,
                Last_Birthday_Email_Msg_Year_Applicant_2__c,

                // 3rd Applicant
                Full_Name_thirdbookingform__c,
                Mobile_No_thirdbookingform__c,
                Date_of_Birth_thirdbookingform__c,
                Last_Birthday_Msg_Year_Thirdbookingform__c,
                E_mail_ID_thirdbookingform__c,
                Last_Birthday_Email_Msg_Year_Applicant_3__c

            FROM Booking__c
            WHERE Stage__c = 'Booked'
            AND (
                (
                    Date_of_Birth__c != null
                    AND CALENDAR_MONTH(Date_of_Birth__c) = :targetMonth
                    AND DAY_IN_MONTH(Date_of_Birth__c) = :targetDay
                )
                OR (
                    Date_of_Birth_secondbookingform__c != null
                    AND CALENDAR_MONTH(Date_of_Birth_secondbookingform__c) = :targetMonth
                    AND DAY_IN_MONTH(Date_of_Birth_secondbookingform__c) = :targetDay
                )
                OR (
                    Date_of_Birth_thirdbookingform__c != null
                    AND CALENDAR_MONTH(Date_of_Birth_thirdbookingform__c) = :targetMonth
                    AND DAY_IN_MONTH(Date_of_Birth_thirdbookingform__c) = :targetDay
                )
            )
            ORDER BY CreatedDate ASC
        ]);
    }

    public void execute(Database.BatchableContext bc, List<SObject> scope) {
        List<Whatsapp_Log__c> errorLogs = new List<Whatsapp_Log__c>();
        Map<Id, Booking__c> bookingsToUpdate = new Map<Id, Booking__c>();
        List<ApplicantInfo> applicants = new List<ApplicantInfo>();

        Date todayIst = DateTime.now().addHours(5).addMinutes(30).dateGmt();
        Integer currentYear = todayIst.year();

        for (SObject record : scope) {
            Booking__c booking = (Booking__c) record;

            List<ApplicantInfo> bookingApplicants = new List<ApplicantInfo>{
                new ApplicantInfo(
                    1,
                    booking.Full_Name__c,
                    booking.Mobile_No__c,
                    booking.Email_ID__c,
                    booking.Date_of_Birth__c,
                    booking.Last_Birthday_Msg_Year__c,
                    booking.Last_Birthday_Email_Msg_Year_Applicant_1__c,
                    booking.Id
                ),
                new ApplicantInfo(
                    2,
                    booking.Full_Name_secondbookingform__c,
                    booking.Mobile_No_secondbookingform__c,
                    booking.E_mail_ID_secondbookingform__c,
                    booking.Date_of_Birth_secondbookingform__c,
                    booking.Last_Birthday_Msg_Year_Secondbookingform__c,
                    booking.Last_Birthday_Email_Msg_Year_Applicant_2__c,
                    booking.Id
                ),
                new ApplicantInfo(
                    3,
                    booking.Full_Name_thirdbookingform__c,
                    booking.Mobile_No_thirdbookingform__c,
                    booking.E_mail_ID_thirdbookingform__c,
                    booking.Date_of_Birth_thirdbookingform__c,
                    booking.Last_Birthday_Msg_Year_Thirdbookingform__c,
                    booking.Last_Birthday_Email_Msg_Year_Applicant_3__c,
                    booking.Id
                )
            };

            applicants.addAll(bookingApplicants);

            for (ApplicantInfo applicant : bookingApplicants) {
                if (applicant.dateOfBirth == null || String.isBlank(applicant.mobile)) {
                    continue;
                }

               if (applicant.dateOfBirth.month() != todayIst.month() ||
    				applicant.dateOfBirth.day() != todayIst.day()) {
   				 continue;
				}

                String normalizedMobile = normalizeMobile(applicant.mobile);

                if (String.isBlank(normalizedMobile) || processedMobiles.contains(normalizedMobile)) {
                    continue;
                }

                processedMobiles.add(normalizedMobile);

                if (applicant.lastBirthdayMsgYear != null &&
                    applicant.lastBirthdayMsgYear.intValue() == currentYear) {
                    continue;
                }

                String custName = String.isNotBlank(applicant.fullName)
                    ? applicant.fullName
                    : 'Customer';

                Whatsapp_Log__c log = GallaboxAPIHelper.sendTemplate(
                    'birthday_message',
                    custName,
                    applicant.mobile,
                    new Map<String, String>{
                        'Customer_Name' => custName
                    },
                    booking.Id
                );

                if (log != null) {
                    errorLogs.add(log);
                } else {
                    Booking__c bookingUpdate = bookingsToUpdate.containsKey(booking.Id)
                        ? bookingsToUpdate.get(booking.Id)
                        : new Booking__c(Id = booking.Id);

                    if (applicant.applicantNumber == 1) {
                        bookingUpdate.Last_Birthday_Msg_Year__c = currentYear;
                    } else if (applicant.applicantNumber == 2) {
                        bookingUpdate.Last_Birthday_Msg_Year_Secondbookingform__c = currentYear;
                    } else if (applicant.applicantNumber == 3) {
                        bookingUpdate.Last_Birthday_Msg_Year_Thirdbookingform__c = currentYear;
                    }

                    bookingsToUpdate.put(booking.Id, bookingUpdate);
                }
            }
        }

        /*
         * Send Birthday Emails
         */
        List<Booking__c> emailBookingUpdates =
            GallaboxBirthdayEmailHelper.sendBirthdayEmails(
                applicants,
                processedEmails,
                currentYear
            );

        for (Booking__c bookingUpdate : emailBookingUpdates) {
            if (bookingsToUpdate.containsKey(bookingUpdate.Id)) {
                Booking__c existingUpdate = bookingsToUpdate.get(bookingUpdate.Id);

                if (bookingUpdate.Last_Birthday_Email_Msg_Year_Applicant_1__c != null) {
                    existingUpdate.Last_Birthday_Email_Msg_Year_Applicant_1__c =
                        bookingUpdate.Last_Birthday_Email_Msg_Year_Applicant_1__c;
                }

                if (bookingUpdate.Last_Birthday_Email_Msg_Year_Applicant_2__c != null) {
                    existingUpdate.Last_Birthday_Email_Msg_Year_Applicant_2__c =
                        bookingUpdate.Last_Birthday_Email_Msg_Year_Applicant_2__c;
                }

                if (bookingUpdate.Last_Birthday_Email_Msg_Year_Applicant_3__c != null) {
                    existingUpdate.Last_Birthday_Email_Msg_Year_Applicant_3__c =
                        bookingUpdate.Last_Birthday_Email_Msg_Year_Applicant_3__c;
                }
            } else {
                bookingsToUpdate.put(bookingUpdate.Id, bookingUpdate);
            }
        }

        if (!errorLogs.isEmpty()) {
            Database.insert(errorLogs, false);
        }

        if (!bookingsToUpdate.isEmpty()) {
            Database.update(bookingsToUpdate.values(), false);
        }
    }

    public void finish(Database.BatchableContext bc) {
    }

    private static String normalizeMobile(String phone) {
        if (String.isBlank(phone)) {
            return null;
        }

        String digitsOnly = phone.replaceAll('[^0-9]', '');

        if (String.isBlank(digitsOnly)) {
            return null;
        }

        return digitsOnly;
    }
}