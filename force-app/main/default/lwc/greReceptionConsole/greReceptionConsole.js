import { LightningElement } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getContext from '@salesforce/apex/GreReceptionService.getContext';
import getTodayVisits from '@salesforce/apex/GreReceptionService.getTodayVisits';
import searchCustomers from '@salesforce/apex/GreReceptionService.search';
import getSalesManagers from '@salesforce/apex/GreReceptionService.getSalesManagers';
import registerWalkIn from '@salesforce/apex/GreReceptionService.registerWalkIn';
import createAndCompleteVisit from '@salesforce/apex/GreReceptionService.createAndCompleteVisit';
import manualCheckIn from '@salesforce/apex/GreReceptionService.manualCheckIn';
import scanQr from '@salesforce/apex/GreReceptionService.scan';

const PAGE_SIZE = 10;
const ROUND_ROBIN = 'Round Robin';
const MANUAL = 'Manual';
const CLOSE_MS = 220;

const FILTERS = [
    { value: 'ALL', label: 'All', count: 'today' },
    { value: 'SCHEDULED', label: 'Scheduled', count: 'scheduled' },
    { value: 'RESCHEDULED', label: 'Rescheduled', count: 'rescheduled' },
    { value: 'COMPLETED', label: 'Completed', count: 'completed' },
    { value: 'WALKIN', label: 'Walk-ins', count: 'walkIns' }
];

/** Table header: label, server sort key (null = not sortable). */
const HEADERS = [
    { key: 'name', label: 'Site Visit ID', sort: 'name' },
    { key: 'customer', label: 'Customer Name', sort: 'customer' },
    { key: 'phone', label: 'Mobile Number', sort: null },
    { key: 'time', label: 'Scheduled Time', sort: 'scheduled' },
    { key: 'type', label: 'Visit Type', sort: null },
    { key: 'source', label: 'Lead Source', sort: null },
    { key: 'sm', label: 'Sales Manager', sort: 'salesManager' },
    { key: 'status', label: 'Status', sort: 'status' }
];

const STATUS_ICON = {
    Scheduled: 'utility:event',
    Rescheduled: 'utility:refresh',
    Completed: 'utility:success',
    Cancelled: 'utility:close',
    Missed: 'utility:close',
    'Not Interested': 'utility:close'
};

const STATUS_BADGE = {
    Scheduled: 'badge badge_scheduled',
    Rescheduled: 'badge badge_rescheduled',
    Completed: 'badge badge_completed',
    Cancelled: 'badge badge_cancelled',
    Missed: 'badge badge_cancelled',
    'Not Interested': 'badge badge_cancelled'
};

const AVATAR_TONES = ['avatar_blue', 'avatar_pink', 'avatar_green', 'avatar_amber', 'avatar_indigo'];
const WALK_IN_SOURCE = 'GRE Walk-in';

/** Drawer views: header icon (tone) and title. */
const VIEWS = {
    search: { icon: 'utility:search', tone: 'blue', title: 'Customer Search' },
    customer: { icon: 'utility:user', tone: 'blue', title: 'Customer Details' },
    visit: { icon: 'utility:event', tone: 'purple', title: 'Site Visit Details' },
    checkin: { icon: 'utility:check', tone: 'green', title: 'Check In & Complete' },
    create: { icon: 'utility:new_event', tone: 'purple', title: 'New Site Visit' },
    walkin: { icon: 'utility:adduser', tone: 'pink', title: 'New Walk-in' },
    qr: { icon: 'utility:scan', tone: 'purple', title: 'Scan QR & Check In' },
    done: { icon: 'utility:success', tone: 'green', title: 'Done' }
};

const initialsOf = (name) =>
    (name || '').split(/\s+/).filter(Boolean).slice(0, 2).map((w) => w[0]).join('').toUpperCase() || '?';
const toneOf = (name) => AVATAR_TONES[((name || '').charCodeAt(0) || 0) % AVATAR_TONES.length];
const fmtTime = (v) => (v ? new Date(v).toLocaleTimeString('en-US', { hour: '2-digit', minute: '2-digit' }) : '');
const fmtDateTime = (v) =>
    v ? new Date(v).toLocaleString('en-US', { month: 'short', day: 'numeric', year: 'numeric', hour: '2-digit', minute: '2-digit' }) : '';

