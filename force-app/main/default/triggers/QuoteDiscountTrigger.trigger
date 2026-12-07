trigger QuoteDiscountTrigger on Quote (after insert, after update) {
    if (Trigger.isAfter && (Trigger.isInsert || Trigger.isUpdate)) {
        UnitMilestoneDiscountService.handleQuoteDiscount(Trigger.new, Trigger.oldMap);
        // Approved / In Review quote -> unit Temporarily Blocked; Rejected -> back to Available when nothing else holds it
        UnitStatusService.fromQuotes(Trigger.new, Trigger.oldMap);
    }
}