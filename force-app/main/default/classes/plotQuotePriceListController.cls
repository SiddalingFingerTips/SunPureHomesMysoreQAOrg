public with sharing class plotQuotePriceListController {
    public Id quoteId { get; set; }
    public Quote quoteRec { get; set; }
    public Unit__c unitRec { get; set; }
    public List<Unit_Milestone__c> plotMilestonesUnit { get; set; }
    public List<Unit_Milestone__c> bookingMilestonesUnit { get; set; }
    public List<MilestoneService.UnitMilestoneWrapper> plotMilestonesProject { get; set; }
    public List<MilestoneService.UnitMilestoneWrapper> bookingMilestonesProject { get; set; }
    public Boolean hasUnitMilestones { get; set; }
    
    public plotQuotePriceListController(ApexPages.StandardController stdController) {
        this.quoteId = stdController.getId();
        quoteRec = new Quote();
        unitRec  = new Unit__c();
        hasUnitMilestones = false;
        plotMilestonesUnit     = new List<Unit_Milestone__c>();
        bookingMilestonesUnit  = new List<Unit_Milestone__c>();
        plotMilestonesProject    = new List<MilestoneService.UnitMilestoneWrapper>();
        bookingMilestonesProject = new List<MilestoneService.UnitMilestoneWrapper>();
        initData();
    }
    
    private void initData() {
        List<Quote> quotes = [
            SELECT Id, Unit__c, Status,
            Discount_Amount__c,
            Final_Price_after_disc__c,
            Unit_Cost_After_Discount__c,
            Plot_Cost__c,
            Total_Construction_Cost__c,
            Basic_Construction_Price__c,
            GST_on_Construction_Cost_5__c,
            Corpus__c,
            Maintenance_Charges_For_2yrs__c,
            GST_on_Maintenance_Charge_18__c,
            Total_Maintenance_Charge_For_2yr__c,
            Total_Value__c,
            TDS_U_S_194_IA_on_Unit_Sale_1__c,
            TDS_U_S_194_C_on_Maintenance_Cost_2__c,
            Total_TDS_Disc__c,
            Project__c,
            Project__r.Name
            FROM Quote
            WHERE Id = :quoteId
            LIMIT 1
        ];
        if (quotes.isEmpty()) return;
        quoteRec = quotes[0];
        
        if (quoteRec.Unit__c == null) return;
        
        List<Unit__c> units = [
            SELECT Id, Name,
            Facing__c,
            SBA_sft__c,
            UDS_sft__c,
            Basic_Value_for_GST__c,
            X1_3_Land_Component__c,
            Basic_Value__c,
            GST__c,
            Total_Value_with_GST__c,
            Maint_Charges_for_2_years_Apartment__c,
            Total_Value_ex_Registration_stamp_duty__c,
            GST_18_on_Maintenance_Charges_Apartment__c,
            TDS_Apartment__c,
            Carpet_Area__c,
            Corpus__c,
            Plot_Type_Mtr__c, Plot_Type_Ft__c,
            Area_sqm__c, Area_Sqft__c,
            Basic_Value_of_Plot__c,
            Maintenance_Charges_plot__c,
            Corpus_Rs_60_Per_Sq_ft_on_Plot_area__c,
            Total_Unit_Cost_plot__c,
            Total_Value__c
            FROM Unit__c
            WHERE Id = :quoteRec.Unit__c
            LIMIT 1
        ];
        if (units.isEmpty()) return;
        unitRec = units[0];
        if (unitRec == null) return;
        
        
        // Fetch ALL milestones once, split by Category
        List<Unit_Milestone__c> allMilestones = QuotePaymentScheduleService.asUnitMilestones(quoteRec.Id);
        // Quote's own Payment Schedule (Create Quote) first; else the Unit milestones
        if (allMilestones.isEmpty()) allMilestones = [
            SELECT Id, Name, Due__c, Category__c, Amount__c, Serial_No__c
            FROM Unit_Milestone__c
            WHERE Unit__c = :unitRec.Id
            ORDER BY Serial_No__c ASC NULLS LAST
        ];
        for (Unit_Milestone__c m : allMilestones) {
            if (m.Category__c == 'Plot') {
                plotMilestonesUnit.add(m);
            } else if (m.Category__c == 'Booking') {
                bookingMilestonesUnit.add(m);
            }
        }
        if (!allMilestones.isEmpty()) {
            hasUnitMilestones = true;
        } else {
            // ── STEP 2: Fallback to preview wrapper from MilestoneService ──
            hasUnitMilestones = false;
            for (MilestoneService.UnitMilestoneWrapper m :
                 (List<MilestoneService.UnitMilestoneWrapper>) MilestoneService.getUnitMilestonePreview(unitRec.Id)) {
                if (m.category == 'Plot') {
                    plotMilestonesProject.add(m);
                } else if (m.category == 'Booking') {
                    bookingMilestonesProject.add(m);
                }
            }
        }
        
        
    }
}