export default class GreReceptionConsole extends NavigationMixin(LightningElement) {
    // context
    greName;
    role = 'GRE';
    available = false;
    projects = [];
    projectId;
    loading = true;
    loadError;

    // today's list
    rows = [];
    counts = { today: 0, awaiting: 0, completed: 0, walkIns: 0, scheduled: 0, rescheduled: 0 };
    filter = 'ALL';
    sortBy = 'scheduled';
    sortDirection = 'asc';
    pageNumber = 1;
    total = 0;
    listLoading = false;

    // search
    term = '';
    searching = false;
    searched = false;
    customers = [];
    searchMessage;

    // drawer
    view;                  // key of VIEWS, undefined = closed
    backView;              // view the Back button returns to
    closing = false;
    focusPending = false;
    busy = false;
    remarks = '';
    activeVisit;
    activeCustomer;
    modalError;
    done;                  // confirmation: { title, message, items, visitId, again }

    // walk-in
    walk = {};
    assignment = ROUND_ROBIN;
    managers = [];
    managerId;

    // QR
    qrResult;

    // ------------------------------------------------------------------ lifecycle
    connectedCallback() {
        this.loadContext();
        this.keyHandler = (e) => { if (e.key === 'Escape' && this.view && !this.busy) this.closeDrawer(); };
        window.addEventListener('keydown', this.keyHandler);
        // iOS: browser bars / keyboard change the visible height -> keep the drawer on screen
        this.resizeHandler = () => { if (this.view) this.pinDrawer(); };
        window.addEventListener('resize', this.resizeHandler);
        window.addEventListener('orientationchange', this.resizeHandler);
        if (window.visualViewport) window.visualViewport.addEventListener('resize', this.resizeHandler);
    }

    disconnectedCallback() {
        window.removeEventListener('keydown', this.keyHandler);
        window.removeEventListener('resize', this.resizeHandler);
        window.removeEventListener('orientationchange', this.resizeHandler);
        if (window.visualViewport) window.visualViewport.removeEventListener('resize', this.resizeHandler);
        clearTimeout(this.closeTimer);
    }

    renderedCallback() {
        if (this.view) this.bindDrawer();
        if (this.focusPending) {
            const close = this.template.querySelector('.drawer__close');
            if (close) { close.focus({ preventScroll: true }); this.focusPending = false; }
        }
    }

    // ------------------------------------------------------------------ drawer on iOS
    /**
     * iOS (Safari and the Salesforce mobile app): the page scrolls inside a container, where
     * "position: fixed" can act like "absolute" - the drawer then moves with the page and grows
     * to the page height. Touch drags are kept inside the drawer body, and the drawer is
     * placed on the visible screen with the visible height.
     */
    bindDrawer() {
        const drawer = this.template.querySelector('.drawer');
        if (!drawer || drawer === this.boundDrawer) return;
        this.boundDrawer = drawer;
        const overlay = this.template.querySelector('.overlay');
        const start = (e) => { this.touchY = e.touches && e.touches.length ? e.touches[0].clientY : 0; };
        const move = (e) => this.keepScrollInDrawer(e);
        [drawer, overlay].forEach((el) => {
            if (!el) return;
            el.addEventListener('touchstart', start, { passive: true });
            el.addEventListener('touchmove', move, { passive: false });
        });
        this.pinDrawer();
    }

    /** Lets the drawer body scroll; a drag anywhere else, or past the body's top / end, never scrolls the page. */
    keepScrollInDrawer(e) {
        const body = this.template.querySelector('.drawer__body');
        const inBody = body && e.target && body.contains(e.target);
        let block = !inBody;
        if (inBody && e.touches && e.touches.length) {
            const dy = e.touches[0].clientY - (this.touchY || 0);    // > 0: finger moves down (content scrolls up)
            const atTop = body.scrollTop <= 0;
            const atEnd = body.scrollTop + body.clientHeight >= body.scrollHeight - 1;
            block = (dy > 0 && atTop) || (dy < 0 && atEnd);
        }
        if (block && e.cancelable) e.preventDefault();
    }

