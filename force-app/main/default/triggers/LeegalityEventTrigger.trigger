trigger LeegalityEventTrigger on Leegality_Event__e (after insert) {
    LeegalityWebhookReceiver.processEvents(Trigger.new);
}