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
}