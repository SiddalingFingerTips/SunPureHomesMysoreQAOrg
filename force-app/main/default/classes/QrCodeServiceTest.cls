/**
 * @description  Tests for QrCodeService: QR encoder and PNG output (byte-for-byte against a reference that was
 *               decoded with the scanners' jsQR), visit QR life cycle (create, clone, regenerate, reschedule,
 *               revoke), the QR file owner fix for Sales Co-ordinators / Sales Managers, and the company logo
 *               (level H, safety guard, missing or unreadable logo resource).
 *               Test users come from RoundRobinTestData and exist only inside the test run.
 *
 * @author       Basavaraju H S
 * @group        Site Visit QR
 * @since        2026-11-27
 *
 * Change history
 * --------------------------------------------------------------------------------------------------------------
 * Date        Author           Change
 * 2026-11-27  Basavaraju H S   First version: encoder, PNG reference, visit QR life cycle.
 * 2026-12-09  Basavaraju H S   QR file owner (Sales Co-ordinator / Sales Manager) and company logo tests.
 * 2026-12-09  Basavaraju H S   Round logo with black ring: new byte-for-byte reference for the logo QR.
 * --------------------------------------------------------------------------------------------------------------
 */
@isTest
private class QrCodeServiceTest {

    @testSetup
    static void setup() {
        List<User> coordinators = RoundRobinTestData.users(1, 'QrCoord');
        List<User> managers = RoundRobinTestData.users(1, 'QrMgr');
        RoundRobinTestData.pool(RoundRobinService.SALES_COORDINATOR, new List<Id>{ coordinators[0].Id });
        RoundRobinTestData.pool(RoundRobinService.SALES_MANAGER, new List<Id>{ managers[0].Id });
        insert new Project__c(Name = 'QR Project');
    }

    private static String sha(Blob b) {
        return EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', b));
    }

    /** PNG bytes must equal the reference implementation (decoded with jsQR) byte for byte. */
    @isTest
    static void pngMatchesTheVerifiedReference() {
        System.assertEquals('a09d2af6daed485dd8c8cba12eac80ce221a8ba8ada92e21637c84a5e2e275ee',
            sha(QrCodeService.png('a1b2c3d4e5f60718293a4b5c6d7e8f90')), 'version 3 visit code');
        System.assertEquals('1b3296fc06a1c33afdb0fb2db8f11cd07a1894fd4cd32306159fde74a0bcb958',
            sha(QrCodeService.png('SUNPURE-QR-TEST')), 'version 2');
        System.assertEquals('180781f733d94a233564b974240c87c9339b204a56cfdd18fbd1125fd9cc4625',
            sha(QrCodeService.png('https://sunpurehomes.com/visit')), 'version 3 url');
    }

    @isTest
    static void versionsAndLimits() {
        System.assertEquals(1, QrCodeService.encode('HELLO').version);
        System.assertEquals(3, QrCodeService.encode(QrCodeService.newToken()).version);
        System.assertEquals(29, QrCodeService.encode(QrCodeService.newToken()).size);
        QrCodeService.Matrix big = QrCodeService.encode('A'.repeat(200));
        System.assertEquals(10, big.version, 'version information block (7+) is drawn');
        Boolean failed = false;
        try { QrCodeService.encode('A'.repeat(300)); } catch (QrCodeService.QrException e) { failed = true; }
        System.assert(failed, 'too long for versions 1-10');
    }

    @isTest
    static void tokensAreUniqueAndOnlyTheHashIsStored() {
        Set<String> seen = new Set<String>();
        for (Integer i = 0; i < 50; i++) System.assert(seen.add(QrCodeService.newToken()), 'unique');
        String t = QrCodeService.newToken();
        System.assertEquals(32, t.length());
        System.assertEquals(64, QrCodeService.hash(t).length());
        System.assertEquals(QrCodeService.hash(t), QrCodeService.hash(' ' + t + ' '), 'scanner whitespace ignored');
    }

    private static Site_Visit__c newVisit(String phone) {
        Project__c p = [SELECT Id FROM Project__c LIMIT 1];
        Lead l = new Lead(LastName = 'Qr Lead', Company = 'N/A', Primary_Phone_No__c = phone, Project__c = p.Id, LeadSource = 'Website');
        insert l;
        return new Site_Visit__c(Lead__c = l.Id, Project__c = p.Id, Status__c = 'Scheduled',
                                 Scheduled_Date_Time__c = System.now().addHours(2));
    }

