/**
 * Activity timeline for the Opportunity page (c/opportunityActivityTimeline).
 * Calls, emails and tasks are logged on the Lead (WhoId), and Salesforce does not let a
 * Lead task also point to the Opportunity, so the standard Activity panel stays empty.
 * This returns the lead's activities plus anything logged on the Opportunity itself.
 */
public with sharing class OpportunityActivityService {

    public class Item {
        @AuraEnabled public Id id;
        @AuraEnabled public String kind;         // Call | Email | Task | Event
        @AuraEnabled public String subject;
        @AuraEnabled public String description;
        @AuraEnabled public String status;
        @AuraEnabled public Boolean isOpen;
        @AuraEnabled public Boolean overdue;
        @AuraEnabled public Datetime at;         // completed / start / created time
        @AuraEnabled public Date dueDate;
        @AuraEnabled public String ownerName;
        @AuraEnabled public String priority;
    }

    @AuraEnabled(cacheable=false)
    public static List<Item> getActivities(Id opportunityId, Integer maxRows) {
        Integer lim = (maxRows == null || maxRows <= 0) ? 200 : Math.min(maxRows, 500);
        Opportunity o = [SELECT Id, Lead__c FROM Opportunity WHERE Id = :opportunityId];
        Id leadId = o.Lead__c;
        List<Item> items = new List<Item>();
        Date today = Date.today();

        List<Task> tasks = leadId == null
            ? [SELECT Id, Subject, Description, Status, IsClosed, TaskSubtype, ActivityDate, CompletedDateTime,
                      CreatedDate, Owner.Name, Priority FROM Task
               WHERE WhatId = :opportunityId ORDER BY CreatedDate DESC LIMIT :lim]
            : [SELECT Id, Subject, Description, Status, IsClosed, TaskSubtype, ActivityDate, CompletedDateTime,
                      CreatedDate, Owner.Name, Priority FROM Task
               WHERE WhatId = :opportunityId OR WhoId = :leadId ORDER BY CreatedDate DESC LIMIT :lim];
        for (Task t : tasks) {
            Item i = new Item();
            i.id = t.Id;
            i.kind = t.TaskSubtype == 'Call' ? 'Call' : (t.TaskSubtype == 'Email' ? 'Email' : 'Task');
            i.subject = t.Subject;
            i.description = t.Description;
            i.status = t.Status;
            i.isOpen = !t.IsClosed;
            i.dueDate = t.ActivityDate;
            i.overdue = i.isOpen && t.ActivityDate != null && t.ActivityDate < today;
            i.at = t.IsClosed && t.CompletedDateTime != null ? t.CompletedDateTime : t.CreatedDate;
            i.ownerName = t.Owner == null ? null : t.Owner.Name;
            i.priority = t.Priority;
            items.add(i);
        }

        List<Event> events = leadId == null
            ? [SELECT Id, Subject, Description, StartDateTime, EndDateTime, Owner.Name FROM Event
               WHERE WhatId = :opportunityId ORDER BY StartDateTime DESC LIMIT :lim]
            : [SELECT Id, Subject, Description, StartDateTime, EndDateTime, Owner.Name FROM Event
               WHERE WhatId = :opportunityId OR WhoId = :leadId ORDER BY StartDateTime DESC LIMIT :lim];
        Datetime now = System.now();
        for (Event e : events) {
            Item i = new Item();
            i.id = e.Id;
            i.kind = 'Event';
            i.subject = e.Subject;
            i.description = e.Description;
            i.isOpen = e.EndDateTime != null && e.EndDateTime > now;
            i.overdue = false;
            i.at = e.StartDateTime;
            i.dueDate = e.StartDateTime == null ? null : e.StartDateTime.date();
            i.ownerName = e.Owner == null ? null : e.Owner.Name;
            items.add(i);
        }
        return items;
    }
}