    /** Places overlay and drawer on the visible screen: top, height, and the right edge of the screen. */
    pinDrawer() {
        const vv = window.visualViewport;
        const height = vv ? vv.height : window.innerHeight;
        const width = vv ? vv.width : window.innerWidth;
        const offTop = vv ? vv.offsetTop : 0;
        const offLeft = vv ? vv.offsetLeft : 0;
        ['.overlay', '.drawer'].forEach((sel) => {
            const el = this.template.querySelector(sel);
            if (!el) return;
            ['top', 'bottom', 'left', 'right', 'height', 'width'].forEach((p) => { el.style[p] = ''; });
            const isDrawer = sel === '.drawer';
            const box = el.getBoundingClientRect();
            const cs = window.getComputedStyle(el);
            // without the slide-in offset (translateX) of the opening animation
            let tx = 0;
            try { tx = cs.transform && cs.transform !== 'none' ? new DOMMatrixReadOnly(cs.transform).m41 : 0; } catch (e) { tx = 0; }
            const r = { top: box.top, height: box.height, width: box.width, left: box.left - tx };

            if (Math.abs(r.top - offTop) > 1) el.style.top = `${(parseFloat(cs.top) || 0) - r.top + offTop}px`;
            if (Math.abs(r.height - height) > 1) {
                el.style.height = `${height}px`;
                el.style.bottom = 'auto';
            }
            const w = isDrawer ? Math.min(r.width, width) : width;
            const left = isDrawer ? offLeft + width - w : offLeft;
            if (Math.abs(r.left - left) > 1 || Math.abs(r.width - w) > 1) {
                el.style.width = `${w}px`;
                el.style.minWidth = '0';
                el.style.left = `${(parseFloat(cs.left) || 0) - r.left + left}px`;
                el.style.right = 'auto';
            }
        });
    }

    async loadContext(keepProject) {
        this.loading = true;
        this.loadError = undefined;
        try {
            const ctx = await getContext();
            this.greName = ctx.greName;
            this.available = ctx.available === true;
            this.role = ctx.role || 'GRE';
            this.projects = ctx.projects || [];
            const stillThere = keepProject && this.projects.some((p) => p.id === this.projectId);
            if (!stillThere) this.projectId = this.projects.length ? this.projects[0].id : undefined;
            if (this.projectId) await this.loadVisits();
        } catch (e) {
            this.loadError = this.errorText(e);
        } finally {
            this.loading = false;
        }
    }

    async loadVisits() {
        if (!this.projectId) return;
        this.listLoading = true;
        try {
            const pg = await getTodayVisits({
                projectId: this.projectId, filter: this.filter, sortBy: this.sortBy,
                sortDir: this.sortDirection, pageNumber: this.pageNumber, pageSize: PAGE_SIZE
            });
            this.counts = pg.counts;
            this.total = pg.total;
            this.rows = (pg.rows || []).map((r) => this.decorate(r));
        } catch (e) {
            this.toast('Could not load the visits', this.errorText(e), 'error');
        } finally {
            this.listLoading = false;
        }
    }

    decorate(r) {
        const time = r.isOpen ? r.scheduled : (r.completedAt || r.scheduled);
        const walkIn = r.visitSource === WALK_IN_SOURCE;
        const actionClass = r.isOpen ? 'btn btn_primary btn_sm' : 'btn btn_outline btn_sm btn_view';
        const digits = (r.phone || '').replace(/[^+\d]/g, '');
        return {
            ...r,
            initials: initialsOf(r.customer),
            avatarClass: `avatar ${toneOf(r.customer)}`,
            timeLabel: fmtTime(time),
            dateTimeLabel: fmtDateTime(time),
            scheduledLabel: fmtDateTime(r.scheduled) || '—',
            completedLabel: fmtDateTime(r.completedAt) || '—',
            typeLabel: r.visitType === 'Revisit' ? 'Re-visit' : r.visitType,
            kindLabel: walkIn ? 'Walk-in' : 'Scheduled',
            kindClass: walkIn ? 'chip chip_walkin' : 'chip chip_scheduled',
            sourceLabel: r.leadSource === 'Walkin' ? 'Walk-in' : r.leadSource,
            badgeClass: STATUS_BADGE[r.status] || 'badge',
            statusIcon: STATUS_ICON[r.status] || 'utility:info',
            pendingLabel: r.outcomePending ? 'Outcome pending' : null,
            phoneHref: digits ? `tel:${digits}` : null,
            actionLabel: r.isOpen ? 'Check In & Complete' : 'View',
            actionClass,
            actionClassBlock: `${actionClass} btn_block`
        };
    }