    @isTest
    static void newVisitGetsAPublicQrImageAndClosingRevokesIt() {
        Site_Visit__c v = newVisit('9111100301');
        Test.startTest();
        insert v;
        Site_Visit__c saved = [SELECT QR_Token_Hash__c, QR_Code_Image_URL__c FROM Site_Visit__c WHERE Id = :v.Id];
        System.assertNotEquals(null, saved.QR_Token_Hash__c);
        System.assertNotEquals(null, saved.QR_Code_Image_URL__c, 'image link made in the same save');
        System.assertEquals(1, [SELECT COUNT() FROM ContentDistribution WHERE Name = :('SV QR ' + saved.QR_Token_Hash__c)]);
        System.assertEquals(0, [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :v.Id], 'file not attached to the visit');

        update new Site_Visit__c(Id = v.Id, Status__c = 'Cancelled', Cancellation_Reason__c = 'Customer No-Show');
        Test.stopTest();
        System.assertEquals(0, [SELECT COUNT() FROM ContentVersion WHERE Title = :('SV QR ' + saved.QR_Token_Hash__c)],
                            'QR file removed when the visit is closed');
    }

    @isTest
    static void cloneGetsItsOwnQr() {
        Site_Visit__c v = newVisit('9111100302');
        insert v;
        Site_Visit__c first = [SELECT QR_Token_Hash__c FROM Site_Visit__c WHERE Id = :v.Id];
        Site_Visit__c copy = newVisit('9111100303');
        copy.QR_Token_Hash__c = first.QR_Token_Hash__c;          // copied value is replaced
        copy.Customer_Check_In__c = System.now();                 // attendance is never copied
        insert copy;
        Site_Visit__c c = [SELECT QR_Token_Hash__c, Customer_Check_In__c FROM Site_Visit__c WHERE Id = :copy.Id];
        System.assertNotEquals(first.QR_Token_Hash__c, c.QR_Token_Hash__c);
        System.assertEquals(null, c.Customer_Check_In__c);
    }

    @isTest
    static void regenerateGivesANewCodeWithoutEmail() {
        Site_Visit__c v = newVisit('9111100304');
        insert v;
        String before = [SELECT QR_Token_Hash__c FROM Site_Visit__c WHERE Id = :v.Id].QR_Token_Hash__c;
        Test.startTest();
        System.enqueueJob(new QrCodeService(new Set<Id>{ v.Id }));
        Test.stopTest();
        Site_Visit__c after = [SELECT QR_Token_Hash__c, QR_Code_Image_URL__c FROM Site_Visit__c WHERE Id = :v.Id];
        System.assertNotEquals(before, after.QR_Token_Hash__c);
        System.assertNotEquals(null, after.QR_Code_Image_URL__c);
    }

    private static Site_Visit__c reload(Id id) {
        return [SELECT QR_Token_Hash__c, QR_Code_Image_URL__c FROM Site_Visit__c WHERE Id = :id];
    }

    @isTest
    static void visitCreatedClosedGetsNoQr() {
        Site_Visit__c v = newVisit('9111100305');
        v.Status__c = 'Cancelled';
        v.Cancellation_Reason__c = 'Customer No-Show';
        insert v;
        System.assertEquals(null, reload(v.Id).QR_Token_Hash__c, 'no QR for a visit created closed');
    }

    @isTest
    static void rescheduleKeepsTheQrOrMakesAMissingOne() {
        Site_Visit__c withQr = newVisit('9111100306');
        Site_Visit__c noImage = newVisit('9111100307');
        insert new List<Site_Visit__c>{ withQr, noImage };
        String keep = reload(withQr.Id).QR_Token_Hash__c;
        SiteVisitCheckInService.systemUpdate(new List<Site_Visit__c>{ new Site_Visit__c(Id = noImage.Id, QR_Code_Image_URL__c = null) });
        String old = reload(noImage.Id).QR_Token_Hash__c;
        Test.startTest();
        update new List<Site_Visit__c>{
            new Site_Visit__c(Id = withQr.Id, Scheduled_Date_Time__c = System.now().addDays(2)),
            new Site_Visit__c(Id = noImage.Id, Scheduled_Date_Time__c = System.now().addDays(2)) };
        Test.stopTest();
        System.assertEquals(keep, reload(withQr.Id).QR_Token_Hash__c, 'same QR kept on reschedule');
        Site_Visit__c made = reload(noImage.Id);
        System.assertNotEquals(old, made.QR_Token_Hash__c, 'missing QR made on reschedule');
        System.assertNotEquals(null, made.QR_Code_Image_URL__c);
    }

