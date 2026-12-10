/**
 * Daily: planned leave (Home > User Availability, Leave column) starts on its first day and ends
 * the day after its last day (UserAvailabilityService.applyLeaveDates).
 * Scheduled once: System.schedule('User Leave Daily', '0 5 0 * * ?', new UserLeaveScheduler());
 */
public with sharing class UserLeaveScheduler implements Schedulable {
    public void execute(SchedulableContext sc) {
        UserAvailabilityService.applyLeaveDates(Date.today());
    }
}