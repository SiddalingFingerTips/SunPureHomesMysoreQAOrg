trigger BookingMilestoneTrigger on Booking_Milestone__c (
    after insert, after update, after delete, after undelete
) {
    BookingMilestoneTriggerHandler.handle(
        Trigger.isDelete ? Trigger.old : Trigger.new,
        Trigger.oldMap
    );
}