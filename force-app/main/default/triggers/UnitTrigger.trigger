trigger UnitTrigger on Unit__c (before insert, before update) {
    // plots / villas: Floor comes from the project's only floor; Project Lookup from the Floor
    UnitFloorService.fill(Trigger.new);
    // corpus and villa maintenance from Unit Price Setting (as per the price lists)
    UnitPriceDefaults.apply(Trigger.new);
}