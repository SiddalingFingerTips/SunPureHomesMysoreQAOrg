trigger RoundRobinMemberTrigger on Round_Robin_Member__c (before insert, before update) {
    // The same user only once in a Round Robin.
    RoundRobinSetupGuard.validateMembers(Trigger.new);
}