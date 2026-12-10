@isTest
private class LeadReportSchedulerTest {

    // ── Test 1: Scheduler executes without error ──
    @isTest
    static void testSchedulerExecutes() {
        Test.startTest();
        String cronExp = '0 57 17 * * ?';
        System.schedule('Test Daily Lead Report', cronExp, new LeadReportScheduler());
        Test.stopTest();

        // Verify job was scheduled
        CronTrigger ct = [
            SELECT Id, CronExpression, State
            FROM CronTrigger
            WHERE CronJobDetail.Name = 'Test Daily Lead Report'
            LIMIT 1
        ];
        System.assertEquals('0 57 17 * * ?', ct.CronExpression);
        System.assertEquals('WAITING', ct.State);
    }

    // ── Test 2: execute() method runs directly ──
    @isTest
    static void testExecuteDirectly() {
        Test.startTest();
        LeadReportScheduler scheduler = new LeadReportScheduler();
        // Pass null context — safe for unit testing
        scheduler.execute(null);
        Test.stopTest();

        System.assert(true, 'execute() completed without error');
    }
}