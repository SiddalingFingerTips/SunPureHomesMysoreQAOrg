import { LightningElement, wire, track } from 'lwc';
import { refreshApex } from '@salesforce/apex';
import getDashboardData from '@salesforce/apex/AdoptionDashboardController.getDashboardData';

const PROFILE_COLORS = ['#0176D3', '#2E844A', '#FE9339', '#BA0517', '#9050E9', '#F0B849', '#04844B'];

export default class AdoptionDashboard extends LightningElement {
    @track data;
    @track error;
    @track searchTerm = '';
    @track statusFilter = 'All';
    isLoading = true;
    wiredResult;

    statusOptions = [
        { label: 'All Status', value: 'All' },
        { label: 'Active', value: 'Active' },
        { label: 'Idle', value: 'Idle' },
        { label: 'Inactive', value: 'Inactive' },
        { label: 'Never', value: 'Never' }
    ];

    @wire(getDashboardData)
    wiredDashboard(result) {
        this.wiredResult = result;
        this.isLoading = false;
        if (result.data) {
            this.data = result.data;
            this.error = undefined;
        } else if (result.error) {
            this.error = result.error;
            this.data = undefined;
        }
    }

    handleRefresh() {
        this.isLoading = true;
        refreshApex(this.wiredResult).finally(() => {
            this.isLoading = false;
        });
    }

    handleSearch(event) {
        this.searchTerm = (event.target.value || '').toLowerCase();
    }

    handleStatusFilter(event) {
        this.statusFilter = event.detail.value;
    }

    get hasLoggedInToday() {
        return this.data && this.data.loggedInTodayList && this.data.loggedInTodayList.length > 0;
    }

    get hasIdleToday() {
        return this.data && this.data.idleTodayList && this.data.idleTodayList.length > 0;
    }

    get hasNeverLoggedIn() {
        return this.data && this.data.neverLoggedInList && this.data.neverLoggedInList.length > 0;
    }

    get idleCount() {
        return this.data && this.data.idleTodayList ? this.data.idleTodayList.length : 0;
    }

    get filteredUsers() {
        if (!this.data) {
            return [];
        }
        let list = this.data.allUsers;
        if (this.statusFilter !== 'All') {
            list = list.filter((u) => u.status === this.statusFilter);
        }
        if (this.searchTerm) {
            list = list.filter(
                (u) =>
                    (u.name && u.name.toLowerCase().includes(this.searchTerm)) ||
                    (u.profileName && u.profileName.toLowerCase().includes(this.searchTerm))
            );
        }
        return list.map((u) => ({
            ...u,
            lastLoginLabel: u.lastLogin ? this.formatDateTime(u.lastLogin) : '—',
            daysAgoLabel: u.daysAgo === null || u.daysAgo === undefined ? 'Never' : u.daysAgo === 0 ? 'Today' : `${u.daysAgo}d ago`,
            statusClass: `status-badge status-${(u.status || '').toLowerCase()}`,
            loginBarStyle: `width:${Math.min(u.loginsLastMonth, 100)}%;`
        }));
    }

    get maxLoginFrequency() {
        if (!this.data || !this.data.loginFrequency) {
            return 1;
        }
        return Math.max(...this.data.loginFrequency.map((p) => p.count), 1);
    }

    get loginFrequencyBars() {
        if (!this.data || !this.data.loginFrequency) {
            return [];
        }
        const max = this.maxLoginFrequency;
        return this.data.loginFrequency.map((p) => {
            const pct = max > 0 ? Math.round((p.count / max) * 100) : 0;
            return {
                date: p.loginDate,
                count: p.count,
                barStyle: `height:${Math.max(pct, 2)}%;`,
                label: `${this.formatShortDate(p.loginDate)}: ${p.count} logins`
            };
        });
    }

    formatShortDate(dateStr) {
        const d = new Date(`${dateStr}T00:00:00`);
        return d.toLocaleDateString('en-US', { day: 'numeric', month: 'short' });
    }

    formatDateTime(dtStr) {
        const d = new Date(dtStr);
        return d.toLocaleString('en-US', {
            day: '2-digit',
            month: 'short',
            year: 'numeric',
            hour: 'numeric',
            minute: '2-digit'
        });
    }

    get profileDonutSegments() {
        if (!this.data || !this.data.profileAdoption) {
            return [];
        }
        const total = this.data.profileAdoption.reduce((sum, p) => sum + p.total, 0) || 1;
        let cumulative = 0;
        return this.data.profileAdoption.map((p, idx) => {
            const color = PROFILE_COLORS[idx % PROFILE_COLORS.length];
            const pct = (p.total / total) * 100;
            const seg = {
                ...p,
                dotStyle: `background-color:${color};`,
                start: cumulative,
                pct,
                colorForGradient: color
            };
            cumulative += pct;
            return seg;
        });
    }

    get conicGradient() {
        const segs = this.profileDonutSegments;
        if (!segs.length) {
            return 'background: conic-gradient(#e5e5e5 0deg 360deg);';
        }
        const parts = segs.map((s) => `${s.colorForGradient} ${s.start * 3.6}deg ${(s.start + s.pct) * 3.6}deg`);
        return `background: conic-gradient(${parts.join(', ')});`;
    }

    get profileAdoptionWithClass() {
        if (!this.data) {
            return [];
        }
        return this.data.profileAdoption.map((p) => ({
            ...p,
            statusClass: `status-badge status-${(p.statusLabel || '').toLowerCase()}`,
            barStyle: `width:${p.adoptionPercent}%;`
        }));
    }

    handleExportCsv() {
        if (!this.data) {
            return;
        }
        const headers = ['User', 'Profile', 'Email', 'Last Login', 'Days Ago', 'Logins/Month', 'Status'];
        const rows = this.data.allUsers.map((u) => [
            u.name,
            u.profileName,
            u.email,
            u.lastLogin ? this.formatDateTime(u.lastLogin) : 'Never',
            u.daysAgo === null || u.daysAgo === undefined ? 'Never' : u.daysAgo,
            u.loginsLastMonth,
            u.status
        ]);

        let csv = `${headers.join(',')}\n`;
        rows.forEach((r) => {
            csv += `${r.map((val) => `"${String(val).replace(/"/g, '""')}"`).join(',')}\n`;
        });

        const blob = new Blob([csv], { type: 'text/csv;charset=utf-8;' });
        const url = URL.createObjectURL(blob);
        const link = document.createElement('a');
        link.href = url;
        link.download = 'adoption_dashboard_export.csv';
        document.body.appendChild(link);
        link.click();
        document.body.removeChild(link);
        URL.revokeObjectURL(url);
    }
}