({
    doInit: function (component, event, helper) {
        helper.load(component);
    },

    // Channel, remarks or confirmation changed: re-check whether Approve can be used.
    handleChange: function (component, event, helper) {
        helper.refreshState(component);
    },

    // Files are already saved in the Quote's Files; keep them in the list for the approval.
    handleUploadFinished: function (component, event, helper) {
        var uploaded = event.getParam("files") || [];
        var files = component.get("v.files").slice();
        uploaded.forEach(function (f) {
            files.push({ name: f.name, documentId: f.documentId });
        });
        component.set("v.files", files);
        helper.refreshState(component);
    },

    handleRemoveFile: function (component, event, helper) {
        var documentId = event.getSource().get("v.name");
        helper.discard(component, [documentId], function () {
            var files = component.get("v.files").filter(function (f) {
                return f.documentId !== documentId;
            });
            component.set("v.files", files);
            helper.refreshState(component);
        });
    },

    handleApprove: function (component, event, helper) {
        helper.approve(component);
    },

    // Cancel: files uploaded in this window are removed again, then the window closes.
    handleCancel: function (component, event, helper) {
        var ids = component.get("v.files").map(function (f) {
            return f.documentId;
        });
        if (!ids.length) {
            helper.close();
            return;
        }
        helper.discard(component, ids, function () {
            helper.close();
        });
    }
});