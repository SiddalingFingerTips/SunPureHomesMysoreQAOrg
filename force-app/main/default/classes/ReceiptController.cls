public class ReceiptController {

    public Receipt__c receipt { get; set; }
    public Booking__c booking { get; set; }
    public String firstApplicantName { get; set; }
    public String firstApplicantAadhaar { get; set; }
    public String secondApplicantName { get; set; }
    public String secondApplicantAadhaar { get; set; }
    public String projectName { get; set; }
    public String plotFloor { get; set; }
    public String formattedAmount { get; set; }
    public String amountInWords { get; set; }
    public Date todayDate { get; set; }
    public Boolean hasReceipt { get; set; }
    public String debugInfo { get; set; }

    public ReceiptController() {
        todayDate  = Date.today();
        hasReceipt = false;

        String rawId        = ApexPages.currentPage().getParameters().get('id');
        String rawBookingId = ApexPages.currentPage().getParameters().get('bookingId');

        debugInfo = 'rawId=' + rawId + ' | rawBookingId=' + rawBookingId;

        Id receiptId = null;
        Id bookingId = null;

        // Parse bookingId param
        if (String.isNotBlank(rawBookingId)) {
            try { bookingId = (Id) rawBookingId; } catch (Exception e) { bookingId = null; }
        }

        // Parse id param — only use if it is actually a Receipt__c Id
        if (String.isNotBlank(rawId)) {
            try {
                Id parsedId = (Id) rawId;
                if (parsedId.getSObjectType() == Receipt__c.sObjectType) {
                    receiptId = parsedId;
                } else {
                    if (parsedId.getSObjectType() == Booking__c.sObjectType) {
                        bookingId = parsedId;
                    }
                }
            } catch (Exception e) {}
        }

        debugInfo += ' | resolvedBookingId=' + bookingId + ' | resolvedReceiptId=' + receiptId;

        // --- Resolve Receipt from Booking ---
        if (receiptId == null && bookingId != null) {
            List<Receipt__c> rList = [
                SELECT Id FROM Receipt__c
                WHERE Booking__c = :bookingId
                ORDER BY CreatedDate DESC
                LIMIT 1
            ];
            debugInfo += ' | receiptsFound=' + rList.size();
            if (!rList.isEmpty()) {
                receiptId = rList[0].Id;
            }
        }

        if (receiptId == null) {
            ApexPages.addMessage(new ApexPages.Message(ApexPages.Severity.WARNING,
                'No Receipt found. Debug: ' + debugInfo));
            return;
        }

        // --- Single query: Receipt + Project name via relationship ---
        List<Receipt__c> receiptList = [
            SELECT
                Id, Name,
                DD_Cheque_Transfer_No__c,
                Amount__c,
                Mode_of_Payment__c,
                Transaction_No__c,
                Deposit_Date__c,
                Booking__c,
                Project__c,
                Project__r.Name
            FROM Receipt__c
            WHERE Id = :receiptId
            LIMIT 1
        ];

        if (receiptList.isEmpty()) {
            ApexPages.addMessage(new ApexPages.Message(ApexPages.Severity.WARNING,
                'Receipt record not found. Id: ' + receiptId));
            return;
        }

        receipt     = receiptList[0];
        hasReceipt  = true;
        projectName = receipt.Project__r != null ? receipt.Project__r.Name : '';

        debugInfo += ' | receiptId=' + receipt.Id
                   + ' | amount=' + receipt.Amount__c
                   + ' | mode=' + receipt.Mode_of_Payment__c
                   + ' | txn=' + receipt.Transaction_No__c
                   + ' | dd=' + receipt.DD_Cheque_Transfer_No__c
                   + ' | project=' + projectName;

        // --- Booking query ---
        Id bkId = receipt.Booking__c != null ? receipt.Booking__c : bookingId;

        if (bkId != null) {
            List<Booking__c> bkList = [
                SELECT
                    Id,
                    Floor__c,
                    // 1st Applicant - main booking fields
                    Salutation__c,
                    Full_Name__c,
                    Aadhaar_No__c,
                    // 2nd Applicant - secondbookingform fields
                    Salutation_secondbookingform__c,
                    Full_Name_secondbookingform__c,
                    Aadhaar_No_secondbookingform__c,
                    // 3rd Applicant - thirdbookingform fields
                    Salutation_thirdbookingform__c,
                    Full_Name_thirdbookingform__c,
                    Aadhaar_No_thirdbookingform__c
                FROM Booking__c
                WHERE Id = :bkId
                LIMIT 1
            ];

            if (!bkList.isEmpty()) {
                booking = bkList[0];

                // FIRST APPLICANT - main booking fields
                String sal1  = booking.Salutation__c != null ? booking.Salutation__c + ' ' : '';
                String name1 = booking.Full_Name__c  != null ? booking.Full_Name__c  : '';
                firstApplicantName    = (sal1 + name1).trim();
                firstApplicantAadhaar = booking.Aadhaar_No__c != null ? booking.Aadhaar_No__c : '';

                // SECOND APPLICANT - secondbookingform fields
                String sal2  = booking.Salutation_secondbookingform__c != null ? booking.Salutation_secondbookingform__c + ' ' : '';
                String name2 = booking.Full_Name_secondbookingform__c  != null ? booking.Full_Name_secondbookingform__c  : '';
                secondApplicantName    = (sal2 + name2).trim();
                secondApplicantAadhaar = booking.Aadhaar_No_secondbookingform__c != null ? booking.Aadhaar_No_secondbookingform__c : '';

                plotFloor = booking.Floor__c != null ? booking.Floor__c : '';

                debugInfo += ' | floor=' + plotFloor
                           + ' | app1=' + firstApplicantName
                           + ' | app2=' + secondApplicantName;
            }
        }

        // --- Format Amount ---
        if (receipt.Amount__c != null) {
            Decimal amt = receipt.Amount__c;
            formattedAmount = 'Rs. ' + formatCurrency(amt) + '/-';
            amountInWords   = '(' + convertToWords(amt.longValue()) + ' Only)';
        }
    }

    private String formatCurrency(Decimal amount) {
        Long intPart  = amount.longValue();
        String s      = String.valueOf(intPart);
        if (s.length() <= 3) return s;
        String last3  = s.substring(s.length() - 3);
        String rest   = s.substring(0, s.length() - 3);
        String result = '';
        while (rest.length() > 2) {
            result = ',' + rest.substring(rest.length() - 2) + result;
            rest   = rest.substring(0, rest.length() - 2);
        }
        return rest + result + ',' + last3;
    }

    private static final List<String> onesWords = new List<String>{
        '', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine',
        'Ten', 'Eleven', 'Twelve', 'Thirteen', 'Fourteen', 'Fifteen',
        'Sixteen', 'Seventeen', 'Eighteen', 'Nineteen'
    };
    private static final List<String> tensWords = new List<String>{
        '', '', 'Twenty', 'Thirty', 'Forty', 'Fifty',
        'Sixty', 'Seventy', 'Eighty', 'Ninety'
    };

    private String convertToWords(Long num) {
        if (num == 0) return 'Zero';
        return convertHelper(num).trim();
    }

    private String convertHelper(Long num) {
        if (num == 0)       return '';
        if (num < 20)       return onesWords[(Integer) num] + ' ';
        if (num < 100)      return tensWords[(Integer)(num / 10)] + ' ' + convertHelper(Math.mod(num, 10));
        if (num < 1000)     return onesWords[(Integer)(num / 100)] + ' Hundred ' + convertHelper(Math.mod(num, 100));
        if (num < 100000)   return convertHelper(num / 1000)     + 'Thousand ' + convertHelper(Math.mod(num, 1000));
        if (num < 10000000) return convertHelper(num / 100000)   + 'Lakh '     + convertHelper(Math.mod(num, 100000));
        return                     convertHelper(num / 10000000) + 'Crore '    + convertHelper(Math.mod(num, 10000000));
    }
}