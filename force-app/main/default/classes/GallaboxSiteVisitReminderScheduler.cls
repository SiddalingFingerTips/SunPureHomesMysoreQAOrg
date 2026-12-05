public class GallaboxSiteVisitReminderScheduler implements Schedulable {
    public void execute(SchedulableContext sc) {
        Decimal size = SiteVisitNotificationService.setting().Reminder_Batch_Size__c;
        Database.executeBatch(new GallaboxSiteVisitReminderBatch(), size == null || size < 1 ? 1 : size.intValue());
    }
    
       // Call this once to schedule the batch every 30 minutes
    public static void scheduleReminderBatch() {
        // Run at minute 00 and minute 30 of every hour (a job already scheduled is kept)
        scheduleOnce('Gallabox Site Visit Reminder - Every Hour 00', '0 0 * * * ?');
        scheduleOnce('Gallabox Site Visit Reminder - Every Hour 30', '0 30 * * * ?');
    }

    private static void scheduleOnce(String jobName, String cron) {
        if ([SELECT COUNT() FROM CronTrigger WHERE CronJobDetail.Name = :jobName] > 0) return;
        System.schedule(jobName, cron, new GallaboxSiteVisitReminderScheduler());
    }

    

  /*  // Call this once (e.g. from Anonymous Apex / a deploy script) to register all 3 jobs
    public static void scheduleAllJobs() {
        System.schedule('Gallabox Site Visit Reminder - Hourly', '0 0 * * * ?', new GallaboxSiteVisitReminderScheduler());
        System.schedule('Gallabox Site Visit Reminder - Every 3 Hours', '0 0 0/3 * * ?', new GallaboxSiteVisitReminderScheduler());
        System.schedule('Gallabox Site Visit Reminder - Every 24 Hours', '0 0 8 * * ?', new GallaboxSiteVisitReminderScheduler());
    }*/
}