    @isTest
    static void backgroundFinishEmailsTheQrPassToThePrimaryEmail() {
        Site_Visit__c v = newVisit('9111100308');
        update new Lead(Id = v.Lead__c, Primary_Email_Id__c = 'primary.qr@example.com');
        insert v;
        SiteVisitCheckInService.systemUpdate(new List<Site_Visit__c>{ new Site_Visit__c(Id = v.Id, QR_Code_Image_URL__c = null) });
        SiteVisitNotificationService.settingOverride = new Site_Visit_Setting__mdt(
            Active__c = true, Send_Email__c = true, Open_Visit_Statuses__c = 'Scheduled,Rescheduled',
            Completed_Status__c = 'Completed', Rescheduled_Status__c = 'Rescheduled', QR_Pass_Template__c = 'SV_QR_Pass');
        Test.startTest();
        System.enqueueJob(new QrCodeService(new Set<Id>{ v.Id }, true));
        Test.stopTest();
        System.assertNotEquals(null, reload(v.Id).QR_Code_Image_URL__c);
        System.assert(SiteVisitNotificationService.sent.contains('customer:SV_QR_Pass'),
                      'QR pass emailed after the background finish: ' + SiteVisitNotificationService.sent);
        Site_Visit__c row = [SELECT Email__c, Lead__r.Email, Lead__r.Primary_Email_Id__c FROM Site_Visit__c WHERE Id = :v.Id];
        System.assertEquals('primary.qr@example.com', SiteVisitNotificationService.customerEmail(row), 'Lead Primary Email first');
    }

    // =================================================================================================== Owner fix

    /** Logs written by QrCodeService in this test. */
    private static List<String> qrLogs() {
        List<String> messages = new List<String>();
        for (Integration_Log__c l : [SELECT Error_Message__c FROM Integration_Log__c WHERE Apex_Class__c = 'QrCodeService' WITH SYSTEM_MODE]) {
            messages.add(l.Error_Message__c);
        }
        return messages;
    }

    /** True when one of the logs starts with the given text. */
    private static Boolean logged(String prefix) {
        for (String m : qrLogs()) {
            if (m != null && m.startsWith(prefix)) {
                return true;
            }
        }
        return false;
    }

    /**
     * @description Saves a visit as the given sales user and checks its QR: image URL and public link are made,
     *              the file is not attached to the visit and no file error is logged.
     *              The file itself is not queried: it sits in the QR file owner's private library, which the
     *              test user is not allowed to read (the same reason sales users do not see it in Files).
     *              Which owner took the file is recorded only when the fallback is used (Integration Log).
     */
    private static void assertSalesUserGetsQr(String lastName, String phone) {
        // Arrange
        User salesUser = [SELECT Id FROM User WHERE LastName = :lastName LIMIT 1];
        Site_Visit__c v = newVisit(phone);

        // Act
        Test.startTest();
        System.runAs(salesUser) {
            insert v;
        }
        Test.stopTest();

        // Assert
        Site_Visit__c saved = reload(v.Id);
        Assert.isNotNull(saved.QR_Code_Image_URL__c, 'QR image made for ' + lastName + ': ' + qrLogs());
        String title = 'SV QR ' + saved.QR_Token_Hash__c;
        Assert.areEqual(1, [SELECT COUNT() FROM ContentDistribution WHERE Name = :title], 'public link made');
        Assert.areEqual(0, [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :v.Id], 'file not attached to the visit');
        Assert.isFalse(logged('QR file / link failed'), 'no failed file: ' + qrLogs());
        Assert.isFalse(logged('QR generation failed'), 'no failed generation: ' + qrLogs());
    }

    /** @description A Sales Co-ordinator saving a visit gets its QR (the private-library owner issue). */
    @isTest
    static void salesCoordinatorGetsTheVisitQr() {
        assertSalesUserGetsQr('QrCoord 0', '9111100309');
    }

    /** @description A Sales Manager saving a visit gets its QR (the private-library owner issue). */
    @isTest
    static void salesManagerGetsTheVisitQr() {
        assertSalesUserGetsQr('QrMgr 0', '9111100310');
    }

    // =================================================================================================== Logo

    private static final String VISIT_CODE = 'a1b2c3d4e5f60718293a4b5c6d7e8f90';

    /** Site Visit Setting with only the logo resource set (the logo code reads nothing else). */
    private static void useLogo(String resourceName) {
        SiteVisitNotificationService.settingOverride = new Site_Visit_Setting__mdt(Active__c = true, QR_Logo_Resource__c = resourceName);
    }

    /** PNG colour type byte (IHDR): 0 = grey (plain QR), 3 = palette (logo QR). */
    private static Integer colourType(Blob image) {
        // byte 25 = signature (8) + length (4) + "IHDR" (4) + width (4) + height (4) + bit depth (1);
        // the value is 0 or 3, so its two hex digits read the same in decimal
        return Integer.valueOf(EncodingUtil.convertToHex(image).substring(50, 52));
    }

