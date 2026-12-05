/**
 * Test data for the Round Robin object (used by RoundRobinServiceTest and other tests).
 */
@isTest
public class RoundRobinTestData {

    /** Active Round Robin of the given User Type with one active member per user (in order). */
    public static Round_Robin__c pool(String userType, List<Id> userIds) {
        Round_Robin__c rr = new Round_Robin__c(User_Type__c = userType, Active__c = true);
        insert rr;
        List<Round_Robin_Member__c> members = new List<Round_Robin_Member__c>();
        for (Id userId : userIds) {
            members.add(new Round_Robin_Member__c(Round_Robin__c = rr.Id, User__c = userId, Active__c = true));
        }
        insert members;
        return rr;
    }

    /** Active users with the running user's profile (inserted as the running user: no mixed DML). */
    public static List<User> users(Integer count, String prefix) {
        List<User> result = new List<User>();
        String unique = String.valueOf(Crypto.getRandomInteger()).replace('-', '');
        for (Integer i = 0; i < count; i++) {
            String alias = (prefix + i).left(8);
            result.add(new User(
                LastName = prefix + ' ' + i,
                Alias = alias,
                Email = alias + '@rr.test',
                Username = prefix.toLowerCase() + i + '.' + unique + '@rr.test',
                ProfileId = UserInfo.getProfileId(),
                TimeZoneSidKey = 'Asia/Kolkata',
                LocaleSidKey = 'en_IN',
                EmailEncodingKey = 'UTF-8',
                LanguageLocaleKey = 'en_US'
            ));
        }
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert result;
        }
        return result;
    }
}