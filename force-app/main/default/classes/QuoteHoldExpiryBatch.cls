/**
 * Daily: quotes holding a unit past their Expiration Date with no booking are expired,
 * the unit goes back to Available and the admins are alerted (QuoteHoldService).
 * Schedule: System.schedule('Quote Hold Expiry Daily', '0 15 0 * * ?', new QuoteHoldExpiryBatch());
 */
public with sharing class QuoteHoldExpiryBatch implements Database.Batchable<SObject>, Schedulable {

    public Database.QueryLocator start(Database.BatchableContext bc) {
        Set<String> holding = UnitStatusService.csv(Label.Unit_Status_Holding_Quote_Statuses);
        return Database.getQueryLocator(QuoteHoldService.dueQuery());
    }

    public void execute(Database.BatchableContext bc, List<Quote> scope) {
        QuoteHoldService.expire(scope);
    }

    public void finish(Database.BatchableContext bc) {}

    public void execute(SchedulableContext sc) {
        // every Label.Quote_Hold_Reminder_Every_Days days: remind the executives of their holds
        QuoteHoldService.sendReminders();
        Database.executeBatch(new QuoteHoldExpiryBatch(), 50);
    }
}