    /**
     * @description The logo QR equals, byte for byte, the reference image that was decoded with the scanners'
     *              jsQR (camera "dontInvert" and upload "attemptBoth" modes, also shrunk to email size, blurred
     *              and re-compressed) before this release.
     */
    @isTest
    static void logoQrMatchesTheVerifiedReference() {
        // Arrange
        useLogo('SunpureQrLogo');

        // Act
        Blob image = QrCodeService.passPng(VISIT_CODE);

        // Assert
        Assert.areEqual(3, colourType(image), 'palette PNG with logo colours');
        Assert.areEqual('dfd4298b4140af1c97889432d6d61a87857bb1cb846989a1c403b8598a2bbcaa', sha(image),
                        'logo QR (level H, version 4, 410 px) equals the verified reference');
        Assert.isFalse(logged('QR logo skipped'), 'logo used: ' + qrLogs());
    }

    /** @description Level H keeps the visit code small: version 4, 33 x 33 modules. */
    @isTest
    static void levelHUsesVersionFourForAVisitCode() {
        QrCodeService.Matrix m = QrCodeService.encode(QrCodeService.newToken(), QrCodeService.EcLevel.H);
        Assert.areEqual(4, m.version, 'version 4 at level H');
        Assert.areEqual(33, m.size, '33 modules');
        Assert.areEqual(QrCodeService.EcLevel.H, m.level, 'level H');
    }

    /** @description Without a configured logo the pass is the original plain QR. */
    @isTest
    static void noLogoConfiguredGivesThePlainQr() {
        useLogo(null);
        Blob image = QrCodeService.passPng(VISIT_CODE);
        Assert.areEqual(sha(QrCodeService.png(VISIT_CODE)), sha(image), 'plain QR, level M');
        Assert.areEqual(0, colourType(image), '1-bit grey PNG');
    }

    /** @description A missing logo resource never blocks the QR: plain QR and a log row. */
    @isTest
    static void missingLogoResourceGivesThePlainQrAndALog() {
        useLogo('No_Such_Qr_Logo_Resource');
        Blob image = QrCodeService.passPng(VISIT_CODE);
        Assert.areEqual(sha(QrCodeService.png(VISIT_CODE)), sha(image), 'plain QR');
        Assert.isTrue(logged('QR logo skipped: static resource "No_Such_Qr_Logo_Resource" was not found.'), 'logged: ' + qrLogs());
    }

    /** @description An image that is not the expected badge PNG is refused with a clear reason. */
    @isTest
    static void unreadableLogoIsRefused() {
        String reason;
        try {
            QrCodeService.parseLogoBadge(Blob.valueOf('not a png'));
        } catch (QrCodeService.QrException e) {
            reason = e.getMessage();
        }
        Assert.areEqual('is not a PNG image.', reason, 'refused with the reason');
    }

    /** @description The badge generator output is readable and within the guard. */
    @isTest
    static void badgeResourceIsReadableAndFitsSafely() {
        StaticResource res = [SELECT Body FROM StaticResource WHERE Name = 'SunpureQrLogo' LIMIT 1];
        QrCodeService.LogoBadge badge = QrCodeService.parseLogoBadge(res.Body);
        Assert.areEqual(90, badge.width, 'badge width');
        Assert.areEqual(90 * 90, badge.pixels.size(), 'one palette index per pixel');
        QrCodeService.Matrix m = QrCodeService.encode(VISIT_CODE, QrCodeService.EcLevel.H);
        Assert.isNull(QrCodeService.badgeRefusal(m, badge), 'badge fits the visit QR safely');
    }

    /** @description A badge that is too large is refused (and the plain QR would be used instead). */
    @isTest
    static void oversizedLogoIsRefused() {
        QrCodeService.LogoBadge badge = new QrCodeService.LogoBadge();
        badge.width = 200;
        badge.height = 200;
        badge.rgb = new List<Integer>{ 255, 255, 255 };
        badge.opaque = new List<Boolean>{ true };
        QrCodeService.Matrix m = QrCodeService.encode(VISIT_CODE, QrCodeService.EcLevel.H);
        String reason = QrCodeService.badgeRefusal(m, badge);
        Assert.isNotNull(reason, 'refused');
        Assert.isTrue(reason.contains('wider than 30%'), reason);
    }

    /** @description A badge that would cover a finder / timing / alignment pattern is refused (small code). */
    @isTest
    static void logoOverAFunctionPatternIsRefused() {
        QrCodeService.LogoBadge badge = new QrCodeService.LogoBadge();
        badge.width = 50;
        badge.height = 50;
        badge.rgb = new List<Integer>{ 255, 255, 255 };
        badge.opaque = new List<Boolean>{ true };
        QrCodeService.Matrix m = QrCodeService.encode('HELLO', QrCodeService.EcLevel.H);   // version 1, 21 modules
        String reason = QrCodeService.badgeRefusal(m, badge);
        Assert.areEqual('the logo would cover a finder, timing or alignment pattern.', reason, 'refused');
    }
}