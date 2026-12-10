@isTest
private class ProjectReportSchedulerTest {

    @isTest
    static void testExecute() {

        Test.startTest();

        ProjectReportScheduler scheduler =
            new ProjectReportScheduler();

        scheduler.execute(null);

        Test.stopTest();

       
    }
}