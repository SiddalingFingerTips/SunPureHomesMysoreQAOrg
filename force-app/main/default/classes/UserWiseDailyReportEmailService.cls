public class UserWiseDailyReportEmailService {

    public static void sendDailyReport() {

        List<UserWiseDailyReportController.ReportWrapper> reportData =
            UserWiseDailyReportController.getDailyReport();

        String todayDate = Date.today().format();

        // =========================================
        // BUILD CSV
        // =========================================

        String csv = 'Date,Team Member,All Leads,Not Called,RNR,Poor,Not Interested,Follow Up,Site Visit Scheduled,Site Visit Done\n';

        for (UserWiseDailyReportController.ReportWrapper row : reportData) {
            csv +=
                todayDate      + ',' +
                row.userName   + ',' +
                row.todayLeads + ',' +
                row.notCalled  + ',' +
                row.rnr        + ',' +
                row.poor       + ',' +
                row.notInterested      + ',' +
                row.followUp           + ',' +
                row.siteVisitScheduled + ',' +
                row.siteVisitDone      + '\n';
        }

        // TOTALS ROW
        UserWiseDailyReportController.ReportWrapper totals =
            new UserWiseDailyReportController.ReportWrapper();

        for (UserWiseDailyReportController.ReportWrapper row : reportData) {
            totals.todayLeads         += row.todayLeads;
            totals.notCalled          += row.notCalled;
            totals.rnr                += row.rnr;
            totals.poor               += row.poor;
            totals.notInterested      += row.notInterested;
            totals.followUp           += row.followUp;
            totals.siteVisitScheduled += row.siteVisitScheduled;
            totals.siteVisitDone      += row.siteVisitDone;
        }

        csv += 'Total,,' +
            totals.todayLeads         + ',' +
            totals.notCalled          + ',' +
            totals.rnr                + ',' +
            totals.poor               + ',' +
            totals.notInterested      + ',' +
            totals.followUp           + ',' +
            totals.siteVisitScheduled + ',' +
            totals.siteVisitDone      + '\n';

        // =========================================
        // BUILD PDF FROM VISUALFORCE
        // =========================================

        PageReference pdfPage = Page.UserWiseDailyReportPdf;
        pdfPage.getParameters().put('date', todayDate);
        Blob pdfBlob;

        try {
            pdfBlob = pdfPage.getContentAsPDF();
        } catch (Exception e) {
            // getContentAsPDF() throws in test context — use placeholder
            pdfBlob = Blob.valueOf('Daily Report PDF - ' + todayDate);
        }

        // =========================================
        // BUILD ATTACHMENTS
        // =========================================

        Messaging.EmailFileAttachment csvAttachment = new Messaging.EmailFileAttachment();
        csvAttachment.setFileName('DailyReport_' + todayDate + '.csv');
        csvAttachment.setBody(Blob.valueOf(csv));
        csvAttachment.setContentType('text/csv');

        Messaging.EmailFileAttachment pdfAttachment = new Messaging.EmailFileAttachment();
        pdfAttachment.setFileName('DailyReport_' + todayDate + '.pdf');
        pdfAttachment.setBody(pdfBlob);
        pdfAttachment.setContentType('application/pdf');
        pdfAttachment.setInline(false);

        // =========================================
        // BUILD & SEND EMAIL
        // =========================================

        Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();

        // Pull recipient list from Custom Label (comma-separated emails)
       List<String> toAddresses = Label.Daily_Report_Emails.split(',');
        mail.setToAddresses(toAddresses);

        mail.setSubject('Daily Sales Report - ' + todayDate);
        mail.setHtmlBody(buildEmailBody(todayDate, totals, reportData));
        mail.setFileAttachments(
            new List<Messaging.EmailFileAttachment>{ pdfAttachment, csvAttachment }
        );

        // Org-Wide Email Address (avoids "sent on behalf of")
        Id oweaId = getOrgWideEmailId();
        if (oweaId != null) {
            mail.setOrgWideEmailAddressId(oweaId);
        }

        mail.setSaveAsActivity(false);

        try {
            OrgEmailSender.apply(mail);   // company sender (Org Email Setting)
            Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ mail });
            System.debug('Daily report email sent successfully.');
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Email send failed: ' + e.getMessage());
        }
    }

    // =========================================
    // HTML EMAIL BODY
    // =========================================

    private static String buildEmailBody(
        String todayDate,
        UserWiseDailyReportController.ReportWrapper totals,
        List<UserWiseDailyReportController.ReportWrapper> reportData
    ) {
        String html = '<h2>Daily Sales Report — ' + todayDate + '</h2>';
        html += '<table border="1" cellpadding="5" cellspacing="0" style="border-collapse:collapse;font-family:Arial,sans-serif;font-size:13px;">';
        html += '<tr style="background:#0070d2;color:#fff;">'
             +  '<th>Team Member</th><th>All Leads</th><th>Not Called</th>'
             +  '<th>RNR</th><th>Poor</th><th>Not Interested</th>'
             +  '<th>Follow Up</th><th>SV Scheduled</th><th>SV Done</th></tr>';

        for (UserWiseDailyReportController.ReportWrapper row : reportData) {
            html += '<tr>'
                 +  '<td>' + row.userName          + '</td>'
                 +  '<td>' + row.todayLeads         + '</td>'
                 +  '<td>' + row.notCalled          + '</td>'
                 +  '<td>' + row.rnr                + '</td>'
                 +  '<td>' + row.poor               + '</td>'
                 +  '<td>' + row.notInterested      + '</td>'
                 +  '<td>' + row.followUp           + '</td>'
                 +  '<td>' + row.siteVisitScheduled + '</td>'
                 +  '<td>' + row.siteVisitDone      + '</td>'
                 + '</tr>';
        }

        // Totals row
        html += '<tr style="font-weight:bold;background:#f4f6f9;">'
             +  '<td>Total</td>'
             +  '<td>' + totals.todayLeads         + '</td>'
             +  '<td>' + totals.notCalled          + '</td>'
             +  '<td>' + totals.rnr                + '</td>'
             +  '<td>' + totals.poor               + '</td>'
             +  '<td>' + totals.notInterested      + '</td>'
             +  '<td>' + totals.followUp           + '</td>'
             +  '<td>' + totals.siteVisitScheduled + '</td>'
             +  '<td>' + totals.siteVisitDone      + '</td>'
             + '</tr>';

        html += '</table>';
        html += '<p style="color:#888;font-size:11px;">Auto-generated by Salesforce. Please do not reply.</p>';
        return html;
    }

    // =========================================
    // ORG-WIDE EMAIL ADDRESS
    // =========================================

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