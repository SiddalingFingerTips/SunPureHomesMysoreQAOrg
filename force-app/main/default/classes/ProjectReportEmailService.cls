public class ProjectReportEmailService {
    public static void sendReport() {
        List<ProjectDailyReportController.ProjectReportWrapper> reportData =
            ProjectDailyReportController.getDailyReport();
        // ==========================================
        // CSV ATTACHMENT
        // ==========================================
        String csv = '';
        csv += 'Date,Project,All Leads,RNR,Poor/Junk,Follow-Up,Interested In Site Visit,Not Called,Not Interested,Interested,SV Scheduled,SV Done,Lost,Closures Today,Closures Week,Closures Month,Target Month\n';
        for(ProjectDailyReportController.ProjectReportWrapper row : reportData) {
            csv += '"' + row.reportDate + '",';
            csv += '"' + row.projectName + '",';
            csv += row.totalLeads + ',';
            csv += row.rnr + ',';
            csv += row.poor + ',';
            csv += row.followUp + ',';
            csv += row.interestedInSiteVisit + ',';
            csv += row.notCalled + ',';
            csv += row.notInterested + ',';
            csv += row.interested + ',';
            csv += row.siteVisitScheduled + ',';
            csv += row.siteVisitDone + ',';
            csv += row.lost + ',';
            csv += row.closuresToday + ',';
            csv += row.closuresWeek + ',';
            csv += row.closuresMonth + ',';
            csv += row.targetForMonth;
            csv += '\n';
        }
        Messaging.EmailFileAttachment csvAttachment =
            new Messaging.EmailFileAttachment();
        csvAttachment.setFileName('Project_Operational_Report.csv');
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
                new PageReference('/apex/ProjectDailyReportPDF');
            pdfBlob = pdfPage.getContentAsPDF();
        }
        Messaging.EmailFileAttachment pdfAttachment =
            new Messaging.EmailFileAttachment();
        pdfAttachment.setFileName('Project_Daily_Report.pdf');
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
        // ✅ ADDED
        email.setOrgWideEmailAddressId(getOrgWideEmailId());
        email.setSubject(
            'Project Wise Daily Report - ' +
            Datetime.now().format('dd-MMM-yyyy')
        );
        email.setPlainTextBody(
            'Please find attached the Project Wise Daily Report for the 5:30 PM to 5:30 PM reporting window.\n\n' +
            'Attachments:\n' +
            '1. Project_Daily_Report.pdf\n' +
            '2. Project_Operational_Report.csv'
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

    // ✅ ADDED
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