/**
 * Test data for Leads that satisfy the Lead contact validation rules
 * (Primary_Phone_Required / *_Format: 10-digit Indian mobile; Name / City: no digits).
 */
@isTest
public class TestLeadData {

    private static Integer sequence = 0;

    /** A new valid Indian mobile on every call (7100000001, 7100000002, ...). */
    public static String mobile() {
        sequence++;
        return '7' + String.valueOf(100000000 + sequence);
    }

    /** Index as letters for names without digits: 0 -> A, 25 -> Z, 26 -> AA, 27 -> AB. */
    public static String letters(Integer index) {
        Integer n = index + 1;
        String result = '';
        while (n > 0) {
            Integer r = Math.mod(n - 1, 26);
            result = String.fromCharArray(new List<Integer>{ 65 + r }) + result;
            n = (n - 1) / 26;
        }
        return result;
    }

    private static Id projectId;

    /** A Project for test Leads (Project is required to move a Lead forward): the first existing one, else a new one. */
    public static Id project() {
        if (projectId == null) {
            List<Project__c> p = [SELECT Id FROM Project__c ORDER BY CreatedDate LIMIT 1];
            if (p.isEmpty()) { Project__c n = new Project__c(Name = 'Test Lead Project'); insert n; projectId = n.Id; }
            else projectId = p[0].Id;
        }
        return projectId;
    }
}