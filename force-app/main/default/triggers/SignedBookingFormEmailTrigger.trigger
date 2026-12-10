trigger SignedBookingFormEmailTrigger on ContentVersion (after insert) {
    if (Trigger.isAfter && Trigger.isInsert) {
        SignedBookingFormEmailService.handleInsert(Trigger.new);
    }
}