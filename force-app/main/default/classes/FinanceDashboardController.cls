/**
 * FinanceDashboardController
 * ---------------------------------------------------------------
 * Powers the "Finance Dashboard" LWC tab.
 *
 * Targets come from the EXISTING Project_Target__c object using its
 * actual fields:
 *   - Sales_Rep__c              (Lookup User - grouping field)
 *   - Target_Month__c           (Date, store as 1st of month)
 *   - Closures_Target_Count__c  (Number)
 *   - Closures_Target_Value__c  (Currency)
 *   - Collections_Target__c     (Currency - single total, no Old/New split)
 *
 * A Sales Rep can have multiple Project_Target__c records for the same
 * month (one per project), so targets are SUMMED per Sales Rep.
 *
 * CLOSURES   : Target = SUM(Closures_Target_Count__c) / SUM(Closures_Target_Value__c)
 *              from Project_Target__c for the month, grouped by Sales_Rep__c.
 *              Actual = Booking__c where Stage__c = 'Booked' and
 *              Booking_Date__c falls in the month, grouped by OwnerId
 *              (Actual Value = SUM(Booking_Amount__c)).
 *              Surplus/Shortfall = Target − Actual.
 *
 * COLLECTIONS: Target = SUM(Collections_Target__c) from Project_Target__c
 *              for the month, grouped by Sales_Rep__c (single total - there
 *              is no separate Old/New target field on this object).
 *              Actual = SUM(Booking_Milestone__c.Paid_Amount__c) where
 *              Milestone_Phase_Completed__c = true and Payment_Date__c
 *              falls in the month, split Old/New via Booking__c.Is_old_data__c
 *              (Actuals still show the Old/New split even though Target doesn't).
 *              Surplus/Shortfall = Actual − Target.
 *
 * NOTE: Field-name assumptions you should double-check against your
 *       org before deploying (easy one-line changes if different):
 *         - Booking value field used for Closures  -> Booking_Amount__c
 *         - Stage value that means "closed/booked" -> 'Booked'
 *         - Milestone date used for Collections     -> Payment_Date__c
 * ---------------------------------------------------------------
 */
