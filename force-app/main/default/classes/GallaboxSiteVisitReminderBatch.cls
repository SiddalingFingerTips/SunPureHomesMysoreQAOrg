/**
 * Customer WhatsApp reminders before a site visit (BRD 6.2 - timing configurable).
 * Up to three reminders; minutes before the visit, WhatsApp template, tolerance
 * window, statuses, office number and default map link all come from
 * Site_Visit_Setting__mdt (record Default). The three Reminder_*_Sent__c flags
 * mark reminder 1 / 2 / 3 as sent.
 * Each reminder also goes by email (Site_Visit_Setting__mdt.Reminder_Email_Template__c); a reminder
 * counts as sent when the WhatsApp or the email went out (customers without a mobile get the email).
 * Reminder 1 can instead go at a fixed time ON the visit day (Reminder_1_At_Time__c, e.g. 09:00):
 * sent at the first run from that time on the visit's date, while the visit is still ahead.
 */
public class GallaboxSiteVisitReminderBatch implements Database.Batchable<SObject>, Database.AllowsCallouts {

    private class Slot {
        Integer number_x;
        Integer minutes;
        Time atTime;      // fixed time on the visit day (instead of minutes before)
        String template;
        String flag;
        Slot(Integer n, Decimal minutes, String template, String flag) {
            this.number_x = n;
            this.minutes = minutes == null ? null : minutes.intValue();
            this.template = template;
            this.flag = flag;
        }
    }

    private static List<Slot> slots() {
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        List<Slot> all = new List<Slot>{
            new Slot(1, s.Reminder_1_Minutes__c, s.Reminder_1_Template__c, 'Reminder_1_Day_Sent__c'),
            new Slot(2, s.Reminder_2_Minutes__c, s.Reminder_2_Template__c, 'Reminder_3_Hour_Sent__c'),
            new Slot(3, s.Reminder_3_Minutes__c, s.Reminder_3_Template__c, 'Reminder_1_Hour_Sent__c')
        };
        all[0].atTime = parseTime(s.Reminder_1_At_Time__c);
        List<Slot> result = new List<Slot>();
        if (s.Active__c != true) return result;
        for (Slot sl : all) if ((sl.minutes != null || sl.atTime != null) && String.isNotBlank(sl.template)) result.add(sl);
        return result;
    }

    /** 'HH:mm' -> Time; null when blank or not valid. */
    @TestVisible
    private static Time parseTime(String hhmm) {
        if (String.isBlank(hhmm) || !Pattern.matches('\\d{1,2}:\\d{2}', hhmm.trim())) return null;
        List<String> p = hhmm.trim().split(':');
        Integer h = Integer.valueOf(p[0]), m = Integer.valueOf(p[1]);
        return h > 23 || m > 59 ? null : Time.newInstance(h, m, 0, 0);
    }

    /** Fixed-time reminder due: the visit is today (user's time zone), that time has come, the visit is still ahead. */
    @TestVisible
    private static Boolean dueAtTime(Time atTime, Datetime visitAt, Datetime now, String tz) {
        if (atTime == null || visitAt == null || visitAt <= now) return false;
        if (visitAt.format('yyyy-MM-dd', tz) != now.format('yyyy-MM-dd', tz)) return false;
        return now.format('HH:mm', tz) >= String.valueOf(atTime).left(5);
    }

    private static Integer window() {
        Decimal w = SiteVisitNotificationService.setting().Reminder_Window_Minutes__c;
        return w == null ? 0 : w.intValue();
    }

    public Database.QueryLocator start(Database.BatchableContext bc) {
        List<Slot> sl = slots();
        Set<String> statuses = SiteVisitNotificationService.csv(SiteVisitNotificationService.setting().Reminder_Statuses__c);
        Integer minM, maxM;
        Boolean today = false;
        for (Slot s : sl) {
            if (s.atTime != null) { today = true; continue; }
            if (minM == null || s.minutes < minM) minM = s.minutes;
            if (maxM == null || s.minutes > maxM) maxM = s.minutes;
        }
        if (sl.isEmpty()) {
            return Database.getQueryLocator([SELECT Id FROM Site_Visit__c LIMIT 0]);
        }
        DateTime rangeStart = minM == null ? DateTime.now() : DateTime.now().addMinutes(minM - window());
        DateTime rangeEnd   = maxM == null ? DateTime.now() : DateTime.now().addMinutes(maxM + window());
        if (today) {
            // fixed-time reminder: every visit still ahead today
            if (rangeStart > DateTime.now()) rangeStart = DateTime.now();
            DateTime endOfToday = DateTime.newInstance(Date.today().addDays(1), Time.newInstance(0, 0, 0, 0));
            if (rangeEnd < endOfToday) rangeEnd = endOfToday;
        }
        return Database.getQueryLocator([
            SELECT Id, Scheduled_Date_Time__c,
                   Reminder_1_Day_Sent__c, Reminder_3_Hour_Sent__c, Reminder_1_Hour_Sent__c,
                   Lead__r.FirstName, Lead__r.LastName, Lead__r.MobilePhone, Lead__r.Phone,
                   Project__r.Name, Project__r.Map_URL__c
            FROM Site_Visit__c
            WHERE Status__c IN :statuses
            AND Lead__c != null
            AND Scheduled_Date_Time__c >= :rangeStart
            AND Scheduled_Date_Time__c <= :rangeEnd
            AND (Reminder_1_Day_Sent__c = false OR Reminder_3_Hour_Sent__c = false OR Reminder_1_Hour_Sent__c = false)
        ]);
    }

