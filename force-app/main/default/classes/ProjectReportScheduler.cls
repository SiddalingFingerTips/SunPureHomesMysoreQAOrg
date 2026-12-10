global class ProjectReportScheduler implements Schedulable {

    global void execute(SchedulableContext sc) {

        ProjectReportEmailService.sendReport();
    }
}