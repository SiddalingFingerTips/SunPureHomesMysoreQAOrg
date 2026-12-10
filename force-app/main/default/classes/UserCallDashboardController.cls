public with sharing class UserCallDashboardController {

    public class CallSummaryWrapper {

        @AuraEnabled public Integer totalCalls = 0;

        @AuraEnabled public Integer inboundReceived = 0;
        @AuraEnabled public Integer inboundMissed = 0;

        @AuraEnabled public Integer outboundMade = 0;
        @AuraEnabled public Integer outboundConnected = 0;
        @AuraEnabled public Integer outboundMissed = 0;

        @AuraEnabled public Integer connectedCalls = 0;

        @AuraEnabled public Integer connectPercent = 0;

        @AuraEnabled public Decimal minutes = 0;
    }

    @AuraEnabled(cacheable=true)
    public static CallSummaryWrapper getMyCallSummary() {

        CallSummaryWrapper result = new CallSummaryWrapper();

        Date today = Date.today();

        DateTime today530 = DateTime.newInstance(
            today,
            Time.newInstance(17, 30, 0, 0)
        );

        DateTime fromDt;
        DateTime toDt;

        if (System.now() >= today530) {
            fromDt = today530;
            toDt   = today530.addDays(1);
        } else {
            fromDt = today530.addDays(-1);
            toDt   = today530;
        }

        Set<String> connectedStatuses = new Set<String>{
            'ANSWER',
            'ANSWERED',
            'CONNECTED',
            'CALL COMPLETE',
            'COMPLETED'
        };

        List<Call_Detail__c> calls = [
            SELECT Id,
                   Status__c,
                   Call_Type__c,
                   Duration_in_Minutes__c
            FROM Call_Detail__c
            WHERE OwnerId = :UserInfo.getUserId()
            AND CreatedDate >= :fromDt
            AND CreatedDate < :toDt
        ];

        for (Call_Detail__c c : calls) {

            result.totalCalls++;

            String statusValue = '';

            if (c.Status__c != null) {
                statusValue = c.Status__c.trim().toUpperCase();
            }

            Boolean isConnected =
                connectedStatuses.contains(statusValue);

            if (isConnected) {
                result.connectedCalls++;
            }

            String callType = '';

            if (c.Call_Type__c != null) {
                callType = c.Call_Type__c.toUpperCase();
            }

            Boolean isInbound =
                callType.contains('INBOUND') ||
                callType.contains('INCOMING');

            if (isInbound) {

                result.inboundReceived++;

                if (!isConnected) {
                    result.inboundMissed++;
                }

            } else {

                result.outboundMade++;

                if (isConnected) {
                    result.outboundConnected++;
                } else {
                    result.outboundMissed++;
                }
            }

            if (c.Duration_in_Minutes__c != null && c.Duration_in_Minutes__c > 0) {
                result.minutes += c.Duration_in_Minutes__c;
            }
        }

        if (result.totalCalls > 0) {

            result.connectPercent = Integer.valueOf(
                Math.round(
                    (
                        Decimal.valueOf(result.connectedCalls)
                        / Decimal.valueOf(result.totalCalls)
                    ) * 100
                )
            );
        }

        return result;
    }

    @AuraEnabled(cacheable=true)
    public static CallSummaryWrapper getMyCallSummaryMonthly() {

        CallSummaryWrapper result = new CallSummaryWrapper();

        Date monthStart = Date.today().toStartOfMonth();
        DateTime fromDt = DateTime.newInstance(monthStart, Time.newInstance(0, 0, 0, 0));
        DateTime toDt   = DateTime.now();

        Set<String> connectedStatuses = new Set<String>{
            'ANSWER', 'ANSWERED', 'CONNECTED', 'CALL COMPLETE', 'COMPLETED'
        };

        List<Call_Detail__c> calls = [
            SELECT Id, Status__c, Call_Type__c, Duration_in_Minutes__c
            FROM Call_Detail__c
            WHERE OwnerId = :UserInfo.getUserId()
            AND CreatedDate >= :fromDt
            AND CreatedDate <= :toDt
        ];

        for (Call_Detail__c c : calls) {

            result.totalCalls++;

            String statusValue = c.Status__c != null ? c.Status__c.trim().toUpperCase() : '';
            Boolean isConnected = connectedStatuses.contains(statusValue);
            if (isConnected) { result.connectedCalls++; }

            String callType = c.Call_Type__c != null ? c.Call_Type__c.toUpperCase() : '';
            Boolean isInbound = callType.contains('INBOUND') || callType.contains('INCOMING');

            if (isInbound) {
                result.inboundReceived++;
                if (!isConnected) { result.inboundMissed++; }
            } else {
                result.outboundMade++;
                if (isConnected) { result.outboundConnected++; }
                else { result.outboundMissed++; }
            }

            if (c.Duration_in_Minutes__c != null && c.Duration_in_Minutes__c > 0) {
                result.minutes += c.Duration_in_Minutes__c;
            }
        }

        if (result.totalCalls > 0) {
            result.connectPercent = Integer.valueOf(
                Math.round(
                    (Decimal.valueOf(result.connectedCalls) / Decimal.valueOf(result.totalCalls)) * 100
                )
            );
        }

        return result;
    }

    @AuraEnabled(cacheable=true)
    public static CallSummaryWrapper getMyCallSummaryYearly() {

        CallSummaryWrapper result = new CallSummaryWrapper();

        Date yearStart = Date.newInstance(Date.today().year(), 1, 1);
        DateTime fromDt = DateTime.newInstance(yearStart, Time.newInstance(0, 0, 0, 0));
        DateTime toDt   = DateTime.now();

        Set<String> connectedStatuses = new Set<String>{
            'ANSWER', 'ANSWERED', 'CONNECTED', 'CALL COMPLETE', 'COMPLETED'
        };

        List<Call_Detail__c> calls = [
            SELECT Id, Status__c, Call_Type__c, Duration_in_Minutes__c
            FROM Call_Detail__c
            WHERE OwnerId = :UserInfo.getUserId()
            AND CreatedDate >= :fromDt
            AND CreatedDate <= :toDt
        ];

        for (Call_Detail__c c : calls) {

            result.totalCalls++;

            String statusValue = c.Status__c != null ? c.Status__c.trim().toUpperCase() : '';
            Boolean isConnected = connectedStatuses.contains(statusValue);
            if (isConnected) { result.connectedCalls++; }

            String callType = c.Call_Type__c != null ? c.Call_Type__c.toUpperCase() : '';
            Boolean isInbound = callType.contains('INBOUND') || callType.contains('INCOMING');

            if (isInbound) {
                result.inboundReceived++;
                if (!isConnected) { result.inboundMissed++; }
            } else {
                result.outboundMade++;
                if (isConnected) { result.outboundConnected++; }
                else { result.outboundMissed++; }
            }

            if (c.Duration_in_Minutes__c != null && c.Duration_in_Minutes__c > 0) {
                result.minutes += c.Duration_in_Minutes__c;
            }
        }

        if (result.totalCalls > 0) {
            result.connectPercent = Integer.valueOf(
                Math.round(
                    (Decimal.valueOf(result.connectedCalls) / Decimal.valueOf(result.totalCalls)) * 100
                )
            );
        }

        return result;
    }

    public class CallDetailRow {
        @AuraEnabled public String id;
        @AuraEnabled public String name;
        @AuraEnabled public String phone;
        @AuraEnabled public String source;
        @AuraEnabled public String status;
        @AuraEnabled public String owner;
        @AuraEnabled public String dateShow;
        @AuraEnabled public String recUrl;
        @AuraEnabled public Decimal durationMinutes;
        @AuraEnabled public String siteVisitType;
    }

    public class CallDetailResult {
        @AuraEnabled public List<CallDetailRow> rows;
        @AuraEnabled public Integer totalCount;
        @AuraEnabled public String fromLabel;
        @AuraEnabled public String toLabel;
    }

    @AuraEnabled(cacheable=false)
    public static CallDetailResult getMyCallDetails() {

        Date today = Date.today();

        DateTime today530 = DateTime.newInstance(
            today,
            Time.newInstance(17, 30, 0, 0)
        );

        DateTime fromDt;
        DateTime toDt;

        if (System.now() >= today530) {
            fromDt = today530;
            toDt   = today530.addDays(1);
        } else {
            fromDt = today530.addDays(-1);
            toDt   = today530;
        }

        List<CallDetailRow> rows = new List<CallDetailRow>();

        for (Call_Detail__c c : [
            SELECT Id, Name, Call_Type__c, Status__c, Call_From__c, Call_To__c,
                   Start_Time__c, Owner.Name, Recording_File__c, CreatedDate,
                   Duration_in_Minutes__c, Site_Visit__r.Visit_Type__c
            FROM Call_Detail__c
            WHERE OwnerId = :UserInfo.getUserId()
            AND CreatedDate >= :fromDt
            AND CreatedDate < :toDt
            ORDER BY CreatedDate DESC
        ]) {
            CallDetailRow r = new CallDetailRow();
            r.id     = c.Id;
            r.name   = c.Name;

            String ct = (c.Call_Type__c == null ? '' : c.Call_Type__c).toUpperCase();
            Boolean isInbound = ct.contains('INBOUND') || ct.contains('INCOMING');
            r.phone  = isInbound ? c.Call_From__c : c.Call_To__c;

            r.source = String.isBlank(c.Call_Type__c)
                ? null
                : (isInbound ? 'Inbound' : 'Outbound');

            r.status = c.Status__c;
            r.owner  = c.Owner != null ? c.Owner.Name : '';

            DateTime stamp = c.Start_Time__c != null ? c.Start_Time__c : c.CreatedDate;
            r.dateShow = stamp != null ? stamp.format('dd MMM yyyy, hh:mm a') : '';

            r.recUrl = c.Recording_File__c;
            r.durationMinutes = (c.Duration_in_Minutes__c != null && c.Duration_in_Minutes__c > 0)
                ? c.Duration_in_Minutes__c
                : (c.Duration_in_Minutes__c != null ? 0 : null);
            r.siteVisitType = c.Site_Visit__r != null ? c.Site_Visit__r.Visit_Type__c : null;
            rows.add(r);
        }

        CallDetailResult result = new CallDetailResult();
        result.rows       = rows;
        result.totalCount = rows.size();
        result.fromLabel  = fromDt.format('dd MMM, hh:mm a');
        result.toLabel    = toDt.format('dd MMM, hh:mm a');
        return result;
    }

    @AuraEnabled(cacheable=false)
    public static CallDetailResult getMyCallDetailsByPeriod(String period) {

        DateTime fromDt;
        DateTime toDt;

        if (period == 'year') {
            Date yearStart = Date.newInstance(Date.today().year(), 1, 1);
            fromDt = DateTime.newInstance(yearStart, Time.newInstance(0, 0, 0, 0));
            toDt   = DateTime.now();
        } else if (period == 'month') {
            Date monthStart = Date.today().toStartOfMonth();
            fromDt = DateTime.newInstance(monthStart, Time.newInstance(0, 0, 0, 0));
            toDt   = DateTime.now();
        } else {
            Date today = Date.today();
            DateTime today530 = DateTime.newInstance(today, Time.newInstance(17, 30, 0, 0));
            if (System.now() >= today530) {
                fromDt = today530;
                toDt   = today530.addDays(1);
            } else {
                fromDt = today530.addDays(-1);
                toDt   = today530;
            }
        }

        List<CallDetailRow> rows = new List<CallDetailRow>();

        for (Call_Detail__c c : [
            SELECT Id, Name, Call_Type__c, Status__c, Call_From__c, Call_To__c,
                   Start_Time__c, Owner.Name, Recording_File__c, CreatedDate,
                   Duration_in_Minutes__c, Site_Visit__r.Visit_Type__c
            FROM Call_Detail__c
            WHERE OwnerId = :UserInfo.getUserId()
            AND CreatedDate >= :fromDt
            AND CreatedDate <= :toDt
            ORDER BY CreatedDate DESC
        ]) {
            CallDetailRow r = new CallDetailRow();
            r.id     = c.Id;
            r.name   = c.Name;

            String ct = (c.Call_Type__c == null ? '' : c.Call_Type__c).toUpperCase();
            Boolean isInbound = ct.contains('INBOUND') || ct.contains('INCOMING');
            r.phone  = isInbound ? c.Call_From__c : c.Call_To__c;

            r.source = String.isBlank(c.Call_Type__c) ? null : (isInbound ? 'Inbound' : 'Outbound');
            r.status = c.Status__c;
            r.owner  = c.Owner != null ? c.Owner.Name : '';

            DateTime stamp = c.Start_Time__c != null ? c.Start_Time__c : c.CreatedDate;
            r.dateShow = stamp != null ? stamp.format('dd MMM yyyy, hh:mm a') : '';

            r.recUrl = c.Recording_File__c;
            r.durationMinutes = (c.Duration_in_Minutes__c != null && c.Duration_in_Minutes__c > 0)
                ? c.Duration_in_Minutes__c
                : (c.Duration_in_Minutes__c != null ? 0 : null);
            r.siteVisitType = c.Site_Visit__r != null ? c.Site_Visit__r.Visit_Type__c : null;
            rows.add(r);
        }

        CallDetailResult result = new CallDetailResult();
        result.rows       = rows;
        result.totalCount = rows.size();
        result.fromLabel  = fromDt.format('dd MMM, hh:mm a');
        result.toLabel    = toDt.format('dd MMM, hh:mm a');
        return result;
    }
}