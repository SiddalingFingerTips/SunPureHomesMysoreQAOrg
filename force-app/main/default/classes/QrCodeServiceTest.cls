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
}