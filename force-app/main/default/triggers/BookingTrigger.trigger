trigger BookingTrigger on Booking__c (before insert, after insert, before update, after update) {

    // BRD 2.4: a unit can have only one active booking (no double booking)
    if (Trigger.isBefore) {
        UnitInventoryService.preventDoubleBooking(Trigger.new, Trigger.oldMap);
    }
    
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