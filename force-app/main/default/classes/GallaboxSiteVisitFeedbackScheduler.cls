public class GallaboxSiteVisitFeedbackScheduler implements Schedulable {
    public void execute(SchedulableContext sc) {
        Database.executeBatch(new GallaboxSiteVisitFeedbackBatch(), 50);
    }

    public static void scheduleJob() {
        System.schedule(
            'Gallabox Site Visit Feedback - Hourly',
            '0 0 * * * ?',
            new GallaboxSiteVisitFeedbackScheduler()
        );
    }
}