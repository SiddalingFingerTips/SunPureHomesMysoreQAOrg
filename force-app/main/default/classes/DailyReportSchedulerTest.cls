@isTest
private class DailyReportSchedulerTest {

    // ==========================================
    // TEST SCHEDULER EXECUTES
    // ==========================================

    @isTest
    static void testSchedulerExecutes() {

        Test.startTest();

        String cronExp = '0 30 17 * * ?';

        System.schedule(
            'Test Daily Report Scheduler',
            cronExp,
            new DailyReportScheduler()
        );

        Test.stopTest();

        List<CronTrigger> jobs = [
            SELECT Id,
                   CronExpression,
                   State
            FROM CronTrigger
            WHERE CronJobDetail.Name =
                'Test Daily Report Scheduler'
        ];

        System.assertEquals(
            1,
            jobs.size(),
            'One scheduled job should exist'
        );

        System.assertEquals(
            cronExp,
            jobs[0].CronExpression,
            'Cron expression should match'
        );
    }

    // ==========================================
    // TEST SCHEDULER CRON IS 5:30 PM
    // ==========================================

    @isTest
    static void testSchedulerCronTime() {

        Test.startTest();

        String cronExp = '0 30 17 * * ?';

        Id jobId = System.schedule(
            'Test Daily Report Scheduler Time',
            cronExp,
            new DailyReportScheduler()
        );

        Test.stopTest();

        CronTrigger ct = [
            SELECT Id,
                   CronExpression
            FROM CronTrigger
            WHERE Id = :jobId
        ];

        // Verify hours = 17 and minutes = 30
        List<String> parts =
            ct.CronExpression.split(' ');

        System.assertEquals(
            '30',
            parts[1],
            'Scheduler minutes should be 30'
        );

        System.assertEquals(
            '17',
            parts[2],
            'Scheduler hour should be 17 (5 PM)'
        );
    }
}