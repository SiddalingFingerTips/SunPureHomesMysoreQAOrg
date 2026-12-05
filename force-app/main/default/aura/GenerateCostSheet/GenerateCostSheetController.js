({
    doInit: function (component, event, helper) {
        helper.load(component);
    },

    handleViewSheet: function (component) {
        component.set("v.showSheet", true);
    },

    handleBack: function (component) {
        component.set("v.showSheet", false);
    },

    handleSend: function (component, event, helper) {
        helper.send(component);
    },

    handleCancel: function (component, event, helper) {
        helper.close();
    }
});