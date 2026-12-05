import { LightningElement, api } from "lwc";
import { CloseActionScreenEvent } from "lightning/actions";
import { ShowToastEvent } from "lightning/platformShowToastEvent";
import { NavigationMixin } from "lightning/navigation";
import getContext from "@salesforce/apex/OpportunityQuoteQuickActionController.getContext";
import getProjectContext from "@salesforce/apex/OpportunityQuoteQuickActionController.getProjectContext";
import getProjectUnits from "@salesforce/apex/OpportunityQuoteQuickActionController.getProjectUnits";
import PROJECT_LABEL from "@salesforce/label/c.Quote_Project_Label";
import PROJECT_PLACEHOLDER from "@salesforce/label/c.Quote_Project_Placeholder";
import getQuotePreview from "@salesforce/apex/OpportunityQuoteQuickActionController.getQuotePreview";
import getPlans from "@salesforce/apex/OpportunityQuoteQuickActionController.getPlans";
import previewSchedule from "@salesforce/apex/OpportunityQuoteQuickActionController.previewSchedule";
import saveQuote from "@salesforce/apex/OpportunityQuoteQuickActionController.saveQuote";
import finishQuote from "@salesforce/apex/OpportunityQuoteQuickActionController.finishQuote";
import discardQuote from "@salesforce/apex/OpportunityQuoteQuickActionController.discardQuote";
import BLOCK_LABEL from "@salesforce/label/c.Quote_Block_Label";
import BLOCK_PLACEHOLDER from "@salesforce/label/c.Quote_Block_Placeholder";
import UNIT_LABEL from "@salesforce/label/c.Quote_Unit_Label";
import UNIT_PLACEHOLDER from "@salesforce/label/c.Quote_Unit_Placeholder";
import NO_UNITS from "@salesforce/label/c.Quote_No_Units";
import NO_BLOCKS from "@salesforce/label/c.Quote_No_Blocks";
import NO_PRICE from "@salesforce/label/c.Quote_Unit_No_Price";
import NO_PLAN from "@salesforce/label/c.Quote_No_Plan";
import PLAN_LABEL from "@salesforce/label/c.Quote_Plan_Label";
import DISCOUNT_LABEL from "@salesforce/label/c.Quote_Discount_Label";
import NEEDS_APPROVAL from "@salesforce/label/c.Quote_Needs_Approval";
import QUOTE_CREATED from "@salesforce/label/c.Quote_Created";
import SENT_FOR_APPROVAL from "@salesforce/label/c.Quote_Sent_For_Approval";
import CREATE_FAILED from "@salesforce/label/c.Quote_Create_Failed";

const money = new Intl.NumberFormat("en-IN", {
  style: "currency",
  currency: "INR",
  maximumFractionDigits: 0
});
const area = new Intl.NumberFormat("en-IN", { maximumFractionDigits: 2 });
const STEP_UNIT = 1;
const STEP_SCHEDULE = 2;
const STEP_PREVIEW = 3;

