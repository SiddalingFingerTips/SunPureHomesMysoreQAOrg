/**
 * SiteVisitActivityService
 * ------------------------
 * The Site Visit's Activity timeline (like Lead / Opportunity) shows what happened to the visit:
 *  - visit events (SiteVisitTrigger after insert / update): scheduled, re-scheduled (old -> new date
 *    and reason), completed (by QR scan or by hand, rating, feedback, next action), cancelled
 *    (reason) and any other status change;
 *  - every email sent about the visit by SiteVisitNotificationService (whatId = the visit);
 *  - every WhatsApp template sent for the visit (Gallabox reminder / feedback batches).
 * Each is an Activity Log on the visit (Site Visit lookup). Subjects come from Custom Labels SV_Activity_*;
 * statuses from Site Visit Setting (Completed / Rescheduled / Open statuses) and Label
 * PSR_Visit_Cancelled_Status. Never blocks the visit, the email or the WhatsApp (errors are logged).
 */
public without sharing class SiteVisitActivityService {


    /** Visit events. oldMap is null on insert. */
    public static void fromVisits(List<Site_Visit__c> visits, Map<Id, Site_Visit__c> oldMap) {
        try {
            Site_Visit_Setting__mdt s = SiteVisitNotificationService.setting();
            String done = s?.Completed_Status__c;
            String resched = s?.Rescheduled_Status__c;
            String cancelled = Label.PSR_Visit_Cancelled_Status;
            List<Activity_Log__c> tasks = new List<Activity_Log__c>();
            for (Site_Visit__c v : visits) {
                Site_Visit__c old = oldMap == null ? null : oldMap.get(v.Id);
                Boolean statusChanged = old == null || v.Status__c != old.Status__c;
                Boolean dateChanged = old != null && v.Scheduled_Date_Time__c != old.Scheduled_Date_Time__c;
                String subject;
                List<String> lines = new List<String>();
                if (v.Status__c == done && statusChanged) {
                    subject = Label.SV_Activity_Completed;
                    if (v.Completed_By_Scan__c == true) lines.add(Label.SV_Activity_By_Scan);
                    add(lines, Site_Visit__c.Visit_Rating__c, v.Visit_Rating__c);
                    add(lines, Site_Visit__c.Next_Action__c, v.Next_Action__c);
                    add(lines, Site_Visit__c.Expected_Closure__c, v.Expected_Closure__c);
                    add(lines, Site_Visit__c.Customer_Feedback__c, v.Customer_Feedback__c);
                } else if (v.Status__c == cancelled && statusChanged) {
                    subject = Label.SV_Activity_Cancelled;
                    add(lines, Site_Visit__c.Cancellation_Reason__c, v.Cancellation_Reason__c);
                    add(lines, Site_Visit__c.Cancelled_Reason__c, v.Cancelled_Reason__c);
                } else if ((v.Status__c == resched && statusChanged && old != null) || dateChanged) {
                    subject = String.format(Label.SV_Activity_Rescheduled, new List<Object>{ fmt(v.Scheduled_Date_Time__c) });
                    if (old != null && old.Scheduled_Date_Time__c != null) {
                        lines.add(String.format(Label.SV_Activity_Earlier_Date, new List<Object>{ fmt(old.Scheduled_Date_Time__c) }));
                    }
                    add(lines, Site_Visit__c.Reason_for_Rescheduling__c, v.Reason_for_Rescheduling__c);
                } else if (old == null) {
                    subject = String.format(Label.SV_Activity_Scheduled, new List<Object>{ fmt(v.Scheduled_Date_Time__c) });
                    add(lines, Site_Visit__c.Visit_Type__c, v.Visit_Type__c);
                } else if (statusChanged && v.Status__c != null) {
                    subject = String.format(Label.SV_Activity_Status_Changed, new List<Object>{ nvl(old.Status__c), v.Status__c });
                }
                if (subject != null) tasks.add(ActivityLogService.row(v.Id, ActivityLogService.VISIT, subject, String.join(lines, '\n'), v.OwnerId));
            }
            ActivityLogService.save(tasks);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Site visit activity not logged: ' + e.getMessage());
        }
    }

    /** Emails about a visit (whatId = Site Visit) that Salesforce accepted. */
    public static void fromEmails(List<Messaging.SingleEmailMessage> mails, Messaging.SendEmailResult[] results) {
        try {
            if (mails == null || mails.isEmpty()) return;
            Set<Id> userIds = new Set<Id>();
            for (Messaging.SingleEmailMessage m : mails) {
                if (m.getTargetObjectId() != null && m.getTargetObjectId().getSObjectType() == User.SObjectType) userIds.add(m.getTargetObjectId());
            }
            Map<Id, User> users = userIds.isEmpty() ? new Map<Id, User>()
                : new Map<Id, User>([SELECT Id, Name FROM User WHERE Id IN :userIds]);
            List<Activity_Log__c> tasks = new List<Activity_Log__c>();
            for (Integer i = 0; i < mails.size(); i++) {
                Messaging.SingleEmailMessage m = mails[i];
                if (m.getWhatId() == null || m.getWhatId().getSObjectType() != Site_Visit__c.SObjectType) continue;
                if (results != null && i >= results.size()) continue;
                String error = results != null && !results[i].isSuccess() ? ActivityLogService.errorOf(results[i]) : null;
                List<String> to = new List<String>();
                if (m.getTargetObjectId() != null && users.containsKey(m.getTargetObjectId())) to.add(users.get(m.getTargetObjectId()).Name);
                if (m.getToAddresses() != null) to.addAll(m.getToAddresses());
                String subject = String.format(Label.SV_Activity_Email, new List<Object>{ nvl(m.getSubject()) });
                String body = String.format(Label.SV_Activity_Sent_To, new List<Object>{ String.join(to, ', ') });
                if (error != null) body = Label.AL_Not_Sent + ' ' + error + '\n' + body;
                List<String> cc = new List<String>();
                if (m.getCcAddresses() != null) cc.addAll(m.getCcAddresses());
                if (m.getBccAddresses() != null) cc.addAll(m.getBccAddresses());
                String sentBy = String.isNotBlank(m.getSenderDisplayName()) ? m.getSenderDisplayName() : UserInfo.getName();
                Activity_Log__c a = ActivityLogService.row(m.getWhatId(), ActivityLogService.EMAIL, subject, body, null);
                a.Delivery_Status__c = error == null ? ActivityLogService.SENT : ActivityLogService.FAILED;
                tasks.add(ActivityLogService.mail(a,
                    sentBy, String.join(to, ', '), String.join(cc, ', '), m.getHtmlBody(), m.getPlainTextBody()));
            }
            ActivityLogService.save(tasks);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Site visit email activity not logged: ' + e.getMessage());
        }
    }

    /** WhatsApp templates sent for visits: visitId -> template name (only the ones sent). */
    public static void fromWhatsApp(Map<Id, List<String>> templatesByVisit) {
        try {
            if (templatesByVisit == null || templatesByVisit.isEmpty()) return;
            Map<Id, Site_Visit__c> visits = new Map<Id, Site_Visit__c>([SELECT Id, OwnerId, Phone__c FROM Site_Visit__c WHERE Id IN :templatesByVisit.keySet()]);
            List<Activity_Log__c> tasks = new List<Activity_Log__c>();
            for (Id vId : templatesByVisit.keySet()) {
                Site_Visit__c v = visits.get(vId);
                if (v == null) continue;
                for (String t : templatesByVisit.get(vId)) {
                    tasks.add(ActivityLogService.row(vId, ActivityLogService.WHATSAPP, String.format(Label.SV_Activity_WhatsApp, new List<Object>{ t }),
                        String.format(Label.SV_Activity_Sent_To, new List<Object>{ nvl(v.Phone__c) }), v.OwnerId));
                }
            }
            ActivityLogService.save(tasks);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Site visit WhatsApp activity not logged: ' + e.getMessage());
        }
    }

    // ---------------------------------------------------------------- helpers

    /** "Field label: value" when there is a value. */
    private static void add(List<String> lines, Schema.SObjectField f, Object value) {
        if (value == null || String.isBlank(String.valueOf(value))) return;
        lines.add(f.getDescribe().getLabel() + ': ' + String.valueOf(value));
    }

    private static String fmt(Datetime d) {
        return d == null ? '' : d.format('dd MMM yyyy, h:mm a');
    }

    private static String nvl(String s) {
        return s == null ? '' : s;
    }
}