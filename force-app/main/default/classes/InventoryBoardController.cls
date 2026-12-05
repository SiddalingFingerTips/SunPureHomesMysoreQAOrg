/**
 * Inventory Management (Home page tab): project cards with unit counts, then the unit grid of one project.
 *
 * Units hang off Project -> Block -> Floor -> Unit, so the project is read through the floor chain.
 * Statuses come from the Booking Status picklist; which of them count as available / booked is set
 * by labels Inventory_Available_Status / Inventory_Booked_Status.
 * Card details: the Unit field set Inventory_Card (descriptive fields), then area / rate / price from
 * Unit_Price_Setting__mdt for the unit's property type - each type keeps its price in a different field.
 */
public with sharing class InventoryBoardController {

    public static final String CARD_FIELD_SET = 'Inventory_Card';

    public class StatusInfo {
        @AuraEnabled public String value;
        @AuraEnabled public String label;
        @AuraEnabled public Integer sortOrder;
    }

    public class ProjectCard {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public String propertyType;
        @AuraEnabled public Integer total = 0;
        @AuraEnabled public Integer available = 0;
        @AuraEnabled public Integer booked = 0;
        @AuraEnabled public Map<String, Integer> byStatus = new Map<String, Integer>();
    }

    public class Board {
        @AuraEnabled public List<StatusInfo> statuses = new List<StatusInfo>();
        @AuraEnabled public List<ProjectCard> projects = new List<ProjectCard>();
        @AuraEnabled public String availableStatus = Label.Inventory_Available_Status;
        @AuraEnabled public String bookedStatus = Label.Inventory_Booked_Status;
        @AuraEnabled public String currencyCode = UserInfo.getDefaultCurrency();
    }

    public class Detail {
        @AuraEnabled public String label;
        @AuraEnabled public Object value;
        @AuraEnabled public String type;
        @AuraEnabled public Boolean isPrice = false;
    }

    public class UnitRow {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public String status;
        @AuraEnabled public String block;
        @AuraEnabled public String floor;
        @AuraEnabled public String propertyType;
        @AuraEnabled public List<Detail> details = new List<Detail>();
    }

    @AuraEnabled(cacheable=true)
    public static Board getBoard() {
        Board b = new Board();
        Integer i = 0;
        for (Schema.PicklistEntry e : Unit__c.Booking_Status__c.getDescribe().getPicklistValues()) {
            if (!e.isActive()) continue;
            StatusInfo s = new StatusInfo();
            s.value = e.getValue();
            s.label = e.getLabel();
            s.sortOrder = i++;
            b.statuses.add(s);
        }

        Map<Id, ProjectCard> cards = new Map<Id, ProjectCard>();
        for (AggregateResult r : [SELECT Floor__r.Block__r.Project__c pid, Booking_Status__c st, COUNT(Id) c
                                  FROM Unit__c
                                  WHERE Floor__r.Block__r.Project__c != null
                                  GROUP BY Floor__r.Block__r.Project__c, Booking_Status__c]) {
            Id pid = (Id) r.get('pid');
            ProjectCard c = cards.get(pid);
            if (c == null) { c = new ProjectCard(); c.id = pid; cards.put(pid, c); }
            String st = (String) r.get('st');
            Integer n = (Integer) r.get('c');
            c.total += n;
            if (st != null) c.byStatus.put(st, n);
            if (st == b.availableStatus) c.available += n;
            if (st == b.bookedStatus) c.booked += n;
        }
        if (cards.isEmpty()) return b;
        for (Project__c p : [SELECT Id, Name, Property_Type__c FROM Project__c WHERE Id IN :cards.keySet() ORDER BY Name]) {
            ProjectCard c = cards.get(p.Id);
            c.name = p.Name;
            c.propertyType = p.Property_Type__c;
            b.projects.add(c);
        }
        return b;
    }

    @AuraEnabled(cacheable=true)
    public static List<UnitRow> getUnits(Id projectId) {
        Map<String, Schema.SObjectField> unitFields = Schema.SObjectType.Unit__c.fields.getMap();
        List<Schema.FieldSetMember> members = cardFields(unitFields);
        List<Unit_Price_Setting__mdt> settings = Unit_Price_Setting__mdt.getAll().values();

        Set<String> fields = new Set<String>{ 'Id', 'Name', 'Booking_Status__c', 'Project_Type__c',
            'Floor__r.Name', 'Floor__r.Block__r.Name', 'Floor__r.Block__r.Project__r.Property_Type__c' };
        for (Schema.FieldSetMember m : members) fields.add(m.getFieldPath());
        for (Unit_Price_Setting__mdt s : settings) {
            for (String f : new List<String>{ s.Area_Field__c, s.Rate_Field__c, s.Price_Field__c }) {
                if (readable(unitFields, f)) fields.add(f);
            }
        }

        String soql = 'SELECT ' + String.join(new List<String>(fields), ', ')
                    + ' FROM Unit__c WHERE Floor__r.Block__r.Project__c = :projectId'
                    + ' ORDER BY Floor__r.Block__r.Name, Floor__r.Name, Name';
        List<UnitRow> rows = new List<UnitRow>();
        for (Unit__c u : (List<Unit__c>) Database.queryWithBinds(soql, new Map<String, Object>{ 'projectId' => projectId }, AccessLevel.USER_MODE)) {
            UnitRow r = new UnitRow();
            r.id = u.Id;
            r.name = u.Name;
            r.status = u.Booking_Status__c;
            r.floor = u.Floor__r?.Name;
            r.block = u.Floor__r?.Block__r?.Name;
            r.propertyType = String.isNotBlank(u.Project_Type__c) ? u.Project_Type__c : u.Floor__r?.Block__r?.Project__r?.Property_Type__c;
            for (Schema.FieldSetMember m : members) {
                addDetail(r, m.getLabel(), u.get(m.getFieldPath()), String.valueOf(m.getType()), false);
            }
            Unit_Price_Setting__mdt s = settingFor(r.propertyType, settings);
            if (s != null) {
                addField(r, u, unitFields, s.Area_Field__c, false);
                addField(r, u, unitFields, s.Rate_Field__c, false);
                addField(r, u, unitFields, s.Price_Field__c, true);
            }
            rows.add(r);
        }
        return rows;
    }

    /** The setting whose Property Type starts the unit's type (Plot matches "Plotted Development"). */
    @TestVisible
    private static Unit_Price_Setting__mdt settingFor(String propertyType, List<Unit_Price_Setting__mdt> settings) {
        if (String.isBlank(propertyType)) return null;
        String t = propertyType.trim().toLowerCase();
        for (Unit_Price_Setting__mdt s : settings) {
            if (String.isNotBlank(s.Property_Type__c) && t.startsWith(s.Property_Type__c.trim().toLowerCase())) return s;
        }
        return null;
    }

    private static void addField(UnitRow r, Unit__c u, Map<String, Schema.SObjectField> unitFields, String path, Boolean isPrice) {
        if (!readable(unitFields, path)) return;
        Schema.DescribeFieldResult d = unitFields.get(path.trim()).getDescribe();
        addDetail(r, d.getLabel(), u.get(path.trim()), String.valueOf(d.getType()), isPrice);
    }

    private static void addDetail(UnitRow r, String label, Object v, String type, Boolean isPrice) {
        if (v == null || v == '' || (v instanceof Decimal && (Decimal) v == 0)) return;
        Detail d = new Detail();
        d.label = label;
        d.value = v;
        d.type = type.toLowerCase();
        d.isPrice = isPrice;
        r.details.add(d);
    }

    private static Boolean readable(Map<String, Schema.SObjectField> unitFields, String path) {
        if (String.isBlank(path)) return false;
        Schema.SObjectField f = unitFields.get(path.trim());
        return f != null && f.getDescribe().isAccessible();
    }

    // only fields the user can read, so one hidden field never breaks the whole grid
    private static List<Schema.FieldSetMember> cardFields(Map<String, Schema.SObjectField> unitFields) {
        List<Schema.FieldSetMember> out = new List<Schema.FieldSetMember>();
        Schema.FieldSet fs = Schema.SObjectType.Unit__c.fieldSets.getMap().get(CARD_FIELD_SET);
        if (fs == null) return out;
        for (Schema.FieldSetMember m : fs.getFields()) {
            if (readable(unitFields, m.getFieldPath())) out.add(m);
        }
        return out;
    }
}