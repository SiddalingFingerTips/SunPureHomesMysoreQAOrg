({
    load: function (component) {
        var action = component.get("c.getCostSheet");
        action.setParams({ quoteId: component.get("v.recordId") });
        action.setCallback(this, function (response) {
            var sheet;
            component.set("v.loading", false);
            if (response.getState() === "SUCCESS") {
                sheet = response.getReturnValue();
                component.set("v.htmlBody", sheet.htmlBody);
                component.set("v.sheet", sheet);
            } else {
                component.set("v.errorMessage", this.errorOf(response));
            }
        });
        $A.enqueueAction(action);
    },

    send: function (component) {
        var action = component.get("c.sendCostSheet");
        component.set("v.errorMessage", null);
        component.set("v.sending", true);
        action.setParams({
            quoteId: component.get("v.recordId"),
            htmlBody: component.get("v.htmlBody")
        });
        action.setCallback(this, function (response) {
            var toast;
            component.set("v.sending", false);
            if (response.getState() === "SUCCESS") {
                toast = $A.get("e.force:showToast");
                if (toast) {
                    toast.setParams({
                        title: $A.get("$Label.c.Quote_CostSheet_Sent_Title"),
                        message: this.format($A.get("$Label.c.Quote_CostSheet_Sent"), response.getReturnValue()),
                        type: "success"
                    });
                    toast.fire();
                }
                this.close();
                $A.get("e.force:refreshView").fire();
            } else {
                component.set("v.errorMessage", this.errorOf(response));
            }
        });
        $A.enqueueAction(action);
    },

    close: function () {
        $A.get("e.force:closeQuickAction").fire();
    },

    // Replaces {0} in a Custom Label.
    format: function (text, value) {
        return String(text || "").replace("{0}", value);
    },

    errorOf: function (response) {
        var errors = response.getError();
        if (errors && errors.length && errors[0] && errors[0].message) {
            return errors[0].message;
        }
        return $A.get("$Label.c.Quote_CostSheet_Error");
    }
});