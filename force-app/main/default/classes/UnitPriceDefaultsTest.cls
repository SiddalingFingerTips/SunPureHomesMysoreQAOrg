@isTest
private class UnitPriceDefaultsTest {

    static Unit_Price_Setting__mdt setting(String devName) {
        return Unit_Price_Setting__mdt.getInstance(devName);
    }

    @testSetup
    static void setupData() {
        Project__c p = new Project__c(Name = 'Price Defaults Project');
        insert p;
        Block__c b = new Block__c(Name = 'B', Project__c = p.Id);
        insert b;
        insert new Floor__c(Name = 'G', Block__c = b.Id);
    }

    static Id floorId() { return [SELECT Id FROM Floor__c LIMIT 1].Id; }

    @isTest
    static void villaGetsCorpusAndMaintenance() {
        Unit_Price_Setting__mdt s = setting('Villa');
        Unit__c u = new Unit__c(Name = 'V1', Floor__c = floorId(), Project_Type__c = s.Property_Type__c,
                                Site_Area__c = 1453.1265, Corpus__c = 1, Maintenance_Charges_For_2yrs__c = 1);
        insert u;
        Unit__c saved = [SELECT Corpus__c, Maintenance_Charges_For_2yrs__c, Total_Maintenance_Charge_For_2yr__c FROM Unit__c WHERE Id = :u.Id];
        System.assertEquals(s.Corpus_Amount__c, saved.Corpus__c);
        Decimal expected = (saved.Total_Maintenance_Charge_For_2yr__c / (1 + s.Maintenance_GST_Percent__c / 100)).setScale(2, RoundingMode.HALF_UP);
        System.assertEquals(expected, saved.Maintenance_Charges_For_2yrs__c);

        u.Site_Area__c = null;
        update u;
        System.assertEquals(null, [SELECT Maintenance_Charges_For_2yrs__c FROM Unit__c WHERE Id = :u.Id].Maintenance_Charges_For_2yrs__c);
    }

    @isTest
    static void apartmentGetsCorpusOnly() {
        Unit_Price_Setting__mdt s = setting('Apartment');
        Unit__c u = new Unit__c(Name = 'A1', Floor__c = floorId(), Project_Type__c = s.Property_Type__c, Maintenance_Charges_For_2yrs__c = 7);
        insert u;
        Unit__c saved = [SELECT Corpus__c, Maintenance_Charges_For_2yrs__c FROM Unit__c WHERE Id = :u.Id];
        System.assertEquals(s.Corpus_Amount__c, saved.Corpus__c);
        System.assertEquals(7, saved.Maintenance_Charges_For_2yrs__c);
    }

    @isTest
    static void plotUntouched() {
        Unit__c u = new Unit__c(Name = 'P1', Floor__c = floorId(), Project_Type__c = setting('Plot').Property_Type__c, Corpus__c = 123);
        insert u;
        System.assertEquals(123, [SELECT Corpus__c FROM Unit__c WHERE Id = :u.Id].Corpus__c);
    }
}