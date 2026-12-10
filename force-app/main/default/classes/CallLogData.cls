/**
 * CallLogData
 * -----------
 * Call outcomes for the dashboards and daily reports that used to read Task fields.
 * Calls are Activity Logs of type Call:
 *   Call_Result__c = "Response - Detail" (call popup) or, for moved Tasks, the old
 *                    Sub Status / SM Response with its Not-Interested reason;
 *   remarks        = the "Remarks:" line of Details (label Call_Activity_Remarks).
 * Lead calls have no Opportunity; Opportunity calls (Sales Manager) have one.
 * Old Task field              -> here
 *   Sub_Status__c             -> response(a) of a lead call
 *   Customer_Response_SM__c   -> response(a) of an opportunity call
 *   Reason_for_Not_Intrested  -> reason(a)
 *   Remarks__c                -> remarks(a)
 *   WhoId / WhatId            -> Lead__c / Opportunity__c
 *   CreatedDate / LastModifiedDate -> Logged_At__c
 *   open Tasks with a due date     -> Follow_Up__c (Planned / No Response)
 */
public inherited sharing class CallLogData {

    public static final String SEP = ' - ';
    public static final String CALL = ActivityLogService.CALL;
    /** Follow-up statuses that are still open (due / overdue). */
    public static final Set<String> OPEN_FOLLOW_UP = new Set<String>{ 'Planned', 'No Response' };

    /** Customer response of the call ("RnR", "Follow-Up", "Not Interested"...). */
    public static String response(Activity_Log__c a) {
        if (a == null || String.isBlank(a.Call_Result__c)) return null;
        return a.Call_Result__c.contains(SEP) ? a.Call_Result__c.substringBefore(SEP).trim() : a.Call_Result__c.trim();
    }

    /** Detail / reason of the response ("Budget issues", "Not reachable"...). */
    public static String reason(Activity_Log__c a) {
        if (a == null || String.isBlank(a.Call_Result__c) || !a.Call_Result__c.contains(SEP)) return null;
        return a.Call_Result__c.substringAfter(SEP).trim();
    }

    /** Remarks typed on the call (the "Remarks:" line of Details). */
    public static String remarks(Activity_Log__c a) {
        if (a == null || String.isBlank(a.Details__c)) return null;
        String prefix = Label.Call_Activity_Remarks.substringBefore('{0}');
        for (String line : a.Details__c.split('\n')) {
            if (line.startsWith(prefix)) return line.substring(prefix.length()).trim();
        }
        return null;
    }

    /** "Response - Reason" as saved on a call row. */
    public static String result(String response, String reason) {
        if (String.isBlank(response)) return null;
        return (String.isBlank(reason) ? response : response + SEP + reason).abbreviate(255);
    }

    /** A call row on a lead and / or opportunity with its response, reason and remarks (not inserted). */
    public static Activity_Log__c call(Id leadId, Id oppId, String response, String reason, String remarks) {
        return new Activity_Log__c(Type__c = CALL, Logged_At__c = System.now(), Lead__c = leadId, Opportunity__c = oppId,
            Subject__c = result(response, reason), Call_Result__c = result(response, reason),
            Details__c = String.isBlank(remarks) ? null
                : String.format(Label.Call_Activity_Remarks, new List<Object>{ remarks }).abbreviate(32000));
    }

    /** Call_Result__c values (LIKE patterns) for one response. */
    public static List<String> resultLike(String response) {
        return new List<String>{ response, response + SEP + '%' };
    }

    /** Old Task field names the dashboards still pass: lead response / Sales Manager (opportunity) response. */
    public static final String LEAD_RESPONSE = 'Sub_Status__c';
    public static final String OPP_RESPONSE = 'Customer_Response_SM__c';

    /** Calls with one response in a window, newest first (oldField: LEAD_RESPONSE = lead calls, OPP_RESPONSE = opportunity calls). */
    public static List<Activity_Log__c> callsWith(String oldField, String response, Datetime f, Datetime t) {
        List<String> likes = resultLike(response);
        if (oldField == OPP_RESPONSE) {
            return [SELECT Id, Lead__c, Opportunity__c, Owner.Name, Call_Result__c, Details__c, Logged_At__c FROM Activity_Log__c
                    WHERE Type__c = :CALL AND Opportunity__c != null AND Call_Result__c LIKE :likes
                    AND Logged_At__c >= :f AND Logged_At__c <= :t
                    WITH SYSTEM_MODE ORDER BY Logged_At__c DESC LIMIT 50000];
        }
        return [SELECT Id, Lead__c, Opportunity__c, Owner.Name, Call_Result__c, Details__c, Logged_At__c FROM Activity_Log__c
                WHERE Type__c = :CALL AND Lead__c != null AND Opportunity__c = null AND Call_Result__c LIKE :likes
                AND Logged_At__c >= :f AND Logged_At__c <= :t
                WITH SYSTEM_MODE ORDER BY Logged_At__c DESC LIMIT 50000];
    }

    /** Number of calls per lead in a window (lead contacted). */
    public static Map<Id, Integer> leadCallCounts(Datetime f, Datetime t) {
        Map<Id, Integer> out = new Map<Id, Integer>();
        for (AggregateResult ar : [SELECT Lead__c lid, COUNT(Id) c FROM Activity_Log__c
                                   WHERE Type__c = :CALL AND Lead__c != null AND Logged_At__c >= :f AND Logged_At__c <= :t
                                   WITH SYSTEM_MODE GROUP BY Lead__c LIMIT 50000]) {
            out.put((Id) ar.get('lid'), (Integer) ar.get('c'));
        }
        return out;
    }

    /** Number of calls per opportunity (all time). */
    public static Map<Id, Integer> opportunityCallCounts(Set<Id> oppIds) {
        Map<Id, Integer> out = new Map<Id, Integer>();
        if (oppIds == null || oppIds.isEmpty()) return out;
        for (AggregateResult ar : [SELECT Opportunity__c oid, COUNT(Id) c FROM Activity_Log__c
                                   WHERE Type__c = :CALL AND Opportunity__c IN :oppIds
                                   WITH SYSTEM_MODE GROUP BY Opportunity__c]) {
            out.put((Id) ar.get('oid'), (Integer) ar.get('c'));
        }
        return out;
    }

    /**
     * Open follow-ups (Planned / No Response) due today, or overdue (before today), oldest first:
     * on opportunities (Sales Managers) or on leads. Replaces open Tasks with a due date.
     */
    public static List<Follow_Up__c> openFollowUps(Boolean overdue, Boolean opportunities, Integer lim) {
        return openFollowUps(overdue, opportunities, lim, Date.today());
    }

    /** Same, as of a given day. */
    public static List<Follow_Up__c> openFollowUps(Boolean overdue, Boolean opportunities, Integer lim, Date asOf) {
        Datetime dayStart = Datetime.newInstance(asOf == null ? Date.today() : asOf, Time.newInstance(0, 0, 0, 0));
        Datetime dayEnd = dayStart.addDays(1);
        Set<String> open = OPEN_FOLLOW_UP;
        String q = 'SELECT Id, Subject__c, Scheduled_Date__c, Status__c, Customer_Response__c, Owner.Name, '
                 + 'Lead__c, Lead__r.Name, Lead__r.LeadSource, Lead__r.Phone, Lead__r.City__c, Lead__r.Project__r.Name, '
                 + 'Opportunity__c, Opportunity__r.Name FROM Follow_Up__c WHERE Status__c IN :open AND '
                 + (overdue ? 'Scheduled_Date__c < :dayStart' : 'Scheduled_Date__c >= :dayStart AND Scheduled_Date__c < :dayEnd')
                 + (opportunities ? ' AND Opportunity__c != null' : ' AND Lead__c != null')
                 + ' ORDER BY Scheduled_Date__c ASC LIMIT ' + (lim == null ? 500 : lim);
        return Database.queryWithBinds(q, new Map<String, Object>{ 'open' => open, 'dayStart' => dayStart, 'dayEnd' => dayEnd },
                                       AccessLevel.SYSTEM_MODE);
    }

    /** Due date of a follow-up (its scheduled day). */
    public static Date dueDate(Follow_Up__c f) {
        return f == null || f.Scheduled_Date__c == null ? null : f.Scheduled_Date__c.date();
    }

    /** Latest call response per lead (lead calls, all time). */
    public static Map<Id, String> latestLeadResponse(Set<Id> leadIds) {
        Map<Id, String> out = new Map<Id, String>();
        if (leadIds == null || leadIds.isEmpty()) return out;
        for (Activity_Log__c a : [SELECT Lead__c, Call_Result__c FROM Activity_Log__c
                                  WHERE Type__c = :CALL AND Lead__c IN :leadIds AND Opportunity__c = null
                                  AND Call_Result__c != null
                                  WITH SYSTEM_MODE ORDER BY Logged_At__c DESC, Id DESC LIMIT 50000]) {
            if (!out.containsKey(a.Lead__c)) out.put(a.Lead__c, response(a));
        }
        return out;
    }

    /** First call time per lead (lead calls, all time). */
    public static Map<Id, Datetime> firstLeadCall(Set<Id> leadIds) {
        Map<Id, Datetime> out = new Map<Id, Datetime>();
        if (leadIds == null || leadIds.isEmpty()) return out;
        for (Activity_Log__c a : [SELECT Lead__c, Logged_At__c FROM Activity_Log__c
                                  WHERE Type__c = :CALL AND Lead__c IN :leadIds
                                  WITH SYSTEM_MODE ORDER BY Logged_At__c ASC LIMIT 50000]) {
            if (!out.containsKey(a.Lead__c)) out.put(a.Lead__c, a.Logged_At__c);
        }
        return out;
    }

    /** First call time per opportunity. */
    public static Map<Id, Datetime> firstOpportunityCall(Set<Id> oppIds) {
        Map<Id, Datetime> out = new Map<Id, Datetime>();
        if (oppIds == null || oppIds.isEmpty()) return out;
        for (Activity_Log__c a : [SELECT Opportunity__c, Logged_At__c FROM Activity_Log__c
                                  WHERE Type__c = :CALL AND Opportunity__c IN :oppIds
                                  WITH SYSTEM_MODE ORDER BY Logged_At__c ASC LIMIT 50000]) {
            if (!out.containsKey(a.Opportunity__c)) out.put(a.Opportunity__c, a.Logged_At__c);
        }
        return out;
    }
}