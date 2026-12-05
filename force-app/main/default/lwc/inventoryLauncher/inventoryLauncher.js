import { LightningElement, api } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';

export default class InventoryLauncher extends NavigationMixin(LightningElement) {

    @api recordId;

    navigateToInventory() {

        this[NavigationMixin.Navigate]({
            type: 'standard__navItemPage',
            attributes: {
                apiName: 'Inventory_Selection'
            },
            state: {
                c__oppId: this.recordId
            }
        });
    }
}