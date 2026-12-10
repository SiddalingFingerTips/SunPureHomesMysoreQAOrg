/**
 * Allocates a Receipt to the Payment Schedule lines (Payment_Schedule__c) linked to
 * its Booking when Finance approves it.
 *
 * - Runs only when Approval_Status__c becomes 'Approved'. A pending or rejected receipt
 *   never gets line items, so there is nothing to reverse.
 * - Lowest S_No__c first (then created date). Each schedule line takes up to its
 *   pending amount (Amount__c - Paid_Amount__c).
 * - One Receipt_Line_Item__c per schedule line paid. Paid_Amount__c, Payment_Status__c
 *   and Payment_Date__c on the schedule line are updated.
 * - Idempotent: a receipt that already has line items is skipped.
 * - Any amount above the total pending of all schedule lines stays unallocated.
 *
 * Called from ReceiptTrigger (after update).
 */
public without sharing class ReceiptAllocationService {

    public static void allocateOnApproval(List<Receipt__c> newList, Map<Id, Receipt__c> oldMap) {
        if (newList == null || oldMap == null) {
            return;
        }
        Set<Id> receiptIds = new Set<Id>();
        for (Receipt__c r : newList) {
            Receipt__c old = oldMap.get(r.Id);
            if (old != null && r.Approval_Status__c == 'Approved' && old.Approval_Status__c != 'Approved') {
                receiptIds.add(r.Id);
            }
        }
        if (!receiptIds.isEmpty()) {
            allocate(receiptIds);
        }
    }

    public static void allocate(Set<Id> receiptIds) {
        // Skip receipts that were already allocated.
        Set<Id> alreadyAllocated = new Set<Id>();
        for (AggregateResult ar : [
            SELECT Receipt__c rid FROM Receipt_Line_Item__c
            WHERE Receipt__c IN :receiptIds GROUP BY Receipt__c
        ]) {
            alreadyAllocated.add((Id) ar.get('rid'));
        }

        List<Receipt__c> receipts = [
            SELECT Id, Booking__c, Amount__c, Receipt_Date__c
            FROM Receipt__c
            WHERE Id IN :receiptIds AND Id NOT IN :alreadyAllocated
              AND Booking__c != null AND Amount__c > 0
            ORDER BY Receipt_Date__c ASC NULLS LAST, CreatedDate ASC
        ];
        if (receipts.isEmpty()) {
            return;
        }

        Set<Id> bookingIds = new Set<Id>();
        for (Receipt__c r : receipts) {
            bookingIds.add(r.Booking__c);
        }

        Map<Id, List<Payment_Schedule__c>> schedulesByBooking = new Map<Id, List<Payment_Schedule__c>>();
        for (Payment_Schedule__c ps : [
            SELECT Id, Booking__c, Amount__c, Paid_Amount__c, Payment_Status__c, Payment_Date__c
            FROM Payment_Schedule__c
            WHERE Booking__c IN :bookingIds
            ORDER BY S_No__c ASC NULLS LAST, CreatedDate ASC, Id ASC
        ]) {
            if (!schedulesByBooking.containsKey(ps.Booking__c)) {
                schedulesByBooking.put(ps.Booking__c, new List<Payment_Schedule__c>());
            }
            schedulesByBooking.get(ps.Booking__c).add(ps);
        }

        List<Receipt_Line_Item__c> lines = new List<Receipt_Line_Item__c>();
        Map<Id, Payment_Schedule__c> schedulesToUpdate = new Map<Id, Payment_Schedule__c>();

        for (Receipt__c r : receipts) {
            List<Payment_Schedule__c> schedules = schedulesByBooking.get(r.Booking__c);
            if (schedules == null) {
                continue;
            }
            Decimal remaining = r.Amount__c;
            Integer sequence = 1;
            Date paidOn = r.Receipt_Date__c == null ? Date.today() : r.Receipt_Date__c;

            for (Payment_Schedule__c ps : schedules) {
                if (remaining <= 0) {
                    break;
                }
                Decimal amount = ps.Amount__c == null ? 0 : ps.Amount__c;
                Decimal paid = ps.Paid_Amount__c == null ? 0 : ps.Paid_Amount__c;
                Decimal pending = amount - paid;
                if (pending <= 0) {
                    continue;
                }

                Decimal allocated = Math.min(pending, remaining);
                lines.add(new Receipt_Line_Item__c(
                    Receipt__c = r.Id,
                    Payment_Schedule__c = ps.Id,
                    Allocated_Amount__c = allocated,
                    Sequence__c = sequence++
                ));

                // Keep the running totals in memory so a second receipt in the same
                // transaction sees what the first one already paid.
                ps.Paid_Amount__c = paid + allocated;
                if (ps.Paid_Amount__c >= amount) {
                    ps.Payment_Status__c = 'Paid';
                    ps.Payment_Date__c = paidOn;
                } else {
                    ps.Payment_Status__c = 'Partial';
                }
                schedulesToUpdate.put(ps.Id, ps);
                remaining -= allocated;
            }
        }

        if (!lines.isEmpty()) {
            insert lines;
            update schedulesToUpdate.values();
        }
    }
}