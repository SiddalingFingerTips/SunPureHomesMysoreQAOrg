public without sharing class UserLeadReportController {

    // ─── Wrapper for LWC (@AuraEnabled) ──────────────────────────────────────
    public class LeadWrapper {
        @AuraEnabled public String leadDate;
        @AuraEnabled public String leadName;
        @AuraEnabled public String projectName;
        @AuraEnabled public String city;
        @AuraEnabled public String customerResponse;
    }

    // ─── Separate wrapper for Visualforce (no @AuraEnabled needed) ───────────
    // VF resolves properties via getXxx() methods or public fields on the class.
    // Using a dedicated VF wrapper avoids annotation conflicts entirely.
    public class VfLeadRow {
        public String leadDate        { get; set; }
        public String leadName        { get; set; }
        public String projectName     { get; set; }
        public String city            { get; set; }
        public String customerResponse{ get; set; }
    }

    // ─── VF Page Property ─────────────────────────────────────────────────────
    // Named differently from the @AuraEnabled method to avoid signature clash.
    // VF page references this as {!vfLeadRows}
    public List<VfLeadRow> vfLeadRows {
        get {
            if (vfLeadRows == null) {
                Id       userId  = getPageParamId('userId');
                Datetime startDT = getPageParamDatetime('startDT');
                Datetime endDT   = getPageParamDatetime('endDT');

                vfLeadRows = toVfRows(
                    getLeadsForUser(
                        userId  != null ? userId  : UserInfo.getUserId(),
                        startDT != null ? startDT : getStartDateTime(),
                        endDT   != null ? endDT   : getStartDateTime().addDays(1)
                    )
                );
            }
            return vfLeadRows;
        }
        private set;
    }

    // ─── Convert LeadWrapper → VfLeadRow ─────────────────────────────────────
    private static List<VfLeadRow> toVfRows(List<LeadWrapper> wrappers) {
        List<VfLeadRow> rows = new List<VfLeadRow>();
        for (LeadWrapper w : wrappers) {
            VfLeadRow r        = new VfLeadRow();
            r.leadDate         = w.leadDate;
            r.leadName         = w.leadName;
            r.projectName      = w.projectName;
            r.city             = w.city;
            r.customerResponse = w.customerResponse;
            rows.add(r);
        }
        return rows;
    }

    // ─── LWC Entry Point (unchanged) ─────────────────────────────────────────
    @AuraEnabled(cacheable=true)
    public static List<LeadWrapper> getLeadReport() {
        Datetime startDT = getStartDateTime();
        return getLeadsForUser(
            UserInfo.getUserId(),
            startDT,
            startDT.addDays(1)
        );
    }

    // ─── Email Dispatch (unchanged) ──────────────────────────────────────────
    public static void sendDailyReports() {
        List<User> salesCoordinators = [
            SELECT Id, Name, Email
            FROM   User
            WHERE  Sales_Co_ordinators__c = true
            AND    IsActive = true
        ];

        if (salesCoordinators.isEmpty()) return;

        Datetime startDT  = getStartDateTime();
        Datetime endDT    = startDT.addDays(1);
        String   dateLabel = Date.today().format();

        List<Messaging.SingleEmailMessage> emails =
            new List<Messaging.SingleEmailMessage>();

        for (User sc : salesCoordinators) {
            List<LeadWrapper> reportRows =
                getLeadsForUser(sc.Id, startDT, endDT);

            if (reportRows.isEmpty()) continue;

            Blob csvBlob = buildCsvBlob(reportRows);
            Blob pdfBlob = buildPdfBlob(sc.Id, startDT, endDT);

            List<Messaging.EmailFileAttachment> attachments =
                new List<Messaging.EmailFileAttachment>();

            Messaging.EmailFileAttachment csvAtt =
                new Messaging.EmailFileAttachment();
            csvAtt.setFileName('Lead_Report_' + dateLabel + '.csv');
            csvAtt.setBody(csvBlob);
            csvAtt.setContentType('text/csv');
            attachments.add(csvAtt);

            if (pdfBlob != null) {
                Messaging.EmailFileAttachment pdfAtt =
                    new Messaging.EmailFileAttachment();
                pdfAtt.setFileName('Lead_Report_' + dateLabel + '.pdf');
                pdfAtt.setBody(pdfBlob);
                pdfAtt.setContentType('application/pdf');
                attachments.add(pdfAtt);
            }

            Messaging.SingleEmailMessage mail =
                new Messaging.SingleEmailMessage();
            mail.setToAddresses(new List<String>{ sc.Email });
          
            mail.setSubject('Daily Lead Report – ' + dateLabel);
            mail.setHtmlBody(buildEmailHtml(sc.Name, dateLabel, reportRows));
            mail.setFileAttachments(attachments);
            mail.setSaveAsActivity(false);
            emails.add(mail);
        }

        if (!emails.isEmpty()) {
            OrgEmailSender.apply(emails);   // company sender (Org Email Setting)
            Messaging.sendEmail(emails);
        }
    }

    // =========================================================================
    // Private Helpers
    // =========================================================================

    private static Datetime getStartDateTime() {
        Time     cutoff    = Time.newInstance(18, 0, 0, 0);
        Datetime today6PM  = Datetime.newInstance(Date.today(), cutoff);
        return (System.now() >= today6PM)
            ? today6PM
            : today6PM.addDays(-1);
    }

    @TestVisible
    private static List<LeadWrapper> getLeadsForUser(
        Id       userId,
        Datetime startDT,
        Datetime endDT
    ) {
        List<Lead> leads = [
            SELECT Id,
                   Name,
                   CreatedDate,
                   Project__r.Name,
                   City
            FROM   Lead
            WHERE  CreatedDate >= :startDT
            AND    CreatedDate <  :endDT
            AND    OwnerId      = :userId
            ORDER BY CreatedDate DESC
        ];

        if (leads.isEmpty()) return new List<LeadWrapper>();

        Map<Id, String> responseMap = new Map<Id, String>();
        for (Task t : [
            SELECT WhoId, Sub_Status__c
            FROM   Task
            WHERE  WhoId IN :new Map<Id, Lead>(leads).keySet()
            ORDER BY CreatedDate DESC
        ]) {
            if (!responseMap.containsKey(t.WhoId)) {
                responseMap.put(t.WhoId, t.Sub_Status__c);
            }
        }

        List<LeadWrapper> result = new List<LeadWrapper>();
        for (Lead ld : leads) {
            LeadWrapper wrap      = new LeadWrapper();
            wrap.leadDate         = String.valueOf(ld.CreatedDate.date());
            wrap.leadName         = ld.Name;
            wrap.projectName      = ld.Project__r != null ? ld.Project__r.Name : '';
            wrap.city             = ld.City != null ? ld.City : '';
            wrap.customerResponse = responseMap.containsKey(ld.Id)
                ? responseMap.get(ld.Id)
                : 'Not Called';
            result.add(wrap);
        }
        return result;
    }

    private static Blob buildCsvBlob(List<LeadWrapper> rows) {
        String csv = 'Date,Lead Name,Project,City,Customer Response\n';
        for (LeadWrapper row : rows) {
            csv += csvEscape(row.leadDate)         + ','
                +  csvEscape(row.leadName)         + ','
                +  csvEscape(row.projectName)      + ','
                +  csvEscape(row.city)             + ','
                +  csvEscape(row.customerResponse) + '\n';
        }
        return Blob.valueOf(csv);
    }

    private static String csvEscape(String val) {
        if (String.isBlank(val)) return '""';
        return '"' + val.replace('"', '""') + '"';
    }

    private static Blob buildPdfBlob(
        Id       userId,
        Datetime startDT,
        Datetime endDT
    ) {
        try {
            PageReference pdfPage = Page.LeadReportPDF;
            pdfPage.getParameters().put('userId',  userId);
            pdfPage.getParameters().put('startDT', String.valueOf(startDT));
            pdfPage.getParameters().put('endDT',   String.valueOf(endDT));
            return pdfPage.getContentAsPDF();
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR,
                'LeadReport PDF generation failed: ' + e.getMessage());
            return null;
        }
    }

    private static String buildEmailHtml(
        String            userName,
        String            dateLabel,
        List<LeadWrapper> rows
    ) {
        String rowsHtml = '';
        for (LeadWrapper row : rows) {
            rowsHtml +=
                  '<tr>'
                + td(row.leadDate)
                + td(row.leadName)
                + td(row.projectName)
                + td(row.city)
                + td(row.customerResponse)
                + '</tr>';
        }
        return '<html><body style="font-family:Arial;font-size:13px;">'
            + '<h2 style="color:#0070d2;">Daily Lead Report – ' + dateLabel + '</h2>'
            + '<p>Hi ' + String.escapeSingleQuotes(userName)
            + ', your leads report is attached as PDF and CSV.</p>'
            + '<table style="border-collapse:collapse;width:100%;">'
            + '<tr style="background:#0070d2;color:#fff;">'
            + '<th style="padding:8px;">Date</th>'
            + '<th style="padding:8px;">Lead Name</th>'
            + '<th style="padding:8px;">Project</th>'
            + '<th style="padding:8px;">City</th>'
            + '<th style="padding:8px;">Customer Response</th>'
            + '</tr>'
            + rowsHtml
            + '</table>'
            + '<p style="color:#888;font-size:11px;margin-top:16px;">'
            + 'Automated report – do not reply.</p>'
            + '</body></html>';
    }

    private static String td(String val) {
        return '<td style="padding:6px;border:1px solid #ddd;">'
            + (String.isBlank(val) ? '' : val)
            + '</td>';
    }

    // ─── Page Param Helpers ───────────────────────────────────────────────────
    private static Id getPageParamId(String paramName) {
        try {
            String val = ApexPages.currentPage().getParameters().get(paramName);
            return String.isNotBlank(val) ? (Id) val : null;
        } catch (Exception e) { return null; }
    }

    private static Datetime getPageParamDatetime(String paramName) {
        try {
            String val = ApexPages.currentPage().getParameters().get(paramName);
            return String.isNotBlank(val) ? Datetime.valueOf(val) : null;
        } catch (Exception e) { return null; }
    }
}