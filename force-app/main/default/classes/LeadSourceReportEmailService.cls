public class LeadSourceReportEmailService {
    public static void sendReport() {
        List<LeadSourceDailyReportController.SourceReportWrapper> reportData =
            LeadSourceDailyReportController.getReport();
        // ==========================================
        // CSV ATTACHMENT
        // ==========================================
        String csv = '';
        csv += 'Lead Source,Leads,Not Called,RNR,Poor,Not Interested,Follow-Up,SV Scheduled,SV Done\n';
        for(LeadSourceDailyReportController.SourceReportWrapper row : reportData) {
            csv += '"' + (row.leadSource != null ? row.leadSource : '') + '",';
            csv += row.leads + ',';
            csv += row.notCalled + ',';
            csv += row.rnr + ',';
            csv += row.poor + ',';
            csv += row.notInterested + ',';
            csv += row.followUp + ',';
            csv += row.siteVisitScheduled + ',';
            csv += row.siteVisitDone;
            csv += '\n';
        }
        Messaging.EmailFileAttachment csvAttachment =
            new Messaging.EmailFileAttachment();
        csvAttachment.setFileName('Lead_Source_Daily_Report.csv');
        csvAttachment.setBody(Blob.valueOf(csv));
        csvAttachment.setContentType('text/csv');
        // ==========================================
        // PDF ATTACHMENT
        // ==========================================
        Blob pdfBlob;
        if(Test.isRunningTest()) {
            pdfBlob = Blob.valueOf('PDF TEST CONTENT');
        } else {
            PageReference pdfPage =
                new PageReference('/apex/LeadSourceDailyReportPDF');
            pdfBlob = pdfPage.getContentAsPDF();
        }
        Messaging.EmailFileAttachment pdfAttachment =
            new Messaging.EmailFileAttachment();
        pdfAttachment.setFileName('Lead_Source_Daily_Report.pdf');
        pdfAttachment.setBody(pdfBlob);
        pdfAttachment.setContentType('application/pdf');
        // ==========================================
        // SEND EMAIL
        // ==========================================
        Messaging.SingleEmailMessage email =
            new Messaging.SingleEmailMessage();
        email.setToAddresses(
            Label.Daily_Report_Emails.split(',')
        );
        // ✅ ADD THIS LINE
        email.setOrgWideEmailAddressId(getOrgWideEmailId());
        email.setSubject(
            'Lead Source Daily Report - ' +
            Datetime.now().format('dd-MMM-yyyy')
        );
        email.setPlainTextBody(
            'Please find attached the Lead Source Daily Report for the 5:30 PM to 5:30 PM reporting window.\n\n' +
            'Attachments:\n' +
            '1. Lead_Source_Daily_Report.pdf\n' +
            '2. Lead_Source_Daily_Report.csv'
        );
        email.setFileAttachments(
            new Messaging.EmailFileAttachment[] {
                pdfAttachment,
                csvAttachment
            }
        );
        OrgEmailSender.apply(email);   // company sender (Org Email Setting)
        Messaging.sendEmail(
            new Messaging.SingleEmailMessage[] { email }
        );
    }

    // ✅ ADD THIS METHOD AT THE BOTTOM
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