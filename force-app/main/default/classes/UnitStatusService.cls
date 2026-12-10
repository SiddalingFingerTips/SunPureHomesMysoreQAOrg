/**
 * UnitStatusService
 * -----------------
 * The Unit's Booking Status follows its Quote and Booking (forward only):
 *   Quote Approved / In Review (Create Quote)                -> Temporarily Blocked (+ Booked Opportunity)
 *   Booking created                                          -> Booking Pending
 *   Booking Stage approved (Finance_Approved / Booked)       -> Booked
 *   Booking e-sign Signed or Agreement Signed ticked         -> Agreement Executed
 *   Booking Date of Registration filled                      -> Registered
 *   Booking Handover / Possession Handover date filled       -> Handed Over
 * A unit never moves back here, except: a Quote Rejected while the unit is only Temporarily
 * Blocked, with no other holding quote and no booking -> Available. Cancellation keeps its own
 * flows (Booking_Cancellation / Closeout -> Available). On Hold / Booking Cancelled stay manual.
 * Bookings Cancelled / Finance Rejected / Swap (Unit_Status_Ignored_Booking_Stages) or with an approved
 * swap (Unit_Status_Swap_Approved: Unit__c is then the old, released unit) do not move their unit.
 * Status names and order: Custom Label Unit_Status_Order; quote / booking values: Custom Labels
 * Unit_Status_Holding_Quote_Statuses, Unit_Status_Released_Quote_Statuses,
 * Unit_Status_Approved_Booking_Stages, Unit_Status_ESign_Signed.
 */
