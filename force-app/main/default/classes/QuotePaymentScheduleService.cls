/**
 * Quote payment schedule from a Payment Plan (Master_Payment_Schedule__c rows).
 *
 * Per stage, in S.No order:
 *  - Fixed Amount set           -> that amount (e.g. booking 500000)
 *  - Percent set                -> Percent % of Base Field, minus Less Amount
 *  - neither, not last of Part  -> the Base Field amount itself (e.g. TDS stage = Unit__r.TDS_Apartment__c)
 *  - neither, last of its Part  -> balance: sum of Base Field list minus the stages already counted in the Part
 *    (a "-Field" in the list is subtracted, e.g. Final_Price_after_disc__c,-Unit__r.Total_TDS_Plot__c)
 * Base Field is a Quote field (Unit_Cost_After_Discount__c) or a Unit field through the Quote (Unit__r.Plot_Cost__c),
 * so discounted Quote formulas drive the amounts.
 *
 * Round figures (finish): every stage is a whole-rupee amount; the LAST stage of each Part (e.g. On Handover)
 * takes the remaining amount, so the Part total is unchanged. A stage with a plan Percent (no Less Amount) shows
 * that round Percent (15%, not 14.89%); fixed / field stages show their share of the Part total; the last stage
 * of each Part takes the remaining percent (each Part = 100%).
 */