    decorateCustomer(c) {
        const visits = (c.visits || []).map((v) => this.decorate(v));
        const open = c.openVisit ? this.decorate(c.openVisit) : null;
        let stateLabel = 'No open visit';
        let stateClass = 'badge';
        if (c.action === 'CHECK_IN') { stateLabel = 'Visit due'; stateClass = 'badge badge_scheduled'; }
        else if (c.action === 'CREATE_AND_COMPLETE') { stateLabel = c.suggestedVisitType; stateClass = 'badge badge_rescheduled'; }
        else if (c.action === 'NONE') { stateLabel = 'Blocked'; stateClass = 'badge badge_cancelled'; }
        return {
            ...c,
            visits,
            hasVisits: visits.length > 0,
            openVisitRow: open,
            initials: initialsOf(c.name),
            avatarClass: `avatar ${toneOf(c.name)}`,
            stateLabel,
            stateClass,
            canCheckIn: c.action === 'CHECK_IN',
            canCreate: c.action === 'CREATE_AND_COMPLETE',
            isRevisit: /re-?visit/i.test(c.suggestedVisitType || ''),
            createLabel: /re-?visit/i.test(c.suggestedVisitType || '') ? 'Register Re-visit' : 'Create & Complete Visit',
            blocked: c.action === 'NONE'
        };
    }

    // ------------------------------------------------------------------ getters: header / list
    get hasProjects() { return this.projects.length > 0; }
    get noProjects() { return !this.loading && !this.loadError && !this.hasProjects; }
    get projectOptions() { return this.projects.map((p) => ({ label: p.name, value: p.id })); }
    get projectName() { const p = this.projects.find((x) => x.id === this.projectId); return p ? p.name : ''; }
    get userTitle() {
        const who = this.role === 'Admin' ? 'Admin User' : 'GRE User';
        return this.greName ? `${who}: ${this.greName} (${this.available ? 'Online' : 'Offline'})` : who;
    }
    get todayLabel() {
        return new Date().toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' });
    }
    get filterButtons() {
        // Rescheduled is not in the reference design: shown only when there is one (or it is selected)
        return FILTERS.filter((f) => f.value !== 'RESCHEDULED' || this.counts.rescheduled > 0 || this.filter === 'RESCHEDULED').map((f) => ({
            ...f,
            text: `${f.label} (${this.counts[f.count] || 0})`,
            pillClass: 'pill' + (f.value === this.filter ? ' pill_active' : ''),
            pressed: f.value === this.filter ? 'true' : 'false'
        }));
    }
    get headers() {
        return HEADERS.map((h) => {
            const active = h.sort && h.sort === this.sortBy;
            return {
                ...h,
                sortable: !!h.sort,
                active,
                ariaSort: active ? (this.sortDirection === 'asc' ? 'ascending' : 'descending') : 'none',
                icon: active ? (this.sortDirection === 'asc' ? 'utility:arrowup' : 'utility:arrowdown') : 'utility:sort',
                thClass: 'th' + (active ? ' th_active' : '')
            };
        });
    }
    get hasRows() { return this.rows.length > 0; }
    get pageLabel() {
        if (!this.total) return '';
        const from = (this.pageNumber - 1) * PAGE_SIZE + 1;
        return `${from}–${Math.min(this.pageNumber * PAGE_SIZE, this.total)} of ${this.total}`;
    }
    get showPager() { return this.total > PAGE_SIZE; }
    get prevDisabled() { return this.pageNumber <= 1 || this.listLoading; }
    get nextDisabled() { return this.pageNumber * PAGE_SIZE >= this.total || this.listLoading; }
    get searchDisabled() { return this.searching || !this.term || this.term.trim().length < 2; }

