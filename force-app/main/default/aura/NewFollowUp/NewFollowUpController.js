({
    doInit: function (component) {
        var objectName = component.get("v.sObjectName");
        component.set("v.isOpportunity", objectName === "Opportunity");
        component.set("v.isSiteVisit", objectName === "Site_Visit__c");
    },

    // Completed needs a Customer Response and Remarks (validation rule):
    // show the red * as soon as the user picks Completed.
    handleStatusChange: function (component, event) {
        component.set("v.completing", event.getParam("value") === "Completed");
    },

    // Link the follow-up to the record the button was clicked on.
    handleSubmit: function (component, event) {
        event.preventDefault();
        component.set("v.errorMessage", null);

        var fields = event.getParam("fields");
        var recordId = component.get("v.recordId");

        if (component.get("v.isSiteVisit")) {
            fields.Site_Visit__c = recordId;   // Lead / Opportunity / owner filled by FollowUpService
        } else if (component.get("v.isOpportunity")) {
            fields.Opportunity__c = recordId;
        } else {
            fields.Lead__c = recordId;
        }
        if (!fields.Status__c) {
            fields.Status__c = "Planned";
        }

        component.set("v.isSaving", true);
        component.find("followUpForm").submit(fields);
    },

    handleSuccess: function (component) {
        component.set("v.isSaving", false);
        var toast = $A.get("e.force:showToast");
        if (toast) {
            toast.setParams({ title: "Saved", message: "Follow-up created.", type: "success" });
            toast.fire();
        }
        $A.get("e.force:closeQuickAction").fire();
        $A.get("e.force:refreshView").fire();
    },

    // Server error (validation rule, required field, ...) in the red banner.
    handleError: function (component, event) {
        component.set("v.isSaving", false);
        var detail = event.getParam("detail");
        var message = event.getParam("message");
        component.set("v.errorMessage",
            detail || message || "The follow-up could not be saved. Please try again.");
    },

    handleCancel: function () {
        $A.get("e.force:closeQuickAction").fire();
    }
});