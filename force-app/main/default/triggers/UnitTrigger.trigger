trigger UnitTrigger on Unit__c (before insert, before update, after update) {
    if (Trigger.isBefore) {
        // plots / villas: Floor comes from the project's only floor; Project Lookup from the Floor
        UnitFloorService.fill(Trigger.new);
        // corpus and villa maintenance from Unit Price Setting (as per the price lists)
        UnitPriceDefaults.apply(Trigger.new);
    }
    if (Trigger.isAfter && Trigger.isUpdate) {
        // BRD 2.4: inventory movement history, linked to the quote / booking / swap / cancellation
        UnitInventoryService.logStatusChanges(Trigger.new, Trigger.oldMap);
    }
}