    // ------------------------------------------------------------------ getters: drawer
    get drawerOpen() { return !!this.view; }
    get drawerClass() { return 'drawer' + (this.closing ? ' drawer_closing' : ''); }
    get overlayClass() { return 'overlay' + (this.closing ? ' overlay_closing' : ''); }
    get isSearchView() { return this.view === 'search'; }
    get isCustomerView() { return this.view === 'customer'; }
    get isVisitView() { return this.view === 'visit'; }
    get isCheckIn() { return this.view === 'checkin'; }
    get isCreate() { return this.view === 'create'; }
    get isWalkIn() { return this.view === 'walkin'; }
    get isQr() { return this.view === 'qr'; }
    get isDone() { return this.view === 'done'; }
    get hasBack() { return !!this.backView && !this.isDone; }
    get hasCustomers() { return this.customers.length > 0; }
    get noMatch() { return this.searched && !this.searching && !this.hasCustomers && !this.searchMessage; }

    get drawerIcon() { return (VIEWS[this.view] || VIEWS.search).icon; }
    get drawerIconClass() { return `drawer__icon drawer__icon_${(VIEWS[this.view] || VIEWS.search).tone}`; }
    get drawerTitle() {
        if (this.isCreate && this.activeCustomer && this.activeCustomer.isRevisit) return 'Re-visit Registration';
        if (this.isDone && this.done) return this.done.heading;
        return (VIEWS[this.view] || VIEWS.search).title;
    }
    get drawerSubtitle() {
        switch (this.view) {
            case 'search': return this.term ? `Results for “${this.term.trim()}”` : '';
            case 'customer':
            case 'create': return this.activeCustomer ? `${this.activeCustomer.name} · ${this.activeCustomer.leadNumber}` : '';
            case 'visit':
            case 'checkin': return this.activeVisit ? `${this.activeVisit.name} · ${this.activeVisit.customer}` : '';
            case 'walkin': return 'Create Lead & complete the Site Visit';
            case 'qr': return 'Validate the visit QR and complete the visit';
            default: return this.done ? this.done.subtitle : '';
        }
    }

    /** Footer: left button (Cancel / Back / Close), optional extra, primary. */
    get cancelLabel() {
        if (this.isCheckIn || this.isCreate || this.isWalkIn) return this.backView ? 'Back' : 'Cancel';
        return 'Close';
    }
    get primaryLabel() {
        const c = this.activeCustomer;
        switch (this.view) {
            case 'customer': return c && c.canCheckIn ? 'Check In & Complete' : (c && c.canCreate ? c.createLabel : null);
            case 'visit': return this.activeVisit && this.activeVisit.isOpen ? 'Check In & Complete' : null;
            case 'checkin': return 'Check In & Complete';
            case 'create': return c && c.isRevisit ? 'Register Re-visit' : 'Create & Complete Visit';
            case 'walkin': return 'Create Lead & Complete Visit';
            case 'qr': return this.qrFailed ? 'Scan again' : null;
            case 'search': return this.noMatch ? 'Register New Walk-in' : null;
            case 'done': return this.done && this.done.again === 'qr' ? 'Scan next QR'
                : (this.done && this.done.again === 'walkin' ? 'Register another walk-in' : null);
            default: return null;
        }
    }
    get extraLabel() {
        if (this.isVisitView) return 'Open Record';
        if (this.isCustomerView && this.activeCustomer && this.activeCustomer.canCheckIn) return 'Scan QR';
        if (this.isDone && this.done && this.done.visitId) return 'View Site Visit';
        return null;
    }
    get primaryDisabled() { return this.busy; }

    get nowLabel() { return new Date().toLocaleString('en-US', { dateStyle: 'medium', timeStyle: 'short' }); }
    get assignmentOptions() {
        return [
            { label: 'Round Robin – next available Sales Manager, chosen on save', value: ROUND_ROBIN },
            { label: 'Manual – choose a Sales Manager', value: MANUAL }
        ];
    }
    get isManual() { return this.assignment === MANUAL; }
    get managerOptions() {
        return this.managers.map((m) => ({
            label: m.name + (m.onLeave ? ' – On leave' : (m.available ? ' – Available' : ' – Offline')),
            value: m.id
        }));
    }
    get qrFailed() { return this.qrResult && !this.qrResult.success; }

