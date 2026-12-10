/**
 * ReceiptMatrixController
 * ------------------------
 * Builds the "Project / SR / Unit / Customer x Day-of-month" receipt
 * matrix shown in the tracker sheet: one row per Booking, one column
 * per calendar day of the chosen month, cell = total Receipt Amount
 * received on that day, plus a "Received Total" column.
 *
 * FIELD / ASSUMPTION NOTES (please review before deploying):
 *  1. Object API names assumed: "Booking__c" and "Receipt__c" (Receipt
 *     is master-detail to Booking, per the field list you shared).
 *  2. Receipt filtering only uses Receipt_Date__c falling inside the
 *     selected month. If you only want CONFIRMED / cleared receipts,
 *     uncomment the Status__c filter below and set the right picklist
 *     value (e.g. 'Cleared', 'Realized', etc. - check Status__c's
 *     picklist values in Object Manager).
 *  3. The Booking query currently pulls EVERY Booking__c record with
 *     no filter, so every row (even ones with zero receipts this
 *     month) shows up - matching the sheet where "-" rows exist too.
 *     If that list is very large in your org, add a WHERE clause here
 *     (e.g. by Project__c, or exclude cancelled/closed bookings via
 *     Stage__c) to keep this fast.
 *  4. "SR" is mapped to Booking__c.Employee_Name__c, same as the
 *     other tracker component - change if "SR" means something else.
 */
public with sharing class ReceiptMatrixController {

    @AuraEnabled(cacheable=true)
    public static MatrixResult getReceiptMatrix(Integer monthNumber, Integer yearNumber) {
        Date today = Date.today();
        Integer y = (yearNumber == null) ? today.year() : yearNumber;
        Integer m = (monthNumber == null) ? today.month() : monthNumber;

        Date startOfMonth = Date.newInstance(y, m, 1);
        Date endOfMonth = startOfMonth.addMonths(1).addDays(-1);
        Integer numDays = endOfMonth.day();

        // Column headers: every calendar day of the selected month.
        List<Date> days = new List<Date>();
        for (Integer d = 1; d <= numDays; d++) {
            days.add(Date.newInstance(y, m, d));
        }

        // ---- 1. Pull this month's receipts, grouped by Booking + Day ----
        Map<Id, Map<Date, Decimal>> receiptsByBooking = new Map<Id, Map<Date, Decimal>>();
        for (Receipt__c r : [
            SELECT Booking__c, Amount__c, Receipt_Date__c
            FROM Receipt__c
            WHERE Receipt_Date__c >= :startOfMonth
              AND Receipt_Date__c <= :endOfMonth
              // AND Status__c = 'Cleared'  -- uncomment + fix value if needed
        ]) {
            if (r.Booking__c == null || r.Receipt_Date__c == null) {
                continue;
            }
            if (!receiptsByBooking.containsKey(r.Booking__c)) {
                receiptsByBooking.put(r.Booking__c, new Map<Date, Decimal>());
            }
            Map<Date, Decimal> byDate = receiptsByBooking.get(r.Booking__c);
            Decimal existing = byDate.containsKey(r.Receipt_Date__c) ? byDate.get(r.Receipt_Date__c) : 0;
            byDate.put(r.Receipt_Date__c, existing + (r.Amount__c == null ? 0 : r.Amount__c));
        }

        // ---- 2. Pull the bookings that make up the rows ----
        // Returns EVERY booking (no LIMIT). The LWC shows the first ~20
        // rows without needing to scroll, and scrolling reveals the rest.
        List<Booking__c> bookings = [
            SELECT Id, Project__r.Name, Employee_Name__c, Unit_No__c, Customer_Name__c
            FROM Booking__c
            ORDER BY Project__r.Name, Unit_No__c
        ];

        List<BookingReceiptRow> rows = new List<BookingReceiptRow>();
        for (Booking__c b : bookings) {
            Map<Date, Decimal> byDate = receiptsByBooking.get(b.Id);
            List<Decimal> dailyAmounts = new List<Decimal>();
            Decimal total = 0;
            for (Date d : days) {
                Decimal amt = (byDate != null && byDate.containsKey(d)) ? byDate.get(d) : 0;
                dailyAmounts.add(amt);
                total += amt;
            }
            rows.add(new BookingReceiptRow(b, dailyAmounts, total));
        }

        MatrixResult result = new MatrixResult();
        result.days = days;
        result.rows = rows;
        return result;
    }

    /** Whole-matrix payload returned to the LWC. */
    public class MatrixResult {
        @AuraEnabled public List<Date> days;
        @AuraEnabled public List<BookingReceiptRow> rows;
    }

    /** One row = one Booking, with its per-day receipt amounts + total. */
    public class BookingReceiptRow {
        @AuraEnabled public Id      bookingId;
        @AuraEnabled public String  project;
        @AuraEnabled public String  sr;
        @AuraEnabled public String  unitNo;
        @AuraEnabled public String  customerName;
        @AuraEnabled public Decimal receivedTotal;
        @AuraEnabled public List<Decimal> dailyAmounts; // same order/length as MatrixResult.days

        public BookingReceiptRow(Booking__c b, List<Decimal> dailyAmounts, Decimal total) {
            this.bookingId     = b.Id;
            this.project        = b.Project__r != null ? b.Project__r.Name : '';
            this.sr             = b.Employee_Name__c;
            this.unitNo         = b.Unit_No__c;
            this.customerName   = b.Customer_Name__c;
            this.dailyAmounts   = dailyAmounts;
            this.receivedTotal  = total;
        }
    }
}