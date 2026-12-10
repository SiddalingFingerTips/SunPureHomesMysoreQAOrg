@isTest
private class SiteVisitCheckInServiceTest {

    @testSetup
    static void setup() {
        List<User> coordinators = RoundRobinTestData.users(1, 'CiCoord');
        List<User> managers = RoundRobinTestData.users(1, 'CiMgr');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id });
        RoundRobinTestData.pool(RoundRobinService.SALES_MANAGER, new List<Id>{ managers[0].Id });
        insert new Project__c(Name = 'CheckIn Project');
    }

    private static void settings(Integer repeatSeconds) {
        settings(repeatSeconds, 120);
    }

    private static void settings(Integer repeatSeconds, Integer alertMinutes) {
        SiteVisitNotificationService.settingOverride = new Site_Visit_Setting__mdt(
            Active__c = true, Send_Email__c = false, Completed_Status__c = 'Completed',
            Rescheduled_Status__c = 'Rescheduled', Open_Visit_Statuses__c = 'Scheduled,Rescheduled',
            Scan_Repeat_Seconds__c = repeatSeconds, QR_Pass_Template__c = 'SV_QR_Pass',
            Check_Out_Alert_Minutes__c = alertMinutes);
    }

    private class Ctx {
        Site_Visit__c visit;
        String code;
        User owner;
    }

    /** A visit and the code inside its QR (as the customer's email would show it). */
    private static Ctx newVisit(String phone) {
        Project__c p = [SELECT Id FROM Project__c LIMIT 1];
        Lead l = new Lead(LastName = 'Checkin Lead', Company = 'N/A', Primary_Phone_No__c = phone,
                          Project__c = p.Id, LeadSource = 'Website');
        insert l;
        Site_Visit__c v = new Site_Visit__c(Lead__c = l.Id, Project__c = p.Id, Status__c = 'Scheduled',
                                            Scheduled_Date_Time__c = System.now().addMinutes(30));
        Integer before = QrCodeService.issuedTokens.size();
        insert v;
        Ctx c = new Ctx();
        c.code = QrCodeService.issuedTokens[before];
        c.visit = [SELECT Id, OwnerId FROM Site_Visit__c WHERE Id = :v.Id];
        c.owner = [SELECT Id FROM User WHERE Id = :c.visit.OwnerId];
        return c;
    }

    private static Map<String, Object> outcome() {
        return new Map<String, Object>{
            'Visit_Rating__c' => 'Hot', 'Next_Action__c' => 'Follow-up Call',
            'Expected_Closure__c' => 'Within 7 days', 'Customer_Feedback__c' => 'Liked the villa',
            'Site_Visit_Remarks__c' => 'Came with family' };
    }

    private static Site_Visit__c reload(Id id) {
        return [SELECT Status__c, Customer_Check_In__c, Check_Out_Due__c, Completed_By_Scan__c, Scanned_At__c,
                       Completed_Date_Time__c, Visit_Rating__c, Customer_Feedback__c, Site_Visit_Remarks__c, QR_Last_Scan_Id__c
                FROM Site_Visit__c WHERE Id = :id];
    }

    private static Integer logs(String statusCode) {
        return [SELECT COUNT() FROM Integration_Log__c
                WHERE Apex_Class__c LIKE 'SiteVisitCheckInService.%' AND Status_Code__c = :statusCode];
    }

    @isTest
    static void oneScanCompletesTheVisitAndLogsIt() {
        settings(0);
        Ctx c = newVisit('9111100401');
        System.runAs(c.owner) {
            Test.startTest();
            SiteVisitCheckInService.ScanResult r = SiteVisitCheckInService.scan(c.code, 'scan-1');
            Test.stopTest();
            System.assertEquals(SiteVisitCheckInService.STAGE_COMPLETED, r.stage, r.message);
            System.assertEquals(Label.SV_Scan_Visit_Completed, r.message);
            System.assertEquals(true, r.visit.byScan);
            System.assertEquals(true, r.visit.outcomePending, 'outcome entered later');
            System.assert(!r.completionFields.isEmpty(), 'outcome fields from the field set');
        }
        Site_Visit__c v = reload(c.visit.Id);
        System.assertEquals('Completed', v.Status__c);
        System.assertEquals(true, v.Completed_By_Scan__c);
        System.assertNotEquals(null, v.Scanned_At__c);
        System.assertEquals(v.Scanned_At__c, v.Completed_Date_Time__c);
        System.assertEquals(v.Scanned_At__c.addMinutes(120), v.Check_Out_Due__c, 'Outcome Due = scan + setting minutes');
        System.assertEquals(null, v.Visit_Rating__c, 'no outcome at the scan');
        System.assertEquals(1, logs(SiteVisitCheckInService.LOG_SUCCESS), 'SUCCESS log');
    }

    @isTest
    static void retriedScanReturnsTheSameAnswerAndANewScanSaysAlreadyCompleted() {
        settings(0);
        Ctx c = newVisit('9111100402');
        System.runAs(c.owner) {
            SiteVisitCheckInService.scan(c.code, 'scan-1');
            Datetime first = reload(c.visit.Id).Scanned_At__c;
            SiteVisitCheckInService.ScanResult retry = SiteVisitCheckInService.scan(c.code, 'scan-1');
            System.assertEquals(SiteVisitCheckInService.STAGE_COMPLETED, retry.stage, 'same request: same answer');
            SiteVisitCheckInService.ScanResult again = SiteVisitCheckInService.scan(c.code, 'scan-2');
            System.assertEquals(SiteVisitCheckInService.STAGE_ALREADY_COMPLETED, again.stage);
            System.assertEquals(true, again.visit.outcomePending);
            System.assertEquals(first, reload(c.visit.Id).Scanned_At__c, 'nothing changed');
        }
        System.assertEquals(1, logs(SiteVisitCheckInService.LOG_SUCCESS));
        System.assertEquals(1, logs(SiteVisitCheckInService.LOG_REJECTED), 'already completed is logged');
    }

    @isTest
    static void outcomeIsSavedOnceAndThenLocked() {
        settings(0);
        Ctx c = newVisit('9111100403');
        System.runAs(c.owner) {
            SiteVisitCheckInService.scan(c.code, 'scan-1');
            Map<String, Object> partial = new Map<String, Object>{ 'Visit_Rating__c' => 'Hot' };
            SiteVisitCheckInService.ScanResult missing = SiteVisitCheckInService.saveOutcome(c.visit.Id, partial);
            System.assertEquals(SiteVisitCheckInService.STAGE_REJECTED, missing.stage, 'required outcome fields');
            System.assertEquals(null, reload(c.visit.Id).Visit_Rating__c);

            SiteVisitCheckInService.ScanResult saved = SiteVisitCheckInService.saveOutcome(c.visit.Id, outcome());
            System.assertEquals(SiteVisitCheckInService.STAGE_OUTCOME_SAVED, saved.stage, saved.message);
            System.assertEquals(true, saved.visit.outcomeRecorded);

            SiteVisitCheckInService.ScanResult second = SiteVisitCheckInService.saveOutcome(c.visit.Id, outcome());
            System.assertEquals(SiteVisitCheckInService.STAGE_REJECTED, second.stage);
            System.assertEquals(Label.SV_Scan_Outcome_Locked, second.message);
        }
        Site_Visit__c v = reload(c.visit.Id);
        System.assertEquals('Hot', v.Visit_Rating__c);
        System.assertEquals('Liked the villa', v.Customer_Feedback__c);
        System.assertEquals('Came with family', v.Site_Visit_Remarks__c);
        System.assertEquals('Completed', v.Status__c);
    }

    @isTest
    static void outcomeOnlyForVisitsCompletedByScan() {
        settings(0);
        Ctx c = newVisit('9111100404');
        System.runAs(c.owner) {
            SiteVisitCheckInService.ScanResult r = SiteVisitCheckInService.saveOutcome(c.visit.Id, outcome());
            System.assertEquals(SiteVisitCheckInService.STAGE_REJECTED, r.stage, 'open visit: no outcome through the scanner');
        }
        System.assertEquals(null, reload(c.visit.Id).Visit_Rating__c);
    }

    @isTest
    static void failureIsRolledBackReturnedAndLogged() {
        settings(0);
        Ctx c = newVisit('9111100493');
        System.runAs(c.owner) {
            SiteVisitCheckInService.scan(c.code, 'scan-1');
            Map<String, Object> bad = outcome();
            bad.put('Visit_Rating__c', 'Not A Rating');   // not a value of the restricted picklist: the save fails
            SiteVisitCheckInService.ScanResult r = SiteVisitCheckInService.saveOutcome(c.visit.Id, bad);
            System.assertEquals(SiteVisitCheckInService.STAGE_ERROR, r.stage, 'error returned, not thrown');
        }
        Site_Visit__c v = reload(c.visit.Id);
        System.assertEquals(null, v.Visit_Rating__c, 'nothing saved');
        System.assertEquals(null, v.Customer_Feedback__c, 'nothing saved');
        System.assertEquals(1, logs(SiteVisitCheckInService.LOG_ERROR), 'ERROR log kept after the rollback');
        Integration_Log__c log = [SELECT JSON__c FROM Integration_Log__c WHERE Status_Code__c = :SiteVisitCheckInService.LOG_ERROR
                                  AND Apex_Class__c = 'SiteVisitCheckInService.saveOutcome' LIMIT 1];
        System.assert(log.JSON__c.contains('stackTrace'), 'stack trace stored');
    }

    @isTest
    static void noOutcomeDueWhenAlertIsOff() {
        settings(0, 0);
        Ctx c = newVisit('9111100498');
        System.runAs(c.owner) {
            System.assertEquals(SiteVisitCheckInService.STAGE_COMPLETED, SiteVisitCheckInService.scan(c.code, 'off-1').stage);
        }
        Site_Visit__c v = reload(c.visit.Id);
        System.assertEquals(true, v.Completed_By_Scan__c);
        System.assertEquals(null, v.Check_Out_Due__c, 'setting 0 = no outcome reminder');
    }

    @isTest
    static void invalidForeignAndInactiveQrsAreRejected() {
        settings(0);
        // test users get the running (admin) profile, which holds the all-visits permission: switch it off
        SiteVisitCheckInService.allVisitsOverride = false;
        Ctx c = newVisit('9111100405');
        User other = RoundRobinTestData.users(1, 'CiOther')[0];
        System.runAs(other) {
            SiteVisitCheckInService.ScanResult r = SiteVisitCheckInService.scan(c.code, 'x1');
            System.assertEquals(SiteVisitCheckInService.STAGE_REJECTED, r.stage);
            System.assertEquals(null, r.visit, 'no customer details for another manager');
            System.assertEquals('Scheduled', reload(c.visit.Id).Status__c, 'nothing changed');
        }
        System.runAs(c.owner) {
            System.assertEquals(Label.SV_Scan_Invalid, SiteVisitCheckInService.scan('not-a-real-code', 'x2').message);
            System.assertEquals(Label.SV_Scan_Invalid, SiteVisitCheckInService.scan('', 'x3').message);
        }
        update new Site_Visit__c(Id = c.visit.Id, Status__c = 'Cancelled', Cancellation_Reason__c = 'Customer No-Show');
        System.runAs(c.owner) {
            System.assertEquals(SiteVisitCheckInService.STAGE_INACTIVE, SiteVisitCheckInService.scan(c.code, 'x4').stage);
        }
    }

    @isTest
    static void scannerFieldsAndRescheduleAreProtected() {
        settings(0);
        Ctx c = newVisit('9111100406');
        Boolean blocked = false;
        try {
            update new Site_Visit__c(Id = c.visit.Id, Customer_Check_In__c = System.now());
        } catch (DmlException e) {
            blocked = e.getMessage().contains(Label.SV_Scan_Locked_Fields);
        }
        System.assert(blocked, 'manual Check In refused');
        blocked = false;
        try {
            update new Site_Visit__c(Id = c.visit.Id, Check_Out_Due__c = System.now());
        } catch (DmlException e) {
            blocked = e.getMessage().contains(Label.SV_Scan_Locked_Fields);
        }
        System.assert(blocked, 'manual Check-Out Due refused');
        blocked = false;
        try {
            update new Site_Visit__c(Id = c.visit.Id, Completed_By_Scan__c = true);
        } catch (DmlException e) {
            blocked = e.getMessage().contains(Label.SV_Scan_Locked_Fields);
        }
        System.assert(blocked, 'Customer Checked In only by the scanner');

        System.runAs(c.owner) { SiteVisitCheckInService.scan(c.code, 's1'); }
        blocked = false;
        try {
            update new Site_Visit__c(Id = c.visit.Id, Status__c = 'Rescheduled',
                Re_scheduled_Date_Time__c = System.now().addDays(2), Reason_for_Rescheduling__c = 'Customer busy');
        } catch (DmlException e) {
            blocked = e.getMessage().contains(Label.SV_Scan_Reschedule_Blocked);
        }
        System.assert(blocked, 'no reschedule after Check In');
    }

    @isTest
    static void listShowsOnlyMyVisits() {
        settings(0);
        // test users get the running (admin) profile, which holds the all-visits permission: switch it off
        SiteVisitCheckInService.allVisitsOverride = false;
        Ctx c = newVisit('9111100407');
        update new Site_Visit__c(Id = c.visit.Id, Scheduled_Date_Time__c = System.now());
        System.runAs(c.owner) {
            SiteVisitCheckInService.VisitPage pg = SiteVisitCheckInService.myVisits(null, null, null, null, null, '', 1);
            System.assertEquals(1, pg.rows.size(), 'default list shows today');
            System.assertEquals(c.visit.Id, pg.rows[0].id);
            System.assert(!pg.completionFields.isEmpty());
            System.assertEquals(120, pg.checkOutAlertMinutes, 'setting minutes for the list colour');
            System.assertEquals(0, SiteVisitCheckInService.myVisits('zzz-no-match', null, null, null, null, '', 1).rows.size());
            System.assertEquals(0, SiteVisitCheckInService.myVisits(null, null, null, null, null, 'completedToday', 1).rows.size());
            System.assertEquals(0, pg.outcomePendingCount);
            SiteVisitCheckInService.scan(c.code, 'list-1');
            SiteVisitCheckInService.VisitPage pending = SiteVisitCheckInService.myVisits(null, null, null, null, null, 'outcomePending', 1);
            System.assertEquals(1, pending.rows.size(), 'Outcome Pending filter');
            System.assertEquals(1, pending.outcomePendingCount);
            System.assertEquals(true, pending.rows[0].outcomePending);
            System.assertNotEquals(null, pending.rows[0].completedAt);
        }
        // A visit completed by QR cannot be rescheduled (SiteVisitTriggerHandler): the date checks use a second,
        // still open visit of another lead, scheduled for tomorrow.
        Date tomorrow = Date.today().addDays(1);
        Test.startTest();   // second visit: fresh limits (the Site Visit trigger chain is long)
        Ctx later = newVisit('9111100417');
        update new Site_Visit__c(Id = later.visit.Id, Scheduled_Date_Time__c = Datetime.newInstance(tomorrow, Time.newInstance(12, 0, 0, 0)));
        System.runAs(c.owner) {
            List<SiteVisitCheckInService.Visit> today = SiteVisitCheckInService.myVisits(null, null, null, null, null, '', 1).rows;
            System.assertEquals(1, today.size(), 'future visit not in the default (today) list');
            System.assertEquals(c.visit.Id, today[0].id);
            List<SiteVisitCheckInService.Visit> range = SiteVisitCheckInService.myVisits(null, null, null, tomorrow, tomorrow, '', 1).rows;
            System.assertEquals(1, range.size(), 'From / To dates reach other days');
            System.assertEquals(later.visit.Id, range[0].id);
        }
        User other = RoundRobinTestData.users(1, 'CiOther2')[0];
        System.runAs(other) {
            System.assertEquals(0, SiteVisitCheckInService.myVisits(null, null, null, null, null, '', 1).rows.size());
        }
        Test.stopTest();
    }

    @isTest
    static void projectFilterAndAllTime() {
        settings(0);
        Ctx c = newVisit('9111100492');
        Date tomorrow = Date.today().addDays(1);
        update new Site_Visit__c(Id = c.visit.Id, Scheduled_Date_Time__c = Datetime.newInstance(tomorrow, Time.newInstance(12, 0, 0, 0)));
        System.runAs(c.owner) {
            List<SiteVisitCheckInService.Option> projects = SiteVisitCheckInService.projects();
            Boolean found = false;
            for (SiteVisitCheckInService.Option o : projects) if (o.name == 'CheckIn Project') found = true;
            System.assert(found, 'projects for the Project filter');
            System.assertEquals(0, SiteVisitCheckInService.myVisits(null, null, null, null, null, '', 1).rows.size(),
                                'default: today only');
            System.assertEquals(1, SiteVisitCheckInService.myVisits(null, null, null, null, null, 'all', 1).rows.size(),
                                'All Time: no date condition');
        }
    }

    // ---------------------------------------------------------------- Site Visit QR Code card

    @isTest
    static void qrCardStatesFollowTheVisit() {
        settings(0);
        Ctx c = newVisit('9111100408');
        SiteVisitCheckInService.QrPass p = SiteVisitCheckInService.qrPass(c.visit.Id);
        System.assertEquals('ACTIVE', p.state);
        System.assertNotEquals(null, p.imageUrl, 'image link only');

        update new Site_Visit__c(Id = c.visit.Id, Status__c = 'Cancelled', Cancellation_Reason__c = 'Customer No-Show');
        p = SiteVisitCheckInService.qrPass(c.visit.Id);
        System.assertEquals('INACTIVE', p.state);
        System.assertEquals(null, p.imageUrl);
    }

    @isTest
    static void qrCardExpiresAfterCompletion() {
        settings(0);
        Ctx c = newVisit('9111100409');
        System.runAs(c.owner) {
            SiteVisitCheckInService.scan(c.code, 's1');
            SiteVisitCheckInService.QrPass p = SiteVisitCheckInService.qrPass(c.visit.Id);
            System.assertEquals('EXPIRED', p.state);
            System.assertEquals(Label.SV_Scan_Expired, p.message);
            Boolean refused = false;
            try { SiteVisitCheckInService.sendQrPass(c.visit.Id); } catch (AuraHandledException e) { refused = true; }
            System.assert(refused, 'no QR email for a completed visit');
        }
    }

    @isTest
    static void sendQrPassEmailsTheCustomer() {
        settings(0);
        Ctx c = newVisit('9111100410');
        update new Site_Visit__c(Id = c.visit.Id, Email__c = 'customer.qr@example.com');
        Test.startTest();
        try {
            SiteVisitCheckInService.QrPass p = SiteVisitCheckInService.sendQrPass(c.visit.Id);
            System.assert(p.message.contains('cu'), p.message);
        } catch (AuraHandledException e) {
            // org email deliverability off in this sandbox: the send is refused, never silently
            System.assertEquals(Label.SV_QR_Send_Failed, e.getMessage());
        }
        Test.stopTest();
        System.assert(SiteVisitNotificationService.sent.contains('customer:SV_QR_Pass'),
                      'QR pass template used: ' + SiteVisitNotificationService.sent);
    }

    @isTest
    static void sendQrPassNeedsACustomerEmail() {
        settings(0);
        Ctx c = newVisit('9111100411');
        update new Site_Visit__c(Id = c.visit.Id, Email__c = null);
        String msg;
        try { SiteVisitCheckInService.sendQrPass(c.visit.Id); } catch (AuraHandledException e) { msg = e.getMessage(); }
        System.assertEquals(Label.SV_QR_No_Email, msg);
    }

    private static String hashOf(Id visitId) {
        return [SELECT QR_Token_Hash__c FROM Site_Visit__c WHERE Id = :visitId].QR_Token_Hash__c;
    }

    @isTest
    static void generateQrMakesTheMissingQrOnceAndSendsNoEmail() {
        settings(0);
        Ctx c = newVisit('9111100497');
        // QR image could not be made at save
        SiteVisitCheckInService.systemUpdate(new List<Site_Visit__c>{ new Site_Visit__c(Id = c.visit.Id, QR_Code_Image_URL__c = null) });
        System.runAs(c.owner) {
            System.assertEquals('PENDING', SiteVisitCheckInService.qrPass(c.visit.Id).state);
            SiteVisitCheckInService.QrPass p = SiteVisitCheckInService.generateQrPass(c.visit.Id);
            System.assertEquals('ACTIVE', p.state, p.message);
            System.assertEquals(Label.SV_QR_Generated, p.message);
            System.assertNotEquals(null, p.imageUrl);
            String hash = hashOf(c.visit.Id);
            // second click / second user: the existing QR is returned unchanged
            System.assertEquals('ACTIVE', SiteVisitCheckInService.generateQrPass(c.visit.Id).state);
            System.assertEquals(hash, hashOf(c.visit.Id), 'existing QR kept');
        }
        System.assert(!SiteVisitNotificationService.sent.contains('customer:SV_QR_Pass'), 'generate sends no email');
    }

    @isTest
    static void generateQrRefusedForAClosedVisit() {
        settings(0);
        Ctx c = newVisit('9111100496');
        update new Site_Visit__c(Id = c.visit.Id, Status__c = 'Cancelled', Cancellation_Reason__c = 'Customer No-Show');
        String msg;
        System.runAs(c.owner) {
            try { SiteVisitCheckInService.generateQrPass(c.visit.Id); } catch (AuraHandledException e) { msg = e.getMessage(); }
        }
        System.assertNotEquals(null, msg, 'closed visit: no QR');
    }

    @isTest
    static void generateQrNeedsEditAccess() {
        settings(0);
        Ctx c = newVisit('9111100495');
        List<Profile> minimum = [SELECT Id FROM Profile WHERE Name = 'Minimum Access - Salesforce' LIMIT 1];
        if (minimum.isEmpty()) return;
        User u = RoundRobinTestData.users(1, 'CiNoEdit')[0];
        System.runAs(new User(Id = UserInfo.getUserId())) { update new User(Id = u.Id, ProfileId = minimum[0].Id); }
        String msg;
        System.runAs(u) {
            try { SiteVisitCheckInService.generateQrPass(c.visit.Id); } catch (AuraHandledException e) { msg = e.getMessage(); }
        }
        System.assertEquals(Label.SV_QR_No_Edit_Access, msg);
    }

    @isTest
    static void allVisitsPermissionListsAndScansOtherOwnersVisits() {
        settings(0);
        Ctx c = newVisit('9111100494');
        update new Site_Visit__c(Id = c.visit.Id, Scheduled_Date_Time__c = System.now());
        User admin = RoundRobinTestData.users(1, 'CiAllVis')[0];
        SiteVisitCheckInService.allVisitsOverride = true;
        System.runAs(admin) {
            SiteVisitCheckInService.VisitPage pg = SiteVisitCheckInService.myVisits(null, null, null, null, null, '', 1);
            System.assertEquals(true, pg.viewAll);
            Boolean listed = false;
            for (SiteVisitCheckInService.Visit v : pg.rows) {
                if (v.id == c.visit.Id) { listed = true; System.assertNotEquals(null, v.ownerName); }
            }
            System.assert(listed, 'another owner\'s visit is listed');
            System.assertEquals(SiteVisitCheckInService.STAGE_COMPLETED, SiteVisitCheckInService.scan(c.code, 'all-1').stage);
        }
        SiteVisitCheckInService.allVisitsOverride = false;
        User other = RoundRobinTestData.users(1, 'CiNoAll')[0];
        System.runAs(other) {
            System.assertEquals(false, SiteVisitCheckInService.myVisits(null, null, null, null, null, '', 1).viewAll);
            SiteVisitCheckInService.ScanResult r = SiteVisitCheckInService.scan(c.code, 'x-1');
            System.assertEquals(Label.SV_Scan_Not_Assigned, r.message, 'without the permission: own visits only');
        }
    }

    @isTest
    static void emailIsMasked() {
        System.assertEquals('ba****@gmail.com', SiteVisitCheckInService.mask('basava@gmail.com'));
        System.assertEquals('a***@x.com', SiteVisitCheckInService.mask('a@x.com'));
        System.assertEquals(null, SiteVisitCheckInService.mask(null));
    }

    // ================================================================ Update Status button
    private static String isoNow(Integer addDays) {
        return JSON.serialize(System.now().addDays(addDays)).replace('"', '');
    }

    private static List<String> values(List<SiteVisitCheckInService.StatusOption> options) {
        List<String> out = new List<String>();
        for (SiteVisitCheckInService.StatusOption o : options) out.add(o.value);
        return out;
    }

    @isTest
    static void updateStatusFormShowsTheModeAndTheAllowedStatuses() {
        settings(0);
        SiteVisitCheckInService.coordinatorOverride = false;
        Ctx c = newVisit('9111100501');
        System.runAs(c.owner) {
            Test.startTest();
            SiteVisitCheckInService.StatusForm open = SiteVisitCheckInService.updateStatusForm(c.visit.Id);
            System.assertEquals(SiteVisitCheckInService.MODE_OPEN, open.mode);
            System.assertEquals(new List<String>{ 'Completed', Label.PSR_Visit_Cancelled_Status, 'Rescheduled' }, values(open.statuses));
            System.assert(!open.completionFields.isEmpty(), 'outcome fields from the field set');

            SiteVisitCheckInService.coordinatorOverride = true;
            System.assertEquals(new List<String>{ Label.PSR_Visit_Cancelled_Status, 'Rescheduled' },
                values(SiteVisitCheckInService.updateStatusForm(c.visit.Id).statuses), 'a Sales Co-ordinator cannot complete');

            SiteVisitCheckInService.scan(c.code, 'us-1');
            System.assertEquals(SiteVisitCheckInService.MODE_OUTCOME, SiteVisitCheckInService.updateStatusForm(c.visit.Id).mode,
                'completed by QR, outcome pending');
            SiteVisitCheckInService.saveOutcome(c.visit.Id, outcome());
            SiteVisitCheckInService.StatusForm closed = SiteVisitCheckInService.updateStatusForm(c.visit.Id);
            Test.stopTest();
            System.assertEquals(SiteVisitCheckInService.MODE_CLOSED, closed.mode);
            System.assert(closed.statuses.isEmpty());
        }
    }

    @isTest
    static void completedNeedsTheOutcomeThenSaves() {
        settings(0);
        SiteVisitCheckInService.coordinatorOverride = false;
        Ctx c = newVisit('9111100502');
        System.runAs(c.owner) {
            Test.startTest();
            SiteVisitCheckInService.StatusResult missing = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Completed',
                new Map<String, Object>());
            System.assertEquals(SiteVisitCheckInService.STAGE_REJECTED, missing.stage);
            System.assert(missing.message.contains(Schema.SObjectType.Site_Visit__c.fields.Visit_Rating__c.getLabel()), missing.message);
            System.assertEquals('Scheduled', reload(c.visit.Id).Status__c, 'nothing saved');

            SiteVisitCheckInService.StatusResult r = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Completed', outcome());
            Test.stopTest();
            System.assertEquals(SiteVisitCheckInService.STAGE_SAVED, r.stage, r.message);
            System.assertEquals(c.visit.Id, r.recordId);
        }
        Site_Visit__c v = reload(c.visit.Id);
        System.assertEquals('Completed', v.Status__c);
        System.assertNotEquals(null, v.Completed_Date_Time__c, 'defaults to now');
        System.assertEquals('Hot', v.Visit_Rating__c);
        System.assertEquals(false, v.Completed_By_Scan__c, 'not a scan');
        System.assertEquals(1, logs(SiteVisitCheckInService.LOG_SUCCESS));
        System.assertEquals(1, logs(SiteVisitCheckInService.LOG_REJECTED));
    }

    @isTest
    static void coordinatorCannotCompleteAndClosedVisitsAreRefused() {
        settings(0);
        Ctx c = newVisit('9111100503');
        System.runAs(c.owner) {
            Test.startTest();
            SiteVisitCheckInService.coordinatorOverride = true;
            SiteVisitCheckInService.StatusResult r = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Completed', outcome());
            System.assertEquals(SiteVisitCheckInService.STAGE_REJECTED, r.stage);
            System.assertEquals(Label.SV_Update_Status_Not_Allowed, r.message);

            SiteVisitCheckInService.StatusResult cancelled = SiteVisitCheckInService.updateStatus(c.visit.Id,
                Label.PSR_Visit_Cancelled_Status, new Map<String, Object>{ 'Cancellation_Reason__c' => 'Customer No-Show' });
            System.assertEquals(SiteVisitCheckInService.STAGE_SAVED, cancelled.stage, cancelled.message);

            SiteVisitCheckInService.StatusResult again = SiteVisitCheckInService.updateStatus(c.visit.Id,
                'Rescheduled', new Map<String, Object>{ 'Re_scheduled_Date_Time__c' => isoNow(2),
                    'Reason_for_Rescheduling__c' => 'Too late' });
            Test.stopTest();
            System.assertEquals(SiteVisitCheckInService.STAGE_REJECTED, again.stage, 'a cancelled visit is closed');
        }
    }

    @isTest
    static void cancelledNeedsAReasonThenSaves() {
        settings(0);
        SiteVisitCheckInService.coordinatorOverride = false;
        Ctx c = newVisit('9111100504');
        System.runAs(c.owner) {
            Test.startTest();
            SiteVisitCheckInService.StatusResult missing = SiteVisitCheckInService.updateStatus(c.visit.Id,
                Label.PSR_Visit_Cancelled_Status, new Map<String, Object>());
            System.assertEquals(SiteVisitCheckInService.STAGE_REJECTED, missing.stage);
            SiteVisitCheckInService.StatusResult r = SiteVisitCheckInService.updateStatus(c.visit.Id,
                Label.PSR_Visit_Cancelled_Status, new Map<String, Object>{ 'Cancellation_Reason__c' => 'Customer No-Show',
                    'Cancelled_Reason__c' => 'Did not come' });
            Test.stopTest();
            System.assertEquals(SiteVisitCheckInService.STAGE_SAVED, r.stage, r.message);
        }
        Site_Visit__c v = [SELECT Status__c, Cancellation_Reason__c, Cancelled_Date__c, Cancelled_Reason__c
                           FROM Site_Visit__c WHERE Id = :c.visit.Id];
        System.assertEquals(Label.PSR_Visit_Cancelled_Status, v.Status__c);
        System.assertEquals('Customer No-Show', v.Cancellation_Reason__c);
        System.assertEquals(Date.today(), v.Cancelled_Date__c, 'defaults to today');
        System.assertEquals('Did not come', v.Cancelled_Reason__c);
    }

    @isTest
    static void rescheduleCancelsTheVisitAndCreatesTheNewOne() {
        settings(0);
        SiteVisitCheckInService.coordinatorOverride = true;   // a Sales Co-ordinator may reschedule
        Ctx c = newVisit('9111100505');
        Site_Visit__c old = [SELECT Lead__c, Project__c, OwnerId, Visit_Type__c FROM Site_Visit__c WHERE Id = :c.visit.Id];
        SiteVisitCheckInService.StatusResult r;
        System.runAs(c.owner) {
            Test.startTest();
            r = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Rescheduled', new Map<String, Object>{
                'Re_scheduled_Date_Time__c' => isoNow(2), 'Reason_for_Rescheduling__c' => 'Customer travelling' });
            Test.stopTest();
        }
        System.assertEquals(SiteVisitCheckInService.STAGE_RESCHEDULED, r.stage, r.message);
        System.assertNotEquals(c.visit.Id, r.recordId, 'the new visit is opened');
        Site_Visit__c cancelled = [SELECT Status__c, Cancellation_Reason__c, Reason_for_Rescheduling__c
                                   FROM Site_Visit__c WHERE Id = :c.visit.Id];
        System.assertEquals(Label.PSR_Visit_Cancelled_Status, cancelled.Status__c);
        System.assertEquals(Label.SV_Reason_Customer_Postponed, cancelled.Cancellation_Reason__c);
        System.assertEquals('Customer travelling', cancelled.Reason_for_Rescheduling__c);
        Site_Visit__c next = [SELECT Status__c, Lead__c, Project__c, OwnerId, Visit_Type__c, Rescheduled_From__c,
                                     Scheduled_Date_Time__c, Re_scheduled_Date_Time__c
                              FROM Site_Visit__c WHERE Id = :r.recordId];
        System.assertEquals('Rescheduled', next.Status__c);
        System.assertEquals(c.visit.Id, next.Rescheduled_From__c);
        System.assertEquals(old.Lead__c, next.Lead__c);
        System.assertEquals(old.Project__c, next.Project__c);
        System.assertEquals(old.OwnerId, next.OwnerId, 'same owner');
        System.assertEquals(old.Visit_Type__c, next.Visit_Type__c);
        System.assertEquals(next.Scheduled_Date_Time__c, next.Re_scheduled_Date_Time__c);
    }

    @isTest
    static void failedRescheduleRollsBothRecordsBack() {
        settings(0);
        SiteVisitCheckInService.coordinatorOverride = false;
        Ctx c = newVisit('9111100506');
        Id leadId = [SELECT Lead__c FROM Site_Visit__c WHERE Id = :c.visit.Id].Lead__c;
        SiteVisitCheckInService.StatusResult r;
        System.runAs(c.owner) {
            Test.startTest();
            r = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Rescheduled', new Map<String, Object>{
                'Re_scheduled_Date_Time__c' => isoNow(-2), 'Reason_for_Rescheduling__c' => 'Past date' });
            Test.stopTest();
        }
        System.assertEquals(SiteVisitCheckInService.STAGE_ERROR, r.stage, 'a past date is refused (validation rule)');
        System.assertEquals('Scheduled', reload(c.visit.Id).Status__c, 'the visit is not cancelled');
        System.assertEquals(1, [SELECT COUNT() FROM Site_Visit__c WHERE Lead__c = :leadId], 'no new visit');
        System.assertEquals(1, logs(SiteVisitCheckInService.LOG_ERROR), 'ERROR log kept after the rollback');
    }

    // ================================================================ Block and Unit Shown
    // 2026-12-10  Basavaraju H S
    // Inventory is created inside each test (not in @testSetup), so the existing tests keep their only
    // Project ("CheckIn Project", no units) and are not affected by the Unit Shown rule.

    private class InventoryData {
        Project__c apartment;
        Project__c plot;
        Block__c blockA;
        Block__c blockB;
        Block__c plots;
        Unit__c a2;
        Unit__c a10;
        Unit__c b1;
        Unit__c plot7;
        Unit__c plot12;
    }

    /** Apartment project (2 blocks, mixed booking status) and a plot project (one placeholder block). */
    private static InventoryData inventory() {
        InventoryData i = new InventoryData();
        Unit_Price_Setting__mdt apartmentSetting = Unit_Price_Setting__mdt.getInstance('Apartment');
        i.apartment = new Project__c(Name = 'Inv Apartment', Property_Type__c = apartmentSetting.Property_Type__c);
        i.plot = new Project__c(Name = 'Inv Plots');   // no Property Type: read from its units (Plot)
        insert new List<Project__c>{ i.apartment, i.plot };
        i.blockA = new Block__c(Name = 'Inv Block A', Project__c = i.apartment.Id);
        i.blockB = new Block__c(Name = 'Inv Block B', Project__c = i.apartment.Id);
        i.plots = new Block__c(Name = 'Inv Plots Block', Project__c = i.plot.Id);
        insert new List<Block__c>{ i.blockA, i.blockB, i.plots };
        Floor__c fa = new Floor__c(Name = 'A 1st', Block__c = i.blockA.Id);
        Floor__c fb = new Floor__c(Name = 'B 1st', Block__c = i.blockB.Id);
        Floor__c fp = new Floor__c(Name = 'Ground', Block__c = i.plots.Id);
        insert new List<Floor__c>{ fa, fb, fp };
        String available = Label.Inventory_Available_Status;
        i.a10 = new Unit__c(Name = 'A10', Floor__c = fa.Id, Project_Type__c = 'Apartment', Booking_Status__c = 'Booked',
                            Basic_Value__c = 5000000, SBA_sft__c = 1200, Carpet_Area__c = 900, UDS_sft__c = 400);
        i.a2 = new Unit__c(Name = 'A2', Floor__c = fa.Id, Project_Type__c = 'Apartment', Booking_Status__c = available,
                           Basic_Value__c = 5000000, SBA_sft__c = 1200, Carpet_Area__c = 900, UDS_sft__c = 400);
        i.b1 = new Unit__c(Name = 'B1', Floor__c = fb.Id, Project_Type__c = 'Apartment', Booking_Status__c = available,
                           Basic_Value__c = 5000000, SBA_sft__c = 1200, Carpet_Area__c = 900, UDS_sft__c = 400);
        i.plot12 = new Unit__c(Name = '12', Floor__c = fp.Id, Project_Type__c = 'Plot', Booking_Status__c = available,
                               Area_sqm__c = 200, Basic_Value__c = 4000);
        i.plot7 = new Unit__c(Name = '7', Floor__c = fp.Id, Project_Type__c = 'Plot', Booking_Status__c = available,
                              Area_sqm__c = 150, Basic_Value__c = 4000);
        insert new List<Unit__c>{ i.a10, i.a2, i.b1, i.plot12, i.plot7 };
        return i;
    }

    /** A visit (with its QR code) of the given Project, as newVisit makes it. */
    private static Ctx visitFor(Id projectId, String phone) {
        Lead l = new Lead(LastName = 'Inventory Lead', Company = 'N/A', Primary_Phone_No__c = phone,
                          Project__c = projectId, LeadSource = 'Website');
        insert l;
        Site_Visit__c v = new Site_Visit__c(Lead__c = l.Id, Project__c = projectId, Status__c = 'Scheduled',
                                            Scheduled_Date_Time__c = System.now().addMinutes(30));
        Integer before = QrCodeService.issuedTokens.size();
        insert v;
        Ctx c = new Ctx();
        c.code = QrCodeService.issuedTokens[before];
        c.visit = [SELECT Id, OwnerId FROM Site_Visit__c WHERE Id = :v.Id];
        c.owner = [SELECT Id FROM User WHERE Id = :c.visit.OwnerId];
        return c;
    }

    /** The outcome values plus a Block / Unit Shown choice. */
    private static Map<String, Object> outcomeWith(Id blockId, Id unitId) {
        Map<String, Object> values = outcome();
        values.put('Block__c', blockId == null ? null : String.valueOf(blockId));
        values.put('Unit_Shown__c', unitId == null ? null : String.valueOf(unitId));
        return values;
    }

    private static Site_Visit__c inventoryOf(Id visitId) {
        return [SELECT Status__c, Visit_Rating__c, Block__c, Unit_Shown__c FROM Site_Visit__c WHERE Id = :visitId];
    }

    private static String bookingLabel(String value) {
        for (Schema.PicklistEntry e : Unit__c.Booking_Status__c.getDescribe().getPicklistValues()) {
            if (e.getValue() == value) return e.getLabel();
        }
        return value;
    }

    /** @description Apartment: only the Project's blocks; units of the chosen block, every status, 2 before 10. */
    @isTest
    static void apartmentListsTheProjectBlocksThenTheBlockUnits() {
        settings(0);
        InventoryData inv = inventory();
        Ctx c = visitFor(inv.apartment.Id, '9111100601');
        System.runAs(c.owner) {
            Test.startTest();
            SiteVisitCheckInService.InventoryForm f = SiteVisitCheckInService.visitInventory(c.visit.Id);
            List<SiteVisitCheckInService.StatusOption> units = SiteVisitCheckInService.visitUnits(c.visit.Id, inv.blockA.Id);
            String refused;
            try {
                SiteVisitCheckInService.visitUnits(c.visit.Id, inv.plots.Id);
            } catch (AuraHandledException e) {
                refused = e.getMessage();
            }
            Test.stopTest();

            Assert.isTrue(f.needsBlock, 'apartment: the Block is chosen first');
            Assert.isTrue(f.unitRequired, 'the Project has units');
            Assert.areEqual(new List<String>{ 'Inv Block A', 'Inv Block B' }, labels(f.blocks), 'only this Project\'s blocks');
            Assert.isTrue(f.units.isEmpty(), 'no units before a Block is chosen');
            Assert.areEqual(Schema.SObjectType.Site_Visit__c.fields.Unit_Shown__c.getLabel(), f.unitLabel);

            Assert.areEqual(2, units.size(), 'units of Block A only');
            Assert.areEqual(String.valueOf(inv.a2.Id), units[0].value, 'natural order: A2 before A10');
            Assert.isTrue(units[0].label.startsWith('A2 · A 1st'), units[0].label);
            Assert.isTrue(units[1].label.contains('(' + bookingLabel('Booked') + ')'), 'booked units are listed too: ' + units[1].label);
            Assert.areEqual(Label.SV_Inventory_Invalid_Unit, refused, 'a block of another Project is refused');
        }
    }

    /** @description Completed (Update Status): Unit Shown is mandatory, invalid pairs are refused, a valid pair is saved. */
    @isTest
    static void completedNeedsAValidBlockAndUnitThenSavesThem() {
        settings(0);
        SiteVisitCheckInService.coordinatorOverride = false;
        InventoryData inv = inventory();
        Ctx c = visitFor(inv.apartment.Id, '9111100602');
        System.runAs(c.owner) {
            Test.startTest();
            SiteVisitCheckInService.StatusResult noUnit = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Completed', outcome());
            SiteVisitCheckInService.StatusResult otherBlock = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Completed',
                outcomeWith(inv.blockA.Id, inv.b1.Id));
            SiteVisitCheckInService.StatusResult otherProject = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Completed',
                outcomeWith(inv.plots.Id, inv.plot7.Id));
            SiteVisitCheckInService.StatusResult noBlock = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Completed',
                outcomeWith(null, inv.a2.Id));
            Assert.areEqual('Scheduled', inventoryOf(c.visit.Id).Status__c, 'nothing saved while the choice is invalid');

            SiteVisitCheckInService.StatusResult saved = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Completed',
                outcomeWith(inv.blockA.Id, inv.a2.Id));
            SiteVisitCheckInService.InventoryForm again = SiteVisitCheckInService.visitInventory(c.visit.Id);
            Test.stopTest();

            Assert.areEqual(SiteVisitCheckInService.STAGE_REJECTED, noUnit.stage);
            Assert.areEqual(Label.SV_Inventory_Unit_Required, noUnit.message);
            Assert.areEqual(Label.SV_Inventory_Invalid_Unit, otherBlock.message, 'unit of another block');
            Assert.areEqual(Label.SV_Inventory_Invalid_Unit, otherProject.message, 'unit of another project');
            Assert.areEqual(Label.SV_Inventory_Invalid_Unit, noBlock.message, 'apartment without a block');
            Assert.areEqual(SiteVisitCheckInService.STAGE_SAVED, saved.stage, saved.message);
            Assert.areEqual(inv.blockA.Id, again.blockId, 'saved Block shown again');
            Assert.areEqual(inv.a2.Id, again.unitId, 'saved Unit shown again');
            Assert.areEqual(2, again.units.size(), 'units of the saved Block loaded');
        }
        Site_Visit__c v = inventoryOf(c.visit.Id);
        Assert.areEqual('Completed', v.Status__c);
        Assert.areEqual(inv.blockA.Id, v.Block__c);
        Assert.areEqual(inv.a2.Id, v.Unit_Shown__c);
        Assert.areEqual(4, logs(SiteVisitCheckInService.LOG_REJECTED), 'every refusal is logged');
    }

    /** @description Outcome after a QR scan (plots): no Block to choose, the Block is taken from the Unit. */
    @isTest
    static void outcomeAfterScanTakesTheBlockFromThePlot() {
        settings(0);
        InventoryData inv = inventory();
        Ctx c = visitFor(inv.plot.Id, '9111100603');
        System.runAs(c.owner) {
            Test.startTest();
            SiteVisitCheckInService.scan(c.code, 'inv-scan-1');
            SiteVisitCheckInService.InventoryForm f = SiteVisitCheckInService.visitInventory(c.visit.Id);
            SiteVisitCheckInService.ScanResult noUnit = SiteVisitCheckInService.saveOutcome(c.visit.Id, outcome());
            Assert.isNull(inventoryOf(c.visit.Id).Visit_Rating__c, 'outcome not saved without the Unit');
            SiteVisitCheckInService.ScanResult saved = SiteVisitCheckInService.saveOutcome(c.visit.Id,
                outcomeWith(null, inv.plot7.Id));
            Test.stopTest();

            Assert.isFalse(f.needsBlock, 'plots: no Block to choose');
            Assert.isTrue(f.blocks.isEmpty());
            Assert.areEqual(new List<String>{ String.valueOf(inv.plot7.Id), String.valueOf(inv.plot12.Id) }, values(f.units),
                'units of the Project, 7 before 12');
            Assert.areEqual(SiteVisitCheckInService.STAGE_REJECTED, noUnit.stage);
            Assert.areEqual(Label.SV_Inventory_Unit_Required, noUnit.message);
            Assert.areEqual(SiteVisitCheckInService.STAGE_OUTCOME_SAVED, saved.stage, saved.message);
        }
        Site_Visit__c v = inventoryOf(c.visit.Id);
        Assert.areEqual('Hot', v.Visit_Rating__c);
        Assert.areEqual(inv.plot7.Id, v.Unit_Shown__c);
        Assert.areEqual(inv.plots.Id, v.Block__c, 'Block taken from the plot');
    }

    /** @description Cancelled and Rescheduled do not ask for a Block or Unit. */
    @isTest
    static void cancelAndRescheduleIgnoreBlockAndUnit() {
        settings(0);
        SiteVisitCheckInService.coordinatorOverride = false;
        InventoryData inv = inventory();
        Ctx c = visitFor(inv.apartment.Id, '9111100604');
        System.runAs(c.owner) {
            Test.startTest();
            SiteVisitCheckInService.StatusResult cancelled = SiteVisitCheckInService.updateStatus(c.visit.Id,
                Label.PSR_Visit_Cancelled_Status, new Map<String, Object>{ 'Cancellation_Reason__c' => 'Customer No-Show',
                    'Unit_Shown__c' => String.valueOf(inv.plot7.Id) });
            Test.stopTest();
            Assert.areEqual(SiteVisitCheckInService.STAGE_SAVED, cancelled.stage, cancelled.message);
        }
        Site_Visit__c v = inventoryOf(c.visit.Id);
        Assert.areEqual(Label.PSR_Visit_Cancelled_Status, v.Status__c);
        Assert.isNull(v.Unit_Shown__c, 'Block / Unit are only taken with a completion');
        Assert.isNull(v.Block__c);
    }

    /** @description A Project without units, or a visit without a Project, is not blocked. */
    @isTest
    static void noUnitsOrNoProjectDoNotBlockTheCompletion() {
        settings(0);
        SiteVisitCheckInService.coordinatorOverride = false;
        Ctx c = newVisit('9111100605');   // "CheckIn Project": no units (made before the inventory projects exist)
        InventoryData inv = inventory();
        Ctx noProject = visitFor(inv.apartment.Id, '9111100606');
        update new Site_Visit__c(Id = noProject.visit.Id, Project__c = null);
        System.runAs(c.owner) {
            Test.startTest();
            SiteVisitCheckInService.InventoryForm f = SiteVisitCheckInService.visitInventory(c.visit.Id);
            SiteVisitCheckInService.StatusResult r = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Completed', outcome());
            Test.stopTest();
            Assert.isFalse(f.unitRequired);
            Assert.areEqual(Label.SV_Inventory_No_Units, f.message);
            Assert.areEqual(SiteVisitCheckInService.STAGE_SAVED, r.stage, r.message);
        }
        SiteVisitCheckInService.InventoryForm none = SiteVisitCheckInService.visitInventory(noProject.visit.Id);
        Assert.areEqual(Label.SV_Inventory_No_Project, none.message);
        Assert.isNull(SiteVisitCheckInService.applyInventory(null, new Map<String, Object>(), new Site_Visit__c()),
            'no Project: nothing required');
        Assert.areEqual(Label.SV_Inventory_Invalid_Unit, SiteVisitCheckInService.applyInventory(null,
            new Map<String, Object>{ 'unit_shown__c' => String.valueOf(inv.a2.Id) }, new Site_Visit__c()),
            'no Project: a Unit cannot be checked, so it is refused');
        String notAnId;
        try {
            SiteVisitCheckInService.applyInventory(inv.apartment.Id,
                new Map<String, Object>{ 'unit_shown__c' => 'not-an-id' }, new Site_Visit__c());
        } catch (SiteVisitCheckInService.ScannerException e) {
            notAnId = e.getMessage();
        }
        Assert.areEqual(Label.SV_Inventory_Invalid_Unit, notAnId, 'a value that is not an Id is refused');
    }

    private static List<String> labels(List<SiteVisitCheckInService.StatusOption> options) {
        List<String> out = new List<String>();
        for (SiteVisitCheckInService.StatusOption o : options) out.add(o.label);
        return out;
    }

    // ================================================================ Next Action: Follow-Up / Re-visit
    // 2026-12-10  Basavaraju H S
    // Follow-up Call plans a Follow-Up for the visit owner (optional date), Re-visit creates the next site visit
    // (required date); both are checked before the visit is saved and rolled back with it on a failure.

    /** Site Visit Setting with the follow-up and new-visit defaults the Next Action uses. */
    private static void nextActionSettings() {
        SiteVisitNotificationService.settingOverride = new Site_Visit_Setting__mdt(
            Active__c = true, Send_Email__c = false, Completed_Status__c = 'Completed',
            Rescheduled_Status__c = 'Rescheduled', Open_Visit_Statuses__c = 'Scheduled,Rescheduled',
            Scan_Repeat_Seconds__c = 0, QR_Pass_Template__c = 'SV_QR_Pass', Check_Out_Alert_Minutes__c = 120,
            New_Visit_Status__c = 'Scheduled', First_Visit_Type__c = 'First Visit', Revisit_Type__c = 'Revisit',
            One_Open_Visit_Per_Lead__c = true, Follow_Up_Status__c = 'Planned', Follow_Up_Type__c = 'Call');
        SiteVisitCheckInService.coordinatorOverride = false;
    }

    /** A whole-minute date-time some days ahead (or back), and the ISO text the screens send for it. */
    private static Datetime minuteAt(Integer addDays) {
        return Datetime.newInstance(Date.today().addDays(addDays), Time.newInstance(11, 0, 0, 0));
    }

    private static String iso(Datetime value) {
        return JSON.serialize(value).replace('"', '');
    }

    private static Map<String, Object> nextAction(String action, String key, Object value) {
        Map<String, Object> m = outcome();
        m.put('Next_Action__c', action);
        if (key != null) m.put(key, value);
        return m;
    }

    @isTest
    static void followUpCallOutcomePlansAFollowUpForTheVisitOwner() {
        nextActionSettings();
        Ctx c = newVisit('9111100701');
        Site_Visit__c visit = [SELECT Name, Lead__c, Project__c, OwnerId FROM Site_Visit__c WHERE Id = :c.visit.Id];
        Datetime at = minuteAt(1);
        Map<String, Object> values = nextAction(Label.SV_Next_Action_Follow_Up, 'nextFollowUp', iso(at));
        values.put('followUpSubject', 'Call after the family discussion');
        SiteVisitCheckInService.ScanResult r;
        System.runAs(c.owner) {
            SiteVisitCheckInService.scan(c.code, 'na-1');
            Test.startTest();
            r = SiteVisitCheckInService.saveOutcome(c.visit.Id, values);
            Test.stopTest();
        }
        Assert.areEqual(SiteVisitCheckInService.STAGE_OUTCOME_SAVED, r.stage, r.message);
        List<Follow_Up__c> planned = [SELECT OwnerId, Lead__c, Project__c, Scheduled_Date__c, Status__c, Follow_Up_Type__c,
                                             Subject__c, Remarks__c
                                      FROM Follow_Up__c WHERE Site_Visit__c = :c.visit.Id
                                      AND Subject__c = 'Call after the family discussion'];
        Assert.areEqual(1, planned.size(), 'one follow-up for the visit');
        Assert.areEqual(visit.OwnerId, planned[0].OwnerId, 'owned by the visit owner');
        Assert.areEqual(visit.Lead__c, planned[0].Lead__c);
        Assert.areEqual(visit.Project__c, planned[0].Project__c);
        Assert.areEqual(at, planned[0].Scheduled_Date__c);
        Assert.areEqual('Planned', planned[0].Status__c);
        Assert.areEqual('Call', planned[0].Follow_Up_Type__c);
        Assert.areEqual(String.format(Label.SV_Next_Action_Follow_Up_Remarks, new List<Object>{ visit.Name }), planned[0].Remarks__c);
    }

    @isTest
    static void followUpCallMovesThePlannedFollowUpOfTheVisit() {
        nextActionSettings();
        Ctx c = newVisit('9111100702');
        Site_Visit__c visit = [SELECT Lead__c, OwnerId FROM Site_Visit__c WHERE Id = :c.visit.Id];
        Follow_Up__c existing = new Follow_Up__c(Site_Visit__c = c.visit.Id, Lead__c = visit.Lead__c, Status__c = 'Planned',
            Scheduled_Date__c = System.now().addHours(3), Subject__c = 'Planned earlier');
        insert existing;
        Integer before = [SELECT COUNT() FROM Follow_Up__c WHERE Site_Visit__c = :c.visit.Id];
        Datetime at = minuteAt(2);
        SiteVisitCheckInService.StatusResult r;
        System.runAs(c.owner) {
            Test.startTest();
            r = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Completed',
                nextAction(Label.SV_Next_Action_Follow_Up, 'nextFollowUp', iso(at)));
            Test.stopTest();
        }
        Assert.areEqual(SiteVisitCheckInService.STAGE_SAVED, r.stage, r.message);
        Assert.areEqual(before, [SELECT COUNT() FROM Follow_Up__c WHERE Site_Visit__c = :c.visit.Id], 'moved, not duplicated');
        Follow_Up__c moved = [SELECT Scheduled_Date__c, Subject__c, OwnerId FROM Follow_Up__c WHERE Id = :existing.Id];
        Assert.areEqual(at, moved.Scheduled_Date__c);
        Assert.areEqual('Planned earlier', moved.Subject__c, 'no subject typed: the subject is kept');
        Assert.areEqual(visit.OwnerId, moved.OwnerId);
    }

    @isTest
    static void followUpDateIsOptionalButMustBeAValidFutureDate() {
        nextActionSettings();
        Ctx c = newVisit('9111100703');
        String remarks = String.format(Label.SV_Next_Action_Follow_Up_Remarks,
            new List<Object>{ [SELECT Name FROM Site_Visit__c WHERE Id = :c.visit.Id].Name });
        SiteVisitCheckInService.StatusResult past;
        SiteVisitCheckInService.StatusResult invalid;
        SiteVisitCheckInService.StatusResult none;
        System.runAs(c.owner) {
            Test.startTest();
            past = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Completed',
                nextAction(Label.SV_Next_Action_Follow_Up, 'nextFollowUp', iso(minuteAt(-1))));
            invalid = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Completed',
                nextAction(Label.SV_Next_Action_Follow_Up, 'nextFollowUp', 'not-a-date'));
            Assert.areEqual('Scheduled', reload(c.visit.Id).Status__c, 'nothing saved');
            none = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Completed',
                nextAction(Label.SV_Next_Action_Follow_Up, null, null));
            Test.stopTest();
        }
        Assert.areEqual(SiteVisitCheckInService.STAGE_REJECTED, past.stage);
        Assert.areEqual(Label.Call_Outcome_Follow_Up_Past, past.message);
        Assert.areEqual(SiteVisitCheckInService.STAGE_REJECTED, invalid.stage);
        Assert.areEqual(Label.Call_Outcome_Follow_Up_Required, invalid.message);
        Assert.areEqual(SiteVisitCheckInService.STAGE_SAVED, none.stage, none.message);
        Assert.areEqual('Completed', reload(c.visit.Id).Status__c);
        Assert.areEqual(0, [SELECT COUNT() FROM Follow_Up__c WHERE Site_Visit__c = :c.visit.Id AND Remarks__c = :remarks],
            'no date: no follow-up');
        Assert.areEqual(2, logs(SiteVisitCheckInService.LOG_REJECTED));
    }

    @isTest
    static void revisitNeedsAFutureDateThenCreatesTheNextVisit() {
        nextActionSettings();
        Ctx c = newVisit('9111100704');
        Site_Visit__c visit = [SELECT Lead__c, Project__c FROM Site_Visit__c WHERE Id = :c.visit.Id];
        Datetime at = minuteAt(3);
        SiteVisitCheckInService.ScanResult missing;
        SiteVisitCheckInService.ScanResult past;
        SiteVisitCheckInService.ScanResult saved;
        System.runAs(c.owner) {
            SiteVisitCheckInService.scan(c.code, 'na-4');
            Test.startTest();
            missing = SiteVisitCheckInService.saveOutcome(c.visit.Id, nextAction(Label.SV_Next_Action_Revisit, null, null));
            past = SiteVisitCheckInService.saveOutcome(c.visit.Id,
                nextAction(Label.SV_Next_Action_Revisit, 'siteVisitAt', iso(minuteAt(-1))));
            saved = SiteVisitCheckInService.saveOutcome(c.visit.Id,
                nextAction(Label.SV_Next_Action_Revisit, 'siteVisitAt', iso(at)));
            Test.stopTest();
        }
        Assert.areEqual(Label.Call_Outcome_Site_Visit_Required, missing.message);
        Assert.areEqual(Label.Call_Outcome_Site_Visit_Past, past.message);
        Assert.areEqual(SiteVisitCheckInService.STAGE_OUTCOME_SAVED, saved.stage, saved.message);
        List<Site_Visit__c> next = [SELECT Lead__c, Project__c, Status__c, Visit_Type__c, Scheduled_Date_Time__c
                                    FROM Site_Visit__c WHERE Lead__c = :visit.Lead__c AND Id != :c.visit.Id];
        Assert.areEqual(1, next.size(), 'the re-visit is created');
        Assert.areEqual(visit.Project__c, next[0].Project__c);
        Assert.areEqual(at, next[0].Scheduled_Date_Time__c);
        Assert.areEqual('Scheduled', next[0].Status__c);
        Assert.areEqual('Revisit', next[0].Visit_Type__c);
    }

    @isTest
    static void failedRevisitRollsTheCompletionBack() {
        nextActionSettings();
        Ctx c = newVisit('9111100705');
        Site_Visit__c visit = [SELECT Lead__c, Project__c FROM Site_Visit__c WHERE Id = :c.visit.Id];
        insert new Site_Visit__c(Lead__c = visit.Lead__c, Project__c = visit.Project__c, Status__c = 'Scheduled',
                                 Scheduled_Date_Time__c = System.now().addDays(5));
        SiteVisitDefaultService.enforceInTests = true;   // the other open visit blocks the re-visit
        SiteVisitCheckInService.StatusResult r;
        System.runAs(c.owner) {
            Test.startTest();
            r = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Completed',
                nextAction(Label.SV_Next_Action_Revisit, 'siteVisitAt', iso(minuteAt(4))));
            Test.stopTest();
        }
        Assert.areEqual(SiteVisitCheckInService.STAGE_ERROR, r.stage, 'one open visit per Lead');
        Assert.areEqual('Scheduled', reload(c.visit.Id).Status__c, 'the completion is rolled back');
        Assert.areEqual(2, [SELECT COUNT() FROM Site_Visit__c WHERE Lead__c = :visit.Lead__c], 'no re-visit');
        Assert.areEqual(1, logs(SiteVisitCheckInService.LOG_ERROR));
    }

    @isTest
    static void rescheduleIgnoresTheNextAction() {
        nextActionSettings();
        Ctx c = newVisit('9111100706');
        Id leadId = [SELECT Lead__c FROM Site_Visit__c WHERE Id = :c.visit.Id].Lead__c;
        SiteVisitCheckInService.StatusResult r;
        System.runAs(c.owner) {
            Test.startTest();
            r = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Rescheduled', new Map<String, Object>{
                'Re_scheduled_Date_Time__c' => isoNow(2), 'Reason_for_Rescheduling__c' => 'Customer travelling',
                'Next_Action__c' => Label.SV_Next_Action_Revisit });
            Test.stopTest();
        }
        Assert.areEqual(SiteVisitCheckInService.STAGE_RESCHEDULED, r.stage, r.message);
        Assert.areEqual(2, [SELECT COUNT() FROM Site_Visit__c WHERE Lead__c = :leadId], 'only the rescheduled visit is added');
    }

    // 2026-12-11  Basavaraju H S: Completed Date & Time in the future is refused (Update Status, Completed)
    @isTest
    static void futureCompletedDateIsRefused() {
        nextActionSettings();
        Ctx c = newVisit('9111100707');
        Map<String, Object> values = outcome();
        values.put('Completed_Date_Time__c', isoNow(1));
        SiteVisitCheckInService.StatusResult r;
        System.runAs(c.owner) {
            Test.startTest();
            r = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Completed', values);
            Test.stopTest();
        }
        Assert.areEqual(SiteVisitCheckInService.STAGE_REJECTED, r.stage);
        Assert.areEqual(Label.SV_Completed_Date_Future, r.message);
        Site_Visit__c v = reload(c.visit.Id);
        Assert.areEqual('Scheduled', v.Status__c, 'nothing saved');
        Assert.isNull(v.Completed_Date_Time__c);
        Assert.areEqual(1, logs(SiteVisitCheckInService.LOG_REJECTED));
    }

    // ================================================================ Next Action: any Project
    // 2026-12-11  Basavaraju H S
    // The Follow-Up / re-visit can be for any project the user can see (followUpProject / visitProject);
    // blank = the visit's project; an unknown project is refused before anything is saved.

    /** A second project, inserted after newVisit (which takes the first one). */
    private static Project__c otherProject() {
        Project__c p = new Project__c(Name = 'Next Action Other Project');
        insert p;
        return p;
    }

    @isTest
    static void revisitCanBeBookedForAnotherProject() {
        nextActionSettings();
        Ctx c = newVisit('9111100708');
        Site_Visit__c visit = [SELECT Lead__c, Project__c FROM Site_Visit__c WHERE Id = :c.visit.Id];
        Project__c other = otherProject();
        Datetime at = minuteAt(3);
        Map<String, Object> values = nextAction(Label.SV_Next_Action_Revisit, 'siteVisitAt', iso(at));
        values.put('visitProject', other.Id);
        SiteVisitCheckInService.StatusResult r;
        System.runAs(c.owner) {
            Test.startTest();
            r = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Completed', values);
            Test.stopTest();
        }
        Assert.areEqual(SiteVisitCheckInService.STAGE_SAVED, r.stage, r.message);
        List<Site_Visit__c> next = [SELECT Project__c, Opportunity__c, Visit_Type__c, Scheduled_Date_Time__c
                                    FROM Site_Visit__c WHERE Lead__c = :visit.Lead__c AND Id != :c.visit.Id];
        Assert.areEqual(1, next.size(), 'the re-visit is created');
        Assert.areEqual(other.Id, next[0].Project__c, 'the chosen project');
        Assert.areEqual(at, next[0].Scheduled_Date_Time__c);
        // Visit Type and Opportunity are per Lead (LeadOpportunityService.dealKey), whatever the project
        Assert.areEqual('Revisit', next[0].Visit_Type__c, 'Visit Type is counted per Lead (LeadOpportunityService.dealKey)');
        Assert.areEqual([SELECT Opportunity__c FROM Site_Visit__c WHERE Id = :c.visit.Id].Opportunity__c,
            next[0].Opportunity__c, 'the Lead\'s Opportunity is kept');
    }

    @isTest
    static void followUpCanBeForAnotherProject() {
        nextActionSettings();
        Ctx c = newVisit('9111100709');
        Site_Visit__c visit = [SELECT OwnerId FROM Site_Visit__c WHERE Id = :c.visit.Id];
        Project__c other = otherProject();
        Map<String, Object> values = nextAction(Label.SV_Next_Action_Follow_Up, 'nextFollowUp', iso(minuteAt(1)));
        values.put('followUpSubject', 'Show the other project');
        values.put('followUpProject', other.Id);
        SiteVisitCheckInService.StatusResult r;
        System.runAs(c.owner) {
            Test.startTest();
            r = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Completed', values);
            Test.stopTest();
        }
        Assert.areEqual(SiteVisitCheckInService.STAGE_SAVED, r.stage, r.message);
        List<Follow_Up__c> planned = [SELECT Project__c, OwnerId FROM Follow_Up__c
                                      WHERE Site_Visit__c = :c.visit.Id AND Subject__c = 'Show the other project'];
        Assert.areEqual(1, planned.size(), 'one follow-up');
        Assert.areEqual(other.Id, planned[0].Project__c, 'the chosen project');
        Assert.areEqual(visit.OwnerId, planned[0].OwnerId, 'owned by the visit owner');
    }

    @isTest
    static void unknownNextActionProjectIsRefused() {
        nextActionSettings();
        Ctx c = newVisit('9111100710');
        Id leadId = [SELECT Lead__c FROM Site_Visit__c WHERE Id = :c.visit.Id].Lead__c;
        Map<String, Object> notAProject = nextAction(Label.SV_Next_Action_Revisit, 'siteVisitAt', iso(minuteAt(3)));
        notAProject.put('visitProject', leadId);
        Map<String, Object> notAnId = nextAction(Label.SV_Next_Action_Follow_Up, 'nextFollowUp', iso(minuteAt(1)));
        notAnId.put('followUpProject', 'not-an-id');
        SiteVisitCheckInService.StatusResult revisit;
        SiteVisitCheckInService.StatusResult followUp;
        System.runAs(c.owner) {
            Test.startTest();
            revisit = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Completed', notAProject);
            followUp = SiteVisitCheckInService.updateStatus(c.visit.Id, 'Completed', notAnId);
            Test.stopTest();
        }
        Assert.areEqual(SiteVisitCheckInService.STAGE_REJECTED, revisit.stage);
        Assert.areEqual(Label.SV_Next_Action_Project_Required, revisit.message);
        Assert.areEqual(SiteVisitCheckInService.STAGE_REJECTED, followUp.stage);
        Assert.areEqual(Label.SV_Next_Action_Project_Required, followUp.message);
        Assert.areEqual('Scheduled', reload(c.visit.Id).Status__c, 'nothing saved');
        Assert.areEqual(1, [SELECT COUNT() FROM Site_Visit__c WHERE Lead__c = :leadId], 'no re-visit');
        Assert.areEqual(2, logs(SiteVisitCheckInService.LOG_REJECTED));
    }
}