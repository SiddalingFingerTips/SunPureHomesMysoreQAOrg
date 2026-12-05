public class CreateSwapBooking {

    public class Request {
        @InvocableVariable(required=true)
        public Id opportunityId;
        @InvocableVariable(required=true)
        public Id quoteId;
    }

    public class Response {
        @InvocableVariable
        public Id bookingId;
        @InvocableVariable
        public String message;
    }

    @InvocableMethod(label='Create Swap Booking' description='Fetches the latest Booking for an Opportunity and creates a new Booking')
    public static List<Response> createBooking(List<Request> requests) {

        List<Response> responses = new List<Response>();

        if (requests == null || requests.isEmpty()) {
            return responses;
        }

        Set<Id> opportunityIds = new Set<Id>();

        for (Request req : requests) {
            if (req != null && req.opportunityId != null) {
                opportunityIds.add(req.opportunityId);
            }
        }

        if (opportunityIds.isEmpty()) {
            return responses;
        }

        // Get latest Booking for each Opportunity
        List<Booking__c> latestBookings = [
            SELECT Id,CreatedDate,
                     
            //Booking Details
            Opportunity__c,Quote__c,Swap_Project__c,Swap_Floor__c,Swap_Block__c,Swap_Unit__c,Swap_Floor__r.name,Swap_Block__r.name,
            Lead_ID__c,OwnerId,Date_of_Possession_Handover__c,Source__c,Sub_Sources__c,Booking_Form_Submitted__c,Leegality_Document_Id__c,
            eSign_Status__c,Stage__c,Date_Of_Registration__c,
            
            //BOoking Amount section
            Booking_Amount__c,Amount_Type__c,Payment_Mode__c,Bank_Name_ClubHouse__c,Branch_ClubHouse__c,DD_Cheque_Transfer_No__c, Challan_No__c,

            //Swap 
            Swap_Reason__c,Swap_Approval_Status__c,Swap_Initiated_By__c,Swap_Initiated_Date_Time__c,
            
            //SAP DETAIL
            SAP_Code__c,SAP_Customer_Number__c,SAP_Message__c,
            
            //1st Applicant
            Salutation__c,Full_Name__c,Son_Daughter_Wife_of__c,Email_ID__c,Date_of_Birth__c,Nationality__c,PAN__c,Mobile_No__c,
            Aadhaar_No__c,Alternative_No__c,
            
            //2nd Applicant
            Salutation_secondbookingform__c,Full_Name_secondbookingform__c,Son_Daughter_Wife_of_secondbookingform__c,Date_of_Birth_secondbookingform__c,
            Nationality_secondbookingform__c,PAN_secondbookingform__c,Mobile_No_secondbookingform__c,Aadhaar_No_secondbookingform__c,Alternative_No_secondbookingform__c,
            Address__c,State2__c,E_mail_ID_secondbookingform__c,
            
            //3rd Applicant
            Salutation_thirdbookingform__c,Full_Name_thirdbookingform__c,Son_Daughter_Wife_of_thirdbookingform__c,Date_of_Birth_thirdbookingform__c,
            Nationality_thirdbookingform__c,PAN_thirdbookingform__c,Mobile_No_thirdbookingform__c,Aadhaar_No_thirdbookingform__c,Alternative_No_thirdbookingform__c,
            Address_for_Correspondence__c,State3__c,E_mail_ID_thirdbookingform__c,
            
            //Address Details
            Full_Name_Correspondence__c,Address_Line_1__c,Address_Line_2__c,Address_Line_3__c,Phone_Mobile__c,City_Town__c,
            PIN__c,District__c,State__c,Country__c,
            
            //Personal Details
            Organisation_Type__c,Others_please_specify__c,Function__c,Others_function_please_specify__c,Industry__c,
            Others_industry_please_specify__c,Office_Address__c,Office_Phone_Number__c,
            
            //Source of functing
            Source_of_Funding__c,Bank__c,Bank_HFI_Name__c,Bank_Account_Number__c,List_of_Banks__c,Others_Bank__c,Bank_Control_Key__c,
            Earnest_Money_Deposited__c,Cheque_Draft_Transaction_No__c,Amount__c,Date__c,IFSC_Code__c,
            
            //Declaration
            Declaration_Confirmation__c,Address_Change_Notification_Undertaking__c,TDS_Declaration_194IA__c,NRI_PIO_OCI_Declaration__c
            
            FROM Booking__c WHERE Opportunity__c IN :opportunityIds ORDER BY CreatedDate DESC limit 1];
        
            Map<Id, Booking__c> latestBookingByOpportunity =new Map<Id, Booking__c>();
            
           for (Booking__c booking : latestBookings) {
            if (!latestBookingByOpportunity.containsKey(booking.Opportunity__c)) {
                latestBookingByOpportunity.put(booking.Opportunity__c,booking);
            }
        }

        List<Booking__c> bookingsToInsert = new List<Booking__c>();
        List<Request> validRequests = new List<Request>();

        // Create new Booking records
        for (Request req : requests) {

            if (req == null || req.opportunityId == null) {
                continue;
            }

            Booking__c latestBooking =latestBookingByOpportunity.get(req.opportunityId);
                
            if (latestBooking == null) {

                Response response = new Response();
                response.message = 'No Booking found for Opportunity: ' + req.opportunityId;
     
                responses.add(response);
                continue;
            }

            Booking__c newBooking = new Booking__c();
            
            // Booking Details
            newBooking.Opportunity__c = req.opportunityId;
            newBooking.Quote__c = req.quoteId;
            newBooking.Lead_ID__c = latestBooking.Lead_ID__c;
            newBooking.OwnerId = latestBooking.OwnerId;
            newBooking.Date_Of_Registration__c=latestBooking.Date_Of_Registration__c;
            newBooking.Date_of_Possession_Handover__c = latestBooking.Date_of_Possession_Handover__c;
            newBooking.Source__c = latestBooking.Source__c;
            newBooking.Sub_Sources__c = latestBooking.Sub_Sources__c;
            newBooking.Booking_Form_Submitted__c = latestBooking.Booking_Form_Submitted__c;
            newBooking.Leegality_Document_Id__c = latestBooking.Leegality_Document_Id__c;
            newBooking.eSign_Status__c = latestBooking.eSign_Status__c;
            //newBooking.Signed_Booking_Form_Emailed__c = latestBooking.Signed_Booking_Form_Emailed__c;
            newBooking.Stage__c = 'Pre Booking Approval';
            
            //Booking Amount Details Mapping
            newBooking.Booking_Amount__c= latestBooking.Booking_Amount__c;
            newBooking.Amount_Type__c= latestBooking.Amount_Type__c;
            newBooking.Payment_Mode__c= latestBooking.Payment_Mode__c;
            newBooking.Bank_Name_ClubHouse__c=latestBooking.Bank_Name_ClubHouse__c;
            newBooking.Branch_ClubHouse__c= latestBooking.Branch_ClubHouse__c;
            newBooking.DD_Cheque_Transfer_No__c= latestBooking.DD_Cheque_Transfer_No__c;
            newBooking.Challan_No__c=  latestBooking.Challan_No__c;
            
            //Map Project / Unit / Floor /
            newBooking.Project__c = latestBooking.Swap_Project__c;
            newBooking.Unit__c = latestBooking.Swap_Unit__c;
            newBooking.Floor__c = latestBooking.Swap_Floor__r.name;
            newBooking.Block_Wing_Tower__c = latestBooking.Swap_Block__r.name;
            
            //Map Swap Section
            newBooking.Swap_Project__c = latestBooking.Swap_Project__c;
            newBooking.Swap_Block__c = latestBooking.Swap_Block__c;
            newBooking.Swap_Floor__c = latestBooking.Swap_Floor__c;
            newBooking.Swap_Unit__c = latestBooking.Swap_Unit__c;
            newBooking.Swap_Reason__c = latestBooking.Swap_Reason__c;
            newBooking.Swap_Approval_Status__c = latestBooking.Swap_Approval_Status__c;
            newBooking.Swap_Initiated_By__c = latestBooking.Swap_Initiated_By__c;
            newBooking.Swap_Initiated_Date_Time__c = latestBooking.Swap_Initiated_Date_Time__c;
            newBooking.Swap_Booking__c=TRUE;

            // SAP Details
            newBooking.SAP_Code__c = latestBooking.SAP_Code__c;
            //newBooking.First_Applicant_Code__c = latestBooking.First_Applicant_Code__c;
           // newBooking.Second_Applicant_Code__c = latestBooking.Second_Applicant_Code__c;
           // newBooking.X3rd_Applicant_code__c = latestBooking.X3rd_Applicant_code__c;
            newBooking.SAP_Customer_Number__c = latestBooking.SAP_Customer_Number__c;
            newBooking.SAP_Message__c = latestBooking.SAP_Message__c;

            // 1st Applicant
            newBooking.Salutation__c = latestBooking.Salutation__c;
            newBooking.Full_Name__c = latestBooking.Full_Name__c;
            newBooking.Son_Daughter_Wife_of__c = latestBooking.Son_Daughter_Wife_of__c;
            newBooking.Email_ID__c = latestBooking.Email_ID__c;
            newBooking.Date_of_Birth__c = latestBooking.Date_of_Birth__c;
            newBooking.Nationality__c = latestBooking.Nationality__c;
            newBooking.PAN__c = latestBooking.PAN__c;
            newBooking.Mobile_No__c = latestBooking.Mobile_No__c;
            newBooking.Aadhaar_No__c = latestBooking.Aadhaar_No__c;
            newBooking.Alternative_No__c = latestBooking.Alternative_No__c;

            // 2nd Applicant
            newBooking.Salutation_secondbookingform__c = latestBooking.Salutation_secondbookingform__c;
            newBooking.Full_Name_secondbookingform__c = latestBooking.Full_Name_secondbookingform__c;
            newBooking.Son_Daughter_Wife_of_secondbookingform__c = latestBooking.Son_Daughter_Wife_of_secondbookingform__c;
            newBooking.Date_of_Birth_secondbookingform__c = latestBooking.Date_of_Birth_secondbookingform__c;
            newBooking.Nationality_secondbookingform__c = latestBooking.Nationality_secondbookingform__c;
            newBooking.PAN_secondbookingform__c = latestBooking.PAN_secondbookingform__c;
            newBooking.Mobile_No_secondbookingform__c = latestBooking.Mobile_No_secondbookingform__c;
            newBooking.Aadhaar_No_secondbookingform__c = latestBooking.Aadhaar_No_secondbookingform__c;
            newBooking.Alternative_No_secondbookingform__c = latestBooking.Alternative_No_secondbookingform__c;
            newBooking.Address__c = latestBooking.Address__c;
            newBooking.State2__c = latestBooking.State2__c;
            newBooking.E_mail_ID_secondbookingform__c=latestBooking.E_mail_ID_secondbookingform__c;

            // 3rd Applicant
            newBooking.Salutation_thirdbookingform__c = latestBooking.Salutation_thirdbookingform__c;
            newBooking.Full_Name_thirdbookingform__c = latestBooking.Full_Name_thirdbookingform__c;
            newBooking.Son_Daughter_Wife_of_thirdbookingform__c = latestBooking.Son_Daughter_Wife_of_thirdbookingform__c;
            newBooking.Date_of_Birth_thirdbookingform__c = latestBooking.Date_of_Birth_thirdbookingform__c;
            newBooking.Nationality_thirdbookingform__c = latestBooking.Nationality_thirdbookingform__c;
            newBooking.PAN_thirdbookingform__c = latestBooking.PAN_thirdbookingform__c;
            newBooking.Mobile_No_thirdbookingform__c = latestBooking.Mobile_No_thirdbookingform__c;
            newBooking.Aadhaar_No_thirdbookingform__c = latestBooking.Aadhaar_No_thirdbookingform__c;
            newBooking.Alternative_No_thirdbookingform__c = latestBooking.Alternative_No_thirdbookingform__c;
            newBooking.Address_for_Correspondence__c = latestBooking.Address_for_Correspondence__c;
            newBooking.State3__c = latestBooking.State3__c;
            newBooking.E_mail_ID_thirdbookingform__c = latestBooking.E_mail_ID_thirdbookingform__c;

            // Address Details 
            newBooking.Full_Name_Correspondence__c = latestBooking.Full_Name_Correspondence__c;
            newBooking.Address_Line_1__c = latestBooking.Address_Line_1__c;
            newBooking.Address_Line_2__c = latestBooking.Address_Line_2__c;
            newBooking.Address_Line_3__c = latestBooking.Address_Line_3__c;
            newBooking.Phone_Mobile__c = latestBooking.Phone_Mobile__c;
            newBooking.City_Town__c = latestBooking.City_Town__c;
            newBooking.District__c = latestBooking.District__c;
            newBooking.State__c = latestBooking.State__c;
            newBooking.Country__c = latestBooking.Country__c; 
            newBooking.PIN__c = latestBooking.PIN__c;

            // Personal Details
            newBooking.Organisation_Type__c = latestBooking.Organisation_Type__c;
            newBooking.Others_please_specify__c = latestBooking.Others_please_specify__c;
            newBooking.Function__c = latestBooking.Function__c;
            newBooking.Others_function_please_specify__c = latestBooking.Others_function_please_specify__c;
            newBooking.Industry__c = latestBooking.Industry__c;
            newBooking.Others_industry_please_specify__c = latestBooking.Others_industry_please_specify__c;
            newBooking.Office_Address__c = latestBooking.Office_Address__c;
            newBooking.Office_Phone_Number__c = latestBooking.Office_Phone_Number__c;

            // Source of Funding
            newBooking.Source_of_Funding__c = latestBooking.Source_of_Funding__c;
            newBooking.Bank__c = latestBooking.Bank__c;
            newBooking.Bank_HFI_Name__c = latestBooking.Bank_HFI_Name__c;
            newBooking.Bank_Account_Number__c = latestBooking.Bank_Account_Number__c;
            newBooking.List_of_Banks__c = latestBooking.List_of_Banks__c;
            newBooking.Others_Bank__c = latestBooking.Others_Bank__c;
            newBooking.Bank_Control_Key__c = latestBooking.Bank_Control_Key__c;
            newBooking.Earnest_Money_Deposited__c = latestBooking.Earnest_Money_Deposited__c;
            newBooking.Cheque_Draft_Transaction_No__c = latestBooking.Cheque_Draft_Transaction_No__c;
            newBooking.Date__c = latestBooking.Date__c;
            newBooking.IFSC_Code__c = latestBooking.IFSC_Code__c;

            // Declaration
            newBooking.Declaration_Confirmation__c = latestBooking.Declaration_Confirmation__c;
            newBooking.Address_Change_Notification_Undertaking__c = latestBooking.Address_Change_Notification_Undertaking__c;
            newBooking.TDS_Declaration_194IA__c = latestBooking.TDS_Declaration_194IA__c;
            newBooking.NRI_PIO_OCI_Declaration__c = latestBooking.NRI_PIO_OCI_Declaration__c;


            bookingsToInsert.add(newBooking);
            validRequests.add(req);
        }

        if (!bookingsToInsert.isEmpty()) {
            insert bookingsToInsert;
        }
        
        /*
 * ============================================================
 * CREATE RECEIPTS FOR NEW BOOKINGS
 * ============================================================
 */

Set<Id> newBookingIdsReceipt = new Set<Id>();

for (Booking__c newBooking : bookingsToInsert) {
    newBookingIdsReceipt.add(newBooking.Id);
}

// Query Booking Milestone created for New Bookings
Map<Id, Booking_Milestone__c> newBookingToMilestoneReceipt = new Map<Id, Booking_Milestone__c>();

if (!newBookingIdsReceipt.isEmpty()) {

    List<Booking_Milestone__c> bookingMilestonesReceipt = [SELECT Id, Booking__c, Name, S_No__c FROM Booking_Milestone__c WHERE Booking__c IN :newBookingIdsReceipt AND (Name = 'On Booking' OR S_No__c = 1) ORDER BY S_No__c ASC];

    for (Booking_Milestone__c bookingMilestone : bookingMilestonesReceipt) {
        if (!newBookingToMilestoneReceipt.containsKey(bookingMilestone.Booking__c)) {
            newBookingToMilestoneReceipt.put(bookingMilestone.Booking__c, bookingMilestone);
        }
    }
}

// Create New Receipts
List<Receipt__c> newReceiptsReceipt = new List<Receipt__c>();

for (Booking__c newBooking : bookingsToInsert) {

    Booking_Milestone__c bookingMilestone = newBookingToMilestoneReceipt.get(newBooking.Id);

    if (bookingMilestone == null) {
        continue;
    }

    Receipt__c newReceipt = new Receipt__c();
    newReceipt.Booking__c = newBooking.Id;
    newReceipt.Project__c = newBooking.Project__c;
    newReceipt.Opportunity__c = newBooking.Opportunity__c;
    newReceipt.Milestone__c = bookingMilestone.Id;
    newReceipt.Admin_Remarks__c='Payment Completed';
    newReceipt.Amount__c=newBooking.Booking_Amount__c;
    newReceipt.Bank_Name__c=newBooking.Bank_Name_ClubHouse__c;
    newReceipt.Branch__c=newBooking.Branch_ClubHouse__c;
    newReceipt.Challen_No__c=newBooking.Challan_No__c;
    newReceipt.DD_Cheque_Transfer_No__c=newBooking.DD_Cheque_Transfer_No__c;
    newReceipt.Deposit_Date__c=System.today();
    newReceipt.Receipt_Date__c=System.today();
    newReceipt.Mode_of_Payment__c=newBooking.Payment_Mode__c;
    newReceipt.Remarks__c='Payment Complete';
    newReceipt.Status__c='Completed';
    newReceipt.Transaction_No__c=newBooking.Cheque_Draft_Transaction_No__c;

    newReceiptsReceipt.add(newReceipt);
}

if (!newReceiptsReceipt.isEmpty()) {
    insert newReceiptsReceipt;
}
      
       
        // Mark Quote as Booking Created
          Set<Id> quoteIds = new Set<Id>();
         for (Request req : validRequests) {
            if (req.quoteId != null) {
              quoteIds.add(req.quoteId);
           }
           }

        if (!quoteIds.isEmpty()) {
       List<Quote> quotesToUpdate = [SELECT Id, Booking_Created__c FROM Quote WHERE Id IN :quoteIds];
        
       	 for (Quote quote : quotesToUpdate) {
     	   quote.Booking_Created__c = true;
    	}

   	 if (!quotesToUpdate.isEmpty()) {
     	   update quotesToUpdate;
   	 }
}
        
          /*
         * ============================================================
         * CLONE FILES FROM OLD BOOKING TO NEW BOOKING
         * ============================================================
         */

        // Map Old Booking Id -> New Booking Id
        Map<Id, Id> oldBookingToNewBooking = new Map<Id, Id>();

        for (Integer i = 0; i < bookingsToInsert.size(); i++) {

            Request req = validRequests[i];
            Booking__c oldBooking =latestBookingByOpportunity.get(req.opportunityId);
                
            if (oldBooking != null) {
                oldBookingToNewBooking.put(oldBooking.Id, bookingsToInsert[i].Id );
           }
        }

        // Get all Files attached to old Bookings
        if (!oldBookingToNewBooking.isEmpty()) {

            List<ContentDocumentLink> oldFileLinks = [SELECT ContentDocumentId,LinkedEntityId FROM ContentDocumentLink WHERE LinkedEntityId IN :oldBookingToNewBooking.keySet()];
            Set<Id> contentDocumentIds = new Set<Id>();
            for (ContentDocumentLink link : oldFileLinks) {
                contentDocumentIds.add(link.ContentDocumentId);
            }

            if (!contentDocumentIds.isEmpty()) {

                // Get latest version of each File
                List<ContentVersion> oldVersions = [SELECT Id,ContentDocumentId,Title,PathOnClient,VersionData,Description
                  FROM ContentVersion WHERE ContentDocumentId IN :contentDocumentIds AND IsLatest = true];
                    
               // Map ContentDocument Id -> New Booking Id
                Map<Id, Id> contentDocumentToNewBooking =new Map<Id, Id>();
                    
                for (ContentDocumentLink link : oldFileLinks) {

                    Id newBookingId =oldBookingToNewBooking.get(link.LinkedEntityId);
                        
                    if (newBookingId != null) {
                        contentDocumentToNewBooking.put(link.ContentDocumentId,newBookingId);
                    }
                }

                // Create cloned Files
                List<ContentVersion> newVersions = new List<ContentVersion>();
                   
                for (ContentVersion oldVersion : oldVersions) {

                    Id newBookingId =contentDocumentToNewBooking.get(oldVersion.ContentDocumentId);
                  
                    if (newBookingId == null) {
                        continue;
                    }

                    ContentVersion newVersion = new ContentVersion();
                    newVersion.Title = oldVersion.Title; 
                    newVersion.PathOnClient = oldVersion.PathOnClient;   
                    newVersion.VersionData = oldVersion.VersionData;
                    newVersion.Description = oldVersion.Description;
                        
                    /*
                     * This automatically creates the File
                     * and attaches it to the new Booking.
                     */
                    newVersion.FirstPublishLocationId =newBookingId;
                    newVersions.add(newVersion);
                }

                if (!newVersions.isEmpty()) {
                    insert newVersions;
                }
            }
        }

        

        // Return newly created Booking Ids
        for (Integer i = 0; i < bookingsToInsert.size(); i++) {
            Response response = new Response();
            response.bookingId = bookingsToInsert[i].Id;
            response.message = 'Booking created successfully';
            responses.add(response);
        }

        return responses;
    }
}