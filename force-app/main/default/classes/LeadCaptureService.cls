/**
 * LeadCaptureService (BRD 3.2 - information captured on every lead)
 * -----------------------------------------------------------------
 * Lead Generated On: the time the customer enquired on the channel. Integrations set
 * it from their payload (keys in Lead Channel Setting.Lead_Date_Keys__c); every other
 * lead (manual, walk-in, MCUBE, Meta, channels without a time) gets the time Salesforce
 * received it. Project: mandatory for users with the Project Required On Lead
 * permission (validation rule); integration leads without one are kept and flagged
 * (Project Missing) and the assigned-lead bell says so.
 */
public without sharing class LeadCaptureService {

    /** Before insert: Lead Generated On = receipt time when the channel did not send one. */
    public static void onBeforeInsert(List<Lead> leads) {
        Datetime now = System.now();
        for (Lead l : leads) {
            if (l.Lead_Generated_Date_Time__c == null) l.Lead_Generated_Date_Time__c = now;
        }
    }

    /**
     * Enquiry time from a channel payload: the first non-blank value among keyCsv.
     * Accepts ISO date-times (with zone, or without = the business time zone), dates,
     * and epoch seconds / milliseconds. Future values and unreadable values are ignored.
     */
    public static Datetime fromPayload(Map<String, Object> payload, String keyCsv) {
        if (payload == null || String.isBlank(keyCsv)) return null;
        Map<String, Object> lower = new Map<String, Object>();
        for (String k : payload.keySet()) lower.put(k.toLowerCase(), payload.get(k));
        for (String key : keyCsv.split(',')) {
            Object v = lower.get(key.trim().toLowerCase());
            if (v == null) continue;
            Datetime d = parse(String.valueOf(v).trim());
            if (d != null && d <= System.now().addMinutes(5)) return d;
        }
        return null;
    }

    @TestVisible
    private static Datetime parse(String s) {
        if (String.isBlank(s)) return null;
        try {
            if (s.isNumeric()) {
                Long n = Long.valueOf(s);
                return Datetime.newInstance(n > 100000000000L ? n : n * 1000);
            }
            String v = s.replace('T', ' ');
            Boolean utc = v.endsWith('Z');
            v = v.removeEnd('Z');
            String offset = null;
            Matcher m = Pattern.compile('^(.*?)([+-]\\d{2}):?(\\d{2})$').matcher(v);
            if (v.length() > 10 && m.matches()) { offset = m.group(2) + m.group(3); v = m.group(1); }
            if (v.contains('.')) v = v.substringBefore('.');
            if (v.length() == 10) v += ' 00:00:00';
            if (v.length() == 16) v += ':00';
            Datetime asGmt = Datetime.valueOfGmt(v);
            if (utc) return asGmt;
            if (offset != null) {
                Integer sign = offset.startsWith('-') ? -1 : 1;
                Integer mins = Integer.valueOf(offset.substring(1, 3)) * 60 + Integer.valueOf(offset.substring(3, 5));
                return asGmt.addMinutes(-sign * mins);
            }
            // no zone: the business (IST) time zone
            TimeZone tz = TimeZone.getTimeZone(LeadSlaService.timeZoneFor(null));
            return asGmt.addSeconds(-tz.getOffset(asGmt) / 1000);
        } catch (Exception e) {
            return null;
        }
    }

    @TestVisible private static Integer welcomeSent = 0;

    /**
     * After insert (BRD 4.2 #1): welcome email to the customer of every new lead that has an
     * email and is not a flagged duplicate (an existing customer's repeat enquiry). Template:
     * Lead SLA Setting.Welcome_Email_Template__c (blank = off). Saved on the lead's Activity tab
     * (an Email Activity Log - not counted as lead activity for the SLA) and in Email Log.
     */
    public static void onAfterInsert(List<Lead> leads) {
        try {
            String template = LeadSlaService.setting().Welcome_Email_Template__c;
            if (String.isBlank(template)) return;
            List<EmailTemplate> t = [SELECT Id FROM EmailTemplate WHERE DeveloperName = :template AND IsActive = true LIMIT 1];
            if (t.isEmpty()) return;
            List<Messaging.SingleEmailMessage> mails = new List<Messaging.SingleEmailMessage>();
            List<Id> leadIds = new List<Id>();
            for (Lead l : leads) {
                if (l.Is_Duplicate__c == true || String.isBlank(l.Email)) continue;
                Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
                m.setTemplateId(t[0].Id);
                m.setTargetObjectId(l.Id);        // the lead (customer) - rendered with its fields
                m.setSaveAsActivity(false);       // no Task: kept on the lead's Activity tab as an Activity Log
                if (!OrgEmailSender.apply(m)) m.setSenderDisplayName(Label.SV_Sender_Name);
                mails.add(m);
                leadIds.add(l.Id);
            }
            if (mails.isEmpty()) return;
            Messaging.SendEmailResult[] results = Messaging.sendEmail(mails, false);
            for (Messaging.SendEmailResult r : results) if (r.isSuccess()) welcomeSent++;
            EmailLogService.record(mails, leadIds, results, 'Lead welcome', null);
            ActivityLogService.fromEmails(mails, results);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Welcome email failed: ' + e.getMessage());
        }
    }
}