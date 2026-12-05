@isTest
private class UnitFloorServiceTest {

    @testSetup
    static void setupData() {
        Project__c single = new Project__c(Name = 'One Floor Project');
        Project__c multi = new Project__c(Name = 'Many Floors Project');
        Project__c empty = new Project__c(Name = 'No Floor Project');
        insert new List<Project__c>{ single, multi, empty };
        Block__c b1 = new Block__c(Name = 'Plots', Project__c = single.Id);
        Block__c b2 = new Block__c(Name = 'Tower', Project__c = multi.Id);
        insert new List<Block__c>{ b1, b2 };
        insert new List<Floor__c>{
            new Floor__c(Name = 'Ground', Block__c = b1.Id),
            new Floor__c(Name = '1st', Block__c = b2.Id),
            new Floor__c(Name = '2nd', Block__c = b2.Id)
        };
    }

    static Id project(String name) {
        return [SELECT Id FROM Project__c WHERE Name = :name].Id;
    }

    @isTest
    static void projectWithOneFloorFillsFloor() {
        Unit__c u = new Unit__c(Name = 'P1', Project_Lookup__c = project('One Floor Project'));
        insert u;
        Unit__c saved = [SELECT Floor__r.Name, Floor__r.Block__r.Project__r.Name FROM Unit__c WHERE Id = :u.Id];
        System.assertEquals('Ground', saved.Floor__r.Name);
        System.assertEquals('One Floor Project', saved.Floor__r.Block__r.Project__r.Name);
    }

    @isTest
    static void projectWithManyFloorsNeedsFloor() {
        Database.SaveResult r = Database.insert(new Unit__c(Name = 'A1', Project_Lookup__c = project('Many Floors Project')), false);
        System.assert(!r.isSuccess());
        System.assertEquals(String.format(Label.Unit_Floor_Choose, new List<Object>{ 2 }), r.getErrors()[0].getMessage());
    }

    @isTest
    static void projectWithoutFloorIsRefused() {
        Database.SaveResult r = Database.insert(new Unit__c(Name = 'X1', Project_Lookup__c = project('No Floor Project')), false);
        System.assert(!r.isSuccess());
        System.assertEquals(Label.Unit_Floor_Missing, r.getErrors()[0].getMessage());
    }

    @isTest
    static void floorFillsProjectLookup() {
        Floor__c f = [SELECT Id FROM Floor__c WHERE Name = '2nd'];
        Unit__c u = new Unit__c(Name = 'A2', Floor__c = f.Id);
        insert u;
        Unit__c saved = [SELECT Project_Lookup__c, Block_Lookup__r.Name FROM Unit__c WHERE Id = :u.Id];
        System.assertEquals(project('Many Floors Project'), saved.Project_Lookup__c);
        System.assertEquals('Tower', saved.Block_Lookup__r.Name);
    }

    @isTest
    static void blockNarrowsFloors() {
        Id pid = project('Many Floors Project');
        Block__c b3 = new Block__c(Name = 'Tower B', Project__c = pid);
        insert b3;
        insert new Floor__c(Name = 'B Ground', Block__c = b3.Id);
        Unit__c u = new Unit__c(Name = 'B1', Project_Lookup__c = pid, Block_Lookup__c = b3.Id);
        insert u;
        System.assertEquals('B Ground', [SELECT Floor__r.Name FROM Unit__c WHERE Id = :u.Id].Floor__r.Name);
    }
}