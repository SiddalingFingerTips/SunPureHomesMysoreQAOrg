public class UserProjectReportEmailService {
    public static void sendReport() {
        List<UserProjectReportController.ReportRow> reportData =
            UserProjectReportController.getReport();

        // ==========================================
        // COLLECT PROJECT NAMES IN ORDER
        // ==========================================
        List<String> projectNames = new List<String>();
        Set<String> projectNameSet = new Set<String>();
        for (UserProjectReportController.ReportRow row : reportData) {
            for (String proj : row.projectCounts.keySet()) {
                if (!projectNameSet.contains(proj)) {
                    projectNameSet.add(proj);
                    projectNames.add(proj);
                }
            }
        }
        projectNames.sort();

        // ==========================================
        // CSV ATTACHMENT
        // ==========================================
        String csv = 'User,Status';
        for (String proj : projectNames) {
            csv += ',"' + proj + '"';
        }
        csv += ',Total\n'; // ✅ Total column header

        String lastUserCsv = '';
        Map<String, Integer> colTotalsMap = new Map<String, Integer>();
        Integer grandTotal = 0;
        for (String proj : projectNames) {
            colTotalsMap.put(proj, 0);
        }

        for (UserProjectReportController.ReportRow row : reportData) {

            // ✅ Show name only on first row of each user group
            String displayName = (row.userName != lastUserCsv)
                ? (row.userName != null ? row.userName : '')
                : '';
            if (row.userName != lastUserCsv) {
                lastUserCsv = row.userName;
            }

            csv += '"' + displayName + '",';
            csv += '"' + (row.metricName != null ? row.metricName : '') + '"';

            Integer rowTotal = 0;
            for (String proj : projectNames) {
                Integer count = row.projectCounts.containsKey(proj)
                    ? row.projectCounts.get(proj)
                    : 0;
                csv += ',' + count;
                rowTotal += count;
                colTotalsMap.put(proj, colTotalsMap.get(proj) + count);
            }
            csv += ',' + rowTotal + '\n'; // ✅ Row total
            grandTotal += rowTotal;
        }

        // ✅ Column totals footer row
        csv += '"Total",""';
        for (String proj : projectNames) {
            csv += ',' + colTotalsMap.get(proj);
        }
        csv += ',' + grandTotal + '\n';

        Messaging.EmailFileAttachment csvAttachment = new Messaging.EmailFileAttachment();
        csvAttachment.setFileName('User_Project_Report.csv');
        csvAttachment.setBody(Blob.valueOf(csv));
        csvAttachment.setContentType('text/csv');

        // ==========================================
        // PDF ATTACHMENT
        // ==========================================
        Blob pdfBlob;
        if (Test.isRunningTest()) {
            pdfBlob = Blob.valueOf('PDF TEST CONTENT');
        } else {
            PageReference pdfPage = new PageReference('/apex/UserProjectReportPDF');
            pdfBlob = pdfPage.getContentAsPDF();
        }

        Messaging.EmailFileAttachment pdfAttachment = new Messaging.EmailFileAttachment();
        pdfAttachment.setFileName('User_Project_Report.pdf');
        pdfAttachment.setBody(pdfBlob);
        pdfAttachment.setContentType('application/pdf');

        // ==========================================
        // SEND EMAIL
        // ==========================================
        Messaging.SingleEmailMessage email = new Messaging.SingleEmailMessage();
        email.setToAddresses(Label.Daily_Report_Emails.split(','));
        email.setOrgWideEmailAddressId(getOrgWideEmailId());
        email.setSubject(
            'User Project Report - ' + Datetime.now().format('dd-MMM-yyyy')
        );
        email.setPlainTextBody(
            'Please find attached the User Project Report for the 5:30 PM to 5:30 PM reporting window.\n\n' +
            'Attachments:\n' +
            '1. User_Project_Report.pdf\n' +
            '2. User_Project_Report.csv'
        );
        email.setFileAttachments(
            new Messaging.EmailFileAttachment[]{ pdfAttachment, csvAttachment }
        );
        OrgEmailSender.apply(email);   // company sender (Org Email Setting)
        Messaging.sendEmail(new Messaging.SingleEmailMessage[]{ email });
    }

    private static Id getOrgWideEmailId() {
        List<OrgWideEmailAddress> owea = [
            SELECT Id
            FROM OrgWideEmailAddress
            WHERE Address = :Label.Daily_Report_Sender_Email
            LIMIT 1
        ];
        return owea.isEmpty() ? null : owea[0].Id;
    }
}