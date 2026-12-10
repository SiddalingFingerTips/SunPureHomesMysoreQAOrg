import { LightningElement, wire, track } from 'lwc';

import getTeamConversionData
    from '@salesforce/apex/TeamSVConversionController.getTeamConversionData';

import getLeadDetails
    from '@salesforce/apex/TeamSVConversionController.getLeadDetails';

export default class TeamSVConversion extends LightningElement {

    @track teamLead;
    @track coordinators = [];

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
                label: {
                    fieldName: 'leadName'
                },
                target: '_blank'
            }
        },
        {
            label: 'Site Visit Name',
            fieldName: 'siteVisitName',
            type: 'text'
        },
        {
            label: 'Scheduled',
            fieldName: 'scheduledVisit',
            type: 'text'
        },
        {
            label: 'Rescheduled',
            fieldName: 'rescheduledVisit',
            type: 'text'
        },
        {
            label: 'Completed',
            fieldName: 'completedVisit',
            type: 'text'
        }
    ];

    connectedCallback() {
        console.log('TeamSVConversion component loaded');
    }

    @wire(getTeamConversionData)
    wiredData({ error, data }) {

        if (data) {

            console.log('Dashboard Data:', JSON.stringify(data));

            this.teamLead = data.teamLead;

            this.coordinators = data.coordinators.map((row, index) => {

                return {
                    ...row,

                    rank: index + 1,

                    rowClass:
                        index === 0
                            ? 'coord-row coord-row-top'
                            : 'coord-row',

                    rankClass:
                        index === 0
                            ? 'rank rank-top'
                            : 'rank',

                    todayBarStyle: `width:${row.today.conversionPct}%`,
                    monthBarStyle: `width:${row.month.conversionPct}%`,
                    ytdBarStyle: `width:${row.ytd.conversionPct}%`
                };

            });

        }

        if (error) {
            console.error('Dashboard Error:', JSON.stringify(error));
        }
    }

    handleKpiClick(event) {

        console.log('KPI CLICK EVENT FIRED');

        const period = event.currentTarget.dataset.period;

        console.log('Selected Period:', period);

        if (period === 'today') {
            this.modalTitle = 'Today Leads';
        } else if (period === 'month') {
            this.modalTitle = 'This Month Leads';
        } else {
            this.modalTitle = 'YTD Leads';
        }

        this.isLoading = true;

        getLeadDetails({ period: period })
            .then(result => {

                console.log('Lead Details:', JSON.stringify(result));

                this.leadRecords = result.map(item => {
                    return {
                        ...item,
                        leadUrl: '/' + item.leadId
                    };
                });

                this.showModal = true;

            })
            .catch(error => {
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