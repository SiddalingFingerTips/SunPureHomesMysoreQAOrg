/**
 * QuoteTdsService
 * ---------------
 * TDS u/s 194-IA (1%) applies only when the property value is at least the threshold
 * (Unit_Price_Setting__mdt Plot.TDS_Threshold__c, 50 lakh). For PLOT quotes the value is the plot
 * cost after discount (Unit Basic Value of Plot - Discount Amount): Below_TDS_Threshold__c is set
 * here before save, and the formula TDS_U_S_194_IA_on_Unit_Sale_1__c reads it (the formula itself
 * cannot repeat the plot value: compiled size limit).
 */
public without sharing class QuoteTdsService {

    /** QuoteDiscountTrigger before insert / update. */
    public static void flagBelowThreshold(List<Quote> quotes, Map<Id, Quote> oldMap) {
        Unit_Price_Setting__mdt plot = Unit_Price_Setting__mdt.getInstance('Plot');
        if (plot == null || plot.TDS_Threshold__c == null) return;
        Set<Id> unitIds = new Set<Id>();
        for (Quote q : quotes) if (q.Unit__c != null) unitIds.add(q.Unit__c);
        if (unitIds.isEmpty()) return;
        Map<Id, Unit__c> units = new Map<Id, Unit__c>([SELECT Id, Project_Type__c, Basic_Value_of_Plot__c FROM Unit__c WHERE Id IN :unitIds]);
        for (Quote q : quotes) {
            Unit__c u = q.Unit__c == null ? null : units.get(q.Unit__c);
            Boolean isPlot = u != null && u.Project_Type__c == plot.Property_Type__c;
            Decimal value = isPlot ? (u.Basic_Value_of_Plot__c == null ? 0 : u.Basic_Value_of_Plot__c)
                                     - (q.Discount_Amount__c == null ? 0 : q.Discount_Amount__c) : null;
            q.Below_TDS_Threshold__c = isPlot && value < plot.TDS_Threshold__c;
        }
    }
}