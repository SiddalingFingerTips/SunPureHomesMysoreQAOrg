public with sharing class RareEarthBookingFormController {

    /**
     * Load an existing Booking record so the form can pre-populate.
     * CHANGE: Added Project__r.Name, Unit__c, and Name fields so the
     *         LWC can map:
     *           projectPhase  ← Project__r.Name
     *           plotNo        ← Unit__c
     *           bookingFormNo ← Name (auto-number)
     */
    @AuraEnabled(cacheable=true)
    public static Booking__c getBookingData(String bookingId) {
        if (String.isBlank(bookingId)) return null;
        try {
            return [
                SELECT
                    Name,
                    Project__c,
                    Project__r.Name,
                    Unit__c, Unit__r.Name,
                    Project_Phase__c, Plot_No__c, Booking_Form_No__c,
                    Date_of_Booking__c, Lead_ID__c,

                    /* 1st Applicant */
                    Salutation__c, Full_Name__c, Date_of_Birth__c,
                    Son_Daughter_Wife_of__c, Nationality__c,
                    PAN__c, Aadhaar_No__c, Email_ID__c,
                    Mobile_No__c, Alternative_No__c,

                    /* 2nd Applicant */
                    Salutation_secondbookingform__c, Full_Name_secondbookingform__c,
                    Date_of_Birth_secondbookingform__c, Son_Daughter_Wife_of_secondbookingform__c,
                    Nationality_secondbookingform__c, PAN_secondbookingform__c,
                    Aadhaar_No_secondbookingform__c, E_mail_ID_secondbookingform__c,
                    Mobile_No_secondbookingform__c, Alternative_No_secondbookingform__c,

                    /* 3rd Applicant */
                    Salutation_thirdbookingform__c, Full_Name_thirdbookingform__c,
                    Date_of_Birth_thirdbookingform__c, Son_Daughter_Wife_of_thirdbookingform__c,
                    Nationality_thirdbookingform__c, PAN_thirdbookingform__c,
                    Aadhaar_No_thirdbookingform__c, E_mail_ID_thirdbookingform__c,
                    Mobile_No_thirdbookingform__c, Alternative_No_thirdbookingform__c,

                    /* Addresses */
                 //   Address_for_Correspondence__c, Permanent_Address__c,
                 /* Addresses */
Address_for_Correspondence__c,
Address_Line_1__c, Address_Line_2__c, Address_Line_3__c,
City_Town__c, PIN__c, District__c, State__c, Country__c,

                    /* Personal Details */
                    Organisation_Type__c, Others_please_specify__c,
                    Industry__c, Others_industry_please_specify__c,
                    Function__c, Others_function_please_specify__c,
                    Office_Address__c, Office_Phone_Number__c,

                    /* Source of Booking */
                    Source_of_Booking__c, Sub_Source__c,
                    Referral_Customer_Name__c, Referrer_s_Project_Name_Unit_No__c,
                    Referral_Coupon_Code__c, Employee_Name__c, Employee_ID__c,

                    /* Funding */
                    Source_of_Funding__c, List_of_Banks__c, Others_Bank__c,

                    /* Payment */
                    Earnest_Money_Deposited__c, Cheque_Draft_Transaction_No__c,
                    Amount__c, Date__c, Bank__c, Branch__c,

                    /* Declarations */
                    Declaration_Confirmation__c, TDS_Declaration_194IA__c,
                    Address_Change_Notification_Undertaking__c, NRI_PIO_OCI_Declaration__c,

                    Opportunity__c,

Opportunity__r.Lead__c,
Opportunity__r.Lead__r.LeadSource,
Opportunity__r.Lead__r.Lead_Sub_Source__c,
Source__c,Sub_Sources__c

                FROM Booking__c
                WHERE Id = :bookingId
                LIMIT 1
            ];
        } catch (Exception ex) {
            throw new AuraHandledException('Failed to load booking: ' + ex.getMessage());
        }
    }

    /**
     * CHANGE: New method — fetch Escrow Account Details from Project object.
     * Called after getBookingData returns a record with a Project__c lookup.
     */
    @AuraEnabled(cacheable=true)
    public static Project__c getProjectEscrow(String projectId) {
        if (String.isBlank(projectId)) return null;
        try {
            return [
                SELECT
                    Name_of_the_Bank__c,
                    Account_Name__c,
                    Branch_Address__c,
                    Account_Number__c,
                    IFSC_Code__c
                FROM Project__c
                WHERE Id = :projectId
                LIMIT 1
            ];
        } catch (Exception ex) {
            throw new AuraHandledException('Failed to load project escrow details: ' + ex.getMessage());
        }
    }

    /**
     * Save (INSERT or UPDATE) a Booking record.
     *
     * UPSERT LOGIC:
     *   - bookingId is NOT blank  →  set booking.Id  →  DML does an UPDATE
     *   - bookingId IS blank      →  no Id set        →  DML does an INSERT
     *
     * Returns the Booking__c record Id.
     */
    @AuraEnabled
    public static String saveBooking(String bookingId, Map<String, Object> formPayload) {
        try {
            Booking__c booking;

if (String.isNotBlank(bookingId)) {
    booking = [
        SELECT Id, Opportunity__c, Project__c
        FROM Booking__c
        WHERE Id = :bookingId
        LIMIT 1
    ];
} else {
    booking = new Booking__c();
}
            // ════════════════════════════════════
            // META
            // ════════════════════════════════════
            booking.Project_Phase__c   = strVal(formPayload, 'projectPhase');
            booking.Plot_No__c         = strVal(formPayload, 'plotNo');
            booking.Booking_Form_No__c = strVal(formPayload, 'bookingFormNo');
            booking.Date_of_Booking__c = dateVal(formPayload, 'dateOfBooking');
            booking.Lead_ID__c         = strVal(formPayload, 'leadId');

            // ════════════════════════════════════
            // 1ST APPLICANT
            // ════════════════════════════════════
            booking.Salutation__c           = strVal(formPayload, 'a1Salutation');
            booking.Full_Name__c            = strVal(formPayload, 'a1Name');
            booking.Date_of_Birth__c        = dateVal(formPayload, 'a1Dob');
            booking.Son_Daughter_Wife_of__c = strVal(formPayload, 'a1RelativeName');
            booking.Nationality__c          = strVal(formPayload, 'a1Nationality');
            booking.PAN__c                  = strVal(formPayload, 'a1Pan');
            booking.Aadhaar_No__c           = strVal(formPayload, 'a1Aadhaar');
            booking.Email_ID__c             = strVal(formPayload, 'a1Email');
            booking.Mobile_No__c            = strVal(formPayload, 'a1Mobile');
            booking.Alternative_No__c       = strVal(formPayload, 'a1AltMobile');

            // ════════════════════════════════════
            // 2ND APPLICANT
            // ════════════════════════════════════
            booking.Salutation_secondbookingform__c           = strVal(formPayload, 'a2Salutation');
            booking.Full_Name_secondbookingform__c            = strVal(formPayload, 'a2Name');
            booking.Date_of_Birth_secondbookingform__c        = dateVal(formPayload, 'a2Dob');
            booking.Son_Daughter_Wife_of_secondbookingform__c = strVal(formPayload, 'a2RelativeName');
            booking.Nationality_secondbookingform__c          = strVal(formPayload, 'a2Nationality');
            booking.PAN_secondbookingform__c                  = strVal(formPayload, 'a2Pan');
            booking.Aadhaar_No_secondbookingform__c           = strVal(formPayload, 'a2Aadhaar');
            booking.E_mail_ID_secondbookingform__c            = strVal(formPayload, 'a2Email');
            booking.Mobile_No_secondbookingform__c            = strVal(formPayload, 'a2Mobile');
            booking.Alternative_No_secondbookingform__c       = strVal(formPayload, 'a2AltMobile');

            // ════════════════════════════════════
            // 3RD APPLICANT
            // ════════════════════════════════════
            booking.Salutation_thirdbookingform__c            = strVal(formPayload, 'a3Salutation');
            booking.Full_Name_thirdbookingform__c             = strVal(formPayload, 'a3Name');
            booking.Date_of_Birth_thirdbookingform__c         = dateVal(formPayload, 'a3Dob');
            booking.Son_Daughter_Wife_of_thirdbookingform__c  = strVal(formPayload, 'a3RelativeName');
            booking.Nationality_thirdbookingform__c           = strVal(formPayload, 'a3Nationality');
            booking.PAN_thirdbookingform__c                   = strVal(formPayload, 'a3Pan');
            booking.Aadhaar_No_thirdbookingform__c            = strVal(formPayload, 'a3Aadhaar');
            booking.E_mail_ID_thirdbookingform__c             = strVal(formPayload, 'a3Email');
            booking.Mobile_No_thirdbookingform__c             = strVal(formPayload, 'a3Mobile');
            booking.Alternative_No_thirdbookingform__c        = strVal(formPayload, 'a3AltMobile');

            // ════════════════════════════════════
            // ADDRESSES
            // ════════════════════════════════════
         //   booking.Address_for_Correspondence__c = strVal(formPayload, 'corrAddress');
          //  booking.Permanent_Address__c          = strVal(formPayload, 'permAddress');
          // ════════════════════════════════════
// ADDRESSES
// ════════════════════════════════════
booking.Address_for_Correspondence__c = strVal(formPayload, 'corrAddress');
booking.Address_Line_1__c             = strVal(formPayload, 'permLine1');
booking.Address_Line_2__c             = strVal(formPayload, 'permLine2');
booking.Address_Line_3__c             = strVal(formPayload, 'permLine3');
booking.City_Town__c                  = strVal(formPayload, 'permCity');
booking.PIN__c                        = strVal(formPayload, 'permPin');
booking.District__c                   = strVal(formPayload, 'permDistrict');
booking.State__c                      = strVal(formPayload, 'permState');
booking.Country__c                    = strVal(formPayload, 'permCountry');

            // ════════════════════════════════════
            // PERSONAL DETAILS
            // ════════════════════════════════════
            booking.Organisation_Type__c              = strVal(formPayload, 'orgType');
            booking.Others_please_specify__c          = strVal(formPayload, 'orgTypeOther');
            booking.Industry__c                       = strVal(formPayload, 'industry');
            booking.Others_industry_please_specify__c = strVal(formPayload, 'industryOther');
            booking.Function__c                       = strVal(formPayload, 'functionVal');
            booking.Others_function_please_specify__c = strVal(formPayload, 'functionOther');
            booking.Office_Address__c                 = strVal(formPayload, 'officeAddress');
            booking.Office_Phone_Number__c            = strVal(formPayload, 'officePhone');

            // ════════════════════════════════════
            // SOURCE OF BOOKING
            // ════════════════════════════════════
            booking.Source_of_Booking__c               = strVal(formPayload, 'generalSource');
            booking.Sub_Source__c                      = strVal(formPayload, 'portalSource');
            booking.Referral_Customer_Name__c          = strVal(formPayload, 'referralName');
            booking.Referrer_s_Project_Name_Unit_No__c = strVal(formPayload, 'referralProject');
            booking.Referral_Coupon_Code__c            = strVal(formPayload, 'referralCoupon');
            booking.Employee_Name__c                   = strVal(formPayload, 'empName');
            booking.Employee_ID__c                     = strVal(formPayload, 'empId');

            // ════════════════════════════════════
            // FUNDING & PAYMENT
            // CHANGE: fundingSource is now a direct string (radio selection)
            //         paymentMethod is now a direct string (radio selection)
            //         selectedBanks stores the single selected bank
            // ════════════════════════════════════
            booking.Source_of_Funding__c           = strVal(formPayload, 'fundingSource');
            booking.List_of_Banks__c               = strVal(formPayload, 'selectedBanks');
            booking.Others_Bank__c                 = strVal(formPayload, 'bankOther');
            booking.Earnest_Money_Deposited__c     = strVal(formPayload, 'paymentMethod');
            booking.Cheque_Draft_Transaction_No__c = strVal(formPayload, 'transactionNo');
            booking.Amount__c                      = decimalVal(formPayload, 'payAmount');
            booking.Date__c                        = dateVal(formPayload, 'payDate');
            booking.Bank__c                        = strVal(formPayload, 'payBank');
            booking.Branch__c                      = strVal(formPayload, 'payBranch');

            // ════════════════════════════════════
            // DECLARATIONS
            // ════════════════════════════════════
            booking.Declaration_Confirmation__c                = boolVal(formPayload, 'decl1');
            booking.TDS_Declaration_194IA__c                   = boolVal(formPayload, 'decl2');
            booking.Address_Change_Notification_Undertaking__c = boolVal(formPayload, 'decl3');
            booking.NRI_PIO_OCI_Declaration__c                 = boolVal(formPayload, 'declNri');
            booking.Booking_Form_Submitted__c                  = true;

            // ════════════════════════════════════
            // DML — upsert respects the Id field:
            //   Id present  → UPDATE existing record
            //   Id absent   → INSERT new record
            // ════════════════════════════════════
            upsert booking;

            return booking.Id;

        } catch (Exception ex) {
            throw new AuraHandledException('Booking save failed: ' + ex.getMessage());
        }
    }

    /**
     * Upload a document file as ContentVersion + ContentDocumentLink.
     */
    @AuraEnabled
    public static String uploadAttachment(
        String parentId,
        String fileName,
        String base64Data,
        String contentType,
        String description
    ) {
        try {
            ContentVersion cv = new ContentVersion();
            cv.Title          = fileName;
            cv.PathOnClient   = fileName;
            cv.VersionData    = EncodingUtil.base64Decode(base64Data);
            cv.Description    = description;
            cv.IsMajorVersion = true;
            insert cv;

            ContentVersion inserted = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id LIMIT 1];

            ContentDocumentLink cdl = new ContentDocumentLink();
            cdl.ContentDocumentId = inserted.ContentDocumentId;
            cdl.LinkedEntityId    = parentId;
            cdl.ShareType         = 'V';
            cdl.Visibility        = 'AllUsers';
            insert cdl;

            return cv.Id;
        } catch (Exception ex) {
            throw new AuraHandledException('File upload failed: ' + ex.getMessage());
        }
    }
    @AuraEnabled
