import { LightningElement, track } from 'lwc';
import getReport from '@salesforce/apex/UserProjectReportController.getReport';

export default class UserProjectReport extends LightningElement {
    @track reportData = [];
    @track projects = [];
    @track columnTotals = [];
    @track grandTotal = 0;

    connectedCallback() {
        this.loadData();
    }

    loadData() {
        getReport()
            .then(result => {
                // Build unique project list
                const projectSet = new Set();
                result.forEach(row => {
                    Object.keys(row.projectCounts).forEach(project => {
                        projectSet.add(project);
                    });
                });
                this.projects = Array.from(projectSet);

                // Initialize column totals map
                const colTotalsMap = {};
                this.projects.forEach(proj => (colTotalsMap[proj] = 0));

                let lastUser = '';
                this.reportData = result.map((row, index) => {
                    const values = [];
                    let rowTotal = 0;

                    this.projects.forEach(project => {
                        const count = row.projectCounts[project]
                            ? row.projectCounts[project]
                            : 0;
                        values.push({ project, count });
                        rowTotal += count;
                        colTotalsMap[project] += count;
                    });

                    const showUser = lastUser !== row.userName;
                    lastUser = row.userName;

                    return {
                        uniqueKey: index,
                        userName: row.userName,
                        metricName: row.metricName,
                        showUser,
                        projectValues: values,
                        rowTotal
                    };
                });

                // Build columnTotals array for template iteration
                let grandTotal = 0;
                this.columnTotals = this.projects.map(proj => {
                    grandTotal += colTotalsMap[proj];
                    return { project: proj, total: colTotalsMap[proj] };
                });
                this.grandTotal = grandTotal;
            })
            .catch(error => {
                console.error('Error loading report data: ', error);
            });
    }

    buildTableHtml() {
        // Header row
        let headerCols = '<th>User</th><th>Status</th>';
        this.projects.forEach(project => {
            headerCols += '<th>' + project + '</th>';
        });
        headerCols += '<th><b>Total</b></th>';

        // Data rows
        let rows = '';
        this.reportData.forEach(row => {
            rows += '<tr>';
            rows += '<td>' + (row.showUser ? '<b>' + row.userName + '</b>' : '') + '</td>';
            rows += '<td>' + (row.metricName || '') + '</td>';
            row.projectValues.forEach(value => {
                rows += '<td>' + value.count + '</td>';
            });
            rows += '<td><b>' + row.rowTotal + '</b></td>';
            rows += '</tr>';
        });

        // Totals footer row
        rows += '<tr style="background-color:#e8f0fe;">';
        rows += '<td colspan="2"><b>Total</b></td>';
        this.columnTotals.forEach(col => {
            rows += '<td><b>' + col.total + '</b></td>';
        });
        rows += '<td><b>' + this.grandTotal + '</b></td>';
        rows += '</tr>';

        return (
            '<table border="1" cellpadding="6" cellspacing="0">' +
            '<thead><tr>' + headerCols + '</tr></thead>' +
            '<tbody>' + rows + '</tbody>' +
            '</table>'
        );
    }

    downloadExcel() {
        const html = '<html><body>' + this.buildTableHtml() + '</body></html>';
        const element = document.createElement('a');
        element.href = 'data:application/vnd.ms-excel,' + encodeURIComponent(html);
        element.download = 'User_Project_Report.xls';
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
            '<scr', 'ipt>window.onload=function(){window.print();}<\/scr', 'ipt>'
        ].join('');

        const html =
            '<html><head>' + styles + printScript + '</head><body>' +
            '<h2>User Project Report</h2>' +
            this.buildTableHtml() +
            '</body></html>';

        const element = document.createElement('a');
        element.href = 'data:text/html;charset=utf-8,' + encodeURIComponent(html);
        element.download = 'User_Project_Report.html';
        document.body.appendChild(element);
        element.click();
        document.body.removeChild(element);
    }
}