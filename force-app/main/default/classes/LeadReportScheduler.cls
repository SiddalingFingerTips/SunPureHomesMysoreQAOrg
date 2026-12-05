global class LeadReportScheduler implements Schedulable {
    global void execute(SchedulableContext sc) {
        UserLeadReportController.sendDailyReports();
    }
}