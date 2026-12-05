/**
 * Unit -> Floor -> Block -> Project.
 *
 * Plots and villas sit under one placeholder floor per project, so the user should not have to pick it:
 * when Floor is empty and Project Lookup is set, the project's only floor is used (limited to the chosen
 * Block / Building when one is given). A project with several floors (apartments) needs the Floor chosen;
 * a project with none needs a Block and Floor first.
 * The other way round, Project Lookup and Block / Building are filled from the Floor when empty, so all agree.
 */
public with sharing class UnitFloorService {

    public static void fill(List<Unit__c> units) {
        Set<Id> projectIds = new Set<Id>();
        Set<Id> floorIds = new Set<Id>();
        for (Unit__c u : units) {
            if (u.Floor__c == null && u.Project_Lookup__c != null) projectIds.add(u.Project_Lookup__c);
            if (u.Floor__c != null && (u.Project_Lookup__c == null || u.Block_Lookup__c == null)) floorIds.add(u.Floor__c);
        }
        if (projectIds.isEmpty() && floorIds.isEmpty()) return;

        Map<Id, List<Floor__c>> floorsByProject = new Map<Id, List<Floor__c>>();
        Map<Id, Floor__c> floorById = new Map<Id, Floor__c>();
        for (Floor__c f : [SELECT Id, Block__c, Block__r.Project__c FROM Floor__c
                           WHERE Block__r.Project__c IN :projectIds OR Id IN :floorIds WITH SYSTEM_MODE]) {
            Id pid = f.Block__r.Project__c;
            floorById.put(f.Id, f);
            if (!floorsByProject.containsKey(pid)) floorsByProject.put(pid, new List<Floor__c>());
            floorsByProject.get(pid).add(f);
        }

        for (Unit__c u : units) {
            if (u.Floor__c == null && u.Project_Lookup__c != null) {
                List<Floor__c> floors = new List<Floor__c>();
                if (floorsByProject.containsKey(u.Project_Lookup__c)) {
                    for (Floor__c f : floorsByProject.get(u.Project_Lookup__c)) {
                        if (u.Block_Lookup__c == null || f.Block__c == u.Block_Lookup__c) floors.add(f);
                    }
                }
                if (floors.isEmpty()) {
                    u.Floor__c.addError(Label.Unit_Floor_Missing);
                } else if (floors.size() == 1) {
                    u.Floor__c = floors[0].Id;
                    u.Block_Lookup__c = floors[0].Block__c;
                } else {
                    u.Floor__c.addError(String.format(Label.Unit_Floor_Choose, new List<Object>{ floors.size() }));
                }
            } else if (u.Floor__c != null && floorById.containsKey(u.Floor__c)) {
                Floor__c f = floorById.get(u.Floor__c);
                if (u.Project_Lookup__c == null) u.Project_Lookup__c = f.Block__r.Project__c;
                if (u.Block_Lookup__c == null) u.Block_Lookup__c = f.Block__c;
            }
        }
    }
}