public with sharing class FinanceDashboardController {

    // Null-safe: treat a null Decimal as 0 everywhere before doing arithmetic on it.
    private static Decimal nz(Decimal d) {
        return d == null ? 0 : d;
    }

    // ============================================================
    // Wrapper classes
    // ============================================================
    public class ClosureRow implements Comparable {
        @AuraEnabled public Id ownerId;
        @AuraEnabled public String ownerName;
        @AuraEnabled public Integer targetCount;
        @AuraEnabled public Decimal targetValue;
        @AuraEnabled public Integer actualCount;
        @AuraEnabled public Decimal actualValue;
        @AuraEnabled public Integer diffCount;
        @AuraEnabled public Decimal diffValue;

        public Integer compareTo(Object compareTo) {
            ClosureRow other = (ClosureRow) compareTo;
            if (this.ownerName == other.ownerName) { return 0; }
            return this.ownerName > other.ownerName ? 1 : -1;
        }
    }

    public class CollectionRow implements Comparable {
        @AuraEnabled public Id ownerId;
        @AuraEnabled public String ownerName;
        @AuraEnabled public Decimal targetTotal;
        @AuraEnabled public Decimal actualOld;
        @AuraEnabled public Decimal actualNew;
        @AuraEnabled public Decimal actualTotal;
        @AuraEnabled public Decimal diffTotal;

        public Integer compareTo(Object compareTo) {
            CollectionRow other = (CollectionRow) compareTo;
            if (this.ownerName == other.ownerName) { return 0; }
            return this.ownerName > other.ownerName ? 1 : -1;
        }
    }

    // Individual booking behind one Closures row - shown when the row is clicked.
    public class BookingDetailRow {
        @AuraEnabled public Id bookingId;
        @AuraEnabled public String bookingName;
        @AuraEnabled public String projectName;
        @AuraEnabled public String applicantName;
        @AuraEnabled public Decimal bookingAmount;
        @AuraEnabled public Date bookingDate;
    }

    // Booking-wise Target (all-time) / Actual (this month) / Surplus breakdown
    // behind one Collections or Closures row - Old O/S vs New Booking, same rule for both,
    // Target = no date filter, Actual = restricted to the selected month.
    public class CollectionProjectRow {
        @AuraEnabled public Id bookingId;
        @AuraEnabled public String projectName;
        @AuraEnabled public String unitNo;
        @AuraEnabled public String customerName;
        @AuraEnabled public Integer targetOldOs;
        @AuraEnabled public Integer targetNewBooking;
        @AuraEnabled public Integer targetTotal;
        @AuraEnabled public Integer actualOldOs;
        @AuraEnabled public Integer actualNewBooking;
        @AuraEnabled public Integer actualTotal;
        @AuraEnabled public Integer surplusOldOs;
        @AuraEnabled public Integer surplusNewBooking;
        @AuraEnabled public Integer surplusTotal;
    }

    // Project-wise Old O/S vs New Booking count breakdown behind one Closures row.
    public class ClosureProjectRow {
        @AuraEnabled public String projectName;
        @AuraEnabled public Integer oldOsCount;
        @AuraEnabled public Integer newBookingCount;
        @AuraEnabled public Integer totalCount;
    }

    // ============================================================
    // CLOSURES: Target vs Actual
    // ============================================================
    @AuraEnabled(cacheable=true)
    public static List<ClosureRow> getClosuresData(Date monthStart, Integer periodMonths) {
        Integer months = (periodMonths == null || periodMonths < 1) ? 1 : periodMonths;
        Date monthEnd = monthStart.addMonths(months).addDays(-1);

        // ---- Targets: sum across all Project_Target__c for this Sales Rep, across the period ----
        Map<Id, Integer> targetCounts = new Map<Id, Integer>();
        Map<Id, Decimal> targetValues = new Map<Id, Decimal>();
        for (AggregateResult ar : [
            SELECT Sales_Rep__c salesRepId,
                   SUM(Closures_Target_Count__c) cnt,
                   SUM(Closures_Target_Value__c) val
            FROM Project_Target__c
            WHERE Target_Month__c >= :monthStart
              AND Target_Month__c <= :monthEnd
              AND Sales_Rep__c != null
            GROUP BY Sales_Rep__c
        ]) {
            Id repId = (Id) ar.get('salesRepId');
            Decimal cnt = (Decimal) ar.get('cnt');
            targetCounts.put(repId, cnt == null ? 0 : Integer.valueOf(cnt));
            Decimal val = (Decimal) ar.get('val');
            targetValues.put(repId, val == null ? 0 : val);
        }

        // ---- Actuals: Bookings with Stage = 'Booked' this month, grouped by Owner ----
        Map<Id, Integer> actualCounts = new Map<Id, Integer>();
        Map<Id, Decimal> actualValues = new Map<Id, Decimal>();
        for (AggregateResult ar : [
            SELECT OwnerId ownerId, COUNT(Id) cnt, SUM(Booking_Amount__c) val
            FROM Booking__c
            WHERE Stage__c = 'Booked'
              AND Booking_Date__c >= :monthStart
              AND Booking_Date__c <= :monthEnd
            GROUP BY OwnerId
        ]) {
            Id ownerId = (Id) ar.get('ownerId');
            actualCounts.put(ownerId, (Integer) ar.get('cnt'));
            Decimal actualVal = (Decimal) ar.get('val');
            actualValues.put(ownerId, actualVal == null ? 0 : actualVal);
        }

        // ---- Union of reps that have either a target or an actual ----
        Set<Id> repIds = new Set<Id>();
        repIds.addAll(targetCounts.keySet());
        repIds.addAll(actualCounts.keySet());

        Map<Id, String> repNames = new Map<Id, String>();
        for (User u : [SELECT Id, Name FROM User WHERE Id IN :repIds]) {
            repNames.put(u.Id, u.Name);
        }

        List<ClosureRow> rows = new List<ClosureRow>();
        for (Id repId : repIds) {
            ClosureRow row = new ClosureRow();
            row.ownerId = repId;
            row.ownerName = repNames.get(repId);

            row.targetCount = targetCounts.containsKey(repId) ? targetCounts.get(repId) : 0;
            row.targetValue = nz(targetValues.get(repId));

            row.actualCount = actualCounts.containsKey(repId) ? actualCounts.get(repId) : 0;
            row.actualValue = nz(actualValues.get(repId));

            row.diffCount = row.targetCount - row.actualCount;
            row.diffValue = nz(row.targetValue) - nz(row.actualValue);

            rows.add(row);
        }
        rows.sort();
        return rows;
    }

    // ============================================================
    // COLLECTIONS: Target vs Actual (Old / New split)
    // ============================================================
    @AuraEnabled(cacheable=true)
    public static List<CollectionRow> getCollectionsData(Date monthStart) {
        Date monthEnd = monthStart.addMonths(1).addDays(-1);

        // ---- Targets: sum across all Project_Target__c for this Sales Rep/month ----
        // Collections_Target__c is a single total field - no Old/New split on Target.
        Map<Id, Decimal> targetTotalMap = new Map<Id, Decimal>();
        for (AggregateResult ar : [
            SELECT Sales_Rep__c salesRepId,
                   SUM(Collections_Target__c) totalVal
            FROM Project_Target__c
            WHERE Target_Month__c = :monthStart
              AND Sales_Rep__c != null
            GROUP BY Sales_Rep__c
        ]) {
            Id repId = (Id) ar.get('salesRepId');
            Decimal totalVal = (Decimal) ar.get('totalVal');
            targetTotalMap.put(repId, totalVal == null ? 0 : totalVal);
        }

        // ---- Actuals: completed milestones paid this month, split Old/New ----
        Map<Id, Decimal> actualOldMap = new Map<Id, Decimal>();
        Map<Id, Decimal> actualNewMap = new Map<Id, Decimal>();

        for (Booking_Milestone__c bm : [
            SELECT Paid_Amount__c, Booking__r.OwnerId, Booking__r.Is_old_data__c
            FROM Booking_Milestone__c
            WHERE Milestone_Phase_Completed__c = true
              AND Payment_Date__c >= :monthStart
              AND Payment_Date__c <= :monthEnd
              AND Booking__c != null
        ]) {
            if (bm.Booking__r == null) {
                continue; // parent Booking not accessible/resolvable - skip safely
            }
            Id ownerId = bm.Booking__r.OwnerId;
            Decimal paid = bm.Paid_Amount__c == null ? 0 : bm.Paid_Amount__c;

            if (bm.Booking__r.Is_old_data__c == true) {
                actualOldMap.put(ownerId, (actualOldMap.containsKey(ownerId) ? actualOldMap.get(ownerId) : 0) + paid);
            } else {
                actualNewMap.put(ownerId, (actualNewMap.containsKey(ownerId) ? actualNewMap.get(ownerId) : 0) + paid);
            }
        }

        // ---- Union of reps that have either a target or an actual ----
        Set<Id> repIds = new Set<Id>();
        repIds.addAll(targetTotalMap.keySet());
        repIds.addAll(actualOldMap.keySet());
        repIds.addAll(actualNewMap.keySet());

        Map<Id, String> repNames = new Map<Id, String>();
        for (User u : [SELECT Id, Name FROM User WHERE Id IN :repIds]) {
            repNames.put(u.Id, u.Name);
        }

        List<CollectionRow> rows = new List<CollectionRow>();
        for (Id repId : repIds) {
            CollectionRow row = new CollectionRow();
            row.ownerId = repId;
            row.ownerName = repNames.get(repId);

            row.targetTotal = nz(targetTotalMap.get(repId));

            row.actualOld = nz(actualOldMap.get(repId));
            row.actualNew = nz(actualNewMap.get(repId));
            row.actualTotal = row.actualOld + row.actualNew;

            row.diffTotal = row.actualTotal - row.targetTotal;

            rows.add(row);
        }
        rows.sort();
        return rows;
    }

    // ============================================================
    // DRILL-DOWN: Individual bookings behind one Closures row
    // ============================================================
    @AuraEnabled(cacheable=true)
    public static List<BookingDetailRow> getClosureBookingDetails(Date monthStart, Id ownerId) {
        Date monthEnd = monthStart.addMonths(1).addDays(-1);
        List<BookingDetailRow> rows = new List<BookingDetailRow>();

        for (Booking__c b : [
            SELECT Name, Project__r.Name, Full_Name__c, Applicant_Name__c,
                   Booking_Amount__c, Booking_Date__c
            FROM Booking__c
            WHERE Stage__c = 'Booked'
              AND OwnerId = :ownerId
              AND Booking_Date__c >= :monthStart
              AND Booking_Date__c <= :monthEnd
            ORDER BY Booking_Date__c
        ]) {
            BookingDetailRow row = new BookingDetailRow();
            row.bookingId = b.Id;
            row.bookingName = b.Name;
            row.projectName = (b.Project__r != null) ? b.Project__r.Name : null;
            row.applicantName = String.isNotBlank(b.Full_Name__c) ? b.Full_Name__c : b.Applicant_Name__c;
            row.bookingAmount = nz(b.Booking_Amount__c);
            row.bookingDate = b.Booking_Date__c;
            rows.add(row);
        }
        return rows;
    }

    // ============================================================
    // DRILL-DOWN: Booking-wise (Project + Unit No + Customer) Target
    // (all-time) / Actual (this month) / Surplus - Old O/S vs New Booking
    // ============================================================
    @AuraEnabled(cacheable=true)
    public static List<CollectionProjectRow> getCollectionsBookingDetails(Date monthStart, Id ownerId, Integer periodMonths) {
        Integer months = (periodMonths == null || periodMonths < 1) ? 1 : periodMonths;
        Date monthEnd = monthStart.addMonths(months).addDays(-1);

        Map<Id, String> projectNameByBooking = new Map<Id, String>();
        Map<Id, String> unitNoByBooking = new Map<Id, String>();
        Map<Id, String> customerByBooking = new Map<Id, String>();
        Map<Id, Integer> targetOldOsByBooking = new Map<Id, Integer>();
        Map<Id, Integer> actualOldOsByBooking = new Map<Id, Integer>();
        Map<Id, Integer> targetNewByBooking = new Map<Id, Integer>();
        Map<Id, Integer> actualNewByBooking = new Map<Id, Integer>();

        // ---- OLD O/S: completed milestones on Stage = 'Booked' bookings, per booking ----
        // Target = all-time count of completed milestones. Actual = this month's count.
        for (Booking_Milestone__c bm : [
            SELECT Booking__c, Booking__r.Project__r.Name, Booking__r.Unit_No__c,
                   Booking__r.Full_Name__c, Booking__r.Applicant_Name__c, Payment_Date__c
            FROM Booking_Milestone__c
            WHERE Milestone_Phase_Completed__c = true
              AND Booking__r.OwnerId = :ownerId
              AND Booking__r.Stage__c = 'Booked'
        ]) {
            if (bm.Booking__r == null || bm.Booking__c == null) {
                continue;
            }
            Id bId = bm.Booking__c;
            projectNameByBooking.put(bId, (bm.Booking__r.Project__r != null) ? bm.Booking__r.Project__r.Name : 'No Project');
            unitNoByBooking.put(bId, bm.Booking__r.Unit_No__c);
            customerByBooking.put(bId, String.isNotBlank(bm.Booking__r.Full_Name__c)
                ? bm.Booking__r.Full_Name__c
                : bm.Booking__r.Applicant_Name__c);

            targetOldOsByBooking.put(bId, (targetOldOsByBooking.containsKey(bId) ? targetOldOsByBooking.get(bId) : 0) + 1);

            if (bm.Payment_Date__c != null && bm.Payment_Date__c >= monthStart && bm.Payment_Date__c <= monthEnd) {
                actualOldOsByBooking.put(bId, (actualOldOsByBooking.containsKey(bId) ? actualOldOsByBooking.get(bId) : 0) + 1);
            }
        }

        // ---- NEW BOOKING: bookings at Stage = 'Pre Booking Approval', per booking ----
        // Target = 1 (counts toward the new-booking pipeline). Actual = 1 if booked this month.
        for (Booking__c b : [
            SELECT Id, Project__r.Name, Unit_No__c, Full_Name__c, Applicant_Name__c, Booking_Date__c
            FROM Booking__c
            WHERE Stage__c = 'Pre Booking Approval'
              AND OwnerId = :ownerId
        ]) {
            projectNameByBooking.put(b.Id, (b.Project__r != null) ? b.Project__r.Name : 'No Project');
            unitNoByBooking.put(b.Id, b.Unit_No__c);
            customerByBooking.put(b.Id, String.isNotBlank(b.Full_Name__c) ? b.Full_Name__c : b.Applicant_Name__c);

            targetNewByBooking.put(b.Id, 1);
            if (b.Booking_Date__c != null && b.Booking_Date__c >= monthStart && b.Booking_Date__c <= monthEnd) {
                actualNewByBooking.put(b.Id, 1);
            }
        }

        // ---- Combine into one row per booking ----
        Set<Id> allBookingIds = new Set<Id>();
        allBookingIds.addAll(targetOldOsByBooking.keySet());
        allBookingIds.addAll(targetNewByBooking.keySet());

        List<CollectionProjectRow> rows = new List<CollectionProjectRow>();
        for (Id bId : allBookingIds) {
            CollectionProjectRow row = new CollectionProjectRow();
            row.bookingId = bId;
            row.projectName = projectNameByBooking.get(bId);
            row.unitNo = unitNoByBooking.get(bId);
            row.customerName = customerByBooking.get(bId);

            row.targetOldOs = targetOldOsByBooking.containsKey(bId) ? targetOldOsByBooking.get(bId) : 0;
            row.targetNewBooking = targetNewByBooking.containsKey(bId) ? targetNewByBooking.get(bId) : 0;
            row.targetTotal = row.targetOldOs + row.targetNewBooking;

            row.actualOldOs = actualOldOsByBooking.containsKey(bId) ? actualOldOsByBooking.get(bId) : 0;
            row.actualNewBooking = actualNewByBooking.containsKey(bId) ? actualNewByBooking.get(bId) : 0;
            row.actualTotal = row.actualOldOs + row.actualNewBooking;

            row.surplusOldOs = row.actualOldOs - row.targetOldOs;
            row.surplusNewBooking = row.actualNewBooking - row.targetNewBooking;
            row.surplusTotal = row.actualTotal - row.targetTotal;

            rows.add(row);
        }
        return rows;
    }

    // ============================================================
    // DRILL-DOWN: Project-wise Old O/S vs New Booking counts
    // behind one Closures row (same rule as the Collections drill-down)
    // ============================================================
    @AuraEnabled(cacheable=true)
    public static List<ClosureProjectRow> getClosureProjectBreakdown(Date monthStart, Id ownerId) {
        Date monthEnd = monthStart.addMonths(1).addDays(-1);

        Map<String, Integer> oldOsCounts = new Map<String, Integer>();
        Map<String, Integer> newBookingCounts = new Map<String, Integer>();
        Map<String, String> projectNames = new Map<String, String>();

        // ---- Old O/S: same rule as the main Closures Actual count - Stage = 'Booked',
        //      Booking_Date in this month - grouped by project ----
        for (AggregateResult ar : [
            SELECT Project__c projId, Project__r.Name projName, COUNT(Id) cnt
            FROM Booking__c
            WHERE Stage__c = 'Booked'
              AND OwnerId = :ownerId
              AND Booking_Date__c >= :monthStart
              AND Booking_Date__c <= :monthEnd
            GROUP BY Project__c, Project__r.Name
        ]) {
            Id projId = (Id) ar.get('projId');
            String key = (projId != null) ? String.valueOf(projId) : 'none';
            projectNames.put(key, (String) ar.get('projName') != null ? (String) ar.get('projName') : 'No Project');
            oldOsCounts.put(key, (Integer) ar.get('cnt'));
        }

        // ---- New Booking: bookings still at Stage = 'Pre Booking Approval' this month ----
        for (Booking__c b : [
            SELECT Project__c, Project__r.Name
            FROM Booking__c
            WHERE Stage__c = 'Pre Booking Approval'
              AND OwnerId = :ownerId
              AND Booking_Date__c >= :monthStart
              AND Booking_Date__c <= :monthEnd
        ]) {
            String key = (b.Project__c != null) ? String.valueOf(b.Project__c) : 'none';
            projectNames.put(key, (b.Project__r != null) ? b.Project__r.Name : 'No Project');
            newBookingCounts.put(key, (newBookingCounts.containsKey(key) ? newBookingCounts.get(key) : 0) + 1);
        }

        // ---- Combine into one row per project ----
        Set<String> allKeys = new Set<String>();
        allKeys.addAll(oldOsCounts.keySet());
        allKeys.addAll(newBookingCounts.keySet());

        List<ClosureProjectRow> rows = new List<ClosureProjectRow>();
        for (String key : allKeys) {
            ClosureProjectRow row = new ClosureProjectRow();
            row.projectName = projectNames.get(key);
            row.oldOsCount = oldOsCounts.containsKey(key) ? oldOsCounts.get(key) : 0;
            row.newBookingCount = newBookingCounts.containsKey(key) ? newBookingCounts.get(key) : 0;
            row.totalCount = row.oldOsCount + row.newBookingCount;
            rows.add(row);
        }
        return rows;
    }
}