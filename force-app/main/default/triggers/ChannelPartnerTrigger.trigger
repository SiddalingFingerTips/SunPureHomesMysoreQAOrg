/** Keeps the record Name (shown on lookups) and Channel Partner Name in step. */
trigger ChannelPartnerTrigger on Channel_Partner__c (before insert, before update) {
    ChannelPartnerService.syncName(Trigger.new, Trigger.oldMap);
}