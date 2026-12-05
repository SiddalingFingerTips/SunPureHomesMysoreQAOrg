public with sharing class UnitSaleValueController {
    public Quote quoteRec { get; set; }
    public Unit__c unitRec { get; set; }
    
    // Wrapper for milestones
    public class MilestoneWrapper {
        public String  name       { get; set; }
        public Decimal amount     { get; set; }
        public Decimal duePercent { get; set; }
    }
    
    public List<MilestoneWrapper> plotMilestonesUnit         { get; set; }
    public List<MilestoneWrapper> constructionMilestonesUnit { get; set; }

    public List<MilestoneService.UnitMilestoneWrapper> plotMilestonesProject         { get; set; }
    public List<MilestoneService.UnitMilestoneWrapper> constructionMilestonesProject { get; set; }

    public Boolean hasUnitMilestones { get; set; }
    public Decimal totalTowardPlot         { get; set; }
    public Decimal totalTowardConstruction { get; set; }
    
    public UnitSaleValueController(ApexPages.StandardController stdController) {
        quoteRec = (Quote) stdController.getRecord();
        if (quoteRec.Id == null) return;
        
        // Fetch Quote with all required fields
        quoteRec = [
            SELECT Id, Unit__c, Status,
            Discount_Amount__c,
            Final_Price_after_disc__c,
            Plot_Cost__c,
            Total_Construction_Cost__c,
            Basic_Construction_Price__c,
            GST_on_Construction_Cost_5__c,
            Construction_Cost_after_discount__c,
            Corpus__c,
            Maintenance_Charges_For_2yrs__c,
            GST_on_Maintenance_Charge_18__c,
            Total_Maintenance_Charge_For_2yr__c,
            Total_Value__c,
            TDS_U_S_194_IA_on_Unit_Sale_1__c,
            TDS_U_S_194_C_on_Construction_Cost_2__c,
            TDS_U_S_194_C_on_Maintenance_Cost_2__c,
            Total_TDS_Disc__c,
            Project__c,
            Project__r.Name
            FROM Quote
            WHERE Id = :quoteRec.Id
            LIMIT 1
        ];
        
        if (quoteRec.Unit__c == null) return;
        
        // Fetch Unit with all required fields
        unitRec = [
            SELECT Id, Name,
            Site_Area__c,
            Build_Up_Area__c,
            Facing__c,
            Total_Value__c,
            Corpus__c,
            Maintenance_Charges_For_2yrs__c,
            GST_on_Maintenance_Charge_18__c,
            Total_Maintenance_Charge_For_2yr__c,
            Plot_Cost__c
            FROM Unit__c
            WHERE Id = :quoteRec.Unit__c
            LIMIT 1
        ];
        
        // Initialise
        plotMilestonesUnit         = new List<MilestoneWrapper>();
        constructionMilestonesUnit = new List<MilestoneWrapper>();
        plotMilestonesProject         = new List<MilestoneService.UnitMilestoneWrapper>();
        constructionMilestonesProject = new List<MilestoneService.UnitMilestoneWrapper>();
        hasUnitMilestones = false;
        totalTowardPlot         = 0;
        totalTowardConstruction = 0;
        
        if (unitRec == null) return;

        // ── STEP 1: Try actual Unit_Milestone__c records first ──
        List<Unit_Milestone__c> milestones = QuotePaymentScheduleService.asUnitMilestones(quoteRec.Id);
        // Quote's own Payment Schedule (Create Quote) first; else the Unit milestones
        if (milestones.isEmpty()) milestones = [
            SELECT Name, Amount__c, Category__c, Due__c, Serial_No__c
            FROM Unit_Milestone__c
            WHERE Unit__c = :unitRec.Id
            ORDER BY Category__c, Serial_No__c ASC NULLS LAST
        ];

        for (Unit_Milestone__c ms : milestones) {
            MilestoneWrapper wrap = new MilestoneWrapper();
            wrap.name       = ms.Name;
            wrap.amount     = ms.Amount__c == null ? 0 : ms.Amount__c;
            wrap.duePercent = ms.Due__c == null ? null : ms.Due__c * 100;
            if (ms.Category__c == 'Plot') {
                plotMilestonesUnit.add(wrap);
                totalTowardPlot += wrap.amount;
            } else if (ms.Category__c == 'Construction') {
                constructionMilestonesUnit.add(wrap);
                totalTowardConstruction += wrap.amount;
            }
        }

        if (!milestones.isEmpty()) {
            hasUnitMilestones = true;
        } else {
            // ── STEP 2: Fallback to preview wrapper from MilestoneService ──
            hasUnitMilestones = false;
            for (MilestoneService.UnitMilestoneWrapper m : (List<MilestoneService.UnitMilestoneWrapper>) MilestoneService.getUnitMilestonePreview(unitRec.Id)) {
                if (m.category == 'Plot') {
                    plotMilestonesProject.add(m);
                    totalTowardPlot += (m.amount == null ? 0 : m.amount);
                } else if (m.category == 'Construction') {
                    constructionMilestonesProject.add(m);
                    totalTowardConstruction += (m.amount == null ? 0 : m.amount);
                }
            }
        }
        /*
        // Fetch milestones split by Category
        // Fetch milestones split by Category
        List<Unit_Milestone__c> milestones = [
            SELECT Name, Amount__c, Category__c, Due__c, Serial_No__c
            FROM Unit_Milestone__c
            WHERE Unit__c = :unitRec.Id
            ORDER BY Category__c, Serial_No__c ASC NULLS LAST
        ];
        for (Unit_Milestone__c ms : milestones) {
            MilestoneWrapper wrap = new MilestoneWrapper();
            wrap.name       = ms.Name;
            wrap.amount     = ms.Amount__c == null ? 0 : ms.Amount__c;
            wrap.duePercent = ms.Due__c == null ? null : ms.Due__c * 100;
            if (ms.Category__c == 'Plot') {
                plotMilestones.add(wrap);
                totalTowardPlot += wrap.amount;
            } else if (ms.Category__c == 'Construction') {
                constructionMilestones.add(wrap);
                totalTowardConstruction += wrap.amount;
            }
        }
*/
    }
}