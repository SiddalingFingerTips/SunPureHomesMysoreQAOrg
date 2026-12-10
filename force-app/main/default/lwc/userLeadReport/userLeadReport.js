import { LightningElement, track } from 'lwc';

import getLeadReport 
from '@salesforce/apex/UserLeadReportController.getLeadReport';


export default class UserLeadReport extends LightningElement {


    @track leadData = [];



    connectedCallback(){

        this.loadReport();

    }




    loadReport(){


        getLeadReport()

        .then(result=>{


            this.leadData = result;


        })


        .catch(error=>{


            console.error(
                'ERROR ',
                error
            );


        });


    }




    downloadExcel(){


        let html = '<table border="1">';


        html += 
        '<tr>'+
        '<th>Date</th>'+
        '<th>Lead Name</th>'+
        '<th>Project</th>'+
        '<th>City</th>'+
        '<th>Customer Response</th>'+
        '</tr>';



        this.leadData.forEach(row=>{


            html += '<tr>';


            html += '<td>'+
                row.leadDate+
                '</td>';


            html += '<td>'+
                row.leadName+
                '</td>';



            html += '<td>'+
                row.projectName+
                '</td>';



            html += '<td>'+
                row.city+
                '</td>';



            html += '<td>'+
                row.customerResponse+
                '</td>';



            html += '</tr>';



        });



        html += '</table>';



        let element =
            document.createElement('a');



        element.href =
            'data:application/vnd.ms-excel,'+
            encodeURIComponent(html);



        element.download =
            'My_Daily_Lead_Report.xls';



        document.body.appendChild(element);


        element.click();


        document.body.removeChild(element);



    }

downloadPdf() {
    const loadScript = (src) => new Promise((resolve, reject) => {
        if (document.querySelector(`script[src="${src}"]`)) {
            resolve(); return;
        }
        const s = document.createElement('script');
        s.src = src;
        s.onload = resolve;
        s.onerror = reject;
        document.head.appendChild(s);
    });

    loadScript('https://cdnjs.cloudflare.com/ajax/libs/jspdf/2.5.1/jspdf.umd.min.js')
    .then(() => loadScript('https://cdnjs.cloudflare.com/ajax/libs/jspdf-autotable/3.8.2/jspdf.plugin.autotable.min.js'))
    .then(() => {
        const { jsPDF } = window.jspdf;
        const doc = new jsPDF({ orientation: 'landscape', unit: 'pt', format: 'a4' });

        doc.setFontSize(14);
        doc.setTextColor(0, 112, 210);
        doc.text('Daily Lead Report – ' + new Date().toLocaleDateString('en-IN'), 40, 35);

        doc.autoTable({
            startY: 50,
            columns: [
                { header: 'Date',              dataKey: 'leadDate' },
                { header: 'Lead Name',         dataKey: 'leadName' },
                { header: 'Project',           dataKey: 'projectName' },
                { header: 'City',              dataKey: 'city' },
                { header: 'Customer Response', dataKey: 'customerResponse' }
            ],
            body: this.leadData,
            theme: 'grid',
            headStyles: { fillColor: [0, 112, 210], textColor: 255 },
            alternateRowStyles: { fillColor: [240, 247, 255] }
        });

        doc.save('Daily_Lead_Report.pdf');
    }).catch(error => {
        console.error('PDF error:', error);
    });
}
}