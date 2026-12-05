/**
 * OrgEmailSender
 * --------------
 * The one company sender for every CRM email: the verified Organization-Wide Email
 * Address named in Org Email Setting (Default).Sender_Address__c.
 *   OrgEmailSender.apply(mail)  - sets it on a SingleEmailMessage (before sending)
 *   OrgEmailSender.senderId()   - its Id, or null when not set / not verified yet
 * When it is not available the email is sent as before (running user), never blocked.
 */
public without sharing class OrgEmailSender {

    @TestVisible private static String addressOverride;
    private static Boolean loaded = false;
    private static Id cached;

    public static String address() {
        if (addressOverride != null) return addressOverride;
        Org_Email_Setting__mdt s = Org_Email_Setting__mdt.getInstance('Default');
        return s == null ? null : s.Sender_Address__c;
    }

    public static Id senderId() {
        if (loaded) return cached;
        loaded = true;
        String a = address();
        if (String.isBlank(a)) return null;
        for (OrgWideEmailAddress o : [SELECT Id FROM OrgWideEmailAddress WHERE Address = :a AND IsVerified = true LIMIT 1]) {
            cached = o.Id;
        }
        return cached;
    }

    /** Sets the company sender; returns true when set (then no sender display name may be set). */
    public static Boolean apply(Messaging.SingleEmailMessage m) {
        Id id = senderId();
        if (m == null || id == null) return false;
        m.setSenderDisplayName(null);
        m.setOrgWideEmailAddressId(id);
        return true;
    }

    public static void apply(List<Messaging.SingleEmailMessage> mails) {
        if (mails == null) return;
        for (Messaging.SingleEmailMessage m : mails) apply(m);
    }
}