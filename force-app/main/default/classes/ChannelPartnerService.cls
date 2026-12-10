/**
 * ChannelPartnerService
 * ---------------------
 * The record Name holds the partner name, so lookups (e.g. Lead > Channel Partner) show the
 * name instead of a CP number (now in Channel_Partner_ID__c). Channel_Partner_Name__c is kept
 * equal to Name for existing reports and list views: whichever of the two was changed wins.
 */
public without sharing class ChannelPartnerService {

    public static void syncName(List<Channel_Partner__c> rows, Map<Id, Channel_Partner__c> oldMap) {
        for (Channel_Partner__c cp : rows) {
            Channel_Partner__c old = oldMap == null ? null : oldMap.get(cp.Id);
            Boolean nameChanged = old == null || cp.Name != old.Name;
            Boolean partnerNameChanged = old != null && cp.Channel_Partner_Name__c != old.Channel_Partner_Name__c;
            if ((partnerNameChanged && !nameChanged) || String.isBlank(cp.Name)) {
                if (String.isNotBlank(cp.Channel_Partner_Name__c)) cp.Name = cp.Channel_Partner_Name__c;
            } else {
                cp.Channel_Partner_Name__c = cp.Name;
            }
        }
    }
}