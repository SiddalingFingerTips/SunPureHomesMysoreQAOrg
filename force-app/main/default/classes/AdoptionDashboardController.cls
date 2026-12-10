/**
 * AdoptionDashboardController
 * Backend for the Adoption Dashboard LWC.
 * Reads standard User records + LoginHistory to compute adoption metrics.
 *
 * NOTE: Querying LoginHistory org-wide requires the running user to have
 * "View All Data" (typically System Administrator). Without it, users will
 * only see their own LoginHistory rows.
 */
public with sharing class AdoptionDashboardController {

    @AuraEnabled(cacheable=true)
    public static DashboardData getDashboardData() {
        Date today = Date.today();

        List<User> users = [
            SELECT Id, Name, Email, Profile.Name, IsActive, LastLoginDate, CreatedDate
            FROM User
            WHERE IsActive = true AND UserType = 'Standard'
            ORDER BY Name ASC
        ];

        Set<Id> userIds = new Set<Id>();
        for (User u : users) {
            userIds.add(u.Id);
        }

        List<LoginHistory> loginHistories = new List<LoginHistory>();
        if (!userIds.isEmpty()) {
            // NOTE: LoginHistory only allows filtering on Id/UserId/LoginTime in the
            // WHERE clause - "Status" cannot be filtered in the query itself, so we
            // pull Status back and check it in Apex instead.
            loginHistories = [
                SELECT UserId, LoginTime, Status
                FROM LoginHistory
                WHERE UserId IN :userIds AND LoginTime = LAST_N_DAYS:30
            ];
        }

        return buildDashboardData(users, loginHistories, today);
    }

    /**
     * Core computation, pulled out of getDashboardData() so it can be unit tested
     * with fabricated data. LastLoginDate/LoginHistory can't be set via DML in a
     * test (they're system-managed), but they CAN be set on in-memory sObjects
     * that are never inserted - so tests build lists here directly instead of
     * relying on SeeAllData or real logins.
     */
    @TestVisible
    private static DashboardData buildDashboardData(List<User> users, List<LoginHistory> loginHistories, Date today) {
        DashboardData data = new DashboardData();

        Date sevenDaysAgo = today.addDays(-7);
        Date thirtyDaysAgo = today.addDays(-30);

        Map<Id, Integer> loginCountByUser = new Map<Id, Integer>();
        Map<Date, Integer> loginCountByDate = new Map<Date, Integer>();

        for (LoginHistory lh : loginHistories) {
            if (lh.Status != 'Success') {
                continue;
            }
            Id uid = lh.UserId;
            loginCountByUser.put(uid, (loginCountByUser.containsKey(uid) ? loginCountByUser.get(uid) : 0) + 1);

            Date d = lh.LoginTime.date();
            loginCountByDate.put(d, (loginCountByDate.containsKey(d) ? loginCountByDate.get(d) : 0) + 1);
        }

        Integer totalUsers = 0;
        Integer activeLast7 = 0;
        Integer loggedInToday = 0;
        Integer neverLoggedIn = 0;
        Integer inactiveOver30 = 0;

        Map<String, ProfileAdoption> profileMap = new Map<String, ProfileAdoption>();

        for (User u : users) {
            totalUsers++;
            String profName = (u.Profile != null && u.Profile.Name != null) ? u.Profile.Name : 'Unknown';

            if (!profileMap.containsKey(profName)) {
                profileMap.put(profName, new ProfileAdoption(profName));
            }
            ProfileAdoption pa = profileMap.get(profName);
            pa.total++;

            UserActivity ua = new UserActivity();
            ua.userId = u.Id;
            ua.name = u.Name;
            ua.profileName = profName;
            ua.email = u.Email;
            ua.createdDate = u.CreatedDate;
            ua.initials = getInitials(u.Name);
            ua.loginsLastMonth = loginCountByUser.containsKey(u.Id) ? loginCountByUser.get(u.Id) : 0;

            if (u.LastLoginDate == null) {
                neverLoggedIn++;
                pa.never++;
                ua.status = 'Never';
                ua.daysAgo = null;
                ua.lastLogin = null;
                data.neverLoggedInList.add(ua);
            } else {
                Date lastLoginDate = u.LastLoginDate.date();
                Integer daysAgo = lastLoginDate.daysBetween(today);
                ua.lastLogin = u.LastLoginDate;
                ua.daysAgo = daysAgo;

                if (lastLoginDate == today) {
                    loggedInToday++;
                    ua.status = 'Active';
                    data.loggedInTodayList.add(ua);
                } else if (lastLoginDate < thirtyDaysAgo) {
                    inactiveOver30++;
                    ua.status = 'Inactive';
                } else if (lastLoginDate >= sevenDaysAgo) {
                    ua.status = 'Active';
                } else {
                    ua.status = 'Idle';
                    data.idleTodayList.add(ua);
                }

                if (lastLoginDate >= sevenDaysAgo) {
                    activeLast7++;
                    pa.active++;
                }
            }

            data.allUsers.add(ua);
        }

        data.totalUsers = totalUsers;
        data.activeLast7Days = activeLast7;
        data.loggedInToday = loggedInToday;
        data.neverLoggedIn = neverLoggedIn;
        data.inactiveOver30 = inactiveOver30;
        data.adoptionRate = totalUsers > 0 ? (Decimal.valueOf(activeLast7) / totalUsers * 100).setScale(0) : 0;

        for (ProfileAdoption pa : profileMap.values()) {
            pa.adoptionPercent = pa.total > 0 ? (Decimal.valueOf(pa.active) / pa.total * 100).setScale(0) : 0;
            pa.statusLabel = pa.adoptionPercent >= 70 ? 'High' : (pa.adoptionPercent >= 40 ? 'Medium' : 'Low');
            data.profileAdoption.add(pa);
        }

        // Last 30 days, oldest -> newest, including zero-login days
        for (Integer i = 29; i >= 0; i--) {
            Date d = today.addDays(-i);
            LoginFrequencyPoint pt = new LoginFrequencyPoint();
            pt.loginDate = d;
            pt.count = loginCountByDate.containsKey(d) ? loginCountByDate.get(d) : 0;
            data.loginFrequency.add(pt);
        }

        return data;
    }

    private static String getInitials(String name) {
        if (String.isBlank(name)) {
            return '?';
        }
        List<String> parts = name.split(' ');
        String initials = '';
        for (String p : parts) {
            if (String.isNotBlank(p)) {
                initials += p.substring(0, 1).toUpperCase();
            }
            if (initials.length() >= 2) {
                break;
            }
        }
        return initials;
    }

    public class DashboardData {
        @AuraEnabled public Integer totalUsers = 0;
        @AuraEnabled public Integer activeLast7Days = 0;
        @AuraEnabled public Integer loggedInToday = 0;
        @AuraEnabled public Integer neverLoggedIn = 0;
        @AuraEnabled public Integer inactiveOver30 = 0;
        @AuraEnabled public Decimal adoptionRate = 0;
        @AuraEnabled public List<UserActivity> allUsers = new List<UserActivity>();
        @AuraEnabled public List<UserActivity> loggedInTodayList = new List<UserActivity>();
        @AuraEnabled public List<UserActivity> idleTodayList = new List<UserActivity>();
        @AuraEnabled public List<UserActivity> neverLoggedInList = new List<UserActivity>();
        @AuraEnabled public List<ProfileAdoption> profileAdoption = new List<ProfileAdoption>();
        @AuraEnabled public List<LoginFrequencyPoint> loginFrequency = new List<LoginFrequencyPoint>();
    }

    public class UserActivity {
        @AuraEnabled public Id userId;
        @AuraEnabled public String name;
        @AuraEnabled public String profileName;
        @AuraEnabled public String email;
        @AuraEnabled public String initials;
        @AuraEnabled public Datetime lastLogin;
        @AuraEnabled public Integer daysAgo;
        @AuraEnabled public Integer loginsLastMonth;
        @AuraEnabled public String status;
        @AuraEnabled public Datetime createdDate;
    }

    public class ProfileAdoption {
        @AuraEnabled public String profileName;
        @AuraEnabled public Integer total = 0;
        @AuraEnabled public Integer active = 0;
        @AuraEnabled public Integer never = 0;
        @AuraEnabled public Decimal adoptionPercent = 0;
        @AuraEnabled public String statusLabel;

        public ProfileAdoption(String name) {
            this.profileName = name;
        }
    }

    public class LoginFrequencyPoint {
        @AuraEnabled public Date loginDate;
        @AuraEnabled public Integer count;
    }
}