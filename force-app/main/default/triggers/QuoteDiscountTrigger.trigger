trigger QuoteDiscountTrigger on Quote (after insert, after update) {
    if (Trigger.isAfter && (Trigger.isInsert || Trigger.isUpdate)) {
        UnitMilestoneDiscountService.handleQuoteDiscount(Trigger.new, Trigger.oldMap);
    }
}