public without sharing class SAPCustomerSyncButtonController {

    // Routes on ONE-CODE-PER-CUSTOMER logic:
    //  1. Booking already has SAP code            -> change callout
    //  2. Account (via Quote) already has SAP code -> NO callout, copy code
    //     to the Booking (queueable also handles this, but doing it here
    //     synchronously gives the user an instant result)
    //  3. Neither has a code                       -> create callout; queueable
    //     writes the new code to BOTH Booking and Account
    @AuraEnabled
    public static String syncToSap(Id bookingId) {
        Booking__c bk = [
            SELECT Id, SAP_Code__c,
                   Quote__r.AccountId, Quote__r.Account.SAP_Code__c
            FROM Booking__c WHERE Id = :bookingId LIMIT 1
        ];

        // 1. Booking already synced -> change path
        if (String.isNotBlank(bk.SAP_Code__c)) {
            System.enqueueJob(new SAPCustomerChangeQueueable(new Set<Id>{ bk.Id }));
            return 'Customer change (SAP ' + bk.SAP_Code__c +
                   ') sent to SAP. Refresh in a moment to see SAP Message.';
        }

        String accountSapCode = (bk.Quote__r != null && bk.Quote__r.Account != null)
                                ? bk.Quote__r.Account.SAP_Code__c : null;

        // 2. Account already has a code -> reuse, no callout
        if (String.isNotBlank(accountSapCode)) {
            update new Booking__c(
                Id = bk.Id,
                SAP_Code__c = accountSapCode,
                SAP_Message__c = 'Existing SAP customer ' + accountSapCode +
                                 ' reused from Account. No callout made.'
            );
            return 'Existing SAP customer ' + accountSapCode +
                   ' reused from Account — no SAP call needed.';
        }

        // 3. Fresh customer -> create in SAP (queueable stamps Booking + Account)
        System.enqueueJob(new SAPMultiApplicantQueueable(new Set<Id>{ bk.Id }));
        return 'Customer create sent to SAP. Refresh in a moment to see SAP Code / SAP Message.';
    }
}