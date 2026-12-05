/**
 * Fills the fixed price inputs on save, per the project price lists, so nobody types them:
 *  - Corpus__c = Unit_Price_Setting__mdt.Corpus_Amount__c for the unit's Project Type (villa / apartment).
 *  - Villa Maintenance_Charges_For_2yrs__c = Total_Maintenance_Charge_For_2yr__c (Site Area x 2 x 24, GST included)
 *    / (1 + Maintenance_GST_Percent__c / 100).
 * A blank setting value leaves that field alone.
 */
public with sharing class UnitPriceDefaults {

    public static void apply(List<Unit__c> units) {
        List<Unit_Price_Setting__mdt> settings = Unit_Price_Setting__mdt.getAll().values();
        if (settings.isEmpty()) return;

        List<Unit__c> maintUnits = new List<Unit__c>();
        List<Unit__c> probes = new List<Unit__c>();
        List<Decimal> gstRates = new List<Decimal>();

        for (Unit__c u : units) {
            Unit_Price_Setting__mdt s = settingFor(u.Project_Type__c, settings);
            if (s == null) continue;
            if (s.Corpus_Amount__c != null) u.Corpus__c = s.Corpus_Amount__c;
            if (s.Maintenance_GST_Percent__c != null) {
                if (u.Site_Area__c == null) {
                    u.Maintenance_Charges_For_2yrs__c = null;
                } else {
                    maintUnits.add(u);
                    probes.add(new Unit__c(Site_Area__c = u.Site_Area__c, Project_Type__c = u.Project_Type__c));
                    gstRates.add(s.Maintenance_GST_Percent__c);
                }
            }
        }
        if (probes.isEmpty()) return;

        // total maintenance comes from the formula field, so the rate lives in one place
        Formula.recalculateFormulas(probes);
        for (Integer i = 0; i < probes.size(); i++) {
            Decimal total = probes[i].Total_Maintenance_Charge_For_2yr__c;
            maintUnits[i].Maintenance_Charges_For_2yrs__c = total == null ? null
                : (total / (1 + gstRates[i] / 100)).setScale(2, RoundingMode.HALF_UP);
        }
    }

    private static Unit_Price_Setting__mdt settingFor(String propertyType, List<Unit_Price_Setting__mdt> settings) {
        if (String.isBlank(propertyType)) return null;
        for (Unit_Price_Setting__mdt s : settings) {
            if (String.isNotBlank(s.Property_Type__c) && propertyType.toLowerCase().startsWith(s.Property_Type__c.toLowerCase())) return s;
        }
        return null;
    }
}