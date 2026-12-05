public class CurveQuotePriceListController {
    public Id quoteId { get; set; }
    public Quote quoteRec { get; set; }
    public Unit__c unitRec { get; set; }
    public List<Unit_Milestone__c> milestonesUnit { get; set; }
    public List<MilestoneService.UnitMilestoneWrapper> milestonesProject { get; set; }
    public Boolean hasUnitMilestones { get; set; }

    public CurveQuotePriceListController(ApexPages.StandardController stdController) {
        quoteRec   = new Quote();
        unitRec    = new Unit__c();
        milestonesUnit    = new List<Unit_Milestone__c>();
        milestonesProject = new List<MilestoneService.UnitMilestoneWrapper>();
        hasUnitMilestones = false;

        this.quoteId = stdController.getId();
        if (this.quoteId == null) return;

        initData();
    }

    private void initData() {
        // 1. Fetch Quote (added all new fields)
        List<Quote> quotes = [
            SELECT Id, Unit__c, Status, Subtotal, Discount, TotalPrice,
                   Discount_Amount__c,
                   Final_Price_after_disc__c,
                   Unit_Cost_After_Discount__c,
                   TDS_U_S_194_IA_on_Unit_Sale_1__c,
                   TDS_U_S_194_C_on_Maintenance_Cost_2__c,
                   Total_TDS_Disc__c
            FROM Quote
            WHERE Id = :quoteId
            LIMIT 1
        ];
        if (quotes.isEmpty()) return;
        quoteRec = quotes[0];

        // 2. Fetch Unit Data (added Balcony_Area__c)
        if (quoteRec.Unit__c == null) return;

        List<Unit__c> units = [
            SELECT Id, Name,
                   Facing__c,
                   SBA_sft__c,
                   Balcony_Area__c,
                   UDS_sft__c,
                   Basic_Value_for_GST__c,
                   X1_3_Land_Component__c,
                   Basic_Value__c,
                   GST__c,
                   Total_Value_with_GST__c,
                   Maint_Charges_for_2_years_Apartment__c,
                   Total_Value_ex_Registration_stamp_duty__c,
                   GST_18_on_Maintenance_Charges_Apartment__c,
                   Total_Maintenance_Charges_for_2yrs_Apt__c,
                   TDS_Apartment__c,
                   Carpet_Area__c,
                   Corpus__c,
                   Plot_Type_Mtr__c, Plot_Type_Ft__c,
                   Area_sqm__c, Area_Sqft__c, Basic_Value_of_Plot__c,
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

        // ── STEP 1: Try actual Unit_Milestone__c records first ──
        milestonesUnit = QuotePaymentScheduleService.asUnitMilestones(quoteRec.Id);
        // Quote's own Payment Schedule (Create Quote) first; else the Unit milestones
        if (milestonesUnit.isEmpty()) milestonesUnit = [
            SELECT Id, Name, Due__c, Amount__c, Serial_No__c
            FROM Unit_Milestone__c
            WHERE Unit__c = :unitRec.Id
            ORDER BY Serial_No__c ASC NULLS LAST
        ];

        if (!milestonesUnit.isEmpty()) {
            hasUnitMilestones = true;
        } else {
            // ── STEP 2: Fallback to preview wrapper from MilestoneService ──
            hasUnitMilestones = false;
            milestonesProject = (List<MilestoneService.UnitMilestoneWrapper>)
                MilestoneService.getUnitMilestonePreview(unitRec.Id);
        }
    }
}