    // ------------------------------------------------------------------ project / list
    handleProject(event) {
        this.projectId = event.detail.value;
        this.resetSearch();
        this.pageNumber = 1;
        this.loadVisits();
    }

    handleRefresh() { this.loadContext(true); }

    handleFilter(event) {
        this.filter = event.currentTarget.dataset.value;
        this.pageNumber = 1;
        this.loadVisits();
    }

    handleSort(event) {
        const key = event.currentTarget.dataset.sort;
        if (!key) return;
        this.sortDirection = this.sortBy === key && this.sortDirection === 'asc' ? 'desc' : 'asc';
        this.sortBy = key;
        this.pageNumber = 1;
        this.loadVisits();
    }

    prevPage() { this.pageNumber -= 1; this.loadVisits(); }
    nextPage() { this.pageNumber += 1; this.loadVisits(); }

    handleViewAll(event) {
        event.preventDefault();
        this[NavigationMixin.Navigate]({ type: 'standard__objectPage', attributes: { objectApiName: 'Site_Visit__c', actionName: 'list' } });
    }

    rowById(id) { return this.rows.find((r) => r.id === id); }

    handleRowButton(event) {
        const row = this.rowById(event.currentTarget.dataset.id);
        if (!row) return;
        if (row.isOpen) this.openCheckIn(row, null);
        else this.openVisit(row);
    }

    handleViewVisit(event) {
        event.preventDefault();
        const row = this.rowById(event.currentTarget.dataset.id);
        if (row) this.openVisit(row);
    }

    /** Customer name in the list: look the lead up and show its details in the drawer. */
    handleOpenCustomer(event) {
        event.preventDefault();
        const row = this.rowById(event.currentTarget.dataset.id);
        if (!row) return;
        this.term = row.leadNumber || row.phone || '';
        this.runSearch();
    }

    navigateTo(recordId) {
        this[NavigationMixin.Navigate]({ type: 'standard__recordPage', attributes: { recordId, actionName: 'view' } });
    }

    handleOpenRecord(event) {
        event.preventDefault();
        const id = event.currentTarget.dataset.id;
        if (id) this.navigateTo(id);
    }

    // ------------------------------------------------------------------ search (results in the drawer)
    handleTerm(event) {
        this.term = event.target.value;
        if (!this.term) this.resetSearch();
    }

    handleSearchKey(event) {
        if (event.key === 'Enter' && !this.searchDisabled) this.runSearch();
    }

    resetSearch() {
        this.searched = false;
        this.customers = [];
        this.searchMessage = undefined;
    }

    async runSearch() {
        if (this.searchDisabled) return;
        this.resetSearch();
        this.searching = true;
        this.show('search', null);
        try {
            const res = await searchCustomers({ term: this.term.trim(), projectId: this.projectId });
            this.customers = (res.customers || []).map((c) => this.decorateCustomer(c));
            this.searchMessage = res.message;
        } catch (e) {
            this.customers = [];
            this.searchMessage = this.errorText(e);
        } finally {
            this.searched = true;
            this.searching = false;
        }
        // one match: straight to the customer
        if (this.view === 'search' && this.customers.length === 1 && !this.searchMessage) {
            this.activeCustomer = this.customers[0];
            this.show('customer', null);
        }
    }

    handlePickCustomer(event) {
        const c = this.customers.find((x) => x.leadId === event.currentTarget.dataset.id);
        if (!c) return;
        this.activeCustomer = c;
        this.show('customer', 'search');
    }

    // ------------------------------------------------------------------ drawer navigation
    /** Switch the drawer content (opens it when closed). */
    show(view, back) {
        const wasOpen = !!this.view;
        clearTimeout(this.closeTimer);
        this.closing = false;
        this.modalError = undefined;
        this.backView = back;
        this.view = view;
        if (!wasOpen) this.focusPending = true;
        const body = this.template.querySelector('.drawer__body');
        if (body) body.scrollTop = 0;
    }

