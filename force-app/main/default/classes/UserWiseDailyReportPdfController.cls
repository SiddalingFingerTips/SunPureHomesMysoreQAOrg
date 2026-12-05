public class UserWiseDailyReportPdfController {
    public List<UserWiseDailyReportController.ReportWrapper> reportData { get; set; }


    public String todayDate { get; set; }
    public UserWiseDailyReportController.ReportWrapper reportTotals { get; set; }

    public UserWiseDailyReportPdfController() {
        this.reportData   = UserWiseDailyReportController.getDailyReport();
        this.todayDate    = Date.today().format();
        this.reportTotals = calculateTotals();
    }

    private UserWiseDailyReportController.ReportWrapper calculateTotals() {

        UserWiseDailyReportController.ReportWrapper totals =
            new UserWiseDailyReportController.ReportWrapper();

        for(UserWiseDailyReportController.ReportWrapper row : this.reportData) {
            totals.todayLeads          += row.todayLeads;
            totals.notCalled           += row.notCalled;
            totals.rnr                 += row.rnr;
            totals.poor                += row.poor;
            totals.followUp            += row.followUp;
            totals.notInterested       += row.notInterested;
            totals.siteVisitScheduled  += row.siteVisitScheduled;
            totals.siteVisitDone       += row.siteVisitDone;
        }

        totals.userName = 'Total';
        return totals;
    }
}