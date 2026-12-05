public class DemandNoteController {

    public Booking__c booking { get; set; }
    public List<Booking_Milestone__c> milestones { get; set; }

    // Kept for backward compatibility with the old single-milestone VF page.
    public Booking_Milestone__c currentMilestone { get; set; }

    public Date demandNoteDate { get; set; }
    public Date earliestDueDate { get; set; }

    public Decimal subTotal { get; set; }
    public String subTotalInWords { get; set; }

    public DemandNoteController() {

        Map<String,String> params = ApexPages.currentPage().getParameters();

        // ---- Resolve booking + milestone ids from URL ---------------------
        // New mode (clubbed): bookingId + milestoneIds (csv)
        // Old mode (single):  id (Booking_Milestone__c Id)
        String bookingIdParam   = params.get('bookingId');
        String milestoneIdsCsv  = params.get('milestoneIds');
        String singleRecordId   = params.get('id');

        Id bookingId;
        List<Id> milestoneIds = new List<Id>();

        if (String.isNotBlank(bookingIdParam) && String.isNotBlank(milestoneIdsCsv)) {
            // New clubbed mode
            bookingId = (Id) bookingIdParam;
            for (String s : milestoneIdsCsv.split(',')) {
                if (String.isNotBlank(s)) milestoneIds.add((Id) s.trim());
            }
        } else if (String.isNotBlank(singleRecordId)) {
            // Old single-milestone mode — preserved
            Booking_Milestone__c m = [
                SELECT Booking__c
                FROM Booking_Milestone__c
                WHERE Id = :singleRecordId
                LIMIT 1
            ];
            bookingId = m.Booking__c;
            milestoneIds.add(m.Id);
        } else {
            return; // nothing to render
        }

        // ---- Booking ------------------------------------------------------
        booking = [
            SELECT
                Salutation__c, Full_Name__c,
                Address_Line_1__c, Address_Line_2__c, Address_Line_3__c,
                City_Town__c, State__c, PIN__c,
                Mobile_No_secondbookingform__c, E_mail_ID__c,
                Salutation_secondbookingform__c, Full_Name_secondbookingform__c,
                Unit__c, Unit__r.Name,
                Super_Built_up_Area__c, Project_Phase__c,
                Booking_Form_No__c, Date_of_Booking__c,
                Amount__c, Payment_Mode__c,
                Project__c, Project__r.Name, Project__r.RERA__c,
                Project__r.Name_of_the_Bank__c, Project__r.Branch_Address__c,
                Project__r.Account_Number__c,  Project__r.IFSC_Code__c,
                PAN_No__c, Bank__c, Branch__c, IFSC_Code__c,
                Address_Line_1_Permanent__c, Address_Line_2_Permanent__c, Address_Line_3_Permanent__c,
                State_Permanent__c, District_Permanent__c
            FROM Booking__c
            WHERE Id = :bookingId
            LIMIT 1
        ];

        // ---- Milestones ---------------------------------------------------
        milestones = [
            SELECT Id, Name, S_No__c,
                   Amount__c, Amount_with_Interest__c,
                   Due_Date__c, Payment_Status__c,
                   Paid_Amount__c, Pending_Amount__c,
                   Percentage__c, Payment_Date__c
            FROM Booking_Milestone__c
            WHERE Id IN :milestoneIds
        ];

        if (!milestones.isEmpty()) {
            currentMilestone = milestones[0];
        }

        // ---- Header dates -------------------------------------------------
        demandNoteDate = Date.today();
        earliestDueDate = null;
        for (Booking_Milestone__c m : milestones) {
            if (m.Due_Date__c != null &&
                (earliestDueDate == null || m.Due_Date__c < earliestDueDate)) {
                earliestDueDate = m.Due_Date__c;
            }
        }

        // ---- Sub total ----------------------------------------------------
        subTotal = 0;
        for (Booking_Milestone__c m : milestones) {
            if (m.Amount__c != null)               subTotal += m.Amount__c;
            if (m.Amount_with_Interest__c != null) subTotal += m.Amount_with_Interest__c;
        }
        subTotalInWords = convertToWords(subTotal);
    }
    
    @TestVisible
    private String convertToWords(Decimal amount) {
        if (amount == null || amount == 0) return 'ZERO ONLY';
        Long num = amount.longValue();
        String[] ones = new String[]{
            '', 'ONE', 'TWO', 'THREE', 'FOUR', 'FIVE', 'SIX', 'SEVEN', 'EIGHT', 'NINE',
            'TEN', 'ELEVEN', 'TWELVE', 'THIRTEEN', 'FOURTEEN', 'FIFTEEN', 'SIXTEEN',
            'SEVENTEEN', 'EIGHTEEN', 'NINETEEN'
        };
        String[] tens = new String[]{
            '', '', 'TWENTY', 'THIRTY', 'FORTY', 'FIFTY', 'SIXTY', 'SEVENTY', 'EIGHTY', 'NINETY'
        };
        return buildWords(num, ones, tens) + ' ONLY';
    }

    private String buildWords(Long num, String[] ones, String[] tens) {
        if (num == 0) return '';
        if (num < 20) return ones[(Integer)num];
        if (num < 100) return tens[(Integer)(num/10)] +
            (Math.mod((Integer)num, 10) > 0 ? ' ' + ones[Math.mod((Integer)num, 10)] : '');
        if (num < 1000) return ones[(Integer)(num/100)] + ' HUNDRED' +
            (Math.mod((Integer)num, 100) > 0 ? ' ' + buildWords(Math.mod((Integer)num, 100), ones, tens) : '');
        if (num < 100000) return buildWords((Integer)(num/1000), ones, tens) + ' THOUSAND' +
            (Math.mod((Integer)num, 1000) > 0 ? ' ' + buildWords(Math.mod((Integer)num, 1000), ones, tens) : '');
        if (num < 10000000) return buildWords((Integer)(num/100000), ones, tens) + ' LAKH' +
            (Math.mod((Integer)num, 100000) > 0 ? ' ' + buildWords(Math.mod((Integer)num, 100000), ones, tens) : '');
        return buildWords((Integer)(num/10000000), ones, tens) + ' CRORE' +
            (Math.mod((Integer)num, 10000000) > 0 ? ' ' + buildWords(Math.mod((Integer)num, 10000000), ones, tens) : '');
    }
}