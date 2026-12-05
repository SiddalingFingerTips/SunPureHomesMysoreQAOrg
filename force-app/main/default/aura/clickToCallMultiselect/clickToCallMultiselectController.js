({
    doInit: function(component, event, helper) {
        var action = component.get('c.getPhoneFields');
        action.setParams({ recordId: component.get('v.recordId') });
        action.setCallback(this, function(res) {
            if (res.getState() === 'SUCCESS') {
                var list = res.getReturnValue() || [];
                var opts = list.map(function(pf) {
                    return {
                        label: pf.label + ' — ' + pf.value,
                        value: pf.value,
                        selected: false
                    };
                });
                component.set('v.options', opts);
                component.set('v.hasNumbers', opts.length > 0);
            } else {
                helper.toast(component, 'error', 'Error', helper.errorMsg(res));
            }
            component.set('v.isLoading', false);
        });
        $A.enqueueAction(action);
    },

    toggleOpen: function(component, event, helper) {
        component.set('v.isOpen', !component.get('v.isOpen'));
    },

    toggleItem: function(component, event, helper) {
        event.stopPropagation();
        var idx = parseInt(event.currentTarget.dataset.idx, 10);
        var options = component.get('v.options');
        // Single-select: clicking an item makes it the only selected one.
        // Clicking the already-selected item deselects it.
        var wasSelected = options[idx].selected;
        for (var i = 0; i < options.length; i++) {
            options[i].selected = (!wasSelected && i === idx);
        }
        component.set('v.options', options);
        helper.refreshSelectionLabel(component, options);
        // Auto-close after a pick (but stay open if the user just deselected).
        if (!wasSelected) {
            component.set('v.isOpen', false);
        }
    },

    callSelected: function(component, event, helper) {
        var options = component.get('v.options') || [];
        var numbers = options.filter(function(o){ return o.selected; })
                             .map(function(o){ return o.value; });
        if (!numbers.length) {
            helper.toast(component, 'warning', 'No selection', 'Pick at least one number to call.');
            return;
        }

        component.set('v.isLoading', true);
        var action = component.get('c.clickToCallMultiple');
        action.setParams({ recordId: component.get('v.recordId'), numbers: numbers });
        action.setCallback(this, function(res) {
            component.set('v.isLoading', false);
            if (res.getState() === 'SUCCESS') {
                var results = res.getReturnValue() || [];
                var okCount = results.filter(function(r) { return r.success; }).length;
                var failCount = results.length - okCount;
                var type = failCount === 0 ? 'success' : (okCount === 0 ? 'error' : 'warning');
                var msg = okCount + ' call(s) initiated' + (failCount ? ', ' + failCount + ' failed' : '');
                helper.toast(component, type, 'Click-to-Call', msg);
                $A.get('e.force:closeQuickAction').fire();
            } else {
                helper.toast(component, 'error', 'Error', helper.errorMsg(res));
            }
        });
        $A.enqueueAction(action);
    },

    cancel: function(component, event, helper) {
        $A.get('e.force:closeQuickAction').fire();
    }
})