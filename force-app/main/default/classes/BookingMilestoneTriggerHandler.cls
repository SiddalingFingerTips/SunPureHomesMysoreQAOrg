public with sharing class BookingMilestoneTriggerHandler {

    public static void handle(List<Booking_Milestone__c> records, Map<Id, Booking_Milestone__c> oldMap) {
        Set<Id> bookingIds = new Set<Id>();

        for (Booking_Milestone__c bm : records) {
            if (bm.Booking__c != null) {
                bookingIds.add(bm.Booking__c);
            }
        }

        // Also capture old parent Ids in case Booking__c lookup was changed on update
        if (oldMap != null) {
            for (Booking_Milestone__c oldBm : oldMap.values()) {
                if (oldBm.Booking__c != null) {
                    bookingIds.add(oldBm.Booking__c);
                }
            }
        }

        if (bookingIds.isEmpty()) {
            return;
        }

        recalculateBookingTotals(bookingIds);
    }

    private static void recalculateBookingTotals(Set<Id> bookingIds) {

        Map<Id, Decimal> amountMap = new Map<Id, Decimal>();
        Map<Id, Decimal> paidMap = new Map<Id, Decimal>();
        Map<Id, Decimal> pendingMap = new Map<Id, Decimal>();

        for (Id bId : bookingIds) {
            amountMap.put(bId, 0);
            paidMap.put(bId, 0);
            pendingMap.put(bId, 0);
        }

        List<Id> bookingIdList = new List<Id>(bookingIds);

        for (Booking_Milestone__c bm : [
            SELECT Booking__c, Amount__c, Paid_Amount__c
            FROM Booking_Milestone__c
            WHERE Booking__c IN :bookingIdList
        ]) {
            Id bId = bm.Booking__c;

            Decimal amt = bm.Amount__c == null ? 0 : bm.Amount__c;
            Decimal paid = bm.Paid_Amount__c == null ? 0 : bm.Paid_Amount__c;
            Decimal pending = amt - paid;

            amountMap.put(bId, amountMap.get(bId) + amt);
            paidMap.put(bId, paidMap.get(bId) + paid);
            pendingMap.put(bId, pendingMap.get(bId) + pending);
        }

        List<Booking__c> bookingsToUpdate = new List<Booking__c>();

        for (Id bId : bookingIds) {
            Booking__c b = new Booking__c(Id = bId);
            b.Total_MileStone_Amount__c = amountMap.get(bId);
            b.Total_MileStone_Paid_Amount__c = paidMap.get(bId);
            b.Total_MileStone_Pending_Amount__c = pendingMap.get(bId);
            bookingsToUpdate.add(b);
        }

        if (!bookingsToUpdate.isEmpty()) {
            update bookingsToUpdate;
        }
    }
}