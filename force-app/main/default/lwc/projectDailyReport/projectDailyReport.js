import { LightningElement, track } from 'lwc';
import getDailyReport from '@salesforce/apex/ProjectDailyReportController.getDailyReport';

export default class ProjectDailyReport extends LightningElement {
    @track reportData = [];

    connectedCallback() {
        this.loadReport();
    }

    loadReport() {
        getDailyReport()
            .then(result => {
                console.log('REPORT DATA => ', JSON.stringify(result));
                this.reportData = result;
            })
            .catch(error => {
                console.error('ERROR => ', error);
            });
    }

    buildTableHtml() {
        let rows = '';
        this.reportData.forEach(row => {
            rows += '<tr>';
            rows += '<td>' + (row.isTotal ? '-' : (row.reportDate || '')) + '</td>';
            rows += '<td>' + (row.isTotal ? '<b>' + row.projectName + '</b>' : (row.projectName || '')) + '</td>';
            rows += '<td>' + (row.totalLeads || '') + '</td>';
            rows += '<td>' + (row.rnr || '') + '</td>';
            rows += '<td>' + (row.poor || '') + '</td>';
            rows += '<td>' + (row.followUp || '') + '</td>';
            rows += '<td>' + (row.interestedInSiteVisit || '') + '</td>';
            rows += '<td>' + (row.notInterested || '') + '</td>';
            rows += '<td>' + (row.notCalled || '') + '</td>';
            rows += '<td>' + (row.interested || '') + '</td>';
            rows += '<td>' + (row.siteVisitScheduled || '') + '</td>';
            rows += '<td>' + (row.siteVisitDone || '') + '</td>';
            rows += '<td>' + (row.lost || '') + '</td>';
            rows += '<td>' + (row.closuresToday || '') + '</td>';
            rows += '<td>' + (row.closuresWeek || '') + '</td>';
            rows += '<td>' + (row.closuresMonth || '') + '</td>';
            rows += '<td>' + (row.targetForMonth || '') + '</td>';
            rows += '</tr>';
        });

        return '<table border="1" cellpadding="6" cellspacing="0">' +
            '<thead><tr>' +
            '<th>Month / Date</th>' +
            '<th>Project</th>' +
            '<th>All Leads</th>' +
            '<th>RNR</th>' +
            '<th>Poor / Junk</th>' +
            '<th>Follow-Up</th>' +
            '<th>Interested In Site Visit</th>' +
            '<th>Not Interested</th>' +
            '<th>Not Called</th>' +
            '<th>Interested</th>' +
            '<th>SV Scheduled (New Leads)</th>' +
            '<th>SV Done Today</th>' +
            '<th>Lost</th>' +
            '<th>Closures Today</th>' +
            '<th>Closures Week</th>' +
            '<th>Closures Month</th>' +
            '<th>Target For Month</th>' +
            '</tr></thead>' +
            '<tbody>' + rows + '</tbody>' +
            '</table>';
    }

    downloadExcel() {
        const html = '<html><body>' + this.buildTableHtml() + '</body></html>';
        const element = document.createElement('a');
        element.href = 'data:application/vnd.ms-excel,' + encodeURIComponent(html);
        element.download = 'Project_Daily_Report.xls';
        document.body.appendChild(element);
        element.click();
        document.body.removeChild(element);
    }

    downloadPdf() {
        const styles = [
            '<style>',
            'body { font-family: Arial, sans-serif; padding: 20px; font-size: 11px; }',
            'h2 { margin-bottom: 10px; }',
            'table { border-collapse: collapse; width: 100%; }',
            'th, td { border: 1px solid #999; padding: 5px 8px; text-align: left; }',
            'th { background-color: #f0f0f0; font-weight: bold; }',
            'tr:nth-child(even) { background-color: #fafafa; }',
            '@media print { button { display: none; } }',
            '</style>'
        ].join('');

        const printScript = [
            '<scr',
            'ipt>window.onload=function(){window.print();}<\/scr',
            'ipt>'
        ].join('');

        const html =
            '<html><head>' + styles + printScript + '</head><body>' +
            '<h2>Project Daily Report</h2>' +
            this.buildTableHtml() +
            '</body></html>';

        const element = document.createElement('a');
        element.href = 'data:text/html;charset=utf-8,' + encodeURIComponent(html);
        element.download = 'Project_Daily_Report.html';
        document.body.appendChild(element);
        element.click();
        document.body.removeChild(element);
    }
}