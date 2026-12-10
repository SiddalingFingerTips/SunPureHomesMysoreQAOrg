import { LightningElement, track } from 'lwc';
import getConversionData from '@salesforce/apex/LeadSVConversionController.getConversionData';
import getLeadDetails from '@salesforce/apex/LeadSVConversionController.getLeadDetails';

export default class LeadSVConversion extends LightningElement {

    todayLeads = 0;
    todaySV = 0;
    todayPct = 0;

    monthLeads = 0;
    monthSV = 0;
    monthPct = 0;

    ytdLeads = 0;
    ytdSV = 0;
    ytdPct = 0;

    @track showModal = false;
    @track leadRecords = [];
    @track modalTitle = '';
    @track isLoading = false;

    columns = [
        {
            label: 'Lead Name',
            fieldName: 'leadUrl',
            type: 'url',
            typeAttributes: {
                label: { fieldName: 'leadName' },
                target: '_blank'
            }
        },
        { label: 'Site Visit Name', fieldName: 'siteVisitName', type: 'text' },
        { label: 'Scheduled', fieldName: 'scheduledVisit', type: 'text' },
        { label: 'Rescheduled', fieldName: 'rescheduledVisit', type: 'text' },
        { label: 'Completed', fieldName: 'completedVisit', type: 'text' }
    ];

    connectedCallback() {
        this.loadConversionData();
    }

    loadConversionData() {
        getConversionData()
            .then((data) => {
                this.todayLeads = data.today.leads;
                this.todaySV = data.today.siteVisits;
                this.todayPct = data.today.conversionPct;

                this.monthLeads = data.month.leads;
                this.monthSV = data.month.siteVisits;
                this.monthPct = data.month.conversionPct;

                this.ytdLeads = data.ytd.leads;
                this.ytdSV = data.ytd.siteVisits;
                this.ytdPct = data.ytd.conversionPct;
            })
            .catch((error) => {
                console.error('Conversion Data Error:', JSON.stringify(error));
            });
    }

    handleKpiClick(event) {
        const period = event.currentTarget.dataset.period;

        if (period === 'today') {
            this.modalTitle = 'Today Leads';
        } else if (period === 'month') {
            this.modalTitle = 'This Month Leads';
        } else {
            this.modalTitle = 'YTD Leads';
        }

        this.isLoading = true;

        getLeadDetails({ period: period })
            .then((result) => {
                this.leadRecords = result.map((item) => {
                    return {
                        ...item,
                        leadUrl: '/' + item.leadId
                    };
                });
                this.showModal = true;
            })
            .catch((error) => {
                console.error('Lead Detail Error:', JSON.stringify(error));
            })
            .finally(() => {
                this.isLoading = false;
            });
    }

    get hasLeadRecords() {
        return this.leadRecords && this.leadRecords.length > 0;
    }

    closeModal() {
        this.showModal = false;
        this.leadRecords = [];
        this.modalTitle = '';
    }
}