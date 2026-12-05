({
    load: function (component) {
        var types = $A.get("$Label.c.Quote_PreAuth_File_Types") || "";
        var action = component.get("c.getPreAuthorization");
        component.set("v.acceptedFormats", types.split(",").map(function (t) {
            return t.trim();
        }).filter(function (t) {
            return t;
        }));
        action.setParams({ quoteId: component.get("v.recordId") });
        action.setCallback(this, function (response) {
            component.set("v.loading", false);
            if (response.getState() === "SUCCESS") {
                component.set("v.info", response.getReturnValue());
            } else {
                component.set("v.errorMessage", this.errorOf(response));
            }
            this.refreshState(component);
        });
        $A.enqueueAction(action);
    },

    // Approve is available only when every required input is filled.
    refreshState: function (component) {
        var info = component.get("v.info");
        var remarks = component.get("v.remarks");
        var ready = !!(info && info.pending)
            && !!component.get("v.channel")
            && !!(remarks && remarks.trim())
            && component.get("v.files").length > 0
            && !component.get("v.saving");
        component.set("v.canApprove", ready);
    },

    approve: function (component) {
        var action = component.get("c.preAuthorizeQuote");
        component.set("v.errorMessage", null);
        component.set("v.saving", true);
        this.refreshState(component);
        action.setParams({
            quoteId: component.get("v.recordId"),
            receivedVia: component.get("v.channel"),
            remarks: component.get("v.remarks"),
            documentIds: component.get("v.files").map(function (f) {
                return f.documentId;
            })
        });
        action.setCallback(this, function (response) {
            var toast;
            component.set("v.saving", false);
            if (response.getState() === "SUCCESS") {
                toast = $A.get("e.force:showToast");
                if (toast) {
                    toast.setParams({
                        title: $A.get("$Label.c.Quote_PreAuth_Success_Title"),
                        message: $A.get("$Label.c.Quote_PreAuth_Success"),
                        type: "success"
                    });
                    toast.fire();
                }
                this.close();
                $A.get("e.force:refreshView").fire();
            } else {
                component.set("v.errorMessage", this.errorOf(response));
                this.refreshState(component);
            }
        });
        $A.enqueueAction(action);
    },

    discard: function (component, documentIds, done) {
        var action = component.get("c.discardPreAuthFiles");
        action.setParams({ quoteId: component.get("v.recordId"), documentIds: documentIds });
        action.setCallback(this, function (response) {
            if (response.getState() !== "SUCCESS") {
                component.set("v.errorMessage", this.errorOf(response));
            }
            done();
        });
        $A.enqueueAction(action);
    },

    close: function () {
        $A.get("e.force:closeQuickAction").fire();
    },

    errorOf: function (response) {
        var errors = response.getError();
        if (errors && errors.length && errors[0] && errors[0].message) {
            return errors[0].message;
        }
        return $A.get("$Label.c.Quote_PreAuth_Error");
    }
});