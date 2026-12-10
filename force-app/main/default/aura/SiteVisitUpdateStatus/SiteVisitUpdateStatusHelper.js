({
    load: function (component) {
        var action = component.get("c.updateStatusForm");
        action.setParams({ visitId: component.get("v.recordId") });
        action.setCallback(this, function (response) {
            component.set("v.isLoading", false);
            if (response.getState() === "SUCCESS") {
                component.set("v.form", response.getReturnValue());
                this.loadInventory(component);   // Block and Unit Shown (2026-12-10, Basavaraju H S)
            } else {
                component.set("v.errorMessage", this.errorText(response));
            }
        });
        $A.enqueueAction(action);
    },

    save: function (component, fields) {
        var form = component.get("v.form");
        if (!form || form.mode === "CLOSED") {
            return;
        }
        component.set("v.errorMessage", null);
        var values = {};
        Object.keys(fields || {}).forEach(function (key) {
            values[key] = fields[key];
        });

        // Block and Unit Shown (2026-12-10, Basavaraju H S): sent with a completion or an outcome; Apex checks them again.
        if (this.capturesInventory(component, form)) {
            if (component.get("v.isLoadingUnits")) {
                return;
            }
            if (this.inventoryError(component)) {
                component.set("v.errorMessage", this.inventoryError(component));
                return;
            }
            values.Block__c = component.get("v.blockId") || null;
            values.Unit_Shown__c = component.get("v.unitId") || null;
        }

        // Completed Date & Time (2026-12-11, Basavaraju H S): not in the future; Apex checks it again.
        if (!this.completedDateValid(component, form, values)) {
            return;
        }

        // Next Action (2026-12-10, Basavaraju H S): the follow-up / re-visit date goes with the completion; Apex checks it again.
        if (!this.addNextActionValues(component, form, values)) {
            return;
        }

        var action;
        if (form.mode === "OUTCOME") {
            action = component.get("c.saveOutcome");
            action.setParams({ visitId: component.get("v.recordId"), values: values });
        } else {
            var status = component.get("v.selectedStatus");
            if (!status) {
                component.set("v.errorMessage", $A.get("$Label.c.SV_Update_Status_Choose"));
                return;
            }
            action = component.get("c.updateStatus");
            action.setParams({ visitId: component.get("v.recordId"), status: status, values: values });
        }

        component.set("v.isSaving", true);
        action.setCallback(this, function (response) {
            component.set("v.isSaving", false);
            if (response.getState() !== "SUCCESS") {
                component.set("v.errorMessage", this.errorText(response));
                return;
            }
            var result = response.getReturnValue() || {};
            var ok = ["SAVED", "RESCHEDULED", "OUTCOME_SAVED"].indexOf(result.stage) !== -1;
            if (!ok) {
                component.set("v.errorMessage", result.message);
                return;
            }
            this.done(component, result);
        });
        $A.enqueueAction(action);
    },

    // Success: toast, close the window, refresh the page; a reschedule opens the new visit.
    done: function (component, result) {
        var toast = $A.get("e.force:showToast");
        if (toast) {
            toast.setParams({ title: $A.get("$Label.c.SV_Update_Status_Title"), message: result.message, type: "success" });
            toast.fire();
        }
        $A.get("e.force:closeQuickAction").fire();
        if (result.stage === "RESCHEDULED" && result.recordId) {
            var nav = $A.get("e.force:navigateToSObject");
            if (nav) {
                nav.setParams({ recordId: result.recordId });
                nav.fire();
                return;
            }
        }
        $A.get("e.force:refreshView").fire();
    },

    // ------------------------------------------------------------------ Block and Unit Shown
    // 2026-12-10  Basavaraju H S
    // The dropdowns show for a completion only: the outcome after a QR scan (OUTCOME) or Completed (OPEN).

    /** Loads the Block / Unit Shown dropdowns of this visit (with the values already saved on it). */
    loadInventory: function (component) {
        var form = component.get("v.form");
        var action = component.get("c.visitInventory");
        if (!form || form.mode === "CLOSED") {
            return;
        }
        action.setParams({ visitId: component.get("v.recordId") });
        action.setCallback(this, function (response) {
            var inventory = response.getReturnValue();
            if (response.getState() === "SUCCESS") {
                component.set("v.inventory", inventory);
                component.set("v.blockId", inventory.blockId || null);
                component.set("v.unitId", inventory.unitId || null);
            } else {
                component.set("v.errorMessage", this.errorText(response));
            }
        });
        $A.enqueueAction(action);
    },

    /** Units of the chosen Block; an answer for a Block that is no longer chosen is ignored. */
    loadUnits: function (component, blockId) {
        var inventory = component.get("v.inventory");
        var action = component.get("c.visitUnits");
        if (!inventory) {
            return;
        }
        inventory.units = [];
        component.set("v.inventory", inventory);
        if (!blockId) {
            return;
        }
        component.set("v.isLoadingUnits", true);
        action.setParams({ visitId: component.get("v.recordId"), blockId: blockId });
        action.setCallback(this, function (response) {
            var current = component.get("v.inventory");
            if (component.get("v.blockId") !== blockId) {
                return;
            }
            component.set("v.isLoadingUnits", false);
            if (response.getState() === "SUCCESS") {
                current.units = response.getReturnValue() || [];
                component.set("v.inventory", current);
            } else {
                component.set("v.errorMessage", this.errorText(response));
            }
        });
        $A.enqueueAction(action);
    },

    /** True when this save completes the visit (Completed, or the outcome after a QR scan). */
    capturesInventory: function (component, form) {
        var status = component.get("v.selectedStatus");
        if (!component.get("v.inventory")) {
            return false;
        }
        if (form.mode === "OUTCOME") {
            return true;
        }
        return form.mode === "OPEN" && !!status && status === form.completedStatus;
    },

    /** Message when a mandatory Block / Unit Shown is still empty, else null. */
    inventoryError: function (component) {
        var inventory = component.get("v.inventory");
        if (!inventory || !inventory.unitRequired) {
            return null;
        }
        if ((inventory.needsBlock && !component.get("v.blockId")) || !component.get("v.unitId")) {
            return $A.get("$Label.c.SV_Inventory_Unit_Required");
        }
        return null;
    },

    // ------------------------------------------------------------------ Next Action
    // 2026-12-10  Basavaraju H S
    // As the Call / Update popup (leadCallCustomer): Follow-up Call -> Next Follow-Up Date (optional; date and
    // time together, in the future), Re-visit -> Site Visit Date & Time (required, in the future). The values go
    // to Apex as nextFollowUp / followUpSubject / siteVisitAt (ISO date-time) with a completion only.

    /** Shows the card of the chosen Next Action; a different card starts empty. */
    setNextAction: function (component, value) {
        var card = null;
        if (value && value === $A.get("$Label.c.SV_Next_Action_Follow_Up")) {
            card = "FOLLOW_UP";
        } else if (value && value === $A.get("$Label.c.SV_Next_Action_Revisit")) {
            card = "REVISIT";
        }
        if (card !== component.get("v.nextActionCard")) {
            component.set("v.fuDate", null);
            component.set("v.fuTime", null);
            component.set("v.fuSubject", null);
            component.set("v.visitDate", null);
            component.set("v.visitTime", null);
            // 2026-12-11 Basavaraju H S: the Project picker starts on the visit's project
            component.set("v.fuProject", this.visitProjectId(component));
            component.set("v.visitProject", this.visitProjectId(component));
        }
        if (card) {
            this.loadNextActionProjects(component); // 2026-12-11 Basavaraju H S
        }
        component.set("v.nextActionCard", card);
        component.set("v.minDate", new Date().toISOString().slice(0, 10));
        component.set("v.errorMessage", null);
    },

    /** Adds the follow-up / re-visit date to values; false (with the message shown) when it cannot be saved. */
    addNextActionValues: function (component, form, values) {
        var card = component.get("v.nextActionCard");
        var status = component.get("v.selectedStatus");
        var completes = form.mode === "OUTCOME" || (form.mode === "OPEN" && !!status && status === form.completedStatus);
        var date;
        var time;
        var at;
        if (!completes || !card) {
            return true;
        }
        date = component.get(card === "FOLLOW_UP" ? "v.fuDate" : "v.visitDate");
        time = component.get(card === "FOLLOW_UP" ? "v.fuTime" : "v.visitTime");
        if (card === "FOLLOW_UP" && !date && !time) {
            return true; // the follow-up is optional
        }
        at = date && time ? this.toIsoDateTime(date, time) : null;
        if (!at) {
            this.showDateError(component, $A.get(card === "FOLLOW_UP"
                ? "$Label.c.Call_Outcome_Follow_Up_Required" : "$Label.c.Call_Outcome_Site_Visit_Required"));
            return false;
        }
        if (new Date(at).getTime() < Date.now()) {
            this.showDateError(component, $A.get(card === "FOLLOW_UP"
                ? "$Label.c.Call_Outcome_Follow_Up_Past" : "$Label.c.Call_Outcome_Site_Visit_Past"));
            return false;
        }
        // 2026-12-11 Basavaraju H S: the re-visit needs a project
        if (card === "REVISIT" && !component.get("v.visitProject")) {
            this.showProjectError(component);
            return false;
        }
        if (card === "FOLLOW_UP") {
            values.nextFollowUp = at;
            values.followUpSubject = component.get("v.fuSubject") || null;
            values.followUpProject = component.get("v.fuProject") || null; // 2026-12-11 Basavaraju H S
        } else {
            values.siteVisitAt = at;
            values.visitProject = component.get("v.visitProject"); // 2026-12-11 Basavaraju H S
        }
        return true;
    },

    // ------------------------------------------------------------------ Next Action Project
    // 2026-12-11  Basavaraju H S
    // Any project the user can see (SiteVisitCheckInService.projects, the list the Scanner filter uses);
    // the picker starts on the visit's project. Sent to Apex as followUpProject / visitProject.

    /** Project Id of this visit (default of the Project picker). */
    visitProjectId: function (component) {
        var form = component.get("v.form");
        return (form && form.visit && form.visit.projectId) || null;
    },

    /**
     * Loads the project list once.
     * 2026-12-11 Basavaraju H S: an Aura List attribute starts as an empty list (not undefined), so the list
     * is loaded while it has no entries; a failed load leaves it empty and is tried again on the next card.
     */
    loadNextActionProjects: function (component) {
        var action;
        var current = component.get("v.projectOptions");
        if (current && current.length) {
            return;
        }
        action = component.get("c.projects");
        action.setStorable();
        action.setCallback(this, function (response) {
            if (response.getState() === "SUCCESS") {
                component.set("v.projectOptions", (response.getReturnValue() || []).map(function (p) {
                    return { label: p.name, value: p.id };
                }));
            } else {
                component.set("v.projectOptions", []);
                component.set("v.errorMessage", this.errorText(response));
            }
        });
        $A.enqueueAction(action);
    },

    /** The message at the top and on the Project picker of the re-visit card. */
    showProjectError: function (component) {
        var input = this.cardInput(component, "naProject");
        component.set("v.errorMessage", $A.get("$Label.c.SV_Next_Action_Project_Required"));
        if (input) {
            input.reportValidity();
        }
    },

    /** Local date + time -> ISO date-time (same as leadCallCustomer.nextFollowUp); invalid = null. */
    toIsoDateTime: function (date, time) {
        var d = new Date(date + "T" + time);
        return isNaN(d.getTime()) ? null : d.toISOString();
    },

    // ------------------------------------------------------------------ Date checks and messages
    // 2026-12-11  Basavaraju H S
    // Follow-up and re-visit dates must be in the future (shown under the Date field and at the top);
    // the Completed Date & Time must not be in the future. Every message is scrolled into view.

    /** Completed (OPEN mode): a Completed Date & Time in the future is refused. */
    completedDateValid: function (component, form, values) {
        var status = component.get("v.selectedStatus");
        var completedAt = values.Completed_Date_Time__c;
        if (form.mode !== "OPEN" || !status || status !== form.completedStatus || !completedAt) {
            return true;
        }
        if (new Date(completedAt).getTime() > Date.now()) {
            component.set("v.errorMessage", $A.get("$Label.c.SV_Completed_Date_Future"));
            return false;
        }
        return true;
    },

    /** The message at the top and under the Date field of the Next Action card. */
    showDateError: function (component, message) {
        var input = this.cardInput(component, "naDate");
        component.set("v.errorMessage", message);
        if (input) {
            input.setCustomValidity(message);
            input.reportValidity();
        }
    },

    clearDateError: function (component) {
        var input = this.cardInput(component, "naDate");
        if (input) {
            input.setCustomValidity("");
            input.reportValidity();
        }
    },

    /** The rendered card input with this aura:id (only one card is shown at a time). */
    cardInput: function (component, auraId) {
        var found = component.find(auraId);
        return $A.util.isArray(found) ? found[0] : found;
    },

    /** Scrolls the window body to the message at its top. */
    scrollToMessage: function (component) {
        var bodies = [];
        (component.getElements() || []).forEach(function (el) {
            if (el && el.querySelector && el.querySelector(".usv-body")) {
                bodies.push(el.querySelector(".usv-body"));
            }
        });
        bodies.forEach(function (body) {
            body.scrollTop = 0;
        });
    },

    errorText: function (response) {
        var errors = response.getError();
        var text = errors && errors[0] && errors[0].message ? errors[0].message : response.getState();
        return $A.get("$Label.c.SV_Scan_Error").replace("{0}", text);
    }
});