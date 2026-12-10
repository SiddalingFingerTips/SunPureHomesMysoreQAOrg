import { LightningElement, track } from 'lwc';
import getReport from '@salesforce/apex/LeadSourceDailyReportController.getReport';

export default class LeadSourceDailyReport extends LightningElement {
    @track reportData = [];

    connectedCallback() {
        this.loadReport();
    }

    loadReport() {
        getReport()
            .then(result => {
                console.log('SOURCE REPORT', JSON.stringify(result));
                this.reportData = result;
            })
            .catch(error => {
                console.error('ERROR', error);
            });
    }

    buildTableHtml() {
        let rows = '';
        this.reportData.forEach(row => {
            rows += '<tr>';
            rows += '<td>' + (row.isTotal ? '<b>' + (row.leadSource || '') + '</b>' : (row.leadSource || '')) + '</td>';
            rows += '<td>' + (row.leads || '') + '</td>';
            rows += '<td>' + (row.notCalled || '') + '</td>';
            rows += '<td>' + (row.rnr || '') + '</td>';
            rows += '<td>' + (row.poor || '') + '</td>';
            rows += '<td>' + (row.notInterested || '') + '</td>';
            rows += '<td>' + (row.followUp || '') + '</td>';
            rows += '<td>' + (row.siteVisitScheduled || '') + '</td>';
            rows += '<td>' + (row.siteVisitDone || '') + '</td>';
            rows += '</tr>';
        });

        return '<table border="1" cellpadding="6" cellspacing="0">' +
            '<thead><tr>' +
            '<th>Lead Source</th>' +
            '<th>Leads</th>' +
            '<th>Not Called</th>' +
            '<th>RNR</th>' +
            '<th>Poor</th>' +
            '<th>Not Interested</th>' +
            '<th>Follow-Up</th>' +
            '<th>Site Visit Scheduled</th>' +
            '<th>Site Visit Done</th>' +
            '</tr></thead>' +
            '<tbody>' + rows + '</tbody>' +
            '</table>';
    }

    downloadExcel() {
        const html = '<html><body>' + this.buildTableHtml() + '</body></html>';
        const element = document.createElement('a');
        element.href = 'data:application/vnd.ms-excel,' + encodeURIComponent(html);
        element.download = 'Lead_Source_Daily_Report.xls';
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
            '<h2>Lead Source Daily Report</h2>' +
            this.buildTableHtml() +
            '</body></html>';

        const element = document.createElement('a');
        element.href = 'data:text/html;charset=utf-8,' + encodeURIComponent(html);
        element.download = 'Lead_Source_Daily_Report.html';
        document.body.appendChild(element);
        element.click();
        document.body.removeChild(element);
    }
}