public static void createApplicantContacts(String bookingId, Map<String, Object> formPayload) {
    if (String.isBlank(bookingId)) return;

    try {
        // Booking → Opportunity → Account fetch 
        Booking__c booking = [
            SELECT Opportunity__c, Opportunity__r.AccountId
            FROM Booking__c
            WHERE Id = :bookingId
            LIMIT 1
        ];

        Id accountId = booking.Opportunity__r?.AccountId;
        if (accountId == null) return; 

        List<Contact> contactsToInsert = new List<Contact>();

        // ── 2nd Applicant ─────────────────────────
        String a2Name = strVal(formPayload, 'a2Name');
        if (String.isNotBlank(a2Name)) {
            Contact c2 = new Contact();
            c2.AccountId  = accountId;
            c2.LastName   = a2Name;
            c2.Salutation = strVal(formPayload, 'a2Salutation');
            c2.Birthdate  = dateVal(formPayload, 'a2Dob');
            c2.Email      = strVal(formPayload, 'a2Email');
            c2.MobilePhone = strVal(formPayload, 'a2Mobile');
            c2.Phone      = strVal(formPayload, 'a2AltMobile');
            c2.MailingStreet = strVal(formPayload, 'corrAddress');
            // c2.PAN__c          = strVal(formPayload, 'a2Pan');
            // c2.Aadhaar_No__c   = strVal(formPayload, 'a2Aadhaar');
            // c2.Nationality__c  = strVal(formPayload, 'a2Nationality');
            contactsToInsert.add(c2);
        }

        // ── 3rd Applicant ─────────────────────────
        String a3Name = strVal(formPayload, 'a3Name');
        if (String.isNotBlank(a3Name)) {
            Contact c3 = new Contact();
            c3.AccountId  = accountId;
            c3.LastName   = a3Name;
            c3.Salutation = strVal(formPayload, 'a3Salutation');
            c3.Birthdate  = dateVal(formPayload, 'a3Dob');
            c3.Email      = strVal(formPayload, 'a3Email');
            c3.MobilePhone = strVal(formPayload, 'a3Mobile');
            c3.Phone      = strVal(formPayload, 'a3AltMobile');
            c3.MailingStreet = strVal(formPayload, 'corrAddress');
            // c3.PAN__c          = strVal(formPayload, 'a3Pan');
            // c3.Aadhaar_No__c   = strVal(formPayload, 'a3Aadhaar');
            // c3.Nationality__c  = strVal(formPayload, 'a3Nationality');
            contactsToInsert.add(c3);
        }

        if (!contactsToInsert.isEmpty()) {
            insert contactsToInsert;
        }

    } catch (Exception ex) {
        throw new AuraHandledException('Contact creation failed: ' + ex.getMessage());
    }
}

    // ── Helpers ────────────────────────────────────────────────────────────

    private static String strVal(Map<String, Object> m, String key) {
        Object val = m.get(key);
        return (val != null && String.valueOf(val).trim() != '') ? String.valueOf(val).trim() : null;
    }

    private static Date dateVal(Map<String, Object> m, String key) {
        String s = strVal(m, key);
        if (s == null) return null;
        try { return Date.valueOf(s); } catch (Exception e) { return null; }
    }

    private static Decimal decimalVal(Map<String, Object> m, String key) {
        Object val = m.get(key);
        if (val == null) return null;
        try { return Decimal.valueOf(String.valueOf(val)); } catch (Exception e) { return null; }
    }

    private static Boolean boolVal(Map<String, Object> m, String key) {
        Object val = m.get(key);
        if (val == null) return false;
        return Boolean.valueOf(val);
    }

    @AuraEnabled
public static void saveBookingFormPdf(Id bookingId, String base64Data, String fileName) {
    ContentVersion cv = new ContentVersion();
    cv.Title = fileName;
    cv.PathOnClient = fileName;
    cv.VersionData = EncodingUtil.base64Decode(base64Data);
    cv.FirstPublishLocationId = bookingId;
    insert cv;
}
}