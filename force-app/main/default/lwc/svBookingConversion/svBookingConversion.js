import { LightningElement, wire, track } from 'lwc';
import getConversionData from '@salesforce/apex/UserSVBookingConversionController.getConversionData';

export default class SvBookingConversion extends LightningElement {

    @track todaySVDone    = 0;
    @track todayBookings  = 0;
    @track todayRatio     = 0;

    @track monthSVDone    = 0;
    @track monthBookings  = 0;
    @track monthRatio     = 0;

    @track ytdSVDone      = 0;
    @track ytdBookings    = 0;
    @track ytdRatio       = 0;

    isLoading = true;
    error;

    @wire(getConversionData)
    wiredData({ error, data }) {
        if (data) {
            this.todaySVDone   = data.todaySVDone;
            this.todayBookings = data.todayBookings;
            this.todayRatio    = data.todayRatio;

            this.monthSVDone   = data.monthSVDone;
            this.monthBookings = data.monthBookings;
            this.monthRatio    = data.monthRatio;

            this.ytdSVDone     = data.ytdSVDone;
            this.ytdBookings   = data.ytdBookings;
            this.ytdRatio      = data.ytdRatio;

            this.error     = undefined;
            this.isLoading = false;
        }
        if (error) {
            this.error     = error;
            this.isLoading = false;
            console.error('SvBookingConversion wire error:', JSON.stringify(error));
        }
    }

    get todayBadgeLabel() {
        if (this.todayRatio >= 75) return '↑ Strong';
        if (this.todayRatio >= 40) return '→ On Track';
        return '↓ Low';
    }

    get monthBadgeLabel() {
        if (this.monthRatio >= 75) return '↑ Strong';
        if (this.monthRatio >= 40) return '→ On Track';
        return '↓ Low';
    }

    get ytdBadgeLabel() {
        if (this.ytdRatio >= 75) return '↑ Strong';
        if (this.ytdRatio >= 40) return '→ On Track';
        return '↓ Low';
    }

    get todayBadgeClass() {
        return this.resolveBadgeClass(this.todayRatio, 'today');
    }

    get monthBadgeClass() {
        return this.resolveBadgeClass(this.monthRatio, 'month');
    }

    get ytdBadgeClass() {
        return this.resolveBadgeClass(this.ytdRatio, 'ytd');
    }

    resolveBadgeClass(ratio, period) {
        if (ratio >= 75) return `badge badge-${period} badge-high`;
        if (ratio >= 40) return `badge badge-${period} badge-mid`;
        return `badge badge-${period} badge-low`;
    }
}