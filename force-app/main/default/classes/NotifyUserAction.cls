/**
 * NotifyUserAction
 * ----------------
 * Flow action "Notify User": a bell notification (Custom Notification Type by developer name)
 * that opens the record. Used where a to-do Task was created before (Tasks are not used).
 * Never fails the flow (errors are logged).
 */
public without sharing class NotifyUserAction {

    public class Request {
        @InvocableVariable(label='Notification type (developer name)' required=true) public String notificationType;
        @InvocableVariable(label='User to notify' required=true) public Id userId;
        @InvocableVariable(label='Record to open' required=true) public Id recordId;
        @InvocableVariable(label='Title' required=true) public String title;
        @InvocableVariable(label='Body') public String body;
    }

    @InvocableMethod(label='Notify User' description='Bell notification to a user about a record (instead of a Task).')
    public static void notify(List<Request> requests) {
        Set<String> types = new Set<String>();
        for (Request r : requests) if (r != null && String.isNotBlank(r.notificationType)) types.add(r.notificationType);
        Map<String, Id> typeIds = new Map<String, Id>();
        for (CustomNotificationType t : [SELECT Id, DeveloperName FROM CustomNotificationType WHERE DeveloperName IN :types]) {
            typeIds.put(t.DeveloperName, t.Id);
        }
        for (Request r : requests) {
            if (r == null || r.userId == null || r.userId.getSObjectType() != User.SObjectType || !typeIds.containsKey(r.notificationType)) continue;
            try {
                Messaging.CustomNotification n = new Messaging.CustomNotification();
                n.setNotificationTypeId(typeIds.get(r.notificationType));
                n.setTargetId(r.recordId);
                n.setTitle(r.title.abbreviate(250));
                n.setBody(String.isBlank(r.body) ? r.title.abbreviate(750) : r.body.abbreviate(750));
                n.send(new Set<String>{ (String) r.userId });
            } catch (Exception e) {
                System.debug(LoggingLevel.ERROR, 'Notification not sent: ' + e.getMessage());
            }
        }
    }
}