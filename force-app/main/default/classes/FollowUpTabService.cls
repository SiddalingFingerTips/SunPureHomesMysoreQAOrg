/**
 * FollowUpTabService (Home > Follow Up tab)
 * -----------------------------------------
 * The logged-in user's follow-ups for a period, with sharing. Users see their own
 * follow-ups; users who can view all data (admins / CRM) see everyone's, with the owner.
 *   period : TODAY | TOMORROW | THIS_WEEK | NEXT_WEEK | OVERDUE | CUSTOM (fromDate..toDate)
 *   status : OPEN (Lead SLA Setting open statuses) | COMPLETED | ALL
 * Overdue = open and scheduled before now (shown on every period as a count).
 */
public with sharing class FollowUpTabService {

    public class Row {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public Id leadId;
        @AuraEnabled public String leadName;
        @AuraEnabled public String leadNumber;   // Lead Id (auto number, e.g. Ld-153)
        @AuraEnabled public String phone;
        @AuraEnabled public String subject;
        @AuraEnabled public String type;
        @AuraEnabled public Datetime scheduled;
        @AuraEnabled public String status;
        @AuraEnabled public String response;
        @AuraEnabled public String remarks;
        @AuraEnabled public String owner;
        @AuraEnabled public Boolean overdue = false;
        @AuraEnabled public Boolean escalated = false;
    }

    public class Result {
        @AuraEnabled public List<Row> rows = new List<Row>();
        @AuraEnabled public Integer overdueCount = 0;
        @AuraEnabled public Boolean showOwner = false;
        @AuraEnabled public Integer limitRows;
    }

    private static final Set<String> PERIODS = new Set<String>{ 'TODAY', 'TOMORROW', 'THIS_WEEK', 'NEXT_WEEK', 'OVERDUE', 'CUSTOM' };
    private static final Integer MAX_ROWS = 500;

    @AuraEnabled(cacheable=false)
    public static Result getFollowUps(String period, String status, Date fromDate, Date toDate) {
        String p = PERIODS.contains(period) ? period : 'TODAY';
        if (p == 'CUSTOM' && (fromDate == null || toDate == null)) p = 'TODAY';
        Result r = new Result();
        r.limitRows = MAX_ROWS;
        r.showOwner = canSeeAll();

        Map<String, Object> binds = new Map<String, Object>{
            'me' => UserInfo.getUserId(), 'nowDt' => System.now(),
            'open' => new List<String>(LeadSlaService.csv(LeadSlaService.setting().Follow_Up_Open_Statuses__c)),
            'done' => FollowUpService.STATUS_COMPLETED };
        String mine = r.showOwner ? '' : ' AND OwnerId = :me';
        List<String> conds = new List<String>();
        if (p == 'OVERDUE') {
            conds.add('Status__c IN :open AND Scheduled_Date__c < :nowDt');
        } else if (p == 'CUSTOM') {
            Date f = fromDate <= toDate ? fromDate : toDate;
            Date t = fromDate <= toDate ? toDate : fromDate;
            binds.put('fromDt', Datetime.newInstance(f, Time.newInstance(0, 0, 0, 0)));
            binds.put('toDt', Datetime.newInstance(t.addDays(1), Time.newInstance(0, 0, 0, 0)));
            conds.add('Scheduled_Date__c >= :fromDt AND Scheduled_Date__c < :toDt');
        } else {
            conds.add('Scheduled_Date__c = ' + p);
        }
        if (p != 'OVERDUE') {
            if (status == 'COMPLETED') conds.add('Status__c = :done');
            else if (status != 'ALL') conds.add('Status__c IN :open');
        }

        String soql = 'SELECT Id, Name, Lead__c, Lead__r.Name, Lead__r.Lead_Id__c, Lead__r.Primary_Phone_No__c, Lead__r.Phone, Subject__c, Follow_Up_Type__c,'
                    + ' Scheduled_Date__c, Status__c, Customer_Response__c, Remarks__c, Owner.Name, Escalated__c'
                    + ' FROM Follow_Up__c WHERE ' + String.join(conds, ' AND ') + mine
                    + ' ORDER BY Scheduled_Date__c ASC LIMIT ' + MAX_ROWS;
        Set<String> openSet = new Set<String>((List<String>) binds.get('open'));
        Datetime now = System.now();
        for (Follow_Up__c f : (List<Follow_Up__c>) Database.queryWithBinds(soql, binds, AccessLevel.SYSTEM_MODE)) {
            Row row = new Row();
            row.id = f.Id;
            row.name = f.Name;
            row.leadId = f.Lead__c;
            row.leadName = f.Lead__r?.Name;
            row.leadNumber = f.Lead__r?.Lead_Id__c;
            row.phone = f.Lead__r == null ? null : (String.isNotBlank(f.Lead__r.Primary_Phone_No__c) ? f.Lead__r.Primary_Phone_No__c : f.Lead__r.Phone);
            row.subject = f.Subject__c;
            row.type = f.Follow_Up_Type__c;
            row.scheduled = f.Scheduled_Date__c;
            row.status = f.Status__c;
            row.response = f.Customer_Response__c;
            row.remarks = f.Remarks__c;
            row.owner = f.Owner?.Name;
            row.escalated = f.Escalated__c == true;
            row.overdue = openSet.contains(f.Status__c) && f.Scheduled_Date__c != null && f.Scheduled_Date__c < now;
            r.rows.add(row);
        }
        for (AggregateResult a : (List<AggregateResult>) Database.queryWithBinds(
                'SELECT COUNT(Id) n FROM Follow_Up__c WHERE Status__c IN :open AND Scheduled_Date__c < :nowDt' + mine, binds, AccessLevel.SYSTEM_MODE)) {
            r.overdueCount = (Integer) a.get('n');
        }
        return r;
    }

    private static Boolean canSeeAll() {
        return [SELECT PermissionsViewAllData FROM Profile WHERE Id = :UserInfo.getProfileId()].PermissionsViewAllData == true;
    }
}