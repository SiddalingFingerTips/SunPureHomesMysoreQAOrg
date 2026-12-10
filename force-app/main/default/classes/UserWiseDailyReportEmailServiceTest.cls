@isTest
public class UserWiseDailyReportEmailServiceTest {

    @isTest
    static void testSendDailyReport() {

        Test.startTest();

        UserWiseDailyReportEmailService.sendDailyReport();

        Test.stopTest();

    }
}