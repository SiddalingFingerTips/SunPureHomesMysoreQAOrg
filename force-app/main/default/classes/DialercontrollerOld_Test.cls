@isTest
public class DialercontrollerOld_Test {
    @isTest
    static void testDialerController() {
        // Create Lead records
        Lead ld1 = new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            LastName = 'Test Lead 1',
            Company = 'ABC'
        );
        Lead ld2 = new Lead(Primary_Phone_No__c = TestLeadData.mobile(), 
            LastName = 'Test Lead 2',
            Company = 'XYZ'
        );
        insert new List<Lead>{ ld1, ld2 };
        
        // Query Leads
        List<Lead> leadList = [
            SELECT Id
            FROM Lead
            WHERE Id IN :new List<Id>{ ld1.Id, ld2.Id }
        ];
        
        // Standard Set Controller
        ApexPages.StandardSetController ssc =
            new ApexPages.StandardSetController(leadList);
        ssc.setSelected(leadList);
        
        // Controller instance
        DialercontrollerOld ctrl = new DialercontrollerOld(ssc);
        
        Test.startTest();
        PageReference pg = ctrl.direct();
        Test.stopTest();
        
        // Verify page reference
        System.assertNotEquals(null, pg);
        System.assert(
            pg.getUrl().contains('/lightning/n/Dialer'),
            'Page URL mismatch'
        );
        
        // Verify leadIds populated
        System.assert(
            ctrl.leadIds.contains(ld1.Id),
            'Lead Id 1 missing'
        );
        System.assert(
            ctrl.leadIds.contains(ld2.Id),
            'Lead Id 2 missing'
        );
    }
}