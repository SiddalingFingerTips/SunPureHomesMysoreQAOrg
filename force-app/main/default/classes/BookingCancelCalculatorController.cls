/**
 * Persists the cancellation / refund computation captured in bookingCancelCalculator LWC.
 * Line items are fully replaced on every save (delete existing, insert current).
 * Cancellation_Charge_Line__c uses a Lookup to Booking__c, so the explicit delete below
 * is what keeps child rows in step — there is no cascade from the parent.
 */
public without sharing class BookingCancelCalculatorController {

    private static final String STATUS_PENDING = 'Pending';
    private static final String STATUS_NOT_APPLICABLE = 'Not Applicable';

    public class LineInput {
        @AuraEnabled public String lineType { get; set; }
        @AuraEnabled public String particulars { get; set; }
        @AuraEnabled public Decimal baseAmount { get; set; }
        @AuraEnabled public Decimal ratePercent { get; set; }
        @AuraEnabled public Boolean waived { get; set; }
        @AuraEnabled public Decimal finalDeduction { get; set; }
    }

    public class CancellationInput {
        @AuraEnabled public Id bookingId { get; set; }
        @AuraEnabled public Decimal totalCancellationCharges { get; set; }
        @AuraEnabled public Decimal refundableAmount { get; set; }
        @AuraEnabled public String financeRemark { get; set; }
        @AuraEnabled public List<LineInput> lines { get; set; }
    }

    @AuraEnabled
    public static Booking__c saveCancellation(CancellationInput payload) {
        if (payload == null || payload.bookingId == null) {
            throw new AuraHandledException('Booking record is missing.');
        }
        if (String.isBlank(payload.financeRemark)) {
            throw new AuraHandledException('Finance remark is required.');
        }
        assertWriteable();

        String batchId = generateBatchId();

        Savepoint sp = Database.setSavepoint();
        try {
            // 1. Drop the previous computation for this booking.
            List<Cancellation_Charge_Line__c> existing = [
                SELECT Id
                FROM Cancellation_Charge_Line__c
                WHERE Booking__c = :payload.bookingId
                WITH USER_MODE
            ];
            if (!existing.isEmpty()) {
                delete existing;
            }

            // 2. Recreate from what is on screen right now.
            List<Cancellation_Charge_Line__c> lines = new List<Cancellation_Charge_Line__c>();
            if (payload.lines != null) {
                for (LineInput li : payload.lines) {
                    if (String.isBlank(li.particulars)) {
                        continue;
                    }
                    lines.add(new Cancellation_Charge_Line__c(
                        Booking__c = payload.bookingId,
                        Line_Type__c = li.lineType,
                        Particulars__c = li.particulars.trim().left(255),
                        Base_Amount__c = scale(li.baseAmount),
                        Rate_Percent__c = li.ratePercent,
                        Waived__c = li.waived == true,
                        Final_Deduction__c = scale(li.finalDeduction),
                        Computation_Batch__c = batchId
                    ));
                }
            }
            if (!lines.isEmpty()) {
                insert lines;
            }

            // 3. Stamp the parent booking.
            //    Total_Cancellation_Charges__c is a formula field — the writable
            //    counterpart is Cancellation_Charges__c.
            //    Nothing to refund means there is nothing for finance to action,
            //    so the status skips Pending and lands on Not Applicable.
            Decimal refund = scale(payload.refundableAmount);

            update new Booking__c(
                Id = payload.bookingId,
                Cancel_Finance_Initiated_By__c = UserInfo.getName(),
                Cancel_Finance_DateTime__c = System.now(),
                Finance_Remarks__c = payload.financeRemark.trim().left(255),
                Cancellation_Charges__c = scale(payload.totalCancellationCharges),
                Refundable_Amount__c = refund,
                Refundable_Status__c = refund > 0 ? STATUS_PENDING : STATUS_NOT_APPLICABLE
            );
        } catch (DmlException e) {
            Database.rollback(sp);
            throw new AuraHandledException(e.getDmlMessage(0));
        } catch (Exception e) {
            Database.rollback(sp);
            throw new AuraHandledException(e.getMessage());
        }

        return [
            SELECT Id, Name, Cancellation_Charges__c, Refundable_Amount__c,
                   Refundable_Status__c, Cancel_Finance_DateTime__c,
                   Cancel_Finance_Initiated_By__c, Finance_Remarks__c
            FROM Booking__c
            WHERE Id = :payload.bookingId
            WITH USER_MODE
            LIMIT 1
        ];
    }

    /** Returns the last saved lines in insert order, so the screen can reopen on them. */
    @AuraEnabled(cacheable=true)
    public static List<Cancellation_Charge_Line__c> getSavedLines(Id bookingId) {
        return [
            SELECT Id, Name, Line_Type__c, Particulars__c, Base_Amount__c,
                   Rate_Percent__c, Waived__c, Final_Deduction__c, Computation_Batch__c
            FROM Cancellation_Charge_Line__c
            WHERE Booking__c = :bookingId
            WITH USER_MODE
            ORDER BY Name ASC
        ];
    }

    private static void assertWriteable() {
        Map<String, Schema.SObjectField> bookingFields = Schema.SObjectType.Booking__c.fields.getMap();
        for (String apiName : new String[]{
            'Cancel_Finance_Initiated_By__c', 'Cancel_Finance_DateTime__c', 'Finance_Remarks__c',
            'Cancellation_Charges__c', 'Refundable_Amount__c', 'Refundable_Status__c'
        }) {
            Schema.SObjectField f = bookingFields.get(apiName);
            if (f == null || !f.getDescribe().isUpdateable()) {
                throw new AuraHandledException('You do not have access to update ' + apiName + '.');
            }
        }
        Schema.DescribeSObjectResult line = Cancellation_Charge_Line__c.SObjectType.getDescribe();
        if (!line.isCreateable() || !line.isDeletable()) {
            throw new AuraHandledException('You do not have access to maintain cancellation charge lines.');
        }
    }

    private static String generateBatchId() {
        return String.valueOf(System.now().getTime()).right(13);
    }

    private static Decimal scale(Decimal v) {
        return v == null ? 0 : v.setScale(2, System.RoundingMode.HALF_UP);
    }
}