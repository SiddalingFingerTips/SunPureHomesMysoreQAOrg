({
    // ---------- Validation rules (checked in the form only) ----------

    // Aura helpers may only contain functions, so the rules are returned by one.
    // Referral / Other name shown for Lead Source Other or Sub Source Referral;
    // Other Sub Source (typed detail) shown for Sub Source Others.
    updateReferral: function (component) {
        var r = this.rules();
        var source = component.get("v.leadSource");
        var sub = component.get("v.subSource");
        component.set("v.showReferral", r.sourcesNeedingReferral.indexOf(source) !== -1
            || (!component.get("v.showChannelPartner") && r.subSourcesNeedingReferral.indexOf(sub) !== -1));
        component.set("v.showOtherSubSource", !component.get("v.showChannelPartner")
            && r.subSourcesNeedingDetail.indexOf(sub) !== -1);
    },

    rules: function () {
        return {
            // Referral / Other name: Lead Source Other, or Sub Source Referral (any source)
            sourcesNeedingReferral: ["Other"],
            subSourcesNeedingReferral: ["Referral"],
            // Other Sub Source (typed detail): Sub Source Others
            subSourcesNeedingDetail: ["Others"],
            // Mobile rule by Country Code (same as the Lead validation rules Primary /
            // Secondary Phone and WhatsApp Format):
            // India (91): 10 digits starting 6-9, optional +91 / 91 / 0.
            mobileRegex: /^(\+91|91|0)?[6-9]\d{9}$/,
            // Other countries: 6 to 14 digits, optional leading +.
            otherMobileRegex: /^\+?\d{6,14}$/,
            indiaCode: "91",
            indiaCountry: "India",
            // Name: no digits and none of these symbols (quote characters added by code).
            nameSymbols: "!@#$%^&*()_+=[]{};:|,<>/?~" + String.fromCharCode(34, 92, 96),
            pinRegex: /^[1-9]\d{5}$/,
            messages: {
                name: "Enter a valid name (letters only).",
                mobile: "Enter a valid 10-digit Indian mobile number (optional +91).",
                mobileOther: "Enter a valid mobile number of 6 to 14 digits.",
                sameMobile: "Secondary mobile is the same as Primary.",
                sameEmail: "Secondary email is the same as Primary.",
                pin: "Enter a valid 6-digit PIN code."
            }
        };
    },

    // Letters (any language), spaces, dots, dashes and apostrophes only.
    isValidName: function (value) {
        var symbols = this.rules().nameSymbols;
        var first = value.charAt(0);
        if (/\d/.test(value) || first === "." || first === "-" || first === String.fromCharCode(39)) {
            return false;
        }
        for (var i = 0; i < value.length; i++) {
            if (symbols.indexOf(value.charAt(i)) !== -1) return false;
        }
        return true;
    },

    // Keeps digits, spaces, dashes and one leading "+".
    cleanPhone: function (value) {
        if (!value) return value;
        var cleaned = String(value).replace(/[^\d+\s-]/g, "");
        return cleaned.charAt(0) + cleaned.substring(1).replace(/\+/g, "");
    },

    // Phone without spaces / dashes, for checking.
    compactPhone: function (value) {
        return value ? String(value).replace(/[\s\-().]/g, "") : "";
    },

    // Same customer number regardless of +91 / 0 prefix.
    phoneKey: function (value) {
        var digits = (value || "").replace(/\D/g, "").replace(/^0+/, "");
        return digits.length === 12 && digits.indexOf("91") === 0 ? digits.substring(2) : digits;
    },


    // Sets (or clears) the custom error of one validated input.
    // showNow: also display a "required" error (only on Save).
    checkField: function (component, input, showNow) {
        var r = this.rules();
        var name = input.get("v.name");
        var value = (input.get("v.value") || "").trim();
        var message = "";

        if (value) {
            if (name === "FirstName" || name === "LastName") {
                if (!this.isValidName(value)) message = r.messages.name;
            } else if (name === "Primary_Phone_No__c" || name === "Secondary_Phone_No__c"
                    || name === "WhatsApp_Number__c") {
                var india = this.isIndianNumber(component);
                if (!(india ? r.mobileRegex : r.otherMobileRegex).test(this.compactPhone(value))) {
                    message = india ? r.messages.mobile : r.messages.mobileOther;
                } else if (name === "Secondary_Phone_No__c"
                        && this.phoneKey(value) === this.phoneKey(component.get("v.primaryPhone"))) {
                    message = r.messages.sameMobile;
                }
            }
        }

        input.setCustomValidity(message);
        if (showNow || message || value) {
            input.reportValidity();
        }
        return input.checkValidity();
    },

    // Checks every validated input; returns the first invalid one (or null).
    validateAll: function (component) {
        var inputs = component.find("vfield") || [];
        if (!Array.isArray(inputs)) inputs = [inputs];
        var firstInvalid = null;
        var self = this;
        inputs.forEach(function (input) {
            var valid = self.checkField(component, input, true);
            if (!valid && !firstInvalid) firstInvalid = input;
        });
        return firstInvalid;
    },

    // Adds the form fields to the record form values and trims text.
    buildFields: function (component, fields) {
        var trim = function (v) { return typeof v === "string" ? v.trim() : v; };
        Object.keys(fields).forEach(function (key) { fields[key] = trim(fields[key]); });

        var primary = trim(component.get("v.primaryPhone"));
        fields.FirstName = trim(component.get("v.firstName")) || null;
        fields.LastName = trim(component.get("v.lastName"));
        fields.Primary_Phone_No__c = primary;
        fields.Secondary_Phone_No__c = trim(component.get("v.secondaryPhone")) || null;
        fields.WhatsApp_Number__c = component.get("v.sameAsPrimary")
            ? primary : (trim(component.get("v.whatsApp")) || null);
        fields.Project__c = component.get("v.selectedProject") || null;
        fields.Country_Code__c = component.get("v.countryCode") || null;
        // Address: City goes to City (City__c) and the standard address City
        var city = trim(component.get("v.city")) || null;
        fields.Street = trim(component.get("v.street")) || null;
        fields.City__c = city ? city.substring(0, 50) : null;
        fields.City = city ? city.substring(0, 40) : null;
        fields.State = trim(component.get("v.state")) || null;
        fields.PostalCode = trim(component.get("v.postalCode")) || null;
        fields.Country = trim(component.get("v.addressCountry")) || null;
        fields.Status = "New";              // a new Lead always starts as New
        fields.Company = fields.Company || "N/A";   // standard required field, not used for home buyers
        if (!component.get("v.showReferral")) {
            delete fields.Referral_Name__c;
        }
        if (!component.get("v.showOtherSubSource")) {
            delete fields.Other_Sub_Source__c;
        }
        // Channel Partner only for the Channel Partner source; no Sub Source with it
        if (component.get("v.showChannelPartner")) {
            fields.Lead_Sub_Source__c = null;
        } else {
            delete fields.Channel_Partner__c;
        }
        return fields;
    },

    // Secondary email must differ from Primary (record-form fields: checked on Save).
    emailError: function (fields) {
        var p = (fields.Primary_Email_Id__c || "").toLowerCase();
        var s = (fields.Seconday_Email_Id__c || "").toLowerCase();
        return p && s && p === s ? this.rules().messages.sameEmail : null;
    },

    // recordEditForm can return compound fields (Name) as nested objects;
    // the server expects plain field API names (FirstName, LastName, ...).
    flattenFields: function (fields) {
        var flat = {};
        Object.keys(fields || {}).forEach(function (key) {
            var value = fields[key];
            if (value !== null && typeof value === "object" && !Array.isArray(value)) {
                Object.keys(value).forEach(function (inner) {
                    flat[inner] = value[inner];
                });
            } else {
                flat[key] = value;
            }
        });
        return flat;
    },

    // ---------- Country / Country Code ----------

    // Country -> Country Code map from the field dependency (loaded once, cached).
    loadCountryCodes: function (component) {
        if (component.get("v.countryCodes")) {
            this.applyCountryCode(component);
            return;
        }
        var action = component.get("c.getCountryCodes");
        action.setStorable();
        action.setCallback(this, function (response) {
            if (!component.isValid()) return;
            if (response.getState() === "SUCCESS") {
                component.set("v.countryCodes", response.getReturnValue() || {});
                this.applyCountryCode(component);
            }
        });
        $A.enqueueAction(action);
    },

    // Shows the code of the chosen Country (read-only); blank Country, blank code.
    applyCountryCode: function (component) {
        var codes = component.get("v.countryCodes") || {};
        var country = component.get("v.country");
        var code = country && codes[country] ? codes[country] : null;
        component.set("v.countryCode", code);
        component.set("v.countryCodeLabel", code ? "+" + code : "");
    },

    // India (or no code yet): the Indian mobile rule applies.
    isIndianNumber: function (component) {
        var code = component.get("v.countryCode");
        return !code || code === this.rules().indiaCode;
    },

    // Mobile numbers already typed are checked again after a Country change.
    recheckPhones: function (component) {
        var inputs = component.find("vfield") || [];
        if (!Array.isArray(inputs)) inputs = [inputs];
        var self = this;
        inputs.forEach(function (input) {
            var name = input.get("v.name");
            if ((name === "Primary_Phone_No__c" || name === "Secondary_Phone_No__c"
                    || name === "WhatsApp_Number__c") && input.get("v.value")) {
                self.checkField(component, input, false);
            }
        });
    },

    // ---------- Address ----------

    // The PIN rule (6 digits) applies to an Indian address only.
    isIndianAddress: function (component) {
        var country = (component.get("v.addressCountry") || "").trim().toLowerCase();
        return !country || country === "india" || country === "in";
    },

    addressError: function (component) {
        var pin = (component.get("v.postalCode") || "").trim();
        if (pin && this.isIndianAddress(component) && !this.rules().pinRegex.test(pin)) {
            return this.rules().messages.pin;
        }
        return null;
    },

    // Loads the projects whose Property Type matches Interested In.
    loadProjects: function (component, interestedIn) {
        component.set("v.selectedProject", null);
        component.set("v.projectOptions", []);
        if (!interestedIn) {
            component.set("v.projectPlaceholder", "Select Interested In first");
            return;
        }
        component.set("v.projectPlaceholder", "Loading projects...");
        var action = component.get("c.getProjectsForType");
        action.setParams({ interestedIn: interestedIn });
        action.setCallback(this, function (response) {
            if (!component.isValid()) return;
            var options = response.getState() === "SUCCESS" ? (response.getReturnValue() || []) : [];
            component.set("v.projectOptions", options);
            component.set("v.projectPlaceholder",
                options.length ? "Select a project" : "No projects for " + interestedIn);
        });
        $A.enqueueAction(action);
    },

    // Clears every value so the next New starts with an empty form. The record
    // form is rebuilt (its fields keep values otherwise), defaults come back.
    resetForm: function (component) {
        component.set("v.firstName", null);
        component.set("v.lastName", null);
        component.set("v.primaryPhone", null);
        component.set("v.secondaryPhone", null);
        component.set("v.whatsApp", null);
        component.set("v.sameAsPrimary", true);
        component.set("v.projectOptions", []);
        component.set("v.selectedProject", null);
        component.set("v.projectPlaceholder", "Select Interested In first");
        component.set("v.postalCode", null);
        component.set("v.street", null);
        component.set("v.city", null);
        component.set("v.state", null);
        component.set("v.addressCountry", this.rules().indiaCountry);
        component.set("v.country", this.rules().indiaCountry);
        this.applyCountryCode(component);
        component.set("v.showReferral", false);
        component.set("v.showOtherSubSource", false);
        component.set("v.leadSource", null);
        component.set("v.subSource", null);
        component.set("v.showChannelPartner", false);
        component.set("v.errorMessage", null);
        component.set("v.isSaving", false);

        component.set("v.formVisible", false);
        window.setTimeout($A.getCallback(function () {
            if (component.isValid()) {
                component.set("v.formVisible", true);
            }
        }), 0);
    },

    // Tell the user where the enquiry went and open the Lead if they can.
    showResult: function (component, result) {
        var message;
        var type = "success";

        if (result.isNewLead) {
            message = "Lead created successfully.";
        } else if (result.hasAccess) {
            message = "This customer already exists. The enquiry was added to the existing Lead ("
                + result.leadType + ").";
            type = "info";
        } else {
            message = "This customer already exists and is owned by " + result.ownerName
                + ". The enquiry was added to their Lead (" + result.leadType + ").";
            type = "warning";
        }

        var toast = $A.get("e.force:showToast");
        if (toast) {
            toast.setParams({ title: "Saved", message: message, type: type, mode: "dismissible" });
            toast.fire();
        }
        this.resetForm(component);

        if (result.isNewLead || result.hasAccess) {
            component.find("navService").navigate({
                type: "standard__recordPage",
                attributes: {
                    recordId: result.leadId,
                    objectApiName: "Lead",
                    actionName: "view"
                }
            }, true);
        } else {
            // Leads are private: the user cannot open a Lead owned by someone else.
            this.goBack(component);
        }
    },

    // Back to the page the user came from, or the Lead list.
    goBack: function (component) {
        var returnRef = component.get("v.returnPageRef") || {
            type: "standard__objectPage",
            attributes: {
                objectApiName: "Lead",
                actionName: "home"
            }
        };
        component.find("navService").navigate(returnRef, true);
    }
});