    goBack() {
        if (this.busy || !this.backView) return;
        const target = this.backView;
        // the screen we return to decides its own Back
        this.show(target, target === 'customer' && this.customers.length > 1 ? 'search' : null);
    }

    closeDrawer() {
        if (this.busy || !this.view || this.closing) return;
        this.closing = true;
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this.closeTimer = setTimeout(() => {
            this.boundDrawer = undefined;
            this.view = undefined;
            this.backView = undefined;
            this.closing = false;
            this.activeVisit = undefined;
            this.activeCustomer = undefined;
            this.qrResult = undefined;
            this.done = undefined;
            this.modalError = undefined;
        }, CLOSE_MS);
    }

    handleOverlay() { this.closeDrawer(); }

    handleSecondary() {
        if (this.cancelLabel === 'Back') this.goBack();
        else this.closeDrawer();
    }

    handlePrimary() {
        if (this.busy) return;
        const c = this.activeCustomer;
        switch (this.view) {
            case 'customer':
                if (c.canCheckIn) this.openCheckIn({ ...c.openVisitRow, customer: c.name, leadNumber: c.leadNumber, leadId: c.leadId }, 'customer');
                else if (c.canCreate) this.openCreate('customer');
                break;
            case 'visit': this.openCheckIn(this.activeVisit, 'visit'); break;
            case 'checkin': this.submitCheckIn(); break;
            case 'create': this.submitCreate(); break;
            case 'walkin': this.submitWalkIn(); break;
            case 'qr': this.scanNext(); break;
            case 'search': this.handleWalkInFromSearch(); break;
            case 'done':
                if (this.done.again === 'qr') this.openQr();
                else if (this.done.again === 'walkin') this.openWalkIn('');
                break;
            default:
        }
    }

    handleExtra() {
        if (this.isVisitView) this.navigateTo(this.activeVisit.id);
        else if (this.isCustomerView) this.openQr();
        else if (this.isDone && this.done.visitId) this.navigateTo(this.done.visitId);
    }

    // ------------------------------------------------------------------ open screens
    openVisit(row) {
        this.activeVisit = row;
        this.show('visit', null);
    }

    openCheckIn(row, back) {
        this.activeVisit = row;
        this.remarks = '';
        this.show('checkin', back);
    }

    openCreate(back) {
        this.remarks = '';
        this.show('create', back);
    }

    async openWalkIn(prefill, back) {
        this.walk = { customerName: '', mobile: prefill || '', email: '', projectId: this.projectId };
        this.assignment = ROUND_ROBIN;
        this.managerId = undefined;
        this.remarks = '';
        this.show('walkin', back || null);
        try {
            this.managers = await getSalesManagers();
        } catch (e) {
            this.modalError = this.errorText(e);
        }
    }

    handleNewWalkIn() { this.openWalkIn(''); }
    handleWalkInFromSearch() { this.openWalkIn(/^[+\d\s-]+$/.test(this.term) ? this.term.trim() : '', 'search'); }

    openQr() {
        this.qrResult = undefined;
        this.show('qr', this.isCustomerView ? 'customer' : null);
    }

    handleRemarks(event) { this.remarks = event.target.value; }
    handleWalkField(event) { this.walk = { ...this.walk, [event.target.dataset.field]: event.target.value }; }
    handleAssignment(event) { this.assignment = event.detail.value; if (!this.isManual) this.managerId = undefined; }
    handleManager(event) { this.managerId = event.detail.value; }

    validInputs() {
        const inputs = [...this.template.querySelectorAll('.drawer__body lightning-input, .drawer__body lightning-textarea, .drawer__body lightning-combobox, .drawer__body lightning-radio-group')];
        return inputs.reduce((ok, el) => el.reportValidity() && ok, true);
    }

