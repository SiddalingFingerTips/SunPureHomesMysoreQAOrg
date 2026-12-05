/**
 * Booking milestones from the Quote's Payment Schedule (Create Quote), so the booking has the same stages
 * and amounts as the quote. Called first by flow Create_Booking_Milestone; bookings whose quote has no
 * Payment Schedule keep the old path (Unit milestones / BookingMilestoneService).
 */
public without sharing class BookingQuoteScheduleService {

    @InvocableMethod(label='Booking Milestones From Quote Schedule'
                     description='Creates Booking Milestones from the Payment Schedule of the booking quote.')
    public static void createFromQuote(List<Id> bookingIds) {
        if (bookingIds == null || bookingIds.isEmpty()) return;
        Map<Id, Id> quoteByBooking = new Map<Id, Id>();
        for (Booking__c b : [SELECT Id, Quote__c FROM Booking__c WHERE Id IN :bookingIds AND Quote__c != null]) {
            quoteByBooking.put(b.Id, b.Quote__c);
        }
        if (quoteByBooking.isEmpty()) return;

        Map<Id, List<Payment_Schedule__c>> byQuote = new Map<Id, List<Payment_Schedule__c>>();
        for (Payment_Schedule__c p : [SELECT Name, Quote__c, S_No__c, Payment_Percent__c, Amount__c
                                      FROM Payment_Schedule__c WHERE Quote__c IN :quoteByBooking.values()
                                      ORDER BY S_No__c ASC NULLS LAST]) {
            if (!byQuote.containsKey(p.Quote__c)) byQuote.put(p.Quote__c, new List<Payment_Schedule__c>());
            byQuote.get(p.Quote__c).add(p);
        }

        Set<Id> already = new Set<Id>();
        for (Booking_Milestone__c bm : [SELECT Booking__c FROM Booking_Milestone__c WHERE Booking__c IN :quoteByBooking.keySet()]) {
            already.add(bm.Booking__c);
        }

        List<Booking_Milestone__c> recs = new List<Booking_Milestone__c>();
        for (Id bookingId : quoteByBooking.keySet()) {
            List<Payment_Schedule__c> stages = byQuote.get(quoteByBooking.get(bookingId));
            if (stages == null || already.contains(bookingId)) continue;
            for (Payment_Schedule__c p : stages) {
                recs.add(new Booking_Milestone__c(
                    Booking__c = bookingId, Name = p.Name, S_No__c = p.S_No__c,
                    Percentage__c = p.Payment_Percent__c, Amount__c = p.Amount__c, Amount_with_Interest__c = p.Amount__c));
            }
        }
        insert recs;
    }
}