public without sharing class UnitStatusService {

    // positions in Label.Unit_Status_Order
    private static final Integer AVAILABLE = 0, BLOCKED = 1, PENDING = 2, BOOKED = 3, AGREEMENT = 4, REGISTERED = 5, HANDED_OVER = 6;

    @TestVisible
    private static List<String> order() {
        List<String> out = new List<String>();
        for (String s : Label.Unit_Status_Order.split(',')) if (String.isNotBlank(s)) out.add(s.trim());
        return out;
    }

    public static Set<String> csv(String v) {
        Set<String> out = new Set<String>();
        if (String.isBlank(v)) return out;
        for (String s : v.split(',')) if (String.isNotBlank(s)) out.add(s.trim());
        return out;
    }

    // =====================================================================  Quote (after insert / update)

    public static void fromQuotes(List<Quote> quotes, Map<Id, Quote> oldMap) {
        try {
            Set<String> holding = csv(Label.Unit_Status_Holding_Quote_Statuses);
            Set<String> released = csv(Label.Unit_Status_Released_Quote_Statuses);
            Map<Id, Integer> target = new Map<Id, Integer>();
            Map<Id, Id> oppOf = new Map<Id, Id>();
            Set<Id> releaseUnits = new Set<Id>();
            String src = Label.Unit_History_Source_Quote;
            for (Quote q : quotes) {
                if (q.Unit__c == null) continue;
                Quote old = oldMap == null ? null : oldMap.get(q.Id);
                Boolean changed = old == null || q.Status != old.Status || q.Unit__c != old.Unit__c;
                if (!changed) continue;
                if (holding.contains(q.Status)) {
                    target.put(q.Unit__c, BLOCKED);
                    oppOf.put(q.Unit__c, q.OpportunityId);
                    UnitInventoryService.note(q.Unit__c, new UnitInventoryService.Cause(src, null, q.Id, q.OpportunityId));
                } else if (released.contains(q.Status)) {
                    releaseUnits.add(q.Unit__c);
                    UnitInventoryService.note(q.Unit__c, new UnitInventoryService.Cause(src, null, q.Id, q.OpportunityId));
                }
            }
            advance(target, oppOf);
            release(releaseUnits, holding);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Unit status from quote not updated: ' + e.getMessage());
        }
    }

    /** Rejected quote: a unit that is only Temporarily Blocked goes back to Available when nothing else holds it. */
    private static void release(Set<Id> unitIds, Set<String> holding) {
        if (unitIds.isEmpty()) return;
        List<String> o = order();
        Set<Id> stillHeld = new Set<Id>();
        for (Quote q : [SELECT Unit__c FROM Quote WHERE Unit__c IN :unitIds AND Status IN :holding]) stillHeld.add(q.Unit__c);
        for (Booking__c b : [SELECT Unit__c FROM Booking__c WHERE Unit__c IN :unitIds]) stillHeld.add(b.Unit__c);
        List<Unit__c> updates = new List<Unit__c>();
        for (Unit__c u : [SELECT Id, Booking_Status__c FROM Unit__c WHERE Id IN :unitIds]) {
            if (stillHeld.contains(u.Id) || u.Booking_Status__c != o[BLOCKED]) continue;
            updates.add(new Unit__c(Id = u.Id, Booking_Status__c = o[AVAILABLE], Booked_Opportunity__c = null));
        }
        save(updates);
    }

    // =====================================================================  Booking (after insert / update)

    public static void fromBookings(List<Booking__c> bookings, Map<Id, Booking__c> oldMap) {
        try {
            Set<String> approved = csv(Label.Unit_Status_Approved_Booking_Stages);
            Set<String> ignored = csv(Label.Unit_Status_Ignored_Booking_Stages);
            String swapped = Label.Unit_Status_Swap_Approved;
            String signed = Label.Unit_Status_ESign_Signed;
            Map<Id, Integer> target = new Map<Id, Integer>();
            Map<Id, Id> oppOf = new Map<Id, Id>();
            for (Booking__c b : bookings) {
                if (b.Unit__c == null) continue;
                // cancelled / rejected bookings keep their own flows; after an approved swap Unit__c is the OLD unit
                if (ignored.contains(b.Stage__c) || (String.isNotBlank(swapped) && b.Swap_Approval_Status__c == swapped)) continue;
                Booking__c old = oldMap == null ? null : oldMap.get(b.Id);
                Integer step = PENDING;
                if (approved.contains(b.Stage__c)) step = BOOKED;
                if (b.Agreement_Signed__c == true || (String.isNotBlank(signed) && b.eSign_Status__c == signed)) step = AGREEMENT;
                if (b.Date_Of_Registration__c != null) step = REGISTERED;
                if (b.Handover_Date__c != null || b.Date_of_Possession_Handover__c != null) step = HANDED_OVER;
                Boolean changed = old == null || b.Stage__c != old.Stage__c || b.Agreement_Signed__c != old.Agreement_Signed__c
                    || b.eSign_Status__c != old.eSign_Status__c || b.Date_Of_Registration__c != old.Date_Of_Registration__c
                    || b.Handover_Date__c != old.Handover_Date__c || b.Date_of_Possession_Handover__c != old.Date_of_Possession_Handover__c
                    || b.Unit__c != old.Unit__c;
                if (!changed) continue;
                if (!target.containsKey(b.Unit__c) || target.get(b.Unit__c) < step) target.put(b.Unit__c, step);
                if (b.Opportunity__c != null) oppOf.put(b.Unit__c, b.Opportunity__c);
                UnitInventoryService.note(b.Unit__c, new UnitInventoryService.Cause(Label.Unit_History_Source_Booking, b.Id, null, b.Opportunity__c));
            }
            advance(target, oppOf);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Unit status from booking not updated: ' + e.getMessage());
        }
    }

    // =====================================================================  helpers

    /** Moves each unit FORWARD to its target status (a status outside the order - On Hold, Booking Cancelled - is left alone). */
    private static void advance(Map<Id, Integer> target, Map<Id, Id> oppOf) {
        target.remove(null);
        if (target.isEmpty()) return;
        List<String> o = order();
        List<Unit__c> updates = new List<Unit__c>();
        for (Unit__c u : [SELECT Id, Booking_Status__c, Booked_Opportunity__c FROM Unit__c WHERE Id IN :target.keySet()]) {
            Integer now = u.Booking_Status__c == null ? AVAILABLE : o.indexOf(u.Booking_Status__c);
            Integer want = target.get(u.Id);
            if (now < 0 || want <= now || want >= o.size()) continue;
            Unit__c upd = new Unit__c(Id = u.Id, Booking_Status__c = o[want]);
            Id opp = oppOf.get(u.Id);
            if (opp != null && u.Booked_Opportunity__c != opp) upd.Booked_Opportunity__c = opp;
            updates.add(upd);
        }
        save(updates);
    }

    private static void save(List<Unit__c> updates) {
        if (updates.isEmpty()) return;
        for (Database.SaveResult r : Database.update(updates, false, AccessLevel.SYSTEM_MODE)) {
            if (!r.isSuccess()) System.debug(LoggingLevel.ERROR, 'Unit status not updated: ' + r.getErrors()[0].getMessage());
        }
    }
}