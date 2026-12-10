trigger ReceiptTrigger on Receipt__c (after update) {
    // When Finance approves a receipt: allocate it to the Payment Schedule lines
    // (Receipt Line Items), then email the receipt PDF to the customer (BRD 9.2 / P2).
    ReceiptAllocationService.allocateOnApproval(Trigger.new, Trigger.oldMap);

    List<Id> approvedReceiptIds = new List<Id>();
    for (Receipt__c r : Trigger.new) {
        Receipt__c old = Trigger.oldMap.get(r.Id);
        if (r.Approval_Status__c == 'Approved' && old.Approval_Status__c != 'Approved') {
            approvedReceiptIds.add(r.Id);
        }
    }
    if (!approvedReceiptIds.isEmpty()) {
        System.enqueueJob(new ReceiptEmailQueueable(approvedReceiptIds));
    }
}