({
    doInit: function (component, event, helper) {
        helper.load(component);
    },

    handleStatusChange: function (component, event) {
        component.set("v.selectedStatus", event.getParam("value"));
        component.set("v.errorMessage", null);
    },

    // Block and Unit Shown (2026-12-10, Basavaraju H S): a new Block clears the Unit and loads that Block's units.
    handleBlockChange: function (component, event, helper) {
        var blockId = event.getParam("value");
        component.set("v.blockId", blockId);
        component.set("v.unitId", null);
        component.set("v.errorMessage", null);
        helper.loadUnits(component, blockId);
    },

    // Block and Unit Shown (2026-12-10, Basavaraju H S)
    handleUnitChange: function (component, event) {
        component.set("v.unitId", event.getParam("value"));
        component.set("v.errorMessage", null);
    },

    // Next Action (2026-12-10, Basavaraju H S): Follow-up Call / Re-visit open their card, other values close it.
    // 2026-12-11: the value is read from the event, else from the field itself (same on laptop and phone).
    handleCompletionFieldChange: function (component, event, helper) {
        var source = event.getSource();
        var value = event.getParam("value");
        if (source.get("v.fieldName") !== "Next_Action__c") {
            return;
        }
        if (value === undefined || value === null) {
            value = source.get("v.value");
        }
        helper.setNextAction(component, value);
    },

    // Next Action (2026-12-10, Basavaraju H S): another status redraws the completion fields.
    handleNextActionReset: function (component, event, helper) {
        helper.setNextAction(component, null);
    },

    // Next Action (2026-12-10, Basavaraju H S); 2026-12-11: a new value clears the date error under the field.
    handleNextActionInput: function (component, event, helper) {
        component.set("v.errorMessage", null);
        helper.clearDateError(component);
    },

    // Error message (2026-12-11, Basavaraju H S): scrolled into view whenever one is shown.
    handleErrorShown: function (component, event, helper) {
        if (component.get("v.errorMessage")) {
            helper.scrollToMessage(component);
        }
    },

    // The form is not saved by Lightning Data Service: the field values go to SiteVisitCheckInService.
    handleSubmit: function (component, event, helper) {
        event.preventDefault();
        helper.save(component, event.getParam("fields"));
    },

    handleCancel: function () {
        $A.get("e.force:closeQuickAction").fire();
    }
});