export default class CreateQuoteFromOpportunity extends NavigationMixin(
  LightningElement
) {
  label = {
    PROJECT_LABEL,
    PROJECT_PLACEHOLDER,
    BLOCK_LABEL,
    BLOCK_PLACEHOLDER,
    UNIT_LABEL,
    UNIT_PLACEHOLDER,
    NO_UNITS,
    NO_BLOCKS,
    NO_PRICE,
    NO_PLAN,
    PLAN_LABEL,
    DISCOUNT_LABEL
  };

  _recordId;
  step = STEP_UNIT;
  context;
  projects = [];
  projectId;
  blockId;
  unitId;
  units = [];
  preview;
  discount = 0;
  plans = [];
  planId;
  schedule;
  saved;
  errorMessage;
  loading = false;

  @api
  get recordId() {
    return this._recordId;
  }
  set recordId(value) {
    this._recordId = value;
    if (value) this.loadContext();
  }

  // ------------------------------------------------------------ step 1

  async loadContext() {
    await this.run(async () => {
      this.context = await getContext({ opportunityId: this._recordId });
      // one Opportunity per Lead: any project can be quoted (the Opportunity's project is the default)
      this.projects = this.context.projects || [];
      this.projectId = this.context.projectId;
      this.blockId = this.context.selectedBlockId;
      this.units = this.context.units || [];
      const current = this.context.selectedUnitId;
      if (current && this.units.some((u) => u.value === current)) {
        this.unitId = current;
        this.preview = await getQuotePreview({ unitId: current });
      }
    });
  }

  async handleProjectChange(event) {
    this.projectId = event.detail.value;
    this.blockId = undefined;
    this.unitId = undefined;
    this.preview = undefined;
    this.schedule = undefined;
    this.planId = undefined;
    this.units = [];
    await this.run(async () => {
      const ctx = await getProjectContext({ opportunityId: this._recordId, projectId: this.projectId });
      this.context = { ...ctx, projects: this.projects };
      this.blockId = ctx.selectedBlockId;
      this.units = ctx.units || [];
    });
  }

  async handleBlockChange(event) {
    this.blockId = event.detail.value;
    this.unitId = undefined;
    this.preview = undefined;
    this.units = [];
    await this.run(async () => {
      this.units = await getProjectUnits({
        opportunityId: this._recordId,
        projectId: this.projectId,
        blockId: this.blockId
      });
    });
  }

  async handleUnitChange(event) {
    this.unitId = event.detail.value;
    this.preview = undefined;
    this.schedule = undefined;
    this.planId = undefined;
    await this.run(async () => {
      this.preview = await getQuotePreview({ unitId: this.unitId });
    });
  }

  handleDiscountChange(event) {
    const v = Number(event.detail.value);
    this.discount = Number.isFinite(v) && v > 0 ? v : 0;
    this.schedule = undefined;
  }

  // ------------------------------------------------------------ step 2

  async handleNext() {
    this.step = STEP_SCHEDULE;
    await this.run(async () => {
      // first plan = the unit's own plan when it has one, else the project's plan
      this.plans = await getPlans({ opportunityId: this._recordId, unitId: this.unitId });
      if (this.plans.length && !this.plans.some((p) => p.value === this.planId)) {
        this.planId = this.plans[0].value;
      }
      if (this.planId) await this.loadSchedule();
    });
  }

  async handlePlanChange(event) {
    this.planId = event.detail.value;
    await this.run(() => this.loadSchedule());
  }

  async loadSchedule() {
    this.schedule = await previewSchedule({
      opportunityId: this._recordId,
      unitId: this.unitId,
      planId: this.planId,
      discount: this.discount
    });
  }

  handlePrevious() {
    this.step = STEP_UNIT;
  }

  // ------------------------------------------------------------ step 3

  async handleSave() {
    await this.run(async () => {
      this.saved = await saveQuote({
        opportunityId: this._recordId,
        unitId: this.unitId,
        planId: this.planId,
        discount: this.discount
      });
      this.step = STEP_PREVIEW;
    });
  }

  async handleBack() {
    await this.run(async () => {
      await discardQuote({ quoteId: this.saved.quoteId });
      this.saved = undefined;
      this.step = STEP_SCHEDULE;
    });
  }

  async handleFinish() {
    await this.run(async () => {
      const status = await finishQuote({ quoteId: this.saved.quoteId });
      const sent = status !== "Approved";
      this.dispatchEvent(
        new ShowToastEvent({
          title: sent ? SENT_FOR_APPROVAL : QUOTE_CREATED,
          variant: sent ? "warning" : "success"
        })
      );
      this.dispatchEvent(new CloseActionScreenEvent());
      this[NavigationMixin.Navigate]({
        type: "standard__recordPage",
        attributes: {
          recordId: this.saved.quoteId,
          objectApiName: "Quote",
          actionName: "view"
        }
      });
    });
  }

  handleCancel() {
    if (this.saved && this.step === STEP_PREVIEW) {
      discardQuote({ quoteId: this.saved.quoteId }).catch(() => {});
    }
    this.dispatchEvent(new CloseActionScreenEvent());
  }

  // ------------------------------------------------------------ view state

  get ready() {
    return !!this.context;
  }
  get isUnitStep() {
    return this.step === STEP_UNIT;
  }
  get isScheduleStep() {
    return this.step === STEP_SCHEDULE;
  }
  get isPreviewStep() {
    return this.step === STEP_PREVIEW;
  }
  get stepValue() {
    return String(this.step);
  }
  get showBlock() {
    return this.ready && this.context.needsBlock;
  }
  get noBlocks() {
    return this.showBlock && !(this.context.blocks || []).length;
  }
  get showUnit() {
    return this.ready && (!this.context.needsBlock || !!this.blockId);
  }
  get noUnits() {
    return this.showUnit && !this.loading && !this.units.length;
  }
  get unitDisabled() {
    return !this.units.length;
  }
  get noPlans() {
    return this.isScheduleStep && !this.loading && !this.plans.length;
  }
  get disableNext() {
    return this.loading || !this.preview || !this.preview.priceAvailable;
  }
  get disableSave() {
    return this.loading || !this.schedule || !this.schedule.rows.length;
  }
  get discountedPrice() {
    if (!this.preview || !this.preview.priceAvailable) return null;
    return money.format(this.preview.finalPrice - this.discount);
  }
  get hasDiscount() {
    return this.discount > 0;
  }
  get approvalNote() {
    if (!this.schedule || !this.schedule.needsApproval) return null;
    return NEEDS_APPROVAL.replace("{0}", money.format(this.schedule.discountLimit || 0));
  }
  get scheduleTotal() {
    if (!this.schedule) return "";
    return money.format(this.schedule.rows.reduce((s, r) => s + (r.amount || 0), 0));
  }
  get previewUrl() {
    return this.saved ? this.saved.previewUrl : null;
  }

  get totalLabel() {
    if (!this.preview) return "Total";
    if (this.preview.unitType === "Plot") return "Total Unit Cost";
    if (this.preview.unitType === "Villa") return "Total Value";
    return "Total Value ex Registration";
  }

  /** Badges under the unit number: block, facing, area. */
  get unitBadges() {
    if (!this.preview) return [];
    const u = this.preview.unit;
    const t = this.preview.unitType;
    const out = [];
    if (this.preview.blockName && t === "Apartment") out.push(this.preview.blockName);
    if (u.Facing__c) out.push(`${u.Facing__c} facing`);
    if (t === "Plot" && u.Area_Sqft__c != null) out.push(`${area.format(u.Area_Sqft__c)} sq ft`);
    if (t === "Villa" && u.Site_Area__c != null) out.push(`${area.format(u.Site_Area__c)} sq ft site`);
    if (t === "Apartment" && u.SBA_sft__c != null) out.push(`${area.format(u.SBA_sft__c)} sq ft SBA`);
    return out.map((label) => ({ key: label, label }));
  }

  get unitName() {
    return this.preview ? this.preview.unit.Name : "";
  }

  /** Big money tiles per property type. */
  get heroTiles() {
    if (!this.preview) return [];
    const u = this.preview.unit;
    const t = this.preview.unitType;
    const tiles =
      t === "Villa"
        ? [["Plot cost", u.Plot_Cost__c], ["Construction cost", u.Total_Construction_Cost__c]]
        : t === "Plot"
          ? [["Plot rate / sq ft", u.Plot_Rate_Sq_Ft__c], ["Basic value of plot", u.Basic_Value_of_Plot__c]]
          : [["Basic value", u.Basic_Value__c], ["Value with GST", u.Total_Value_with_GST__c]];
    return tiles
      .filter(([, v]) => v != null)
      .map(([label, v]) => ({ key: label, label, value: money.format(v) }));
  }

  /** Smaller detail lines (charges and TDS). */
  get detailRows() {
    if (!this.preview) return [];
    const u = this.preview.unit;
    const t = this.preview.unitType;
    const rows =
      t === "Villa"
        ? [["Corpus", u.Corpus__c], ["Maintenance (2 yrs, incl. GST)", u.Total_Maintenance_Charge_For_2yr__c], ["Total TDS", u.Total_TDS__c]]
        : t === "Plot"
          ? [["Area", u.Area_sqm__c, "sqm"], ["Maintenance", u.Maintenance_Charges_plot__c], ["Corpus", u.Corpus_Rs_60_Per_Sq_ft_on_Plot_area__c], ["Total TDS", u.Total_TDS_Plot__c]]
          : [["Carpet area", u.Carpet_Area__c, "sq ft"], ["Maintenance (2 yrs)", u.Total_Maintenance_Charges_for_2yrs_Apt__c], ["Corpus", u.Corpus__c], ["TDS", u.TDS_Apartment__c]];
    return rows
      .filter(([, v]) => v != null)
      .map(([label, v, unitLabel]) => ({
        key: label,
        label,
        value: unitLabel ? `${area.format(v)} ${unitLabel}` : money.format(v)
      }));
  }

  get totalFormatted() {
    return this.preview && this.preview.priceAvailable ? money.format(this.preview.finalPrice) : "-";
  }
  get savingFormatted() {
    return money.format(this.discount);
  }

  /** Schedule grouped by Part, with subtotals: Towards Plot (A), Towards Construction (B) ... */
  get scheduleGroups() {
    if (!this.schedule) return [];
    const groups = [];
    const byPart = new Map();
    this.schedule.rows.forEach((r) => {
      const part = r.part || "Payment";
      if (!byPart.has(part)) {
        const g = { key: part, rows: [], sum: 0 };
        byPart.set(part, g);
        groups.push(g);
      }
      const g = byPart.get(part);
      g.sum += r.amount || 0;
      g.rows.push({
        key: r.masterId,
        sNo: r.sNo,
        name: r.name,
        percent: r.percent == null ? "" : `${area.format(r.percent)}%`,
        barStyle: `width:${Math.min(100, Math.max(0, r.percent || 0))}%`,
        amount: money.format(r.amount)
      });
    });
    const letters = "ABCDEFGH";
    return groups.map((g, i) => ({
      key: g.key,
      title: groups.length > 1 ? `Towards ${g.key} (${letters[i]})` : `Towards ${g.key}`,
      subtotal: money.format(g.sum),
      rows: g.rows
    }));
  }

  // ------------------------------------------------------------ helpers

  async run(fn) {
    this.loading = true;
    try {
      await fn();
      this.errorMessage = undefined;
    } catch (error) {
      this.errorMessage = this.reduceError(error);
      this.dispatchEvent(
        new ShowToastEvent({ title: CREATE_FAILED, message: this.errorMessage, variant: "error" })
      );
    } finally {
      this.loading = false;
    }
  }

  reduceError(error) {
    if (Array.isArray(error?.body)) {
      return error.body.map((item) => item.message).join(", ");
    }
    return error?.body?.message || error?.message || "An unexpected error occurred.";
  }
}