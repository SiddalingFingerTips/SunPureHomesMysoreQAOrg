trigger BookingTrigger on Booking__c (after insert, before update, after update) {
    
    if (Trigger.isBefore && Trigger.isUpdate) {
        BookingTriggerHelper.handleBeforeUpdate(Trigger.new,Trigger.oldMap);  
    }
    
    // Check for After Update context
    if (Trigger.isAfter && Trigger.isUpdate) {
        // Call the helper class method and pass the trigger context variables
        BookingTriggerHelper.handleAfterUpdate(Trigger.new, Trigger.oldMap);
    } 

    // Unit Booking Status follows the booking: Booking Pending -> Booked -> Agreement Executed -> Registered -> Handed Over
    if (Trigger.isAfter) {
        UnitStatusService.fromBookings(Trigger.new, Trigger.oldMap);
    }
}