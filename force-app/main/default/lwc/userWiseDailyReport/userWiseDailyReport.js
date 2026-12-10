import { LightningElement, wire, track } from 'lwc';

import getDailyReport from '@salesforce/apex/UserWiseDailyReportController.getDailyReport';

export default class UserWiseDailyReport extends LightningElement {

    @track reportData = [];

    currentDate;

    connectedCallback() {

        const today = new Date();

        this.currentDate =
            today.getDate() + '/' +
            (today.getMonth() + 1) + '/' +
            today.getFullYear().toString().slice(-2);
    }

    @wire(getDailyReport)
    wiredReport({ error, data }) {

        if (data) {

            this.reportData = data;

            console.log('REPORT DATA');
            console.log(JSON.stringify(data));

        } else if (error) {

            console.error('ERROR');
            console.error(JSON.stringify(error));
        }
    }
    get reportTotals() {
    return this.reportData.reduce(
        (acc, row) => {
            acc.todayLeads       += row.todayLeads       || 0;
            acc.notCalled        += row.notCalled        || 0;
            acc.rnr              += row.rnr              || 0;
            acc.poor             += row.poor             || 0;
            acc.followUp         += row.followUp         || 0;
            acc.notInterested    += row.notInterested    || 0;
            acc.siteVisitScheduled += row.siteVisitScheduled || 0;
            acc.siteVisitDone    += row.siteVisitDone    || 0;
            return acc;
        },
        {
            todayLeads: 0, notCalled: 0, rnr: 0, poor: 0,
            followUp: 0, notInterested: 0,
            siteVisitScheduled: 0, siteVisitDone: 0
        }
    );
}
downloadExcel() {

    let html = '<table border="1">';
    html += '<tr>';
    html += '<th>Date</th>';
    html += '<th>Team Member</th>';
    html += '<th>All Leads</th>';
    html += '<th>Not Called</th>';
    html += '<th>RNR</th>';
    html += '<th>Poor</th>';
    html += '<th>Follow Up</th>';
    html += '<th>Not Interested</th>';
    html += '<th>Site Visit Scheduled</th>';
    html += '<th>Site Visit Done</th>';
    html += '</tr>';

    this.reportData.forEach(row => {
        html += '<tr>';
        html += '<td>' + this.currentDate + '</td>';
        html += '<td>' + row.userName + '</td>';
        html += '<td>' + row.todayLeads + '</td>';
        html += '<td>' + row.notCalled + '</td>';
        html += '<td>' + row.rnr + '</td>';
        html += '<td>' + row.poor + '</td>';
        html += '<td>' + row.followUp + '</td>';
        html += '<td>' + row.notInterested + '</td>';
        html += '<td>' + row.siteVisitScheduled + '</td>';
        html += '<td>' + row.siteVisitDone + '</td>';
        html += '</tr>';
    });

    // ✅ OUTSIDE the forEach — totals row added here
    const t = this.reportTotals;
    html += '<tr style="font-weight:bold;">';
    html += '<td>Total</td>';
    html += '<td></td>';
    html += '<td>' + t.todayLeads + '</td>';
    html += '<td>' + t.notCalled + '</td>';
    html += '<td>' + t.rnr + '</td>';
    html += '<td>' + t.poor + '</td>';
    html += '<td>' + t.followUp + '</td>';
    html += '<td>' + t.notInterested + '</td>';
    html += '<td>' + t.siteVisitScheduled + '</td>';
    html += '<td>' + t.siteVisitDone + '</td>';
    html += '</tr>';

    html += '</table>';

    let element = document.createElement('a');
    element.href = 'data:application/vnd.ms-excel,' + encodeURIComponent(html);
    element.download = 'Daily_Report.xls';
    document.body.appendChild(element);
    element.click();
    document.body.removeChild(element);
}
downloadPdf() {
    let styles = `
        <style>
            body { font-family: Arial, sans-serif; padding: 20px; }
            h2 { margin-bottom: 10px; }
            table { border-collapse: collapse; width: 100%; font-size: 12px; }
            th, td { border: 1px solid #999; padding: 6px 10px; text-align: left; }
            th { background-color: #f0f0f0; font-weight: bold; }
            tr:nth-child(even) { background-color: #fafafa; }
            @media print { button { display: none; } }
        </style>
        <script>
            window.onload = function() { window.print(); }
        <\/script>
    `;

    let html = `<html><head>${styles}</head><body>`;
    html += `<h2>Daily Report - Person Wise (${this.currentDate})</h2>`;
    html += '<table>';
    html += '<thead><tr>';
    html += '<th>Date</th><th>Team Member</th><th>All Leads</th>';
    html += '<th>Not Called</th><th>RNR</th><th>Poor</th>';
    html += '<th>Follow Up</th><th>Not Interested</th>';
    html += '<th>Site Visit Scheduled</th><th>Site Visit Done</th>';
    html += '</tr></thead><tbody>';

    this.reportData.forEach(row => {
        html += '<tr>';
        html += `<td>${this.currentDate}</td>`;
        html += `<td>${row.userName}</td>`;
        html += `<td>${row.todayLeads}</td>`;
        html += `<td>${row.notCalled}</td>`;
        html += `<td>${row.rnr}</td>`;
        html += `<td>${row.poor}</td>`;
        html += `<td>${row.followUp}</td>`;
        html += `<td>${row.notInterested}</td>`;
        html += `<td>${row.siteVisitScheduled}</td>`;
        html += `<td>${row.siteVisitDone}</td>`;
        html += '</tr>';
    });

    // ✅ OUTSIDE the forEach — totals row added here
    const t = this.reportTotals;
    html += '<tr style="font-weight:bold; background:#f0f4ff;">';
    html += `<td>Total</td>`;
    html += `<td></td>`;
    html += `<td>${t.todayLeads}</td>`;
    html += `<td>${t.notCalled}</td>`;
    html += `<td>${t.rnr}</td>`;
    html += `<td>${t.poor}</td>`;
    html += `<td>${t.followUp}</td>`;
    html += `<td>${t.notInterested}</td>`;
    html += `<td>${t.siteVisitScheduled}</td>`;
    html += `<td>${t.siteVisitDone}</td>`;
    html += '</tr>';

    html += '</tbody></table></body></html>';

    const element = document.createElement('a');
    element.href = 'data:text/html;charset=utf-8,' + encodeURIComponent(html);
    element.download = 'Daily_Report.html';
    document.body.appendChild(element);
    element.click();
    document.body.removeChild(element);
}
}