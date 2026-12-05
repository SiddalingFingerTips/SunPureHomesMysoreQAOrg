/**
 * CancelBookingController
 * -----------------------------------------------------------------------------
 * Backs the cancelBooking LWC quick action on Booking__c.
 *
 * This is the trimmed-down replacement for CancellationCalculatorController.
 * Charge calculation is no longer done here - that is owned by the finance
 * team elsewhere. This controller only:
 *
 *   getPreview()          read-only. Returns the booking's unit identity and
 *                         the shape of the Cancellation Reason field, plus
 *                         whether a cancellation is already in flight.
 *   submitCancellation()  writes the reason + audit fields, sets
 *                         Cancellation_Approval_Status__c to "Submitted", and
 *                         kicks off the Booking_Cancellation_Approval_Process
 *                         approval process.
 *
 * Author : Business Core Solutions
 * -----------------------------------------------------------------------------
 */
public with sharing class CancelBookingController {

    // =========================================================================
    // CONFIG
    // =========================================================================

    /** Written to Cancellation_Approval_Status__c on submit. */
    private static final String APPROVAL_STATUS_ON_SUBMIT = 'Submitted';

    /** A cancellation may be submitted only from these approval statuses. */
    private static final Set<String> RESUBMITTABLE_FROM = new Set<String>{
        null, '', 'Rejected'
    };

    /** Approval process to kick off on submit. */
    private static final String APPROVAL_PROCESS_NAME = 'Booking_Cancellation_Approval_Process';

    /** Title prefix stamped onto every uploaded evidence file. */
    private static final String EVIDENCE_PREFIX = 'Cancellation Evidence';

    // =========================================================================
    // Wrappers
    // =========================================================================

    /** A renamed evidence attachment, returned so the LWC can list it. */
    public class EvidenceFile {
        @AuraEnabled public String documentId;
        @AuraEnabled public String title;

        public EvidenceFile(String documentId, String title) {
            this.documentId = documentId;
            this.title = title;
        }
    }

    /** Shaped for lightning-combobox: it expects { label, value }. */
    public class ReasonOption {
        @AuraEnabled public String label;
        @AuraEnabled public String value;

        public ReasonOption(String label, String value) {
            this.label = label;
            this.value = value;
        }
    }

    public class BookingPreview {
        @AuraEnabled public Id     bookingId;
        @AuraEnabled public String bookingName;

        // Unit identity
        @AuraEnabled public String projectName;
        @AuraEnabled public String blockWingTower;
        @AuraEnabled public String floorName;
        @AuraEnabled public String unitName;

        // Existing state on the record
        @AuraEnabled public String  existingApprovalStatus;
        @AuraEnabled public String  existingReason;
        @AuraEnabled public Boolean alreadySubmitted = false;

        // Reason input shape, resolved from the field's own describe
        @AuraEnabled public String reasonFieldType;               // 'picklist' | 'text'
        @AuraEnabled public List<ReasonOption> reasonOptions = new List<ReasonOption>();

        @AuraEnabled public Boolean saved = false;
    }

    // =========================================================================
    // Read
    // =========================================================================

    @AuraEnabled
    public static BookingPreview getPreview(Id bookingId) {
        try {
            Booking__c bkg = loadBooking(bookingId);

            BookingPreview p = new BookingPreview();
            p.bookingId   = bkg.Id;
            p.bookingName = bkg.Name;

            p.projectName    = bkg.Project__c == null ? null : bkg.Project__r.Name;
            p.blockWingTower = bkg.Block_Wing_Tower__c;
            p.floorName      = bkg.Floor__c;
            p.unitName       = bkg.Unit__c == null ? null : bkg.Unit__r.Name;

            p.existingApprovalStatus = bkg.Cancellation_Approval_Status__c;
            p.existingReason         = bkg.Cancel_Sales_Manager_Remarks__c;
            p.alreadySubmitted       = !RESUBMITTABLE_FROM.contains(bkg.Cancellation_Approval_Status__c);

            describeReasonField(p);
            return p;

        } catch (AuraHandledException ahe) {
            throw ahe;
        } catch (Exception e) {
            throw err('Unable to load the booking: ' + e.getMessage() + ' (line ' + e.getLineNumber() + ')');
        }
    }

    // =========================================================================
    // Write
    // =========================================================================

    @AuraEnabled
    public static BookingPreview submitCancellation(Id bookingId, String reason) {
        try {
            if (String.isBlank(reason)) {
                throw err('A cancellation reason is required.');
            }

            Booking__c bkg = loadBooking(bookingId);

            if (!RESUBMITTABLE_FROM.contains(bkg.Cancellation_Approval_Status__c)) {
                throw err(
                    'This booking already has a cancellation with approval status "'
                    + ' ' + bkg.Cancellation_Approval_Status__c + ' '
                    + '". Clear or reject it before submitting again.'
                );
            }

            // Fail with a readable message rather than a raw DML exception when a
            // target field turns out to be a formula, roll-up, or read-only.
            assertUpdateable('Cancel_Sales_Manager_Remarks__c');
            assertUpdateable('Cancellation_Approval_Status__c');
            assertPicklistValue('Cancellation_Approval_Status__c', APPROVAL_STATUS_ON_SUBMIT);

            assertUpdateable('Cancel_Initiated_By__c');
            assertUpdateable('Cancel_Initiated_Date_Time__c');

            Booking__c upd = new Booking__c(
                Id                               = bkg.Id,
                Cancel_Sales_Manager_Remarks__c  = reason.trim(),
                Cancellation_Approval_Status__c  = APPROVAL_STATUS_ON_SUBMIT,

                // Cancellation audit details
                Cancel_Initiated_By__c           = UserInfo.getUserId(),
                Cancel_Initiated_Date_Time__c    = Datetime.now()
            );

            update upd;

            // ---------------------------------------------------------
            // Submit Booking for Approval
            // ---------------------------------------------------------

            Approval.ProcessSubmitRequest approvalRequest = new Approval.ProcessSubmitRequest();
            approvalRequest.setObjectId(bkg.Id);
            approvalRequest.setProcessDefinitionNameOrId(APPROVAL_PROCESS_NAME);
            approvalRequest.setComments('Cancellation approval submitted. Reason: ' + reason.trim());
            Approval.ProcessResult approvalResult = Approval.process(approvalRequest);

            // ---------------------------------------------------------
            // Check Approval submission result
            // ---------------------------------------------------------

            if (!approvalResult.isSuccess()) {
                throw err('Cancellation was saved, but approval submission failed.');
            }

            BookingPreview p = new BookingPreview();
            p.bookingId              = bkg.Id;
            p.bookingName            = bkg.Name;
            p.saved                  = true;
            p.alreadySubmitted       = true;
            p.existingApprovalStatus = APPROVAL_STATUS_ON_SUBMIT;
            p.existingReason         = reason.trim();
            return p;

        } catch (AuraHandledException ahe) {
            throw ahe;
        } catch (DmlException de) {
            throw err('Could not save the cancellation: ' + de.getDmlMessage(0));
        } catch (Exception e) {
            throw err('Could not save the cancellation: '
                      + e.getMessage() + ' (line ' + e.getLineNumber() + ')');
        }
    }

    // =========================================================================
    // Evidence attachments
    // =========================================================================

    /**
     * Renames files just uploaded by lightning-file-upload so they are
     * identifiable in the Files related list, e.g.
     *
     *   Cancellation Evidence - Bo-0113 - 1 - customer email
     *
     * lightning-file-upload has already created the ContentVersion and linked it
     * to the booking; this only restyles the title and stamps a description. A
     * failure here must never lose the attachment, so the LWC treats it as a
     * warning rather than an error.
     */
    @AuraEnabled
    public static List<EvidenceFile> tagEvidenceFiles(
        Id bookingId, List<String> contentDocumentIds
    ) {
        List<EvidenceFile> tagged = new List<EvidenceFile>();
        try {
            if (bookingId == null || contentDocumentIds == null || contentDocumentIds.isEmpty()) {
                return tagged;
            }

            Set<Id> docIds = new Set<Id>();
            for (String raw : contentDocumentIds) {
                if (String.isNotBlank(raw)) {
                    docIds.add((Id) raw);
                }
            }
            if (docIds.isEmpty()) {
                return tagged;
            }

            List<Booking__c> bkgs = [SELECT Id, Name FROM Booking__c WHERE Id = :bookingId LIMIT 1];
            if (bkgs.isEmpty()) {
                throw err('Booking not found.');
            }
            String bookingName = bkgs[0].Name;

            List<ContentVersion> versions = [
                SELECT Id, Title, PathOnClient, ContentDocumentId
                FROM ContentVersion
                WHERE ContentDocumentId IN :docIds AND IsLatest = true with SYSTEM_MODE
            ];
            if (versions.isEmpty()) {
                return tagged;
            }

            Integer seq = countExistingEvidence(bookingId);
            String stamp = System.now().format('dd-MMM-yyyy HH:mm');
            List<ContentVersion> toUpdate = new List<ContentVersion>();

            for (ContentVersion cv : versions) {
                seq++;

                String original = String.isNotBlank(cv.Title) ? cv.Title : cv.PathOnClient;
                String title = EVIDENCE_PREFIX + ' - ' + bookingName + ' - ' + seq;
                if (String.isNotBlank(original)) {
                    title += ' - ' + original;
                }
                if (title.length() > 255) {
                    title = title.substring(0, 255);
                }

                cv.Title = title;
                cv.Description = EVIDENCE_PREFIX + ' for booking ' + bookingName
                                 + '. Uploaded ' + stamp + ' by ' + UserInfo.getName()
                                 + ' from the Cancel Booking action.';

                toUpdate.add(cv);
                tagged.add(new EvidenceFile(cv.ContentDocumentId, title));
            }

            update as System toUpdate;
            return tagged;

        } catch (AuraHandledException ahe) {
            throw ahe;
        } catch (Exception e) {
            throw err('The files were attached but could not be renamed: ' + e.getMessage());
        }
    }

    /** Continues the numbering across separate upload sessions. Never throws. */
    private static Integer countExistingEvidence(Id bookingId) {
        try {
            return [
                SELECT COUNT()
                FROM ContentDocumentLink
                WHERE LinkedEntityId = :bookingId
                  AND ContentDocument.Title LIKE 'Cancellation Evidence%'
            ];
        } catch (Exception e) {
            return 0;
        }
    }

    // =========================================================================
    // Internals
    // =========================================================================

    private static Booking__c loadBooking(Id bookingId) {
        if (bookingId == null) {
            throw err('No booking record was supplied.');
        }

        List<Booking__c> found = [
            SELECT Id, Name,
                   Project__c, Project__r.Name,
                   Block_Wing_Tower__c, Floor__c,
                   Unit__c, Unit__r.Name,
                   Cancel_Sales_Manager_Remarks__c,
                   Cancellation_Approval_Status__c
            FROM Booking__c
            WHERE Id = :bookingId
            LIMIT 1
        ];

        if (found.isEmpty()) {
            throw err('Booking not found, or you do not have access to it.');
        }
        return found[0];
    }

    /** Renders the reason input as a picklist or a free-text box, per the field. */
    private static void describeReasonField(BookingPreview p) {
        Schema.DescribeFieldResult dfr = fieldDescribe('Cancel_Sales_Manager_Remarks__c');
        if (dfr == null) {
            p.reasonFieldType = 'text';
            return;
        }

        Schema.DisplayType t = dfr.getType();
        if (t == Schema.DisplayType.PICKLIST || t == Schema.DisplayType.MULTIPICKLIST) {
            p.reasonFieldType = 'picklist';
            for (Schema.PicklistEntry e : dfr.getPicklistValues()) {
                if (e.isActive()) {
                    p.reasonOptions.add(new ReasonOption(e.getLabel(), e.getValue()));
                }
            }
        } else {
            p.reasonFieldType = 'text';
        }
    }

    // ---- Describe guards ----------------------------------------------------

    private static Schema.DescribeFieldResult fieldDescribe(String fieldApiName) {
        Schema.SObjectField f = Booking__c.SObjectType.getDescribe()
                                    .fields.getMap().get(fieldApiName);
        return f == null ? null : f.getDescribe();
    }

    private static void assertUpdateable(String fieldApiName) {
        Schema.DescribeFieldResult dfr = fieldDescribe(fieldApiName);
        if (dfr == null) {
            throw err('Booking__c.' + fieldApiName + ' does not exist in this org.');
        }
        if (!dfr.isUpdateable()) {
            throw err(
                'Booking__c.' + fieldApiName + ' cannot be written to. It is either a '
                + 'formula or roll-up field, or your profile lacks edit access. '
                + 'Nothing was saved.'
            );
        }
    }

    private static void assertPicklistValue(String fieldApiName, String value) {
        Schema.DescribeFieldResult dfr = fieldDescribe(fieldApiName);
        if (dfr == null || dfr.getType() != Schema.DisplayType.PICKLIST) {
            return;
        }
        List<String> valid = new List<String>();
        for (Schema.PicklistEntry e : dfr.getPicklistValues()) {
            if (e.isActive()) {
                valid.add(e.getValue());
            }
        }
        if (!valid.contains(value)) {
            throw err(
                '"' + value + '" is not an active value on Booking__c.' + fieldApiName
                + '. Valid values are: ' + String.join(valid, ', ')
                + '. Update the CONFIG block of CancelBookingController.'
            );
        }
    }

    private static AuraHandledException err(String msg) {
        AuraHandledException e = new AuraHandledException(msg);
        e.setMessage(msg);
        return e;
    }
}