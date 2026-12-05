trigger BookingTrigger on Booking__c (before update,after update) {
    
    if (Trigger.isBefore && Trigger.isUpdate) {
        BookingTriggerHelper.handleBeforeUpdate(Trigger.new,Trigger.oldMap);  
    }
    
    // Check for After Update context
    if (Trigger.isAfter && Trigger.isUpdate) {
        // Call the helper class method and pass the trigger context variables
        BookingTriggerHelper.handleAfterUpdate(Trigger.new, Trigger.oldMap);
    } 
}