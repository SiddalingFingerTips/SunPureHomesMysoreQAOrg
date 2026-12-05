public without sharing class UserWiseDailyReportController {

    @AuraEnabled(cacheable=true)
    public static List<ReportWrapper> getDailyReport() {

        // =========================================
        // 5:30 PM TO 5:30 PM DATE RANGE
        // =========================================

        Time cutoffTime = Time.newInstance(17, 30, 0, 0);

        Datetime nowDT = System.now();

        Datetime today530PM = Datetime.newInstance(
            Date.today(),
            cutoffTime
        );

        Datetime startDate;
        Datetime endDate;

        if(nowDT >= today530PM) {

            startDate = today530PM;

            endDate = today530PM.addDays(1);

        } else {

            startDate = today530PM.addDays(-1);

            endDate = today530PM;
        }

        // =========================================
        // USERS
        // =========================================

        Map<Id, ReportWrapper> userMap = new Map<Id, ReportWrapper>();

        List<User> users = [

            SELECT Id,
                   Name

            FROM User

            WHERE IsActive = true
            AND Sales_Co_ordinators__c = true
        ];

        for(User u : users){

            ReportWrapper wrap = new ReportWrapper();

            wrap.userId = u.Id;
            wrap.userName = u.Name;

            userMap.put(u.Id, wrap);
        }

        // =========================================
        // LEADS CREATED BETWEEN 5:30 PM TO 5:30 PM
        // =========================================

        List<Lead> leadList = [

            SELECT Id,
                   OwnerId,
                   Status

            FROM Lead

            WHERE OwnerId IN :userMap.keySet()
            AND CreatedDate >= :startDate
            AND CreatedDate < :endDate
        ];

        Set<Id> leadIds = new Set<Id>();

        for(Lead ld : leadList){

            leadIds.add(ld.Id);
        }

        // =========================================
        // LATEST TASKS
        // =========================================

        Map<Id, Task> latestTaskMap = new Map<Id, Task>();

        if(!leadIds.isEmpty()){

            List<Task> taskList = [

                SELECT Id,
                       WhoId,
                       Sub_Status__c,
                       CreatedDate

                FROM Task

                WHERE WhoId IN :leadIds

                ORDER BY CreatedDate DESC
            ];

            for(Task t : taskList){

                if(!latestTaskMap.containsKey(t.WhoId)){

                    latestTaskMap.put(t.WhoId, t);
                }
            }
        }

        // =========================================
        // SITE VISITS
        // =========================================

        Map<Id, List<Site_Visit__c>> siteVisitMap =
            new Map<Id, List<Site_Visit__c>>();

        if(!leadIds.isEmpty()){

            List<Site_Visit__c> siteVisitList = [

                SELECT Id,
                       Lead__c,
                       Status__c

                FROM Site_Visit__c

                WHERE Lead__c IN :leadIds
            ];

            for(Site_Visit__c sv : siteVisitList){

                if(!siteVisitMap.containsKey(sv.Lead__c)){

                    siteVisitMap.put(
                        sv.Lead__c,
                        new List<Site_Visit__c>()
                    );
                }

                siteVisitMap.get(sv.Lead__c).add(sv);
            }
        }

        // =========================================
        // MAIN LOGIC
        // =========================================

        for(Lead ld : leadList){

            if(userMap.containsKey(ld.OwnerId)){

                ReportWrapper rw = userMap.get(ld.OwnerId);

                // =====================================
                // ALL LEADS
                // =====================================

                rw.todayLeads++;

                // =====================================
                // NOT CALLED
                // =====================================

                if(ld.Status == 'New'){

                    rw.notCalled++;
                }

                // =====================================
                // TASK STATUS
                // =====================================

                if(latestTaskMap.containsKey(ld.Id)){

                    Task t = latestTaskMap.get(ld.Id);

                    if(t.Sub_Status__c == 'RnR'){

                        rw.rnr++;
                    }
                    else if(t.Sub_Status__c == 'Poor'){

                        rw.poor++;
                    }
                    else if(t.Sub_Status__c == 'Follow-Up'){

                        rw.followUp++;
                    }
                    else if(t.Sub_Status__c == 'Not Interested') {
    rw.notInterested++;
}
                }

                // =====================================
                // SITE VISIT STATUS
                // =====================================

                if(siteVisitMap.containsKey(ld.Id)){

                    for(Site_Visit__c sv : siteVisitMap.get(ld.Id)){

                        if(sv.Status__c == 'Scheduled'){

                            rw.siteVisitScheduled++;
                        }
                        else if(sv.Status__c == 'Completed'){

                            rw.siteVisitDone++;
                        }
                    }
                }
            }
        }

        return userMap.values();
    }

    // =========================================
    // WRAPPER CLASS
    // =========================================

    public class ReportWrapper {

        @AuraEnabled
        public Id userId { get; set; }

        @AuraEnabled
        public String userName { get; set; }

        @AuraEnabled
        public Integer todayLeads { get; set; }

        @AuraEnabled
        public Integer notCalled { get; set; }

        @AuraEnabled
        public Integer rnr { get; set; }

        @AuraEnabled
        public Integer poor { get; set; }

        @AuraEnabled
        public Integer followUp { get; set; }

        @AuraEnabled
        public Integer siteVisitScheduled { get; set; }

        @AuraEnabled
        public Integer siteVisitDone { get; set; }
        @AuraEnabled
public Integer notInterested { get; set; }

        public ReportWrapper() {
            todayLeads = 0;
            notCalled = 0;
            rnr = 0;
            poor = 0;
            followUp = 0;
            siteVisitScheduled = 0;
            siteVisitDone = 0;
            notInterested = 0;
        } 
    }
}