public with sharing class QuotePaymentScheduleService {

    public class Row {
        @AuraEnabled public Id masterId { get; set; }
        @AuraEnabled public String name { get; set; }
        @AuraEnabled public Decimal sNo { get; set; }
        @AuraEnabled public String part { get; set; }
        @AuraEnabled public Decimal percent { get; set; }
        @AuraEnabled public Decimal amount { get; set; }
        public Decimal planPercent;   // the plan's round percent (Percent set, no Less Amount)
    }

    private static final String UNIT_PREFIX = 'Unit__r.';

    /** quote: in-memory Quote with Unit__c and Discount_Amount__c set (formulas are recalculated here). */
    public static List<Row> calculate(Quote quote, Id planId) {
        Formula.recalculateFormulas(new List<Quote>{ quote });
        List<Master_Payment_Schedule__c> masters = [
            SELECT Id, Name, S_No__c, Payment_Percent__c, Fixed_Amount__c, Less_Amount__c, Part__c, Base_Field__c
            FROM Master_Payment_Schedule__c WHERE Payment_Plan__c = :planId
            WITH SYSTEM_MODE ORDER BY S_No__c ASC NULLS LAST
        ];
        SObject unitRec = loadUnitFields(quote.Unit__c, masters);

        // last stage of each Part = its balance stage
        Map<String, Id> lastOfPart = new Map<String, Id>();
        for (Master_Payment_Schedule__c m : masters) lastOfPart.put(m.Part__c == null ? '' : m.Part__c, m.Id);

        List<Row> rows = new List<Row>();
        Map<String, Decimal> partSum = new Map<String, Decimal>();
        for (Master_Payment_Schedule__c m : masters) {
            String part = m.Part__c == null ? '' : m.Part__c;
            Decimal done = partSum.containsKey(part) ? partSum.get(part) : 0;
            Row r = new Row();
            r.masterId = m.Id;
            r.name = m.Name;
            r.sNo = m.S_No__c;
            r.part = m.Part__c;
            if (m.Fixed_Amount__c != null) {
                r.amount = m.Fixed_Amount__c;
            } else if (m.Payment_Percent__c != null) {
                r.amount = m.Payment_Percent__c / 100 * value(m.Base_Field__c, quote, unitRec) - nvl(m.Less_Amount__c);
                if (nvl(m.Less_Amount__c) == 0) r.planPercent = m.Payment_Percent__c;
            } else if (lastOfPart.get(part) == m.Id) {
                r.amount = value(m.Base_Field__c, quote, unitRec) - done;      // balance
            } else {
                r.amount = value(m.Base_Field__c, quote, unitRec);             // the field's amount (e.g. TDS)
            }
            r.amount = r.amount.setScale(2, RoundingMode.HALF_UP);
            partSum.put(part, done + r.amount);
            rows.add(r);
        }
        finish(rows);
        return rows;
    }

    /**
     * Round figures: whole-rupee amounts with the last stage of each Part taking the remaining amount (Part total
     * unchanged); the plan's round percent where it has one, else the share of the Part total; the last stage of
     * each Part takes the remaining percent (Part = 100%).
     */
    @TestVisible
    private static void finish(List<Row> rows) {
        Map<String, Row> lastOfPart = new Map<String, Row>();
        Map<String, Decimal> exactTotal = new Map<String, Decimal>();
        for (Row r : rows) {
            String part = r.part == null ? '' : r.part;
            lastOfPart.put(part, r);
            exactTotal.put(part, nvl(exactTotal.get(part)) + nvl(r.amount));
        }
        Map<String, Decimal> amountSoFar = new Map<String, Decimal>();
        Map<String, Decimal> percentSoFar = new Map<String, Decimal>();
        for (Row r : rows) {
            String part = r.part == null ? '' : r.part;
            if (lastOfPart.get(part) == r) continue;
            r.amount = nvl(r.amount).setScale(0, RoundingMode.HALF_UP);
            Decimal total = exactTotal.get(part);
            r.percent = r.planPercent != null ? r.planPercent
                : (total == 0 ? 0 : (r.amount / total * 100).setScale(2, RoundingMode.HALF_UP));
            amountSoFar.put(part, nvl(amountSoFar.get(part)) + r.amount);
            percentSoFar.put(part, nvl(percentSoFar.get(part)) + r.percent);
        }
        for (String part : lastOfPart.keySet()) {
            Row last = lastOfPart.get(part);
            last.amount = (exactTotal.get(part) - nvl(amountSoFar.get(part))).setScale(2, RoundingMode.HALF_UP);
            last.percent = 100 - nvl(percentSoFar.get(part));
        }
    }

    /**
     * Saved schedules of these Quotes re-done with the round-figure rule (same stages, same Part totals).
     * Returns the number of Payment Schedule rows updated.
     */
    public static Integer roundSaved(Set<Id> quoteIds) {
        Map<Id, List<Payment_Schedule__c>> byQuote = new Map<Id, List<Payment_Schedule__c>>();
        for (Payment_Schedule__c p : [
                SELECT Id, Quote__c, Name, S_No__c, Amount__c, Payment_Percent__c, Master_Payment_Schedule__r.Part__c,
                       Master_Payment_Schedule__r.Payment_Percent__c, Master_Payment_Schedule__r.Less_Amount__c
                FROM Payment_Schedule__c WHERE Quote__c IN :quoteIds WITH SYSTEM_MODE ORDER BY Quote__c, S_No__c ASC NULLS LAST]) {
            if (!byQuote.containsKey(p.Quote__c)) byQuote.put(p.Quote__c, new List<Payment_Schedule__c>());
            byQuote.get(p.Quote__c).add(p);
        }
        List<Payment_Schedule__c> upd = new List<Payment_Schedule__c>();
        for (List<Payment_Schedule__c> recs : byQuote.values()) {
            List<Row> rows = new List<Row>();
            for (Payment_Schedule__c p : recs) {
                Row r = new Row();
                r.part = p.Master_Payment_Schedule__r?.Part__c;
                r.amount = p.Amount__c;
                if (p.Master_Payment_Schedule__r?.Payment_Percent__c != null && nvl(p.Master_Payment_Schedule__r?.Less_Amount__c) == 0) {
                    r.planPercent = p.Master_Payment_Schedule__r.Payment_Percent__c;
                }
                rows.add(r);
            }
            finish(rows);
            for (Integer i = 0; i < recs.size(); i++) {
                if (recs[i].Amount__c != rows[i].amount || recs[i].Payment_Percent__c != rows[i].percent) {
                    upd.add(new Payment_Schedule__c(Id = recs[i].Id, Amount__c = rows[i].amount, Payment_Percent__c = rows[i].percent));
                }
            }
        }
        if (!upd.isEmpty()) Database.update(upd, AccessLevel.SYSTEM_MODE);
        return upd.size();
    }

    public static void save(Id quoteId, List<Row> rows) {
        List<Payment_Schedule__c> recs = new List<Payment_Schedule__c>();
        for (Row r : rows) {
            recs.add(new Payment_Schedule__c(
                Name = r.name.left(80), Quote__c = quoteId, Master_Payment_Schedule__c = r.masterId,
                S_No__c = r.sNo, Payment_Percent__c = r.percent, Amount__c = r.amount));
        }
        Database.insert(recs, AccessLevel.SYSTEM_MODE);
    }

    /** The Quote's schedule shaped like Unit_Milestone__c rows for the cost sheet pages (not saved). Empty when none. */
    public static List<Unit_Milestone__c> asUnitMilestones(Id quoteId) {
        List<Unit_Milestone__c> out = new List<Unit_Milestone__c>();
        if (quoteId == null) return out;
        for (Payment_Schedule__c p : [
                SELECT Name, S_No__c, Payment_Percent__c, Amount__c, Master_Payment_Schedule__r.Part__c
                FROM Payment_Schedule__c WHERE Quote__c = :quoteId WITH SYSTEM_MODE ORDER BY S_No__c ASC NULLS LAST]) {
            out.add(new Unit_Milestone__c(
                Name = p.Name, Serial_No__c = p.S_No__c, Amount__c = p.Amount__c,
                Due__c = p.Payment_Percent__c == null ? null : p.Payment_Percent__c / 100,
                Category__c = p.Master_Payment_Schedule__r.Part__c));
        }
        return out;
    }

    // ---------------------------------------------------------------- helpers

    private static SObject loadUnitFields(Id unitId, List<Master_Payment_Schedule__c> masters) {
        Set<String> fields = new Set<String>{ 'Id' };
        for (Master_Payment_Schedule__c m : masters) {
            for (String token : tokens(m.Base_Field__c)) {
                token = token.removeStart('-').trim();
                if (token.startsWithIgnoreCase(UNIT_PREFIX)) fields.add(token.substring(UNIT_PREFIX.length()));
            }
        }
        if (unitId == null || fields.size() == 1) return null;
        return Database.query('SELECT ' + String.join(new List<String>(fields), ',') + ' FROM Unit__c WHERE Id = :unitId WITH SYSTEM_MODE');
    }

    private static Decimal value(String baseFields, Quote quote, SObject unitRec) {
        Decimal total = 0;
        for (String token : tokens(baseFields)) {
            // "-Field" subtracts it (e.g. balance = Final price minus TDS, as in the plot cost sheet)
            Decimal sign = 1;
            if (token.startsWith('-')) {
                sign = -1;
                token = token.substring(1).trim();
            }
            Object v;
            try {
                v = token.startsWithIgnoreCase(UNIT_PREFIX)
                    ? (unitRec == null ? null : unitRec.get(token.substring(UNIT_PREFIX.length())))
                    : quote.get(token);
            } catch (SObjectException e) {
                throw fail(String.format(Label.Quote_Plan_Bad_Field, new List<Object>{ token }));
            }
            total += sign * (v == null ? 0 : (Decimal) v);
        }
        return total;
    }

    private static List<String> tokens(String baseFields) {
        List<String> out = new List<String>();
        if (String.isBlank(baseFields)) return out;
        for (String t : baseFields.split(',')) if (String.isNotBlank(t)) out.add(t.trim());
        return out;
    }

    private static Decimal nvl(Decimal d) {
        return d == null ? 0 : d;
    }

    private static AuraHandledException fail(String message) {
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }
}