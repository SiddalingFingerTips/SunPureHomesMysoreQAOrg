public without sharing class BookingTriggerHelper {
    
    public static void handleBeforeUpdate(List<Booking__c> newBookings,Map<Id, Booking__c> oldBookingsMap) {
    
    for (Booking__c booking : newBookings) {
        
        // Set cancellation date when Stage changes to Cancelled
        if (booking.Stage__c == 'Cancelled' &&  oldBookingsMap.get(booking.Id).Stage__c != 'Cancelled' ) 
        {
            booking.Cancellation_Date__c = Date.today();
        }
    }
}
    
    public static void handleAfterUpdate(List<Booking__c> newBookings, Map<Id, Booking__c> oldBookingsMap) {
  
        handleSwapApproval(newBookings, oldBookingsMap);
        handleCancelApproval(newBookings, oldBookingsMap);
}
    

    // Method to handle Swap Booking Approval
    public static void handleSwapApproval(List<Booking__c> newBookings,Map<Id, Booking__c> oldBookingsMap )
    {

        // ----------------------------------------------------------
        // Maps / Sets
        // ----------------------------------------------------------

        // Units to update
        Map<Id, Unit__c> unitsToUpdate = new Map<Id, Unit__c>();

        // Booking Id -> Quote Id
        Map<Id, Id> bookingQuoteMap = new Map<Id, Id>();

        // Quote IDs
        Set<Id> quoteIds = new Set<Id>();
        Set<Id> swapUnitIds = new Set<Id>();

        // Opportunities to update
        Map<Id, Opportunity> opportunitiesToUpdate =new Map<Id, Opportunity>();
      // ----------------------------------------------------------
        // Collect data from approved Swap Bookings
        // ----------------------------------------------------------

        for (Booking__c bk : newBookings) {
            Booking__c oldBk = oldBookingsMap.get(bk.Id);
            
            // Execute only when Swap Approval Status changes to Approved
            if (bk.Swap_Approval_Status__c == 'Approved' && oldBk.Swap_Approval_Status__c != 'Approved') {
              // --------------------------------------------------
                // 1. Mark OLD Unit as Available
                // --------------------------------------------------

                if (bk.Unit__c != null) {
                    unitsToUpdate.put(
                        bk.Unit__c,
                        new Unit__c(
                            Id = bk.Unit__c,
                            Booking_Status__c = 'Available'
                        )
                    );
                }

                // --------------------------------------------------
                // 2. Mark NEW Swap Unit as Booked
                // --------------------------------------------------

                if (bk.Swap_Unit__c != null) {
                    swapUnitIds.add(bk.Swap_Unit__c);
                    unitsToUpdate.put(
                        bk.Swap_Unit__c,
                        new Unit__c(
                            Id = bk.Swap_Unit__c,
                            Booking_Status__c = 'Booked'
                        )
                    );
                }


                // --------------------------------------------------
                // 3. Collect Original Quote
                // --------------------------------------------------

                if (bk.Quote__c != null) {
                    quoteIds.add(bk.Quote__c);
                    bookingQuoteMap.put( bk.Id,  bk.Quote__c);
               }


                // --------------------------------------------------
                // 4. Update Related Opportunity
                // --------------------------------------------------

                if (bk.Opportunity__c != null) {
                    opportunitiesToUpdate.put(
                        bk.Opportunity__c,
                        new Opportunity(
                            Id = bk.Opportunity__c,
                            Project__c = bk.Swap_Project__c,
                            Block__c = bk.Swap_Block__c,
                            Floor__c = bk.Swap_Floor__c,
                            Unit__c = bk.Swap_Unit__c
                        )
                    );
                }
            }
        }


        // ----------------------------------------------------------
        // Query Original Quotes
        // ----------------------------------------------------------

        Map<Id, Quote> oldQuoteMap = new Map<Id, Quote>();

        if (!quoteIds.isEmpty()) {
            oldQuoteMap = new Map<Id, Quote>([ SELECT Id, Name, OpportunityId, ContactId,Phone, Email, Description,ExpirationDate,
                   Discount_Amount__c, Final_Amount_after_Discount__c,  FINAL_PRICE__c, Discount_Price__c,  Base_Price_per_SFT__c
               FROM Quote  WHERE Id IN :quoteIds WITH SYSTEM_MODE]);
        }
        
        //Create Swap Unit Map
        Map<Id, Unit__c> swapUnitMap = new Map<Id, Unit__c>();
		if (!swapUnitIds.isEmpty()) {
          swapUnitMap = new Map<Id, Unit__c>([ SELECT Id, Total_Unit_Cost_plot__c  FROM Unit__c  WHERE Id IN :swapUnitIds WITH SYSTEM_MODE]);   
        }
        
        

        // ----------------------------------------------------------
        // Create New Swap Quotes
        // ----------------------------------------------------------

        List<Quote> quotesToInsert = new List<Quote>();

        for (Booking__c bk : newBookings) {

            Booking__c oldBk = oldBookingsMap.get(bk.Id);

            // Only create Quote when approval changes to Approved
            if ( bk.Swap_Approval_Status__c == 'Approved' && oldBk.Swap_Approval_Status__c != 'Approved' ) {
              if (bk.Quote__c == null) {
                    continue;
                }

                Quote oldQuote = oldQuoteMap.get(bk.Quote__c);
                if (oldQuote == null) {
                    continue;
                }


                // --------------------------------------------------
                // Create New Quote
                // --------------------------------------------------

                Quote newQuote = new Quote();
                // --------------------------------------------------
                // Copy Original Quote Values
                // --------------------------------------------------

                newQuote.OpportunityId = oldQuote.OpportunityId;
                newQuote.ContactId = oldQuote.ContactId;
                newQuote.Phone = oldQuote.Phone;
                newQuote.Email = oldQuote.Email;
                newQuote.Description = oldQuote.Description;
                newQuote.ExpirationDate = oldQuote.ExpirationDate;
                
               // newQuote.Discount_Amount__c =oldQuote.Discount_Amount__c;
               // newQuote.Final_Amount_after_Discount__c = oldQuote.Final_Amount_after_Discount__c;
              //  newQuote.FINAL_PRICE__c = oldQuote.FINAL_PRICE__c;
               // newQuote.Discount_Price__c =oldQuote.Discount_Price__c;
               Unit__c swapUnit = swapUnitMap.get(bk.Swap_Unit__c);
                if (swapUnit != null) {
                    newQuote.Base_Price_per_SFT__c = swapUnit.Total_Unit_Cost_plot__c;
              }
                   
                // --------------------------------------------------
                // Swap Quote Details
                // --------------------------------------------------

                newQuote.Name = oldQuote.Name + ' Swap Quote';
                newQuote.Swap_Quote__c = true;


                // --------------------------------------------------
                // Set Project / Block / Floor / Unit
                // DIRECTLY FROM BOOKING SWAP FIELDS
                // --------------------------------------------------

                newQuote.Project__c =bk.Swap_Project__c;
                newQuote.Block__c =bk.Swap_Block__c;
                newQuote.Floor__c = bk.Swap_Floor__c;
                newQuote.Unit__c = bk.Swap_Unit__c;
                // Add to insert list
                quotesToInsert.add(newQuote);
            }
        }


        // ----------------------------------------------------------
        // Insert Swap Quotes
        // ----------------------------------------------------------

        if (!quotesToInsert.isEmpty()) {
            try {
                insert as system quotesToInsert;
            } catch (DmlException e) {
                System.debug('Error creating Swap Quote: ' + e.getMessage());
           }
        }


        // ----------------------------------------------------------
        // Update Units
        // ----------------------------------------------------------

        if (!unitsToUpdate.isEmpty()) {
            try {
                update as system unitsToUpdate.values();
            } catch (DmlException e) {
                System.debug( 'Error updating Units on Swap Approval: ' +e.getMessage() );
            }
        }


        // ----------------------------------------------------------
        // Update Related Opportunities
        // ----------------------------------------------------------

        if (!opportunitiesToUpdate.isEmpty()) {
            try {
                update as system opportunitiesToUpdate.values();
            } catch (DmlException e) {
                System.debug( 'Error updating Opportunity on Swap Approval: ' +  e.getMessage() );
            }
        }
    }
    
    public static void handleCancelApproval(List<Booking__c> newBookings, Map<Id, Booking__c> oldBookingMap) {
    
    Set<Id> bookingIds = new Set<Id>();
    Set<Id> approvedBookingIds = new Set<Id>();
    Set<Id> refundBookingIds = new Set<Id>();
    
    for (Booking__c booking : newBookings) {
        
        Booking__c oldBooking = oldBookingMap.get(booking.Id);
        
        
        // --------------------------------------------------
        // Cancellation Approval Status Changed
        // --------------------------------------------------
        
        if (booking.Cancellation_Approval_Status__c != oldBooking.Cancellation_Approval_Status__c && (booking.Cancellation_Approval_Status__c == 'Approved' || booking.Cancellation_Approval_Status__c == 'Rejected')) {
            bookingIds.add(booking.Id);
        }
        
        
        // --------------------------------------------------
        // Cancellation Approved
        // --------------------------------------------------
        
        if (booking.Cancellation_Approval_Status__c != oldBooking.Cancellation_Approval_Status__c && booking.Cancellation_Approval_Status__c == 'Approved') {
            approvedBookingIds.add(booking.Id);
        }
        
        
        // --------------------------------------------------
        // Refund Status Changed
        // --------------------------------------------------
        
        if (booking.Refundable_Status__c != oldBooking.Refundable_Status__c && (booking.Refundable_Status__c == 'Refunded' || booking.Refundable_Status__c == 'Not Applicable')) {
            refundBookingIds.add(booking.Id);
        }
    }
    
    
    // ----------------------------------------------------------
    // Update Business Head Remarks
    // ----------------------------------------------------------
    
    if (!bookingIds.isEmpty()) {
        updateBusinessHeadRemarks(bookingIds);
    }
    
    
    // ----------------------------------------------------------
    // Send Cancellation Approval Email
    // ----------------------------------------------------------
    
    if (!approvedBookingIds.isEmpty()) {
        sendCancellationApprovalEmails(approvedBookingIds);
    }
    
    
    // ----------------------------------------------------------
    // Send Refund Completion Email
    // ----------------------------------------------------------
    
    if (!refundBookingIds.isEmpty()) {
        sendRefundCompletionEmails(refundBookingIds);
    }
}
    
    private static void updateBusinessHeadRemarks(Set<Id> bookingIds) {
    
    Map<Id, Booking__c> bookingsToUpdate = new Map<Id, Booking__c>();
    
    
    // ----------------------------------------------------------
    // Get Business Head Approval Comments
    // ----------------------------------------------------------
    
    for (ProcessInstanceStep step : [
        SELECT Id,
               Comments,
               StepStatus,
               StepNodeId,
               CreatedDate,
               ProcessInstance.TargetObjectId
        FROM ProcessInstanceStep
        WHERE ProcessInstance.TargetObjectId IN :bookingIds
        ORDER BY CreatedDate DESC
    ]) {
        
        Id bookingId = step.ProcessInstance.TargetObjectId;
        
        
        // Get latest available comment for each Booking
        if (!bookingsToUpdate.containsKey(bookingId) && step.Comments != null) {
            
            bookingsToUpdate.put(
                bookingId,
                new Booking__c(
                    Id = bookingId,
                    Cancel_Business_Head_Remarks__c = step.Comments
                )
            );
        }
    }
    
    
    // ----------------------------------------------------------
    // Update Booking Records
    // ----------------------------------------------------------
    
    if (!bookingsToUpdate.isEmpty()) {
        update bookingsToUpdate.values();
    }
}
    
    
    private static void sendCancellationApprovalEmails(Set<Id> bookingIds) {
        
        List<Esigning_User__c> esigningUsers = [
            SELECT Id, Finance_Head__c, Finance_Head__r.Email, Business_Head__c, Business_Head__r.Email
            FROM Esigning_User__c
            WHERE Name = 'Booking Form' With System_Mode
            LIMIT 1
        ];
        
        if (esigningUsers.isEmpty()) {
            return;
        }
        
        Esigning_User__c esigningUser = esigningUsers[0];
        
        List<OrgWideEmailAddress> orgWideEmails = [
            SELECT Id, Address,DisplayName
            FROM OrgWideEmailAddress
            WHERE Address = 'crm@sunpurehomes.com' With System_Mode
            LIMIT 1
        ];
        
        if (orgWideEmails.isEmpty()) {
            return;
        }
        
        OrgWideEmailAddress orgWideEmail = orgWideEmails[0];
        
         // ----------------------------------------------------------
    // Get Cancellation CC Emails From Custom Label
    // ----------------------------------------------------------
    
    List<String> cancellationLabelCcAddresses = new List<String>();
    
    if (String.isNotBlank(Label.Cancellation_Booking_CC_Email_Address)) {
        
        for (String emailAddress : Label.Cancellation_Booking_CC_Email_Address.split(',')) {
            
            if (String.isNotBlank(emailAddress)) {
                cancellationLabelCcAddresses.add(emailAddress.trim());
            }
        }
    }
        
        List<Booking__c> bookings = [
            SELECT Id, Name, Owner.Email, Project__r.Name, Unit__r.Name, Cancel_Sales_Manager_Remarks__c, Cancel_Business_Head_Remarks__c
            FROM Booking__c
            WHERE Id IN :bookingIds
            WITH SYSTEM_MODE
        ];
        
        List<Messaging.SingleEmailMessage> emails = new List<Messaging.SingleEmailMessage>();
        
        for (Booking__c booking : bookings) {
            
            List<String> toAddresses = new List<String>();
            List<String> ccAddresses = new List<String>();
            
            if (esigningUser.Finance_Head__r != null && String.isNotBlank(esigningUser.Finance_Head__r.Email)) {
                toAddresses.add(esigningUser.Finance_Head__r.Email);
            }
            
            if (esigningUser.Business_Head__r != null && String.isNotBlank(esigningUser.Business_Head__r.Email)) {
                ccAddresses.add(esigningUser.Business_Head__r.Email);
            }
            
            if (booking.Owner != null && String.isNotBlank(booking.Owner.Email)) {
                ccAddresses.add(booking.Owner.Email);
            }
            
            if (!cancellationLabelCcAddresses.isEmpty()) {
               ccAddresses.addAll(cancellationLabelCcAddresses);
            }
            
            if (toAddresses.isEmpty()) {
                continue;
            }
            
            String projectName = booking.Project__r != null ? booking.Project__r.Name : '';
            String unitName = booking.Unit__r != null ? booking.Unit__r.Name : '';
            String salesManagerRemarks = String.isNotBlank(booking.Cancel_Sales_Manager_Remarks__c) ? booking.Cancel_Sales_Manager_Remarks__c : '';
            String businessHeadRemarks = String.isNotBlank(booking.Cancel_Business_Head_Remarks__c) ? booking.Cancel_Business_Head_Remarks__c : '';
            
            Messaging.SingleEmailMessage email = new Messaging.SingleEmailMessage();
            email.setToAddresses(toAddresses);
            email.setCcAddresses(ccAddresses);
            email.setOrgWideEmailAddressId(orgWideEmail.Id);
            email.setSubject('Cancellation Approval Request - ' + projectName + ' - ' + unitName);
            email.setHtmlBody(
                '<p>Dear Finance Team,</p>' +
                '<p>This Booking came for cancellation and please find below remarks:</p>' +
                '<p><b>Sales Manager Remarks :</b> ' + salesManagerRemarks + '</p>' +
                '<p><b>Business Head Remarks :</b> ' + businessHeadRemarks + '</p>' +
                '<p>Regards,<br/>Sales Manager</p>'
            );
            email.setWhatId(booking.Id);
            email.setSaveAsActivity(true);
            
            emails.add(email);
        }
        
        if (!emails.isEmpty()) {
            OrgEmailSender.apply(emails);   // company sender (Org Email Setting)
            Messaging.sendEmail(emails);
        }
    }
       // ==========================================================
    // REFUND COMPLETION EMAIL
    // ==========================================================
    
    private static void sendRefundCompletionEmails(Set<Id> bookingIds) {
        
        // ----------------------------------------------------------
        // Get Esigning User
        // ----------------------------------------------------------
        
        List<Esigning_User__c> esigningUsers = [SELECT Id, Finance_Head__c,Finance_Head__r.Email,Business_Head__c,Business_Head__r.Email
                           FROM Esigning_User__c  WHERE Name = 'Booking Form'  With System_Mode LIMIT 1];
        
        if (esigningUsers.isEmpty()) {
            return;
        }
        
        Esigning_User__c esigningUser = esigningUsers[0];
        
        // ----------------------------------------------------------
        // Get Org Wide Email Address
        // ----------------------------------------------------------
        
        List<OrgWideEmailAddress> orgWideEmails = [SELECT Id,Address,DisplayName FROM OrgWideEmailAddress WHERE Address = 'crm@sunpurehomes.com' With System_mode LIMIT 1];
      
        if (orgWideEmails.isEmpty()) {
            return;
        }
        
        
        OrgWideEmailAddress orgWideEmail = orgWideEmails[0];
        
        // ----------------------------------------------------------
        // Get Refund CC Email Addresses From Custom Label
        // ----------------------------------------------------------
        
        List<String> refundLabelCcAddresses = new List<String>();
        
        if (String.isNotBlank(Label.CC_Email_Address_for_Refund)) {
            
            for (String emailAddress : Label.CC_Email_Address_for_Refund.split(',')) {
                
                if (String.isNotBlank(emailAddress)) {
                    refundLabelCcAddresses.add(emailAddress.trim());
                }
            }
        }
        
        
        // ----------------------------------------------------------
        // Query Bookings
        // ----------------------------------------------------------
        
        List<Booking__c> bookings = [SELECT Id, Name, Owner.Email, Project__r.Name, Unit__r.Name,Email_ID__c,
                  E_mail_ID_secondbookingform__c, E_mail_ID_thirdbookingform__c,Refundable_Status__c, Refundable_Amount__c,Cancellation_Charges__c
             FROM Booking__c  WHERE Id IN :bookingIds  WITH SYSTEM_MODE];
       
        List<Messaging.SingleEmailMessage> emails = new List<Messaging.SingleEmailMessage>();
        
        // ----------------------------------------------------------
        // Create Refund Emails
        // ----------------------------------------------------------
        
        for (Booking__c booking : bookings) {
            
            List<String> toAddresses = new List<String>();
            List<String> ccAddresses = new List<String>();
                        
            // --------------------------------------------------
            // TO - Customer Email 1
            // --------------------------------------------------
            
            if (String.isNotBlank(booking.Email_ID__c)) {
                toAddresses.add(booking.Email_ID__c.trim());
            }
            
            
            // --------------------------------------------------
            // TO - Customer Email 2
            // --------------------------------------------------
            
            if (String.isNotBlank(booking.E_mail_ID_secondbookingform__c)) {
                toAddresses.add(booking.E_mail_ID_secondbookingform__c.trim());
            }
            
            
            // --------------------------------------------------
            // TO - Customer Email 3
            // --------------------------------------------------
            
            if (String.isNotBlank(booking.E_mail_ID_thirdbookingform__c)) {
                toAddresses.add(booking.E_mail_ID_thirdbookingform__c.trim());
            }
            
            
            // --------------------------------------------------
            // CC - Booking Owner
            // --------------------------------------------------
            
            if (booking.Owner != null && String.isNotBlank(booking.Owner.Email)) {
                ccAddresses.add(booking.Owner.Email);
            }
            
            
            // --------------------------------------------------
            // CC - Finance Head
            // --------------------------------------------------
            
            if (esigningUser.Finance_Head__r != null && String.isNotBlank(esigningUser.Finance_Head__r.Email)) {
                ccAddresses.add(esigningUser.Finance_Head__r.Email);
            }
            
            
            // --------------------------------------------------
            // CC - Business Head
            // --------------------------------------------------
            
            if (esigningUser.Business_Head__r != null && String.isNotBlank(esigningUser.Business_Head__r.Email)) {
                ccAddresses.add(esigningUser.Business_Head__r.Email);
            }
            
            
            // --------------------------------------------------
            // CC - Custom Label Emails
            // --------------------------------------------------
            
            if (!refundLabelCcAddresses.isEmpty()) {
                ccAddresses.addAll(refundLabelCcAddresses);
            }
            
            
            // --------------------------------------------------
            // Skip if no Customer Email
            // --------------------------------------------------
            
            if (toAddresses.isEmpty()) {
                continue;
            }
            
            
            // --------------------------------------------------
            // Project / Unit
            // --------------------------------------------------
            
            String projectName = booking.Project__r != null ? booking.Project__r.Name : '';
            String unitName = booking.Unit__r != null ? booking.Unit__r.Name : '';
            
            // --------------------------------------------------
            // Refund Status
            // --------------------------------------------------
            
            String refundStatus = String.isNotBlank(booking.Refundable_Status__c) ? booking.Refundable_Status__c : '';
            
            // --------------------------------------------------
            // Refund Amount
            // --------------------------------------------------
            
            String refundAmount = booking.Refundable_Amount__c != null ? String.valueOf(booking.Refundable_Amount__c) : '0';
            String cancellationCharges = booking.Cancellation_Charges__c != null ? String.valueOf(booking.Cancellation_Charges__c) : '0';
            
            
            // --------------------------------------------------
            // Create Email
            // --------------------------------------------------
            
            Messaging.SingleEmailMessage email = new Messaging.SingleEmailMessage();
            
            email.setToAddresses(toAddresses);
            
            if (!ccAddresses.isEmpty()) {
                email.setCcAddresses(ccAddresses);
            }
            
            email.setOrgWideEmailAddressId(orgWideEmail.Id);
            //email.setSenderDisplayName('crm@sunpurehomes.com');
            email.setSubject( 'Refund For - ' + projectName + ' - ' + unitName );
               
            email.setHtmlBody(
                '<p>Dear Customer,</p>' +
                '<p>This is to inform you that refund for Booking - <b>' + booking.Name + '</b>, ' +
                '<b>' + projectName + ' - ' + unitName + '</b> has been completed.</p>' +
                '<p>Please find below details:</p>' +
                '<p><b>Refund Status:</b> ' + refundStatus + '<br/>' +
                '<b>Refunded Amount:</b> ' + refundAmount + '<br/>' +
                '<b>Cancellation Charges:</b> ' + cancellationCharges + '</p>' +
                '<p>Regards,<br/>Sales Manager</p>'
            );
            
            email.setWhatId(booking.Id);
            email.setSaveAsActivity(true);
            
            emails.add(email);
        }
        
        
        // ----------------------------------------------------------
        // Send Refund Emails
        // ----------------------------------------------------------
        
        if (!emails.isEmpty()) {
            OrgEmailSender.apply(emails);   // company sender (Org Email Setting)
            Messaging.sendEmail(emails);
        }
    }
    
}