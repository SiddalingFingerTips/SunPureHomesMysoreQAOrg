trigger QuoteDiscountTrigger on Quote (before insert, before update, after insert, after update) {
    if (Trigger.isBefore) {
        // Plot below the TDS threshold (50 lakh): no 1% TDS u/s 194-IA (formula reads Below_TDS_Threshold__c)
        QuoteTdsService.flagBelowThreshold(Trigger.new, Trigger.oldMap);
        // a quote holds its unit for Label.Quote_Hold_Days days (daily job expires it if no booking is made)
        if (Trigger.isInsert) QuoteHoldService.setExpiry(Trigger.new);
    }
    if (Trigger.isAfter && (Trigger.isInsert || Trigger.isUpdate)) {
        UnitMilestoneDiscountService.handleQuoteDiscount(Trigger.new, Trigger.oldMap);
        // Approved / In Review quote -> unit Temporarily Blocked; Rejected -> back to Available when nothing else holds it
        UnitStatusService.fromQuotes(Trigger.new, Trigger.oldMap);
        // Activity timeline: quote created / status changes
    }
}