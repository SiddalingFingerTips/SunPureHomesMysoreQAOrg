public class GallaboxBirthdayReminderBookingScheduler implements Schedulable {

   public void execute(SchedulableContext sc) {

        GallaboxBirthdayReminderBookingBatch batch =new GallaboxBirthdayReminderBookingBatch();
        Database.executeBatch(batch, 20);
    }
}