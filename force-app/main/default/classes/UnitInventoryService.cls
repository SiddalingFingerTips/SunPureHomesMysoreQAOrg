/**
 * UnitInventoryService - BRD 2.4 inventory controls
 * --------------------------------------------------
 *  - Prevent double booking (BookingTrigger before insert / update): a unit can have only ONE active
 *    booking. Bookings Cancelled / Finance Rejected / Swap (Label Unit_Status_Ignored_Booking_Stages)
 *    or with an approved swap (Label Unit_Status_Swap_Approved: Unit__c is then the old unit) do not count.
 *  - Inventory movement history (UnitTrigger after update): every Booking Status change writes a
 *    Unit_Status_History__c row - old / new status, who, when and the transaction behind it:
 *    Quote / Booking (registered by UnitStatusService), Swap or Cancellation (the unit's booking that
 *    was swapped / cancelled), else Manual. Price changes are kept by Unit field history.
 *  (Base price changes: validation rule Base_Price_Change_Authorised, custom permission Manage_Unit_Pricing.)
 */
public without sharing class UnitInventoryService {

    /** What caused a status change that is about to be saved (set by UnitStatusService). */
    public class Cause {
        public String source;
        public Id bookingId;
        public Id quoteId;
        public Id opportunityId;
        public Cause(String source, Id bookingId, Id quoteId, Id opportunityId) {
            this.source = source; this.bookingId = bookingId; this.quoteId = quoteId; this.opportunityId = opportunityId;
        }
    }
    private static Map<Id, Cause> causeByUnit = new Map<Id, Cause>();

    public static void note(Id unitId, Cause c) {
        if (unitId != null && c != null) causeByUnit.put(unitId, c);
    }

    private static Set<String> csv(String v) {
        Set<String> out = new Set<String>();
        if (String.isBlank(v)) return out;
        for (String s : v.split(',')) if (String.isNotBlank(s)) out.add(s.trim());
        return out;
    }

    /** An active booking holds its unit. */
    @TestVisible
    private static Boolean isActive(Booking__c b) {
        String swapped = Label.Unit_Status_Swap_Approved;
        return !csv(Label.Unit_Status_Ignored_Booking_Stages).contains(b.Stage__c)
            && !(String.isNotBlank(swapped) && b.Swap_Approval_Status__c == swapped);
    }

    // =====================================================================  double booking

    /** BookingTrigger before insert / update. */
    public static void preventDoubleBooking(List<Booking__c> bookings, Map<Id, Booking__c> oldMap) {
        Map<Id, List<Booking__c>> incoming = new Map<Id, List<Booking__c>>();
        for (Booking__c b : bookings) {
            if (b.Unit__c == null || !isActive(b)) continue;
            Booking__c old = oldMap == null ? null : oldMap.get(b.Id);
            Boolean check = old == null || old.Unit__c != b.Unit__c || !isActive(old);
            if (!check) continue;
            if (!incoming.containsKey(b.Unit__c)) incoming.put(b.Unit__c, new List<Booking__c>());
            incoming.get(b.Unit__c).add(b);
        }
        if (incoming.isEmpty()) return;
        Map<Id, Booking__c> existing = new Map<Id, Booking__c>();
        Set<Id> mine = new Set<Id>();
        for (Booking__c b : bookings) if (b.Id != null) mine.add(b.Id);
        for (Booking__c b : [SELECT Id, Name, Unit__c, Stage__c, Swap_Approval_Status__c FROM Booking__c
                             WHERE Unit__c IN :incoming.keySet() AND Id NOT IN :mine]) {
            if (isActive(b)) existing.put(b.Unit__c, b);
        }
        for (Id unitId : incoming.keySet()) {
            List<Booking__c> list_x = incoming.get(unitId);
            Booking__c other = existing.get(unitId);
            for (Integer i = 0; i < list_x.size(); i++) {
                if (other != null) {
                    list_x[i].addError(String.format(Label.Unit_Already_Booked, new List<Object>{ other.Name }));
                } else if (i > 0) {
                    list_x[i].addError(String.format(Label.Unit_Already_Booked, new List<Object>{ '' }));
                }
            }
        }
    }

    // =====================================================================  movement history

    /** UnitTrigger after update: one history row per Booking Status change. */
    public static void logStatusChanges(List<Unit__c> units, Map<Id, Unit__c> oldMap) {
        try {
            List<Unit__c> changed = new List<Unit__c>();
            for (Unit__c u : units) {
                if (oldMap != null && u.Booking_Status__c != oldMap.get(u.Id).Booking_Status__c) changed.add(u);
            }
            if (changed.isEmpty()) return;
            Map<Id, Cause> inferred = inferCauses(changed);
            List<Unit_Status_History__c> rows = new List<Unit_Status_History__c>();
            Id me = UserInfo.getUserId();
            for (Unit__c u : changed) {
                Cause c = causeByUnit.containsKey(u.Id) ? causeByUnit.remove(u.Id) : inferred.get(u.Id);
                if (c == null) c = new Cause(Label.Unit_History_Source_Manual, null, null, u.Booked_Opportunity__c);
                rows.add(new Unit_Status_History__c(Unit__c = u.Id, Old_Status__c = oldMap.get(u.Id).Booking_Status__c,
                    New_Status__c = u.Booking_Status__c, Changed_On__c = System.now(), Changed_By__c = me,
                    Source__c = c.source, Booking__c = c.bookingId, Quote__c = c.quoteId,
                    Opportunity__c = c.opportunityId != null ? c.opportunityId : u.Booked_Opportunity__c));
            }
            for (Database.SaveResult r : Database.insert(rows, false, AccessLevel.SYSTEM_MODE)) {
                if (!r.isSuccess()) System.debug(LoggingLevel.ERROR, 'Unit status history not saved: ' + r.getErrors()[0].getMessage());
            }
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Unit status history not saved: ' + e.getMessage());
        }
    }

    /** Swap / cancellation flows change the unit themselves: link the booking that was swapped or cancelled just now. */
    private static Map<Id, Cause> inferCauses(List<Unit__c> units) {
        Map<Id, Cause> out = new Map<Id, Cause>();
        Set<Id> ids = new Map<Id, Unit__c>(units).keySet();
        Datetime recent = System.now().addMinutes(-10);
        String swapped = Label.Unit_Status_Swap_Approved;
        Set<String> ignored = csv(Label.Unit_Status_Ignored_Booking_Stages);
        for (Booking__c b : [SELECT Id, Unit__c, Swap_Unit__c, Opportunity__c, Stage__c, Swap_Approval_Status__c
                             FROM Booking__c WHERE (Unit__c IN :ids OR Swap_Unit__c IN :ids) AND LastModifiedDate >= :recent
                             ORDER BY LastModifiedDate DESC]) {
            Boolean swapDone = String.isNotBlank(swapped) && b.Swap_Approval_Status__c == swapped;
            if (swapDone && b.Swap_Unit__c != null && ids.contains(b.Swap_Unit__c) && !out.containsKey(b.Swap_Unit__c)) {
                out.put(b.Swap_Unit__c, new Cause(Label.Unit_History_Source_Swap, b.Id, null, b.Opportunity__c));
            }
            if (b.Unit__c == null || !ids.contains(b.Unit__c) || out.containsKey(b.Unit__c)) continue;
            if (swapDone) out.put(b.Unit__c, new Cause(Label.Unit_History_Source_Swap, b.Id, null, b.Opportunity__c));
            else if (ignored.contains(b.Stage__c)) out.put(b.Unit__c, new Cause(Label.Unit_History_Source_Cancellation, b.Id, null, b.Opportunity__c));
        }
        return out;
    }
}