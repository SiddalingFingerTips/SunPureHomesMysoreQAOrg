@isTest
private class LeadCaptureServiceTest {

    @isTest
    static void receiptTimeWhenChannelSendsNone() {
        Lead l = new Lead(LastName = 'Capture');
        Datetime before = System.now().addSeconds(-1);
        LeadCaptureService.onBeforeInsert(new List<Lead>{ l });
        System.assert(l.Lead_Generated_Date_Time__c >= before);
        Datetime given = System.now().addHours(-3);
        Lead k = new Lead(LastName = 'Keep', Lead_Generated_Date_Time__c = given);
        LeadCaptureService.onBeforeInsert(new List<Lead>{ k });
        System.assertEquals(given, k.Lead_Generated_Date_Time__c, 'channel time is kept');
    }

    @isTest
    static void payloadTimesInEveryFormat() {
        Map<String, Object> p = new Map<String, Object>{ 'Created_At' => '2026-11-20T04:30:00Z', 'x' => 'y' };
        System.assertEquals(Datetime.newInstanceGmt(2026, 11, 20, 4, 30, 0),
            LeadCaptureService.fromPayload(p, 'missing, created_at'), 'first non-blank key, any case');
        System.assertEquals(Datetime.newInstanceGmt(2026, 11, 20, 4, 30, 0), LeadCaptureService.parse('2026-11-20 10:00:00+05:30'));
        System.assertEquals(Datetime.newInstanceGmt(2026, 11, 20, 4, 30, 0), LeadCaptureService.parse('1795149000'));
        System.assertEquals(Datetime.newInstanceGmt(2026, 11, 20, 4, 30, 0), LeadCaptureService.parse('1795149000000'));
        System.assertNotEquals(null, LeadCaptureService.parse('2026-11-20 10:00'), 'no zone = business time zone');
        System.assertNotEquals(null, LeadCaptureService.parse('2026-11-20'));
        System.assertEquals(null, LeadCaptureService.parse('not a date'));
        System.assertEquals(null, LeadCaptureService.fromPayload(new Map<String, Object>{ 'd' => '2099-01-01T00:00:00Z' }, 'd'), 'future ignored');
        System.assertEquals(null, LeadCaptureService.fromPayload(null, 'd'));
        System.assertEquals(null, LeadCaptureService.fromPayload(p, null));
    }
}