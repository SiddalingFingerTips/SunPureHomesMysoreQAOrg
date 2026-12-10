public class NOCFormController {

    public Booking__c booking { get; set; }
    public Receipt__c receipt { get; set; }
    public String amountInWords { get; set; }
    public String projectName { get; set; }

    public NOCFormController() {
        String receiptId = ApexPages.currentPage().getParameters().get('id');

        if (receiptId != null) {
            List<Receipt__c> receiptList = [
                SELECT Id, Amount__c, Bank_Name__c, Branch__c, Booking__c
                FROM Receipt__c
                WHERE Id = :receiptId
                LIMIT 1
            ];

            if (!receiptList.isEmpty()) {
                receipt = receiptList[0];

                if (receipt.Booking__c != null) {
                    List<Booking__c> bookingList = [
                        SELECT
                            Unit_No__c,
                            Floor__c,
                            Super_Built_up_Area__c,
                            Project__c,
                            Project__r.Name,
                            Address_Line_1__c,
                            Address_Line_2__c,
                            Address_Line_3__c,
                            City_Town__c,
                            PIN__c,
                            Full_Name_secondbookingform__c,
                            Account_No__c,
                            IFSC_Code__c
                        FROM Booking__c
                        WHERE Id = :receipt.Booking__c
                        LIMIT 1
                    ];

                    if (!bookingList.isEmpty()) {
                        booking = bookingList[0];
                        projectName = booking.Project__r.Name;
                    }
                }

                if (receipt.Amount__c != null) {
                    amountInWords = convertAmountToWords(receipt.Amount__c.longValue());
                }
            }
        }
    }

    private String convertAmountToWords(Long amount) {
        if (amount == 0) return 'Zero';
        String[] ones = new String[]{
            '', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine',
            'Ten', 'Eleven', 'Twelve', 'Thirteen', 'Fourteen', 'Fifteen', 'Sixteen',
            'Seventeen', 'Eighteen', 'Nineteen'
        };
        String[] tens = new String[]{
            '', '', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', 'Eighty', 'Ninety'
        };
        String result = '';
        if (amount >= 10000000) {
            result += convertHundreds(amount / 10000000, ones, tens) + ' Crore ';
            amount = Math.mod(amount, 10000000);
        }
        if (amount >= 100000) {
            result += convertHundreds(amount / 100000, ones, tens) + ' Lakh ';
            amount = Math.mod(amount, 100000);
        }
        if (amount >= 1000) {
            result += convertHundreds(amount / 1000, ones, tens) + ' Thousand ';
            amount = Math.mod(amount, 1000);
        }
        if (amount > 0) {
            result += convertHundreds(amount, ones, tens);
        }
        return 'Rupees ' + result.trim() + ' Only';
    }

    private String convertHundreds(Long num, String[] ones, String[] tens) {
        String result = '';
        if (num >= 100) {
            result += ones[(Integer)(num / 100)] + ' Hundred ';
            num = Math.mod(num, 100);
        }
        if (num >= 20) {
            result += tens[(Integer)(num / 10)] + ' ';
            num = Math.mod(num, 10);
        }
        if (num > 0) {
            result += ones[(Integer)num] + ' ';
        }
        return result.trim();
    }
}