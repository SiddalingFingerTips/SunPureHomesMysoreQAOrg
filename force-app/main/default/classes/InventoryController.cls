public with sharing class InventoryController {

    @AuraEnabled(cacheable=true)
    public static List<Project__c> getProjects() {
        return [SELECT Id, Name FROM Project__c ORDER BY Name];
    }

    @AuraEnabled(cacheable=true)
    public static List<Block__c> getBlocks(Id projectId) {
        return [
            SELECT Id, Name
            FROM Block__c
            WHERE Project__c = :projectId
            ORDER BY Name
        ];
    }

    @AuraEnabled(cacheable=true)
    public static List<Floor__c> getFloors(Id blockId) {
        return [
            SELECT Id, Name
            FROM Floor__c
            WHERE Block__c = :blockId
            ORDER BY Name
        ];
    }

    @AuraEnabled(cacheable=true)
    public static List<Unit__c> getUnitsByBlock(Id blockId) {
        return [
             SELECT Id, Name, Booking_Status__c, 
                   Facing__c, Total_Construction_Cost__c, 
                   Site_Area__c, Unit_Type__c,
                   Floor__c, Floor__r.Name, Total_Value_ex_Registration_stamp_duty__c
            FROM Unit__c
            WHERE Floor__r.Block__c = :blockId
            ORDER BY Floor__r.Name, Name
        ];
    }

    @AuraEnabled(cacheable=true)
    public static Opportunity getOpportunityProject(Id opportunityId) {
        try {
            return [
                SELECT Id, Project__c, Project__r.Name, Name
                FROM Opportunity
                WHERE Id = :opportunityId
                LIMIT 1
            ];
        } catch (QueryException e) {
            return null;
        }
    }

    // @AuraEnabled
    // public static void assignUnitToOpportunity(Id oppId, Id projectId, Id blockId, Id floorId, Id unitId) {
        
    //     Opportunity opp = new Opportunity(
    //         Id = oppId,
    //         Project__c = projectId,
    //         Block__c = blockId,
    //         Floor__c = floorId,
    //         Unit__c = unitId
    //     );
        
    //     update opp;
    // }
    @AuraEnabled
public static void assignUnitToOpportunity(Id oppId, Id projectId, Id blockId, Id floorId, Id unitId) {

    // Step 1: Get existing opportunity with previous unit
    Opportunity existingOpp = [
        SELECT Id, Unit__c 
        FROM Opportunity 
        WHERE Id = :oppId 
        LIMIT 1
    ];

    Id oldUnitId = existingOpp.Unit__c;

    // Step 2: If old unit exists and is different → reset it
    if (oldUnitId != null && oldUnitId != unitId) {
        Unit__c oldUnit = new Unit__c(
            Id = oldUnitId,
            Booking_Status__c = 'Available',
            Booked_Opportunity__c = null
        );
        update oldUnit;
    }

    // Step 3: Update Opportunity with new unit
    Opportunity opp = new Opportunity(
        Id = oppId,
        Project__c = projectId,
        Block__c = blockId,
        Floor__c = floorId,
        Unit__c = unitId
    );
    update opp;

    // Step 4: Update new unit as booked
    Unit__c newUnit = new Unit__c(
        Id = unitId,
        Booking_Status__c = 'Blocked',
        Booked_Opportunity__c = oppId
    );
    update newUnit;
}
}