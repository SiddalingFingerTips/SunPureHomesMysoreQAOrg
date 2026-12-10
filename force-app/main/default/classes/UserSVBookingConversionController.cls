public with sharing class UserSVBookingConversionController {

    public class ConversionData {
        @AuraEnabled public Integer todaySVDone;
        @AuraEnabled public Integer todayBookings;
        @AuraEnabled public Decimal todayRatio;

        @AuraEnabled public Integer monthSVDone;
        @AuraEnabled public Integer monthBookings;
        @AuraEnabled public Decimal monthRatio;

        @AuraEnabled public Integer ytdSVDone;
        @AuraEnabled public Integer ytdBookings;
        @AuraEnabled public Decimal ytdRatio;
    }

    @AuraEnabled(cacheable=true)
    public static ConversionData getConversionData() {

        Id currentUserId = UserInfo.getUserId();
        Date today        = Date.today();
        Date firstDayMonth = Date.newInstance(today.year(), today.month(), 1);
        Date firstDayYear  = Date.newInstance(today.year(), 1, 1);
        Datetime todayStart = Datetime.newInstance(today, Time.newInstance(0,0,0,0));
        Datetime todayEnd   = Datetime.newInstance(today, Time.newInstance(23,59,59,999));

        ConversionData data = new ConversionData();

        // ── Site Visits (3 queries consolidated) ──────────────────────────
        for (AggregateResult ar : [
            SELECT COUNT(Id) cnt, 
                   MIN(Completed_Date_Time__c) minDt
            FROM   Site_Visit__c
            WHERE  OwnerId     = :currentUserId
            AND    Status__c   = 'Completed'
            AND    Completed_Date_Time__c >= :todayStart
            AND    Completed_Date_Time__c <= :todayEnd
        ]) {
            data.todaySVDone = (Integer) ar.get('cnt');
        }

        for (AggregateResult ar : [
            SELECT COUNT(Id) cnt
            FROM   Site_Visit__c
            WHERE  OwnerId     = :currentUserId
            AND    Status__c   = 'Completed'
            AND    Completed_Date_Time__c >= :firstDayMonth
            AND    Completed_Date_Time__c <= :todayEnd
        ]) {
            data.monthSVDone = (Integer) ar.get('cnt');
        }

        for (AggregateResult ar : [
            SELECT COUNT(Id) cnt
            FROM   Site_Visit__c
            WHERE  OwnerId     = :currentUserId
            AND    Status__c   = 'Completed'
            AND    Completed_Date_Time__c >= :firstDayYear
            AND    Completed_Date_Time__c <= :todayEnd
        ]) {
            data.ytdSVDone = (Integer) ar.get('cnt');
        }

        // ── Bookings ───────────────────────────────────────────────────────
        data.todayBookings = [
            SELECT COUNT() FROM Booking__c
            WHERE  OwnerId     = :currentUserId
            AND    CreatedDate >= :todayStart
            AND    CreatedDate <= :todayEnd
        ];

        data.monthBookings = [
            SELECT COUNT() FROM Booking__c
            WHERE  OwnerId     = :currentUserId
            AND    CreatedDate >= :firstDayMonth
            AND    CreatedDate <= :todayEnd
        ];

        data.ytdBookings = [
            SELECT COUNT() FROM Booking__c
            WHERE  OwnerId     = :currentUserId
            AND    CreatedDate >= :firstDayYear
            AND    CreatedDate <= :todayEnd
        ];

        // ── Ratios (rounded to 0 decimal) ─────────────────────────────────
        data.todayRatio = calcRatio(data.todayBookings, data.todaySVDone);
        data.monthRatio = calcRatio(data.monthBookings, data.monthSVDone);
        data.ytdRatio   = calcRatio(data.ytdBookings,   data.ytdSVDone);

        return data;
    }

    private static Decimal calcRatio(Integer bookings, Integer svDone) {
        if (svDone == null || svDone == 0) return 0;
        return ((Decimal) bookings / svDone * 100).setScale(0, RoundingMode.HALF_UP);
    }
}