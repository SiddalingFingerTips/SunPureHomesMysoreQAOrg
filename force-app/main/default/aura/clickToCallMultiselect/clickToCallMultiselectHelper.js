({
    toast: function(component, type, title, message) {
        var evt = $A.get('e.force:showToast');
        evt.setParams({ type: type, title: title, message: message });
        evt.fire();
    },

    errorMsg: function(res) {
        var errors = res.getError();
        if (errors && errors[0] && errors[0].message) return errors[0].message;
        return 'Unknown error, contact your system administrator.';
    },

    refreshSelectionLabel: function(component, options) {
        var selected = options.filter(function(o){ return o.selected; });
        if (!selected.length) {
            component.set('v.selectionLabel', 'Select number(s)');
        } else if (selected.length === 1) {
            component.set('v.selectionLabel', selected[0].value);
        } else {
            component.set('v.selectionLabel', selected.length + ' numbers selected');
        }
    }
})