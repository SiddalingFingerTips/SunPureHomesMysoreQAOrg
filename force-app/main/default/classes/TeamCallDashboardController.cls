public with sharing class TeamCallDashboardController {

    private static final Set<String> CONNECTED_STATUSES = new Set<String>{
        'ANSWER',
        'ANSWERED',
        'CONNECTED',
        'CALL COMPLETE',
        'COMPLETED'
    };

    @AuraEnabled(cacheable=true)
    public static TeamCallData getTeamCallSummary() {
        TeamCallData result = new TeamCallData();

        Id currentUserId = UserInfo.getUserId();

        List<User> coordinatorUsers = [
            SELECT Id, Name
            FROM User
            WHERE Sales_Co_ordinators__c = true
            AND IsActive = true
            AND UserType = 'Standard'
        ];

        Set<Id> allUserIds = new Set<Id>{ currentUserId };
        for (User u : coordinatorUsers) {
            allUserIds.add(u.Id);
        }

        Date today = Date.today();
        DateTime today530 = DateTime.newInstance(
            today,
            Time.newInstance(17, 30, 0, 0)
        );
        DateTime fromDt;
        DateTime toDt;
        if (System.now() >= today530) {
            fromDt = today530;
            toDt = today530.addDays(1);
        } else {
            fromDt = today530.addDays(-1);
            toDt = today530;
        }

        List<Call_Detail__c> calls = [
            SELECT Id,
                   OwnerId,
                   Status__c,
                   Call_Type__c,
                   Duration_in_Minutes__c
            FROM Call_Detail__c
            WHERE OwnerId IN :allUserIds
            AND CreatedDate >= :fromDt
            AND CreatedDate < :toDt
        ];

        Map<Id, CallSummaryWrapper> summaryByUser = new Map<Id, CallSummaryWrapper>();
        Map<Id, Map<String, Integer>> statusCountsByUser = new Map<Id, Map<String, Integer>>();
        for (Id uId : allUserIds) {
            summaryByUser.put(uId, new CallSummaryWrapper());
            statusCountsByUser.put(uId, new Map<String, Integer>());
        }

        for (Call_Detail__c c : calls) {
            CallSummaryWrapper summary = summaryByUser.get(c.OwnerId);
            if (summary == null) {
                continue;
            }

            summary.totalCalls++;

            String statusValue = c.Status__c != null ? c.Status__c.trim().toUpperCase() : 'UNKNOWN';
            Boolean isConnected = CONNECTED_STATUSES.contains(statusValue);
            if (isConnected) {
                summary.connectedCalls++;
            }

            Map<String, Integer> userStatusCounts = statusCountsByUser.get(c.OwnerId);
            Integer existing = userStatusCounts.containsKey(statusValue) ? userStatusCounts.get(statusValue) : 0;
            userStatusCounts.put(statusValue, existing + 1);

            String callType = c.Call_Type__c != null ? c.Call_Type__c.toUpperCase() : '';
            Boolean isInbound = callType.contains('INBOUND') || callType.contains('INCOMING');

            if (isInbound) {
                summary.inboundReceived++;
                if (isConnected) {
                    summary.inboundConnected++;
                } else {
                    summary.inboundMissed++;
                }
            } else {
                summary.outboundMade++;
                if (isConnected) {
                    summary.outboundConnected++;
                } else {
                    summary.outboundMissed++;
                }
            }

            if (c.Duration_in_Minutes__c != null) {
                summary.minutes += c.Duration_in_Minutes__c;
            }
        }

        for (Id uId : allUserIds) {
            CallSummaryWrapper summary = summaryByUser.get(uId);

            if (summary.totalCalls > 0) {
                summary.connectPercent = Integer.valueOf(
                    Math.round(
                        (Decimal.valueOf(summary.connectedCalls) / Decimal.valueOf(summary.totalCalls)) * 100
                    )
                );
            }

            List<StatusCount> chips = new List<StatusCount>();
            for (String statusKey : statusCountsByUser.get(uId).keySet()) {
                StatusCount sc = new StatusCount();
                sc.status = statusKey;
                sc.count = statusCountsByUser.get(uId).get(statusKey);
                sc.isConnected = CONNECTED_STATUSES.contains(statusKey);
                chips.add(sc);
            }
            chips.sort(new StatusCountComparator());
            summary.statusCounts = chips;
        }

        result.teamLead = new TeamMemberCallData();
        result.teamLead.userId = currentUserId;
        result.teamLead.name = UserInfo.getName();
        result.teamLead.summary = summaryByUser.get(currentUserId);

        List<TeamMemberCallData> coordinatorRows = new List<TeamMemberCallData>();
        for (User u : coordinatorUsers) {
            TeamMemberCallData row = new TeamMemberCallData();
            row.userId = u.Id;
            row.name = u.Name;
            row.summary = summaryByUser.get(u.Id);
            coordinatorRows.add(row);
        }

        coordinatorRows.sort(new ConnectPctAscComparator());
        result.coordinators = coordinatorRows;

        result.coordinatorSubtotal = buildSubtotal(coordinatorRows);

        List<TeamMemberCallData> allRows = new List<TeamMemberCallData>(coordinatorRows);
        allRows.add(result.teamLead);
        result.grandTotal = buildSubtotal(allRows);

        return result;
    }

    @AuraEnabled
    public static List<CallDetailRow> getAgentCallDetails(Id userId) {
        List<CallDetailRow> rows = new List<CallDetailRow>();

        Date today = Date.today();
        DateTime today530 = DateTime.newInstance(today, Time.newInstance(17, 30, 0, 0));
        DateTime fromDt;
        DateTime toDt;
        if (System.now() >= today530) {
            fromDt = today530;
            toDt = today530.addDays(1);
        } else {
            fromDt = today530.addDays(-1);
            toDt = today530;
        }

        // Field names confirmed against AdminDashboardController.callDetails() /
        // missedInboundCallDetails() - the working reference for this object.
        List<Call_Detail__c> calls = [
            SELECT Id,
                   Name,
                   Call_From__c,
                   Call_To__c,
                   Status__c,
                   Call_Type__c,
                   Start_Time__c,
                   Duration_in_Minutes__c,
                   Recording_File__c,
                   Owner.Name,
                   Lead__c,
                   Lead__r.Project__r.Name,
                   Lead__r.City__c,
                   CreatedDate
            FROM Call_Detail__c
            WHERE OwnerId = :userId
            AND CreatedDate >= :fromDt
            AND CreatedDate < :toDt
            ORDER BY CreatedDate DESC
        ];

        // Latest Task.Sub_Status__c per Lead — same "Response" logic as
        // AdminDashboardController.leadDetails() (the working reference).
        Set<Id> leadIds = new Set<Id>();
        for (Call_Detail__c c : calls) {
            if (c.Lead__c != null) leadIds.add(c.Lead__c);
        }
        Map<Id,String> latestResponseByLead = new Map<Id,String>();
        if (!leadIds.isEmpty()) {
            try {
                for (Task tk : [
                    SELECT WhoId, Sub_Status__c FROM Task
                    WHERE WhoId IN :leadIds AND WhoId != null
                    ORDER BY CreatedDate DESC, Id DESC
                ]) {
                    if (!latestResponseByLead.containsKey(tk.WhoId)) {
                        latestResponseByLead.put(tk.WhoId, tk.Sub_Status__c);
                    }
                }
            } catch (Exception e) { /* Task/Sub_Status__c unavailable — response stays blank */ }
        }

        for (Call_Detail__c c : calls) {
            CallDetailRow row = new CallDetailRow();
            row.id = c.Id;
            row.name = c.Name;

            String callType = c.Call_Type__c != null ? c.Call_Type__c.toUpperCase() : '';
            Boolean isInbound = callType.contains('INBOUND') || callType.contains('INCOMING');
            row.phone = isInbound ? c.Call_From__c : c.Call_To__c;

            row.project = (c.Lead__r != null && c.Lead__r.Project__r != null) ? c.Lead__r.Project__r.Name : null;
            row.city = (c.Lead__r != null) ? c.Lead__r.City__c : null;
            row.source = c.Call_Type__c;
            row.status = c.Status__c;
            row.recUrl = c.Recording_File__c;
            row.owner = c.Owner.Name;
            row.durationMinutes = c.Duration_in_Minutes__c;

            String resp = (c.Lead__c != null) ? latestResponseByLead.get(c.Lead__c) : null;
            row.response = String.isBlank(resp) ? 'No call yet' : resp;

            DateTime stamp = c.Start_Time__c != null ? c.Start_Time__c : c.CreatedDate;
            row.dateShow = stamp != null ? stamp.format('dd MMM yyyy, hh:mm a') : '';
            row.recordUrl = '/' + c.Id;

            String statusValue = c.Status__c != null ? c.Status__c.trim().toUpperCase() : '';
            row.isConnected = CONNECTED_STATUSES.contains(statusValue);

            rows.add(row);
        }

        return rows;
    }

    public class CallDetailRow {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public String phone;
        @AuraEnabled public String project;
        @AuraEnabled public String city;
        @AuraEnabled public String source;
        @AuraEnabled public String status;
        @AuraEnabled public String recUrl;
        @AuraEnabled public String owner;
        @AuraEnabled public Decimal durationMinutes;
        @AuraEnabled public String dateShow;
        @AuraEnabled public String recordUrl;
        @AuraEnabled public Boolean isConnected;
        @AuraEnabled public String response;
    }

    private static CallSummaryWrapper buildSubtotal(List<TeamMemberCallData> rows) {
        CallSummaryWrapper subtotal = new CallSummaryWrapper();
        for (TeamMemberCallData row : rows) {
            subtotal.totalCalls += row.summary.totalCalls;
            subtotal.inboundReceived += row.summary.inboundReceived;
            subtotal.inboundMissed += row.summary.inboundMissed;
            subtotal.inboundConnected += row.summary.inboundConnected;
            subtotal.outboundMade += row.summary.outboundMade;
            subtotal.outboundConnected += row.summary.outboundConnected;
            subtotal.outboundMissed += row.summary.outboundMissed;
            subtotal.connectedCalls += row.summary.connectedCalls;
            subtotal.minutes += row.summary.minutes;
        }
        if (subtotal.totalCalls > 0) {
            subtotal.connectPercent = Integer.valueOf(
                Math.round(
                    (Decimal.valueOf(subtotal.connectedCalls) / Decimal.valueOf(subtotal.totalCalls)) * 100
                )
            );
        }
        return subtotal;
    }

    private class ConnectPctAscComparator implements Comparator<TeamMemberCallData> {
        public Integer compare(TeamMemberCallData a, TeamMemberCallData b) {
            return a.summary.connectPercent - b.summary.connectPercent;
        }
    }

    private class StatusCountComparator implements Comparator<StatusCount> {
        public Integer compare(StatusCount a, StatusCount b) {
            return b.count - a.count;
        }
    }

    public class TeamCallData {
        @AuraEnabled public TeamMemberCallData teamLead;
        @AuraEnabled public List<TeamMemberCallData> coordinators;
        @AuraEnabled public CallSummaryWrapper coordinatorSubtotal;
        @AuraEnabled public CallSummaryWrapper grandTotal;
    }

    public class TeamMemberCallData {
        @AuraEnabled public Id userId;
        @AuraEnabled public String name;
        @AuraEnabled public CallSummaryWrapper summary;
    }

    public class CallSummaryWrapper {
        @AuraEnabled public Integer totalCalls = 0;
        @AuraEnabled public Integer inboundReceived = 0;
        @AuraEnabled public Integer inboundMissed = 0;
        @AuraEnabled public Integer inboundConnected = 0;
        @AuraEnabled public Integer outboundMade = 0;
        @AuraEnabled public Integer outboundConnected = 0;
        @AuraEnabled public Integer outboundMissed = 0;
        @AuraEnabled public Integer connectedCalls = 0;
        @AuraEnabled public Integer connectPercent = 0;
        @AuraEnabled public Decimal minutes = 0;
        @AuraEnabled public List<StatusCount> statusCounts = new List<StatusCount>();
    }

    public class StatusCount {
        @AuraEnabled public String status;
        @AuraEnabled public Integer count;
        @AuraEnabled public Boolean isConnected;
    }

}