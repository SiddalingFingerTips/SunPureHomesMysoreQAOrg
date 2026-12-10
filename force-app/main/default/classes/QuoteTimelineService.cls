/**
 * Activity timeline for the Quote page (c/opportunityActivityTimeline on a Quote), built from what is
 * already recorded - no Tasks are created: quote created, tracked field changes (Quote History),
 * approval steps, bookings made from it, and the Quote's Activity Logs (cost sheet / pre-authorisation
 * emails with their files) and Events.
 */
public with sharing class QuoteTimelineService {

    @AuraEnabled(cacheable=false)
    public static List<OpportunityActivityService.Item> getActivities(Id quoteId, Integer maxRows) {
        Integer lim = (maxRows == null || maxRows <= 0) ? 200 : Math.min(maxRows, 500);
        List<OpportunityActivityService.Item> items = new List<OpportunityActivityService.Item>();
        Quote q = [SELECT Id, Name, CreatedDate, CreatedBy.Name FROM Quote WHERE Id = :quoteId];

        OpportunityActivityService.Item created = item(q.Id, 'Update', String.format(Label.QTL_Created, new List<Object>{ q.Name }),
                                                       null, q.CreatedDate, q.CreatedBy?.Name);
        created.noLink = true;
        items.add(created);

        // tracked field changes; lookups write two rows (Id and name) - the Id row is skipped
        for (QuoteHistory h : [SELECT Id, Field, OldValue, NewValue, CreatedDate, CreatedBy.Name FROM QuoteHistory
                               WHERE QuoteId = :quoteId ORDER BY CreatedDate DESC LIMIT :lim]) {
            OpportunityActivityService.Item entry = change(h.Id, h.Field, h.OldValue, h.NewValue, h.CreatedDate, h.CreatedBy?.Name);
            if (entry != null) items.add(entry);
        }

        // approval steps (submitted / approved / rejected / recalled)
        for (ProcessInstanceStep s : [SELECT Id, StepStatus, Comments, CreatedDate, Actor.Name FROM ProcessInstanceStep
                                      WHERE ProcessInstance.TargetObjectId = :quoteId ORDER BY CreatedDate DESC LIMIT :lim]) {
            items.add(step(s.Id, s.StepStatus, s.Comments, s.CreatedDate, s.Actor?.Name));
        }

        // bookings made from the Quote
        for (Booking__c b : [SELECT Id, Name, CreatedDate, CreatedBy.Name FROM Booking__c
                             WHERE Quote__c = :quoteId ORDER BY CreatedDate DESC LIMIT :lim]) {
            items.add(item(b.Id, 'Update', String.format(Label.QTL_Booking_Created, new List<Object>{ b.Name }), null,
                           b.CreatedDate, b.CreatedBy?.Name));
        }

        // Activity Logs / Events on the Quote, if any
        items.addAll(OpportunityActivityService.logs(OpportunityActivityService.recordRows(quoteId, lim)));
        Datetime now = System.now();
        for (Event e : [SELECT Id, Subject, Description, StartDateTime, EndDateTime, Owner.Name FROM Event
                        WHERE WhatId = :quoteId ORDER BY StartDateTime DESC LIMIT :lim]) {
            OpportunityActivityService.Item i = item(e.Id, 'Event', e.Subject, e.Description, e.StartDateTime, e.Owner?.Name);
            i.isOpen = e.EndDateTime != null && e.EndDateTime > now;
            i.dueDate = e.StartDateTime == null ? null : e.StartDateTime.date();
            items.add(i);
        }
        return OpportunityActivityService.colour(items);
    }

    /** One tracked field change; null for the 'created' row and the Id row of a lookup change. */
    @TestVisible
    private static OpportunityActivityService.Item change(Id id, String field, Object oldValue, Object newValue,
                                                          Datetime at, String byName) {
        // 'created' is shown separately; locked / unlocked come with the approval steps
        if (field == 'created' || field == 'locked' || field == 'unlocked') return null;
        Schema.SObjectField f = Schema.SObjectType.Quote.fields.getMap().get(field);
        Schema.DescribeFieldResult d = f == null ? null : f.getDescribe();
        if (d != null && d.getType() == Schema.DisplayType.REFERENCE && (isId(oldValue) || isId(newValue))) return null;
        String fieldLabel = d == null ? field : d.getLabel();
        String subject = oldValue == null
            ? String.format(Label.QTL_Field_Set, new List<Object>{ fieldLabel, text(newValue) })
            : String.format(Label.QTL_Field_Change, new List<Object>{ fieldLabel, text(oldValue), text(newValue) });
        OpportunityActivityService.Item i = item(id, 'Update', subject, null, at, byName);
        i.noLink = true;
        return i;
    }

    /** One approval step (Started = submitted). */
    @TestVisible
    private static OpportunityActivityService.Item step(Id id, String stepStatus, String comments, Datetime at, String byName) {
        String status = stepStatus == 'Started' ? Label.QTL_Submitted : (stepStatus == 'Removed' ? Label.QTL_Recalled : stepStatus);
        OpportunityActivityService.Item i = item(id, 'Approval', String.format(Label.QTL_Approval_Step, new List<Object>{ status }),
                                                 comments, at, byName);
        i.noLink = true;
        return i;
    }

    private static OpportunityActivityService.Item item(Id id, String kind, String subject, String description,
                                                        Datetime at, String ownerName) {
        OpportunityActivityService.Item i = new OpportunityActivityService.Item();
        i.id = id;
        i.kind = kind;
        i.subject = subject;
        i.description = description;
        i.isOpen = false;
        i.overdue = false;
        i.at = at;
        i.ownerName = ownerName;
        return i;
    }

    private static Boolean isId(Object v) {
        if (!(v instanceof String)) return false;
        String s = (String) v;
        if (s.length() != 15 && s.length() != 18) return false;
        try { Id.valueOf(s); return true; } catch (Exception e) { return false; }
    }

    private static String text(Object v) {
        if (v == null) return Label.QTL_Blank;
        if (v instanceof Decimal) return ((Decimal) v).format();
        if (v instanceof Date) return ((Date) v).format();
        if (v instanceof Datetime) return ((Datetime) v).format();
        return String.valueOf(v);
    }
}