    // ------------------------------------------------------------------ server actions
    async submitCheckIn() {
        if (this.busy || !this.validInputs()) return;
        const v = this.activeVisit;
        await this.run(() => manualCheckIn({ visitId: v.id, remarks: this.remarks }), (r) => ({
            heading: 'Site Visit Completed',
            subtitle: `${r.visitName || v.name} · ${v.customer}`,
            title: `${v.customer} is checked in`,
            message: `${r.salesManagerName || 'The Sales Manager'} has been notified.`,
            items: [
                { label: 'Site visit', value: r.visitName || v.name },
                { label: 'Customer', value: v.customer },
                { label: 'Sales Manager', value: r.salesManagerName || v.salesManager },
                { label: 'Completed at', value: this.nowLabel }
            ],
            visitId: r.visitId || v.id
        }));
    }

    async submitCreate() {
        if (this.busy || !this.validInputs()) return;
        const c = this.activeCustomer;
        await this.run(() => createAndCompleteVisit({ leadId: c.leadId, projectId: this.projectId, remarks: this.remarks }), (r) => ({
            heading: c.isRevisit ? 'Re-visit Registered' : 'Site Visit Created',
            subtitle: `${r.visitName} · ${c.name}`,
            title: `Visit ${r.visitName} completed`,
            message: `${r.salesManagerName || 'The Sales Manager'} has been notified.`,
            items: [
                { label: 'Site visit', value: r.visitName },
                { label: 'Visit type', value: c.suggestedVisitType },
                { label: 'Customer', value: `${c.name} (${c.leadNumber})` },
                { label: 'Sales Manager', value: r.salesManagerName }
            ],
            visitId: r.visitId
        }));
    }

    async submitWalkIn() {
        if (this.busy || !this.validInputs()) return;
        const request = { ...this.walk, assignment: this.assignment,
            salesManagerId: this.isManual ? this.managerId : null, remarks: this.remarks };
        const name = this.walk.customerName;
        await this.run(() => registerWalkIn({ request }), (r) => ({
            heading: 'Walk-in Registered',
            subtitle: `${r.leadNumber} · ${name}`,
            title: `${name} is registered`,
            message: `Lead created and the site visit completed. ${r.salesManagerName} has been notified.`,
            items: [
                { label: 'Lead ID', value: r.leadNumber },
                { label: 'Site visit', value: r.visitName },
                { label: 'Sales Manager', value: r.salesManagerName },
                { label: 'Assignment', value: r.assignment }
            ],
            visitId: r.visitId,
            again: 'walkin'
        }));
    }

    /** One server action: double-submit guard, confirmation screen, refresh. */
    async run(call, confirmation) {
        this.busy = true;
        this.modalError = undefined;
        try {
            const r = await call();
            if (r.success) {
                this.done = confirmation(r);
                this.busy = false;
                this.show('done', null);
                this.afterChange();
            } else {
                this.modalError = r.message;
            }
        } catch (e) {
            this.modalError = this.errorText(e);
        } finally {
            this.busy = false;
        }
    }

    afterChange() {
        this.loadContext(true);
        this.resetSearch();
    }

    async handleQrCode(event) {
        if (this.busy) return;
        this.busy = true;
        try {
            const r = await scanQr({ qrText: event.detail.text, scanId: event.detail.scanId });
            if (r.success) {
                this.done = {
                    heading: 'QR Validated',
                    subtitle: r.visitName,
                    title: r.message || 'Visit checked in',
                    message: `${r.salesManagerName || 'The Sales Manager'} has been notified.`,
                    items: [
                        { label: 'Site visit', value: r.visitName },
                        { label: 'Sales Manager', value: r.salesManagerName },
                        { label: 'Checked in at', value: this.nowLabel }
                    ],
                    visitId: r.visitId,
                    again: 'qr'
                };
                this.busy = false;
                this.show('done', null);
                this.afterChange();
            } else {
                this.qrResult = r;
            }
        } catch (e) {
            this.qrResult = { success: false, message: this.errorText(e) };
        } finally {
            this.busy = false;
        }
    }

    scanNext() {
        this.qrResult = undefined;   // a fresh reader (new scan id) is rendered
    }

    // ------------------------------------------------------------------ utils
    toast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    errorText(e) {
        if (!e) return 'Unknown error';
        if (e.body && e.body.message) return e.body.message;
        if (Array.isArray(e.body) && e.body.length) return e.body.map((x) => x.message).join(', ');
        return e.message || 'Unknown error';
    }
}