    public void execute(Database.BatchableContext bc, List<Site_Visit__c> scope) {
        Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
        List<Slot> sl = slots();
        Integer w = window();
        String tz = UserInfo.getTimeZone().getID();
        List<Whatsapp_Log__c> errorLogs = new List<Whatsapp_Log__c>();
        List<Site_Visit__c> toUpdate = new List<Site_Visit__c>();
        Map<Id, List<String>> sentByVisit = new Map<Id, List<String>>();
        Map<Id, Set<String>> dueFlags = new Map<Id, Set<String>>();   // reminders due now per visit (WhatsApp + email)
        Map<Id, Site_Visit__c> updates = new Map<Id, Site_Visit__c>();
        DateTime now = DateTime.now();

        for (Site_Visit__c sv : scope) {
            String phone = String.isNotBlank(sv.Lead__r.MobilePhone) ? sv.Lead__r.MobilePhone : sv.Lead__r.Phone;
            String custName = String.isNotBlank(sv.Lead__r.FirstName)
                              ? sv.Lead__r.FirstName + ' ' + sv.Lead__r.LastName : sv.Lead__r.LastName;
            String projectName = sv.Project__r != null && String.isNotBlank(sv.Project__r.Name) ? sv.Project__r.Name : '';
            String mapUrl = sv.Project__r != null && String.isNotBlank(sv.Project__r.Map_URL__c)
                            ? sv.Project__r.Map_URL__c : s.Default_Map_URL__c;
            Long minutesToVisit = (sv.Scheduled_Date_Time__c.getTime() - now.getTime()) / (1000 * 60);
            Site_Visit__c updateRow = null;

            for (Slot slot : sl) {
                if (sv.get(slot.flag) == true) continue;
                if (slot.atTime != null) {
                    if (!dueAtTime(slot.atTime, sv.Scheduled_Date_Time__c, now, tz)) continue;
                } else if (minutesToVisit < slot.minutes - w || minutesToVisit >= slot.minutes + w) {
                    continue;
                }
                if (!dueFlags.containsKey(sv.Id)) dueFlags.put(sv.Id, new Set<String>());
                dueFlags.get(sv.Id).add(slot.flag);
                if (String.isBlank(phone)) continue;   // no mobile: the email still goes
                Whatsapp_Log__c log = GallaboxAPIHelper.sendTemplate(slot.template, custName, phone,
                    params(slot.number_x, custName, projectName, mapUrl, sv.Scheduled_Date_Time__c, tz, s), sv.Id);
                if (log != null) {
                    errorLogs.add(log);
                } else {
                    if (updateRow == null) updateRow = new Site_Visit__c(Id = sv.Id);
                    updateRow.put(slot.flag, true);
                    if (!sentByVisit.containsKey(sv.Id)) sentByVisit.put(sv.Id, new List<String>());
                    sentByVisit.get(sv.Id).add(slot.template);
                }
            }
            if (updateRow != null) updates.put(sv.Id, updateRow);
        }
        // the same reminders by email; a reminder is done when either channel went out
        for (Id vId : SiteVisitNotificationService.sendReminderEmails(dueFlags.keySet())) {
            Site_Visit__c row = updates.containsKey(vId) ? updates.get(vId) : new Site_Visit__c(Id = vId);
            for (String f : dueFlags.get(vId)) row.put(f, true);
            updates.put(vId, row);
        }
        toUpdate.addAll(updates.values());
        if (!errorLogs.isEmpty()) Database.insert(errorLogs, false);
        if (!toUpdate.isEmpty()) Database.update(toUpdate, false);
        // each WhatsApp reminder sent shows on the visit's Activity timeline
        SiteVisitActivityService.fromWhatsApp(sentByVisit);
    }

    /** Variables of each WhatsApp template (the templates' own variable names). */
    private static Map<String, String> params(Integer n, String custName, String projectName, String mapUrl,
                                              Datetime visitAt, String tz, Site_Visit_Setting__mdt s) {
        if (n == 1) {
            return new Map<String, String>{
                'name' => custName, 'Project_Name' => projectName,
                'Date' => visitAt.format('dd/MM/yyyy', tz), 'Time' => visitAt.format('hh:mm a', tz),
                'Google_Map_Url' => mapUrl };
        }
        if (n == 2) {
            return new Map<String, String>{
                'Customer_Name' => custName, 'Project_Name' => projectName,
                'Time' => visitAt.format('hh:mm a', tz), 'Google_Map_Url' => mapUrl,
                'Office_Mobile_Number' => s.Office_Mobile_Number__c };
        }
        return new Map<String, String>{
            'Customer_Name' => custName, 'Project_Name' => projectName, 'Google_Map_Url' => mapUrl };
    }

    public void finish(Database.BatchableContext bc) {}
}