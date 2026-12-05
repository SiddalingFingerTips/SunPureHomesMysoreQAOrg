trigger RoundRobinTrigger on Round_Robin__c (before insert, before update) {
    // Only one active Round Robin per User Type.
    RoundRobinSetupGuard.validatePools(Trigger.new);
}