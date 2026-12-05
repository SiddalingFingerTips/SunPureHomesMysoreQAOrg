public with sharing class UserProjectReportController {

    // ==========================================
    // INNER CLASSES
    // ==========================================

    public class ReportRow {
        @AuraEnabled public String userName { get; set; }
        @AuraEnabled public String metricName { get; set; }
        @AuraEnabled public Map<String, Integer> projectCounts { get; set; }

        public ReportRow() {
            projectCounts = new Map<String, Integer>();
        }
    }

    // ✅ VF-specific wrapper with showUser + rowTotal
    public class ReportRowVF {
        public String userName              { get; set; }
        public String metricName            { get; set; }
        public Map<String, Integer> projectCounts { get; set; }
        public Boolean showUser             { get; set; }
        public Integer rowTotal             { get; set; }
    }

    // ==========================================
    // INSTANCE GETTERS FOR VISUALFORCE
    // ==========================================

    public List<String> getProjectNames() {
        List<Project__c> projects = [
            SELECT Id, Name
            FROM Project__c
            ORDER BY Name
        ];
        List<String> names = new List<String>();
        for (Project__c p : projects) {
            names.add(p.Name);
        }
        return names;
    }

    // ✅ Replaces old getReportForVF() — now returns ReportRowVF with showUser + rowTotal
    public List<ReportRowVF> getReportForVF() {
        List<ReportRow> rawData = UserProjectReportController.getReport();
        List<ReportRowVF> result = new List<ReportRowVF>();
        String lastUser = '';

        for (ReportRow row : rawData) {
            ReportRowVF vfRow       = new ReportRowVF();
            vfRow.userName          = row.userName;
            vfRow.metricName        = row.metricName;
            vfRow.projectCounts     = row.projectCounts;
            vfRow.showUser          = (row.userName != lastUser);

            // ✅ Compute row total
            Integer rowTotal = 0;
            for (Integer cnt : row.projectCounts.values()) {
                rowTotal += cnt;
            }
            vfRow.rowTotal = rowTotal;

            if (vfRow.showUser) {
                lastUser = row.userName;
            }
            result.add(vfRow);
        }
        return result;
    }

    // ✅ Column totals map for VF footer row
    public Map<String, Integer> getColumnTotals() {
        List<String> projNames = getProjectNames();
        Map<String, Integer> colTotals = new Map<String, Integer>();
        for (String proj : projNames) {
            colTotals.put(proj, 0);
        }
        for (ReportRow row : UserProjectReportController.getReport()) {
            for (String proj : row.projectCounts.keySet()) {
                if (colTotals.containsKey(proj)) {
                    colTotals.put(proj, colTotals.get(proj) + row.projectCounts.get(proj));
                }
            }
        }
        return colTotals;
    }

    // ✅ Grand total scalar for VF
    public Integer getGrandTotal() {
        Integer total = 0;
        for (Integer val : getColumnTotals().values()) {
            total += val;
        }
        return total;
    }

    // ==========================================
    // AURA ENABLED STATIC METHOD
    // ==========================================

    @AuraEnabled(cacheable=true)
    public static List<ReportRow> getReport() {

        // =============================
        // 5:30 PM WINDOW LOGIC
        // =============================

        Time cutoffTime = Time.newInstance(17, 30, 0, 0);

        Datetime today530PM = Datetime.newInstance(
            Date.today(),
            cutoffTime
        );

        Datetime startDateTime;
        Datetime endDateTime;

        if (System.now() >= today530PM) {
            startDateTime = today530PM;
            endDateTime   = today530PM.addDays(1);
        } else {
            startDateTime = today530PM.addDays(-1);
            endDateTime   = today530PM;
        }

        // =============================
        // USERS
        // =============================

        List<User> users = [
            SELECT Id, Name
            FROM User
            WHERE Sales_Co_ordinators__c = true
            AND IsActive = true
            ORDER BY Name
        ];

        Set<Id> userIds = new Set<Id>();
        for (User u : users) {
            userIds.add(u.Id);
        }

        // =============================
        // PROJECTS
        // =============================

        List<Project__c> projects = [
            SELECT Id, Name
            FROM Project__c
            ORDER BY Name
        ];

        Map<Id, String> projectNameMap = new Map<Id, String>();
        for (Project__c p : projects) {
            projectNameMap.put(p.Id, p.Name);
        }

        // =============================
        // BUILD EMPTY MATRIX
        // =============================

        Map<String, ReportRow> rowMap = new Map<String, ReportRow>();

        List<String> metrics = new List<String>{
            'RNR',
            'Poor',
            'Follow-Up',
            'Interested In Site Visit',
            'Not Called',
            'Interested',
            'Not Interested'
        };

        for (User u : users) {
            for (String metric : metrics) {
                ReportRow row   = new ReportRow();
                row.userName    = u.Name;
                row.metricName  = metric;
                for (Project__c p : projects) {
                    row.projectCounts.put(p.Name, 0);
                }
                rowMap.put(u.Id + '-' + metric, row);
            }
        }

        // =============================
        // LEADS IN WINDOW
        // =============================

        List<Lead> leads = [
            SELECT Id, OwnerId, Project__c, Status
            FROM Lead
            WHERE CreatedDate >= :startDateTime
            AND CreatedDate < :endDateTime
            AND OwnerId IN :userIds
            AND Project__c != null
        ];

        Map<Id, Lead> leadMap = new Map<Id, Lead>(leads);

        // =============================
        // LEAD STATUS COUNTS
        // =============================

        for (Lead ld : leads) {
            String projectName = projectNameMap.get(ld.Project__c);
            if (ld.Status == 'New') {
                increase(rowMap, ld.OwnerId, 'Not Called', projectName);
            } else if (ld.Status == 'Interested') {
                increase(rowMap, ld.OwnerId, 'Interested', projectName);
            }
        }

        // =============================
        // TASK SUB-STATUS COUNTS
        // =============================

        List<Task> tasks = [
            SELECT Id, WhoId, Sub_Status__c, CreatedDate
            FROM Task
            WHERE WhoId IN :leadMap.keySet()
            ORDER BY CreatedDate DESC
        ];

        Set<Id> doneLead = new Set<Id>();

        for (Task t : tasks) {
            if (doneLead.contains(t.WhoId)) {
                continue;
            }
            doneLead.add(t.WhoId);

            Lead ld = leadMap.get(t.WhoId);
            String projectName = projectNameMap.get(ld.Project__c);

            if (t.Sub_Status__c == 'RnR') {
                increase(rowMap, ld.OwnerId, 'RNR', projectName);
            } else if (t.Sub_Status__c == 'Poor') {
                increase(rowMap, ld.OwnerId, 'Poor', projectName);
            } else if (t.Sub_Status__c == 'Follow-Up') {
                increase(rowMap, ld.OwnerId, 'Follow-Up', projectName);
            } else if (t.Sub_Status__c == 'Interested In Site Visit') {
                increase(rowMap, ld.OwnerId, 'Interested In Site Visit', projectName);
            } else if (t.Sub_Status__c == 'Not Interested') {
                increase(rowMap, ld.OwnerId, 'Not Interested', projectName);
            }
        }

        return rowMap.values();
    }

    // ==========================================
    // HELPER
    // ==========================================

    private static void increase(
        Map<String, ReportRow> rowMap,
        Id userId,
        String metric,
        String projectName
    ) {
        String key = userId + '-' + metric;
        if (rowMap.containsKey(key)) {
            ReportRow row = rowMap.get(key);
            row.projectCounts.put(
                projectName,
                row.projectCounts.get(projectName) + 1
            );
        }
    }
}