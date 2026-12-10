({
    // Work out which Lead list the user clicked New from, so the same list is
    // shown behind the popup and Cancel returns to it.
    // Salesforce passes the previous page in state.inContextOfRef as
    // "1." + base64(JSON pageReference).
    // Also runs when Salesforce reuses this page (New clicked again): the
    // form always starts empty.
    doInit: function (component, event, helper) {
        helper.resetForm(component);
        helper.loadCountryCodes(component);
        var pageRef = component.get("v.pageReference");
        var contextRef = null;

        try {
            var encoded = pageRef && pageRef.state ? pageRef.state.inContextOfRef : null;
            if (encoded) {
                if (encoded.indexOf("1.") === 0) {
                    encoded = encoded.substring(2);
                }
                contextRef = JSON.parse(window.atob(encoded));
            }
        } catch (e) {
            contextRef = null;
        }

        if (contextRef) {
            component.set("v.returnPageRef", contextRef);

            var isLeadList = contextRef.type === "standard__objectPage"
                && contextRef.attributes
                && contextRef.attributes.objectApiName === "Lead";
            var filterName = isLeadList && contextRef.state ? contextRef.state.filterName : null;

            // lightning:listView needs a list view API name. "Recent" (Recently
            // Viewed) and list view Ids are not API names, so keep the default.
            if (filterName && filterName !== "Recent" && filterName.indexOf("00B") !== 0) {
                component.set("v.listName", filterName);
            }
        }

        component.set("v.contextReady", true);
    },

    // ---------- Typing filters ----------

    // Mobile numbers: digits, spaces, dashes and one leading "+" only.
    handlePhoneInput: function (component, event, helper) {
        var input = event.getSource();
        var cleaned = helper.cleanPhone(input.get("v.value"));
        if (cleaned !== input.get("v.value")) {
            input.set("v.value", cleaned);
        }
        if (input.get("v.name") === "Primary_Phone_No__c" && component.get("v.sameAsPrimary")) {
            component.set("v.whatsApp", cleaned);
        }
        helper.checkField(component, input, false);
    },

    // Interested In changed: load the matching projects and clear the old choice.
    handleInterestedInChange: function (component, event, helper) {
        helper.loadProjects(component, event.getParam("value"));
    },

    // Country changed: the Country Code follows it (read-only) and the mobile
    // numbers are checked again with the rule of the new country.
    handleCountryChange: function (component, event, helper) {
        component.set("v.country", event.getParam("value"));
        helper.applyCountryCode(component);
        helper.recheckPhones(component);
    },

    // Address typed or picked from the search. For an Indian address the PIN
    // Code keeps digits only (max 6); other countries are kept as given.
    handleAddressChange: function (component, event, helper) {
        if (helper.isIndianAddress(component)) {
            var pin = component.get("v.postalCode") || "";
            var digits = pin.replace(/\D/g, "").substring(0, 6);
            if (digits !== pin) {
                component.set("v.postalCode", digits);
            }
        }
        if (component.get("v.errorMessage") && !helper.addressError(component)) {
            component.set("v.errorMessage", null);
        }
    },

    // "Same as Primary Mobile": WhatsApp copies the primary number and is locked.
    handleSameAsPrimary: function (component, event) {
        var same = event.getSource().get("v.checked");
        component.set("v.sameAsPrimary", same);
        if (same) {
            component.set("v.whatsApp", component.get("v.primaryPhone"));
        }
    },

    // Referral / Other is needed for Lead Source Other or Sub Source Referral;
    // Channel Partner shows the Channel Partner lookup in place of Sub Source.
    handleSourceChange: function (component, event, helper) {
        var source = event.getParam("value");
        component.set("v.leadSource", source);
        // Channel Partner: the partner lookup replaces Sub Source
        component.set("v.showChannelPartner", source === $A.get("$Label.c.Lead_Source_Channel_Partner"));
        helper.updateReferral(component);
    },

    handleSubSourceChange: function (component, event, helper) {
        component.set("v.subSource", event.getParam("value"));
        helper.updateReferral(component);
    },

    // Save clicked: show the form errors at the same time as the
    // required-field errors of the record form (the submit continues).
    handleSaveClick: function (component, event, helper) {
        helper.validateAll(component);
    },

    // ---------- Save ----------

    // The record form has already checked its required fields. The form
    // checks run again here; nothing is sent while a field is invalid.
    // Instead of inserting directly, send the values to LeadEnquiryService:
    // a new customer becomes a new Lead, an existing customer gets the
    // enquiry added to their Lead (Re-Engaged / Re-Opened).
    handleSubmit: function (component, event, helper) {
        event.preventDefault();
        component.set("v.errorMessage", null);

        var firstInvalid = helper.validateAll(component);
        if (firstInvalid) {
            component.set("v.errorMessage", "Please correct the highlighted fields.");
            firstInvalid.focus();
            return;
        }

        var addressError = helper.addressError(component);
        if (addressError) {
            component.set("v.errorMessage", addressError);
            return;
        }

        var fields = helper.buildFields(component, helper.flattenFields(event.getParam("fields")));
        var emailError = helper.emailError(fields);
        if (emailError) {
            component.set("v.errorMessage", emailError);
            return;
        }
        component.set("v.isSaving", true);
        var action = component.get("c.saveFromForm");
        action.setParams({ fieldsJson: JSON.stringify(fields) });
        action.setCallback(this, function (response) {
            component.set("v.isSaving", false);
            if (response.getState() === "SUCCESS") {
                helper.showResult(component, response.getReturnValue());
            } else {
                var errors = response.getError();
                component.set("v.errorMessage",
                    errors && errors[0] && errors[0].message
                        ? errors[0].message
                        : "The Lead could not be saved. Please try again.");
            }
        });
        $A.enqueueAction(action);
    },

    // Cancel / Close: go back to the page the user came from (the Lead list),
    // or to the Lead list home if that is not known.
    handleCancel: function (component, event, helper) {
        helper.resetForm(component);
        helper.goBack(component);
    }
});