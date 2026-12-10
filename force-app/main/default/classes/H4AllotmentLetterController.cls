public class H4AllotmentLetterController {
    
    public Booking__c booking { get; set; }
    public String projectName { get; set; }
    public String unitNo { get; set; }
    public String superBuiltUpArea { get; set; }
    public String primaryApplicantName { get; set; }
    public String primarySalutation { get; set; }
    public String addressLine1 { get; set; }
    public String addressLine2 { get; set; }
    public String addressLine3 { get; set; }
    public String city { get; set; }
    public String pin { get; set; }
    public String todayDate { get; set; }
    public String refNumber { get; set; }
    
    public H4AllotmentLetterController(ApexPages.StandardController stdController) {
        this.booking = (Booking__c) stdController.getRecord();
        
        // Today's date formatted
        todayDate = formatDate(Date.today());
        
        String bookingId = stdController.getId();
        if (bookingId != null) {
            this.booking = [
                SELECT 
                    Id, Name,
                    Salutation_secondbookingform__c,
                    Full_Name_secondbookingform__c,
                    Address_Line_1__c,
                    Address_Line_2__c,
                    Address_Line_3__c,
                    City_Town__c,
                    PIN__c,
                    Super_Built_up_Area__c,
                    Project__c,
                    Project__r.Name,
                    Unit__c,
                    Unit__r.Name,
                    Unit_No__c,
                    Booking_Form_No__c
                FROM Booking__c
                WHERE Id = :bookingId
                LIMIT 1
            ];
            
            primarySalutation    = booking.Salutation_secondbookingform__c != null ? booking.Salutation_secondbookingform__c : '';
            primaryApplicantName = booking.Full_Name_secondbookingform__c  != null ? booking.Full_Name_secondbookingform__c  : '';
            addressLine1         = booking.Address_Line_1__c != null ? booking.Address_Line_1__c : '';
            addressLine2         = booking.Address_Line_2__c != null ? booking.Address_Line_2__c : '';
            addressLine3         = booking.Address_Line_3__c != null ? booking.Address_Line_3__c : '';
            city                 = booking.City_Town__c      != null ? booking.City_Town__c      : '';
            pin                  = booking.PIN__c            != null ? booking.PIN__c            : '';
            superBuiltUpArea     = booking.Super_Built_up_Area__c != null ? booking.Super_Built_up_Area__c : '';
            projectName          = (booking.Project__r != null && booking.Project__r.Name != null) ? booking.Project__r.Name : '';
            unitNo               = booking.Unit_No__c  != null ? booking.Unit_No__c :
                                   (booking.Unit__r   != null ? booking.Unit__r.Name : '');
            
            // REF: MKIHPL/H4/<UnitNo>/CB
            String formNo = booking.Booking_Form_No__c != null ? booking.Booking_Form_No__c : unitNo;
            refNumber = 'MKIHPL/H4/' + formNo + '/CB';
        }
    }
    
    // Format date as "07th Feb 2026"
    private String formatDate(Date d) {
        if (d == null) return '';
        Integer day = d.day();
        String suffix = 'th';
        if (day == 1 || day == 21 || day == 31) suffix = 'st';
        else if (day == 2 || day == 22)          suffix = 'nd';
        else if (day == 3 || day == 23)          suffix = 'rd';
        
        String[] monthNames = new String[]{'Jan','Feb','Mar','Apr','May','Jun',
                                           'Jul','Aug','Sep','Oct','Nov','Dec'};
        String month = monthNames[d.month() - 1];
        return (day < 10 ? '0' + day : '' + day) + suffix + ' ' + month + ' ' + d.year();
    }
}