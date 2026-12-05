public with sharing class GallaboxAPIHelper {

    // Returns an error log record on failure, null on success. CALLER must insert the logs
    // AFTER all callouts are done (DML before callout breaks the transaction).
    public static Whatsapp_Log__c sendTemplate(String templateName, String recipientName, String phone,
                                               Map<String, String> bodyValues, String relatedRecordId) {
        String reqBody = '';
        try {
            String normalizedPhone = normalizePhone(phone);
            if (String.isBlank(normalizedPhone)) {
                return buildLog(templateName, phone, relatedRecordId, null,
                                'ERROR: Blank/invalid phone: ' + phone);
            }

            Gallabox_Setting__mdt setting = Gallabox_Setting__mdt.getInstance('Default');

            Map<String, Object> body = new Map<String, Object>{
                'channelId'   => setting.Channel_Id__c,
                'channelType' => 'whatsapp',
                'recipient'   => new Map<String, Object>{
                    'name'  => recipientName,
                    'phone' => normalizedPhone
                },
                'whatsapp'    => new Map<String, Object>{
                    'type'     => 'template',
                    'template' => new Map<String, Object>{
                        'templateName' => templateName,
                        'bodyValues'   => bodyValues
                    }
                }
            };
            reqBody = JSON.serialize(body);

            HttpRequest req = new HttpRequest();
            req.setEndpoint(setting.Endpoint__c);
            req.setMethod('POST');
            req.setHeader('Content-Type', 'application/json');
            req.setHeader('apiKey', setting.API_Key__c);
            req.setHeader('apiSecret', setting.API_Secret__c);
            req.setTimeout(60000);
            req.setBody(reqBody);

            HttpResponse res = new Http().send(req);
            if (res.getStatusCode() < 200 || res.getStatusCode() >= 300) {
                return buildLog(templateName, normalizedPhone, relatedRecordId, res.getStatusCode(),
                                'REQUEST: ' + reqBody + '\n\nRESPONSE: ' + res.getBody());
            }
            return null;
        } catch (Exception e) {
            return buildLog(templateName, phone, relatedRecordId, null,
                            'EXCEPTION: ' + e.getTypeName() + ': ' + e.getMessage() +
                            (String.isBlank(reqBody) ? '' : '\n\nREQUEST: ' + reqBody));
        }
    }

    public static String normalizePhone(String raw) {
        if (String.isBlank(raw)) return null;
        String digits = raw.replaceAll('[^0-9]', '');
        if (String.isBlank(digits)) return null;                 // e.g. "+"

        // Strip leading zeros (0 / 00 international prefix)
        while (digits.startsWith('0')) digits = digits.substring(1);

        if (digits.length() == 10) return '91' + digits;                      // 9964188719 -> 919964188719
        if (digits.length() == 12 && digits.startsWith('91')) return digits;  // +91xxxxxxxxxx -> as-is
        if (digits.length() >= 11 && digits.length() <= 15) return digits;    // foreign: +971..., +46..., +1...
        return null;                                                          // junk: <10 digits -> rejected & logged
    }

    private static Whatsapp_Log__c buildLog(String templateName, String phone, String relatedRecordId,
                                            Integer statusCode, String msg) {
        return new Whatsapp_Log__c(
            Template_Name__c     = templateName,
            Phone__c             = phone,
            Related_Record_Id__c = relatedRecordId,
            Status_Code__c       = statusCode,
            Error_Message__c     = msg.length() > 32000 ? msg.substring(0, 32000) : msg
        );
    }
}