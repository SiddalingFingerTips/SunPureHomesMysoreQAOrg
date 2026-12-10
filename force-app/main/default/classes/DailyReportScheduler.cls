global class DailyReportScheduler implements Schedulable {

    global void execute(SchedulableContext sc) {

        UserWiseDailyReportEmailService.sendDailyReport();
           LeadSourceReportEmailService.sendReport();
         UserProjectReportEmailService.sendReport();

    }
}