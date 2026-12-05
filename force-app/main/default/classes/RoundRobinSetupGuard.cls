/**
 * RoundRobinSetupGuard
 * --------------------
 * Keeps the Round Robin setup valid for RoundRobinService:
 *  - only ONE active Round Robin per User Type;
 *  - the same User only once in a Round Robin.
 */
public without sharing class RoundRobinSetupGuard {

    /** Round_Robin__c before insert / update. */
    public static void validatePools(List<Round_Robin__c> pools) {
        Set<String> types = new Set<String>();
        Set<Id> selfIds = new Set<Id>();
        for (Round_Robin__c p : pools) {
            if (p.Active__c && p.User_Type__c != null) types.add(p.User_Type__c);
            if (p.Id != null) selfIds.add(p.Id);
        }
        if (types.isEmpty()) return;

        Map<String, Round_Robin__c> existing = new Map<String, Round_Robin__c>();
        for (Round_Robin__c p : [SELECT Id, Name, User_Type__c FROM Round_Robin__c
                                 WHERE Active__c = true AND User_Type__c IN :types AND Id NOT IN :selfIds]) {
            existing.put(p.User_Type__c, p);
        }
        Set<String> seen = new Set<String>();
        for (Round_Robin__c p : pools) {
            if (!p.Active__c || p.User_Type__c == null) continue;
            if (existing.containsKey(p.User_Type__c) || seen.contains(p.User_Type__c)) {
                String other = existing.containsKey(p.User_Type__c) ? ' (' + existing.get(p.User_Type__c).Name + ')' : '';
                p.addError('An active ' + p.User_Type__c + ' Round Robin already exists' + other
                    + '. Deactivate it first.');
            }
            seen.add(p.User_Type__c);
        }
    }

    /** Round_Robin_Member__c before insert / update: User required, once per pool. */
    public static void validateMembers(List<Round_Robin_Member__c> members) {
        Set<Id> poolIds = new Set<Id>();
        Set<Id> selfIds = new Set<Id>();
        for (Round_Robin_Member__c m : members) {
            if (m.Round_Robin__c != null) poolIds.add(m.Round_Robin__c);
            if (m.Id != null) selfIds.add(m.Id);
        }
        Set<String> taken = new Set<String>();
        if (!poolIds.isEmpty()) {
            for (Round_Robin_Member__c m : [SELECT Round_Robin__c, User__c FROM Round_Robin_Member__c
                                            WHERE Round_Robin__c IN :poolIds AND Id NOT IN :selfIds]) {
                taken.add(m.Round_Robin__c + ':' + m.User__c);
            }
        }
        for (Round_Robin_Member__c m : members) {
            if (m.User__c == null) {
                m.User__c.addError('Select the User.');
                continue;
            }
            if (m.Round_Robin__c == null) continue;
            String key = m.Round_Robin__c + ':' + m.User__c;
            if (taken.contains(key)) {
                m.User__c.addError('This user is already a member of this Round Robin.');
            }
            taken.add(key);
        }
    }
}