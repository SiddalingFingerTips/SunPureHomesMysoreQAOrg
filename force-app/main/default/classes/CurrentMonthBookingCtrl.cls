/**
 * CurrentMonthBookingCtrl
 * ------------------------
 * Returns Booking__c records for the CURRENT calendar month where
 * Stage__c = 'Pre Booking', shaped to match the "New Bookings of
 * Current Month" tracker sheet.
 *
 * IMPORTANT - FIELD MAPPING NOTES (please review before deploying):
 *  1. Object API name is assumed to be "Booking__c". Change it below
 *     if your object has a different API name.
 *  2. "Stage__c" picklist value is assumed to be exactly 'Pre Booking'.
 *     Check Setup > Object Manager > Booking > Fields > Stage for the
 *     exact picklist value (case sensitive) and fix the SOQL if needed.
 *  3. The following columns from the sheet do NOT have a matching
 *     field in your current field list, so they are placeholders
 *     (hardcoded false / 0) below. Create these as Checkbox fields on
 *     Booking__c and wire them in once created:
 *       - KYC Received            -> e.g. KYC_Received__c
 *       - Booking Amount Received -> e.g. Booking_Amount_Received__c
 *       - SA Amount Received      -> e.g. SA_Amount_Received__c
 *       - Agreement Prepared      -> e.g. Agreement_Prepared__c
 *       - Agreement Sent          -> e.g. Agreement_Sent__c
 *     "Booking Form Received" is mapped to the existing
 *     Booking_Form_Submitted__c checkbox, and "Agreement Signed" is
 *     mapped to the existing Agreement_Signed__c checkbox.
 *  4. "SR" (Sales Rep) is mapped to Employee_Name__c - swap this for
 *     the correct field if "SR" means something else in your org.
 *  5. "Receivable on Booking" / "Receivable on Signing Agreement" and
 *     "Received on SA" are approximated using Booking_Amount__c,
 *     Agreement_Value__c and 0 respectively - adjust the arithmetic in
 *     the BookingRow constructor to match your real business formulas.
 */
public with sharing class CurrentMonthBookingCtrl {

    /**
     * monthNumber: 1-12, yearNumber: e.g. 2026.
     * Pass null/null to default to the current calendar month.
     * cacheable=true so the LWC @wire can re-run automatically when
     * monthNumber/yearNumber change, and so refreshApex() can force a
     * fresh read when the user clicks the Refresh button.
     */
    @AuraEnabled(cacheable=true)
    public static List<BookingRow> getPreBookingsForMonth(Integer monthNumber, Integer yearNumber) {
        Date today = Date.today();
        Integer y = (yearNumber == null) ? today.year() : yearNumber;
        Integer m = (monthNumber == null) ? today.month() : monthNumber;

        Date startOfMonth = Date.newInstance(y, m, 1);
        Date endOfMonth = startOfMonth.addMonths(1).addDays(-1);

        List<Booking__c> bookings = [
            SELECT Id,
                   Project__r.Name,
                   Employee_Name__c,
                   Unit_No__c,
                   Customer_Name__c,
                   Booking_Date__c,
                   Total_Consideration_Value__c,
                   Booking_Amount__c,
                   Agreement_Value__c,
                   Total_Amount_Paid__c,
                   Total_MileStone_Pending_Amount__c,
                   Booking_Form_Submitted__c,
                   Agreement_Signed__c,
                   Stage__c
            FROM Booking__c
            WHERE Booking_Date__c >= :startOfMonth
              AND Booking_Date__c <= :endOfMonth
              AND Stage__c = 'Pre Booking Approval'
            ORDER BY Booking_Date__c ASC
        ];

        List<BookingRow> rows = new List<BookingRow>();
        for (Booking__c b : bookings) {
            rows.add(new BookingRow(b));
        }
        return rows;
    }

    /** Flat wrapper shaped exactly like the tracker sheet's columns. */
    public class BookingRow {
        @AuraEnabled public Id      id;
        @AuraEnabled public String  project;
        @AuraEnabled public String  sr;
        @AuraEnabled public String  unitNo;
        @AuraEnabled public String  customerName;
        @AuraEnabled public Date    bookingDate;
        @AuraEnabled public Decimal value;
        @AuraEnabled public Decimal receivableOnBooking;
        @AuraEnabled public Decimal receivableOnSA;
        @AuraEnabled public Decimal receivedOnBooking;
        @AuraEnabled public Decimal receivedOnSA;
        @AuraEnabled public Decimal balanceOnBooking;
        @AuraEnabled public Decimal balanceOnSA;
        @AuraEnabled public Boolean kycReceived;
        @AuraEnabled public Boolean bookingFormReceived;
        @AuraEnabled public Boolean bookingAmountReceived;
        @AuraEnabled public Boolean saAmountReceived;
        @AuraEnabled public Boolean agreementPrepared;
        @AuraEnabled public Boolean agreementSent;
        @AuraEnabled public Boolean agreementSigned;

        public BookingRow(Booking__c b) {
            Decimal bookingAmt = b.Booking_Amount__c == null ? 0 : b.Booking_Amount__c;
            Decimal paidAmt    = b.Total_Amount_Paid__c == null ? 0 : b.Total_Amount_Paid__c;

            this.id                  = b.Id;
            this.project             = b.Project__r != null ? b.Project__r.Name : '';
            this.sr                  = b.Employee_Name__c;
            this.unitNo              = b.Unit_No__c;
            this.customerName        = b.Customer_Name__c;
            this.bookingDate         = b.Booking_Date__c;
            this.value               = b.Total_Consideration_Value__c;
            this.receivableOnBooking = bookingAmt;
            this.receivableOnSA      = b.Agreement_Value__c;
            this.receivedOnBooking   = paidAmt;
            this.receivedOnSA        = 0; // TODO: map to the real "Received on SA" field
            this.balanceOnBooking    = bookingAmt - paidAmt;
            this.balanceOnSA         = b.Total_MileStone_Pending_Amount__c;

            this.kycReceived          = false; // TODO: create KYC_Received__c
            this.bookingFormReceived  = b.Booking_Form_Submitted__c;
            this.bookingAmountReceived = false; // TODO: create Booking_Amount_Received__c
            this.saAmountReceived     = false; // TODO: create SA_Amount_Received__c
            this.agreementPrepared    = false; // TODO: create Agreement_Prepared__c
            this.agreementSent        = false; // TODO: create Agreement_Sent__c
            this.agreementSigned      = b.Agreement_Signed__c;
        }
    }
}