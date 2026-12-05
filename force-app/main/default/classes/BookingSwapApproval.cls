public with sharing class BookingSwapApproval {

    @AuraEnabled(cacheable=true)
    public static List<Project__c> getProjects() {
        return [SELECT Id, Name FROM Project__c ORDER BY Name];
    }

    @AuraEnabled(cacheable=true)
    public static List<Block__c> getBlocks(Id projectId) {
        return [SELECT Id, Name  FROM Block__c WHERE Project__c = :projectId ORDER BY Name];
    }

    @AuraEnabled(cacheable=true)
    public static List<Floor__c> getFloors(Id blockId) {
        return [SELECT Id, Name FROM Floor__c  WHERE Block__c = :blockId  ORDER BY Name];

    }

    @AuraEnabled(cacheable=true)
    public static List<Unit__c> getUnitsByBlock(Id blockId) {
        return [SELECT Id, Name, Booking_Status__c, Facing__c, Total_Construction_Cost__c,Site_Area__c, Unit_Type__c,
                Floor__c, Floor__r.Name, Total_Value_ex_Registration_stamp_duty__c FROM Unit__c
                WHERE Floor__r.Block__c = :blockId ORDER BY Floor__r.Name, Name]; 
    }

    @AuraEnabled(cacheable=true)
    public static Booking__c getOpportunityProject(Id opportunityId) {
        try {
            return [SELECT Id, Project__c, Project__r.Name, Name  FROM Booking__c WHERE Id = :opportunityId  LIMIT 1];
        } catch (QueryException e) {
            return null;
        }
    }

   
    @AuraEnabled
	public static void assignUnitToBooking(Id oppId, Id projectId, Id blockId, Id floorId, Id unitId,String swapReason) {
    System.debug('Booking id is**'+oppId);
    Booking__c bk=[SELECT Id, Swap_Project__c,Swap_Block__c,Swap_Floor__c,Swap_Unit__c,Quote__c,Opportunity__c
                FROM Booking__c WHERE Id = :oppId limit 1];
    
    bk.Swap_Project__c=projectId;
    bk.Swap_Block__c=blockId;
    bk.Swap_Floor__c=floorId;
    bk.Swap_Unit__c=unitId;
    bk.Swap_Initiated_By__c=UserInfo.getUserId();
    bk.Swap_Initiated_Date_Time__c=System.now();
    bk.Swap_Reason__c=swapReason;
    bk.Swap_Approval_Status__c='submitted';
    Update bk;
   
  	try{
	 Update bk;
  	}
 	catch(Exception e){
  	throw new AuraHandledException('Failed to submit for approval.'); 
 	}
   
    // Submit for Approval
    Approval.ProcessSubmitRequest req = new Approval.ProcessSubmitRequest();
    req.setObjectId(bk.Id);
    req.setComments('Submitted for Unit Swap Approval');
    req.setProcessDefinitionNameOrId('Booking_Unit_Swap_Approval_Process');

    Approval.ProcessResult result = Approval.process(req);

    if (!result.isSuccess()) {
        throw new AuraHandledException('Failed to submit for approval.');
    }
           
}
}