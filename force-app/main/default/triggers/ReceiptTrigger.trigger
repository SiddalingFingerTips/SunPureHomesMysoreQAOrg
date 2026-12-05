trigger ReceiptTrigger on Receipt__c (after insert) {
    List<Id> receiptIds = new List<Id>();
    for (Receipt__c r : Trigger.new) {
        receiptIds.add(r.Id);
    }
    System.enqueueJob(new ReceiptEmailQueueable(receiptIds));
}