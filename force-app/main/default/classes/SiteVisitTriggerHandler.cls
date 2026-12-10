public class SiteVisitTriggerHandler {
    public static void updateFeedbackDetails(List<Site_Visit__c> siteVisits, Map<Id, Site_Visit__c> oldMap) {
        String baseUrl = System.Label.Site_Visit_Feedback_Base_URL;

        for (Site_Visit__c siteVisit : siteVisits) {
            Site_Visit__c oldSiteVisit = oldMap.get(siteVisit.Id);

            if (siteVisit.Status__c == 'Completed' && oldSiteVisit.Status__c != 'Completed') {
                // One feedback form (siteVisitFeedbackForm) for First Visit and Revisit
                if (siteVisit.Visit_Type__c == 'First Visit' || siteVisit.Visit_Type__c == 'Revisit') {
                    siteVisit.Feedback_URL__c = baseUrl + '/customerfeedbackform/?recordId=' + siteVisit.Id;
                }

                siteVisit.Feedback_Sent_Date__c = System.now();
            }
        }
    }

    /**
     * Before insert: a new visit never carries attendance or QR values (e.g. a cloned visit);
     * it gets its own new QR pass (QrCodeService).
     */
    public static void prepareNew(List<Site_Visit__c> visits) {
        for (Site_Visit__c v : visits) {
            v.Customer_Check_In__c = null;
            v.Check_Out_Due__c = null;
            v.Completed_By_Scan__c = false;
            v.Scanned_At__c = null;
            v.Customer_Checked_Out__c = null;
            v.Customer_Visit_Status__c = null;
            v.QR_Last_Scan_Id__c = null;
            v.QR_Token_Hash__c = null;
            v.QR_Code_Image_URL__c = null;
        }
        QrCodeService.assign(visits);
    }

    /**
     * Before update: Check In / Check Out / Customer Visit Status / QR fields change only through the
     * Site Visit Scanner (any other edit, API, Data Loader or flow is refused), and a visit whose
     * customer has checked in cannot be rescheduled (complete or cancel it instead).
     */
    public static void guardScannerFields(List<Site_Visit__c> visits, Map<Id, Site_Visit__c> oldMap) {
        resetRemindersOnNewDate(visits, oldMap);
        if (SiteVisitCheckInService.scannerUpdate) return;
        String rescheduled = SiteVisitNotificationService.setting().Rescheduled_Status__c;
        for (Site_Visit__c v : visits) {
            Site_Visit__c old = oldMap.get(v.Id);
            if (v.Customer_Check_In__c != old.Customer_Check_In__c
                    || v.Check_Out_Due__c != old.Check_Out_Due__c
                    || v.Completed_By_Scan__c != old.Completed_By_Scan__c
                    || v.Scanned_At__c != old.Scanned_At__c
                    || v.Customer_Checked_Out__c != old.Customer_Checked_Out__c
                    || v.Customer_Visit_Status__c != old.Customer_Visit_Status__c
                    || v.QR_Last_Scan_Id__c != old.QR_Last_Scan_Id__c
                    || v.QR_Token_Hash__c != old.QR_Token_Hash__c
                    || v.QR_Code_Image_URL__c != old.QR_Code_Image_URL__c) {
                v.addError(System.Label.SV_Scan_Locked_Fields);
                continue;
            }
            Boolean reschedule = (v.Status__c != old.Status__c && v.Status__c == rescheduled)
                || v.Scheduled_Date_Time__c != old.Scheduled_Date_Time__c
                || v.Re_scheduled_Date_Time__c != old.Re_scheduled_Date_Time__c;
            if (reschedule && old.Customer_Check_In__c != null && old.Customer_Checked_Out__c == null) {
                v.addError(System.Label.SV_Scan_Reschedule_Blocked);
            }
        }
    }

    /**
     * BRD 6.2: a re-schedule edits the same visit. A new date starts the customer reminders again
     * (1 day / 3 hours / 1 hour before the new date).
     */
    private static void resetRemindersOnNewDate(List<Site_Visit__c> visits, Map<Id, Site_Visit__c> oldMap) {
        for (Site_Visit__c v : visits) {
            if (v.Scheduled_Date_Time__c != oldMap.get(v.Id).Scheduled_Date_Time__c) {
                v.Reminder_1_Day_Sent__c = false;
                v.Reminder_3_Hour_Sent__c = false;
                v.Reminder_1_Hour_Sent__c = false;
            }
        }
    }
}