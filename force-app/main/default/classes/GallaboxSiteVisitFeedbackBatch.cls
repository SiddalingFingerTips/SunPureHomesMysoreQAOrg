public class GallaboxSiteVisitFeedbackBatch implements Database.Batchable<SObject>, Database.AllowsCallouts {

    private static final Integer HALF_WINDOW = 30; // minutes, matches hourly scheduler cadence

    private static final Integer MIN_30MIN     = 30;
    private static final Integer MIN_NEXT_DAY  = 24 * 60;      // 1440
    private static final Integer MIN_FINAL     = 3 * 24 * 60;  // 4320

    public Database.QueryLocator start(Database.BatchableContext bc) {
        DateTime rangeStart = DateTime.now().addMinutes(-(MIN_FINAL + HALF_WINDOW));
        DateTime rangeEnd   = DateTime.now().addMinutes(-(MIN_30MIN - HALF_WINDOW));

        System.debug('=== [START] Query window ===');
        System.debug('rangeStart: ' + rangeStart + ' | rangeEnd: ' + rangeEnd);

        return Database.getQueryLocator([
            SELECT Id, Completed_Date_Time__c, Visit_Type__c, Feedback_Submitted__c,
                   Feedback_30Min_Sent__c, Feedback_NextDay_Sent__c, Feedback_Final_Sent__c,Feedback_URL__c ,
                   Lead__r.FirstName, Lead__r.LastName, Lead__r.MobilePhone, Lead__r.Phone,Project__r.Name    
            FROM Site_Visit__c
            WHERE Status__c = 'Completed'
            AND Lead__c != null
            AND Completed_Date_Time__c >= :rangeStart
            AND Completed_Date_Time__c <= :rangeEnd
            AND (Feedback_30Min_Sent__c = false
                 OR (Feedback_NextDay_Sent__c = false AND Feedback_Submitted__c = false)
                 OR (Feedback_Final_Sent__c = false AND Feedback_Submitted__c = false))
        ]);
    }

    public void execute(Database.BatchableContext bc, List<Site_Visit__c> scope) {
        List<Whatsapp_Log__c> errorLogs = new List<Whatsapp_Log__c>();
        List<Site_Visit__c> toUpdate = new List<Site_Visit__c>();
        DateTime now = DateTime.now();

        System.debug('=== [EXECUTE] Batch scope size: ' + scope.size() + ' ===');

        for (Site_Visit__c sv : scope) {

            System.debug('--- Processing Site_Visit Id: ' + sv.Id + ' ---');
            System.debug('Completed_Date_Time__c: ' + sv.Completed_Date_Time__c
                        + ' | Visit_Type__c: ' + sv.Visit_Type__c
                        + ' | Feedback_Submitted__c: ' + sv.Feedback_Submitted__c
                        + ' | 30Min_Sent: ' + sv.Feedback_30Min_Sent__c
                        + ' | NextDay_Sent: ' + sv.Feedback_NextDay_Sent__c
                        + ' | Final_Sent: ' + sv.Feedback_Final_Sent__c);

            String phone = String.isNotBlank(sv.Lead__r.MobilePhone) ? sv.Lead__r.MobilePhone : sv.Lead__r.Phone;
            if (String.isBlank(phone)) {
                System.debug('SKIPPED (blank phone) for Site_Visit Id: ' + sv.Id);
                continue;
            }

            String custName = String.isNotBlank(sv.Lead__r.FirstName)
                              ? sv.Lead__r.FirstName + ' ' + sv.Lead__r.LastName : sv.Lead__r.LastName;
            String projectName = sv.Project__r != null && String.isNotBlank(sv.Project__r.Name)
                                 ? sv.Project__r.Name : 'our project';
                                        
            String feedbackUrl = String.isNotBlank(sv.Feedback_URL__c) ? sv.Feedback_URL__c : ' ';

            Boolean isRevisit = (sv.Visit_Type__c == 'Re-Visit');
            Long minutesSinceVisit = (now.getTime() - sv.Completed_Date_Time__c.getTime()) / (1000 * 60);

            System.debug('phone: ' + phone + ' | custName: ' + custName + ' | isRevisit: ' + isRevisit
                        + ' | minutesSinceVisit: ' + minutesSinceVisit);

            Site_Visit__c updateRow = null;

            // ---------- 30 MINUTES AFTER VISIT ----------
            System.debug('[SECTION: 30-MIN] eligible window: '
                        + (MIN_30MIN - HALF_WINDOW) + ' to ' + (MIN_30MIN + HALF_WINDOW)
                        + ' | already sent: ' + sv.Feedback_30Min_Sent__c);

            if (!sv.Feedback_30Min_Sent__c
                && minutesSinceVisit >= (MIN_30MIN - HALF_WINDOW)
                && minutesSinceVisit < (MIN_30MIN + HALF_WINDOW)) {

                System.debug('[SECTION: 30-MIN] MATCHED — sending for Site_Visit Id: ' + sv.Id);

                String templateName = isRevisit
                    ? 're_visit__30_minutes_after_site_visit'
                    : 'site_visit___feedback_form__30_minutes_after_site_visit_';

                System.debug('[SECTION: 30-MIN] template: ' + templateName);

                Whatsapp_Log__c log = GallaboxAPIHelper.sendTemplate(
                    templateName, custName, phone,
                    new Map<String, String>{
                        'Customer_Name'        => custName,
                        'Project_Name'         => projectName,
                        'Share_Your_Feedback'  => feedbackUrl
                    },
                    sv.Id
                );
                if (log != null) {
                    System.debug('[SECTION: 30-MIN] FAILED for Site_Visit Id: ' + sv.Id + ' | error: ' + log.Error_Message__c);
                    errorLogs.add(log);
                } else {
                    System.debug('[SECTION: 30-MIN] SUCCESS for Site_Visit Id: ' + sv.Id);
                    updateRow = (updateRow == null) ? new Site_Visit__c(Id = sv.Id) : updateRow;
                    updateRow.Feedback_30Min_Sent__c = true;
                }
            } else {
                System.debug('[SECTION: 30-MIN] SKIPPED for Site_Visit Id: ' + sv.Id);
            }

            // ---------- NEXT DAY (only if not submitted) ----------
            System.debug('[SECTION: NEXT-DAY] eligible window: '
                        + (MIN_NEXT_DAY - HALF_WINDOW) + ' to ' + (MIN_NEXT_DAY + HALF_WINDOW)
                        + ' | already sent: ' + sv.Feedback_NextDay_Sent__c
                        + ' | feedback submitted: ' + sv.Feedback_Submitted__c);

            if (!sv.Feedback_Submitted__c
                && !sv.Feedback_NextDay_Sent__c
                && minutesSinceVisit >= (MIN_NEXT_DAY - HALF_WINDOW)
                && minutesSinceVisit < (MIN_NEXT_DAY + HALF_WINDOW)) {

                System.debug('[SECTION: NEXT-DAY] MATCHED — sending for Site_Visit Id: ' + sv.Id);

                String templateName = isRevisit
                    ? 're_visit_next_day___only_if_the_form_is_not_submitted'
                    : 'reminder__next_day___only_if_the_form_is_not_submitted';

                System.debug('[SECTION: NEXT-DAY] template: ' + templateName);

                Whatsapp_Log__c log = GallaboxAPIHelper.sendTemplate(
                    templateName, custName, phone,
                    new Map<String, String>{
                        'Customer_Name'        => custName,
                        'Project_Name'         => projectName,
                        'Share_Your_Feedback'  => feedbackUrl
                    },
                    sv.Id
                );
                if (log != null) {
                    System.debug('[SECTION: NEXT-DAY] FAILED for Site_Visit Id: ' + sv.Id + ' | error: ' + log.Error_Message__c);
                    errorLogs.add(log);
                } else {
                    System.debug('[SECTION: NEXT-DAY] SUCCESS for Site_Visit Id: ' + sv.Id);
                    updateRow = (updateRow == null) ? new Site_Visit__c(Id = sv.Id) : updateRow;
                    updateRow.Feedback_NextDay_Sent__c = true;
                }
            } else {
                System.debug('[SECTION: NEXT-DAY] SKIPPED for Site_Visit Id: ' + sv.Id);
            }

            // ---------- FINAL REMINDER, 3 DAYS LATER (only if not submitted) ----------
            System.debug('[SECTION: FINAL] eligible window: '
                        + (MIN_FINAL - HALF_WINDOW) + ' to ' + (MIN_FINAL + HALF_WINDOW)
                        + ' | already sent: ' + sv.Feedback_Final_Sent__c
                        + ' | feedback submitted: ' + sv.Feedback_Submitted__c);

            if (!sv.Feedback_Submitted__c
                && !sv.Feedback_Final_Sent__c
                && minutesSinceVisit >= (MIN_FINAL - HALF_WINDOW)
                && minutesSinceVisit < (MIN_FINAL + HALF_WINDOW)) {

                System.debug('[SECTION: FINAL] MATCHED — sending for Site_Visit Id: ' + sv.Id);

                String templateName = isRevisit
                    ? 'revisit_final_reminder__3_days_later'
                    : 'final_reminder___3_days_later';

                System.debug('[SECTION: FINAL] template: ' + templateName);

                Whatsapp_Log__c log = GallaboxAPIHelper.sendTemplate(
                    templateName, custName, phone,
                    new Map<String, String>{
                        'Customer_Name'        => custName,
                        'Project_Name'         => projectName,
                        'Share_Your_Feedback'  => feedbackUrl
                    },
                    sv.Id
                );
                if (log != null) {
                    System.debug('[SECTION: FINAL] FAILED for Site_Visit Id: ' + sv.Id + ' | error: ' + log.Error_Message__c);
                    errorLogs.add(log);
                } else {
                    System.debug('[SECTION: FINAL] SUCCESS for Site_Visit Id: ' + sv.Id);
                    updateRow = (updateRow == null) ? new Site_Visit__c(Id = sv.Id) : updateRow;
                    updateRow.Feedback_Final_Sent__c = true;
                }
            } else {
                System.debug('[SECTION: FINAL] SKIPPED for Site_Visit Id: ' + sv.Id);
            }

            if (updateRow != null) {
                toUpdate.add(updateRow);
            }
        }

        System.debug('=== [EXECUTE] errorLogs to insert: ' + errorLogs.size() + ' ===');
        System.debug('=== [EXECUTE] toUpdate count: ' + toUpdate.size() + ' ===');

        if (!errorLogs.isEmpty()) {
            Database.insert(errorLogs, false);
        }
        if (!toUpdate.isEmpty()) {
            Database.update(toUpdate, false);
            // each feedback WhatsApp sent shows on the visit's Activity timeline
            Map<Id, List<String>> sentByVisit = new Map<Id, List<String>>();
            for (Site_Visit__c u : toUpdate) {
                List<String> sent = new List<String>();
                if (u.isSet('Feedback_30Min_Sent__c') && u.Feedback_30Min_Sent__c == true) sent.add(Site_Visit__c.Feedback_30Min_Sent__c.getDescribe().getLabel());
                if (u.isSet('Feedback_NextDay_Sent__c') && u.Feedback_NextDay_Sent__c == true) sent.add(Site_Visit__c.Feedback_NextDay_Sent__c.getDescribe().getLabel());
                if (u.isSet('Feedback_Final_Sent__c') && u.Feedback_Final_Sent__c == true) sent.add(Site_Visit__c.Feedback_Final_Sent__c.getDescribe().getLabel());
                if (!sent.isEmpty()) sentByVisit.put(u.Id, sent);
            }
            SiteVisitActivityService.fromWhatsApp(sentByVisit);
        }
    }

    public void finish(Database.BatchableContext bc) {
        System.debug('=== [FINISH] Batch complete ===');
    }
}