@IsTest
private class CancelBookingControllerTest {
// ============================================================
// Test Setup Data
// ============================================================
@TestSetup
static void setupData() {

    // Project
    Project__c project = new Project__c(Name = 'Test Project');
    insert project;

    // Block
    Block__c block = new Block__c(Name = 'Test Block', Project__c = project.Id);
    insert block;

    // Floor
    Floor__c floor = new Floor__c(Name = 'Test Floor', Block__c = block.Id);
    insert floor;

    // Unit
    Unit__c unit = new Unit__c(Name = 'Test Unit', Floor__c = floor.Id, Booking_Status__c = 'Booked');
    insert unit;

    // Opportunity
    Opportunity opp = new Opportunity(Name = 'Test Opportunity', StageName = 'Prospecting', CloseDate = Date.today().addDays(30), Project__c = project.Id);
    insert opp;

    // Contact
    Contact con = new Contact(LastName = 'Test Contact', Email = 'test@example.com', Phone = '9999999999');
    insert con;

    // Quote
    Quote quote = new Quote(Name = 'Test Quote', OpportunityId = opp.Id, ContactId = con.Id, Phone = '9999999999', Email = 'test@example.com', Description = 'Test Quote Description', ExpirationDate = Date.today().addDays(30), Discount_Amount__c = 1000, Final_Amount_after_Discount__c = 9000, FINAL_PRICE__c = 9000, Discount_Price__c = 1000, Base_Price_per_SFT__c = 500);
    insert quote;

    // Booking
    Booking__c booking = new Booking__c(Opportunity__c = opp.Id, Project__c = project.Id, Unit__c = unit.Id, Quote__c = quote.Id, Block_Wing_Tower__c = 'Tower A', Floor__c = floor.Name);
    insert booking;
}


// ============================================================
// Helper Methods
// ============================================================
private static Booking__c getBooking() {
    return [SELECT Id, Name, Project__c, Project__r.Name, Unit__c, Unit__r.Name, Block_Wing_Tower__c, Floor__c, Cancellation_Reason__c, Cancellation_Approval_Status__c, Cancel_Initiated_By__c, Cancel_Initiated_Date_Time__c FROM Booking__c LIMIT 1];
}

private static String getValidCancellationReason() {

    Schema.DescribeFieldResult fieldDescribe = Booking__c.Cancellation_Reason__c.getDescribe();

    if (fieldDescribe.getType() == Schema.DisplayType.PICKLIST || fieldDescribe.getType() == Schema.DisplayType.MULTIPICKLIST) {
        for (Schema.PicklistEntry entry : fieldDescribe.getPicklistValues()) {
            if (entry.isActive()) {
                return entry.getValue();
            }
        }
    }

    return 'Customer requested cancellation';
}


// ============================================================
// Test getPreview
// ============================================================
@IsTest
static void testGetPreview() {

    Booking__c booking = getBooking();

    Test.startTest();
    CancelBookingController.BookingPreview preview = CancelBookingController.getPreview(booking.Id);
    Test.stopTest();

    System.assertNotEquals(null, preview, 'Preview should not be null');
    System.assertEquals(booking.Id, preview.bookingId, 'Booking Id should match');
    System.assertEquals(booking.Name, preview.bookingName, 'Booking name should match');
    System.assertEquals('Test Project', preview.projectName, 'Project name should be populated');
    System.assertEquals('Tower A', preview.blockWingTower, 'Block/Wing/Tower should be populated');
    System.assertEquals('Test Floor', preview.floorName, 'Floor should be populated');
    System.assertEquals('Test Unit', preview.unitName, 'Unit name should be populated');
    System.assertEquals(null, preview.existingApprovalStatus, 'Initial approval status should be null');
    System.assertEquals(null, preview.existingReason, 'Initial cancellation reason should be null');
    System.assertEquals(false, preview.alreadySubmitted, 'Booking should not already be submitted');
    System.assertNotEquals(null, preview.reasonFieldType, 'Reason field type should be populated');
    System.assert(preview.reasonFieldType == 'picklist' || preview.reasonFieldType == 'text', 'Reason field type should be picklist or text');
}


// ============================================================
// Test getPreview - Rejected
// ============================================================
@IsTest
static void testGetPreviewRejectedBooking() {

    Booking__c booking = getBooking();
    booking.Cancellation_Approval_Status__c = 'Rejected';
    booking.Cancellation_Reason__c = getValidCancellationReason();
    update booking;

    Test.startTest();
    CancelBookingController.BookingPreview preview = CancelBookingController.getPreview(booking.Id);
    Test.stopTest();

    System.assertEquals('Rejected', preview.existingApprovalStatus, 'Existing approval status should be Rejected');
    System.assertEquals(false, preview.alreadySubmitted, 'Rejected booking should be allowed for resubmission');
}


// ============================================================
// Test getPreview - Already Submitted
// ============================================================
@IsTest
static void testGetPreviewAlreadySubmitted() {

    Booking__c booking = getBooking();
    booking.Cancellation_Approval_Status__c = 'Submitted';
    booking.Cancellation_Reason__c = getValidCancellationReason();
    update booking;

    Test.startTest();
    CancelBookingController.BookingPreview preview = CancelBookingController.getPreview(booking.Id);
    Test.stopTest();

    System.assertEquals('Submitted', preview.existingApprovalStatus, 'Status should be Submitted');
    System.assertEquals(true, preview.alreadySubmitted, 'Submitted booking should be marked as already submitted');
}


// ============================================================
// Test getPreview - Null Booking Id
// ============================================================
@IsTest
static void testGetPreviewNullBookingId() {

    Test.startTest();

    try {
        CancelBookingController.getPreview(null);
        System.assert(false, 'Expected AuraHandledException');
    } catch (AuraHandledException e) {
        System.assert(e.getMessage().contains('No booking record was supplied.'), 'Incorrect error message: ' + e.getMessage());
    }

    Test.stopTest();
}


// ============================================================
// Test submitCancellation - Blank Reason
// ============================================================
@IsTest
static void testSubmitCancellationBlankReason() {

    Booking__c booking = getBooking();

    Test.startTest();

    try {
        CancelBookingController.submitCancellation(booking.Id, '');
        System.assert(false, 'Expected AuraHandledException for blank reason');
    } catch (AuraHandledException e) {
        System.assert(e.getMessage().contains('A cancellation reason is required.'), 'Incorrect error message: ' + e.getMessage());
    }

    Test.stopTest();
}


// ============================================================
// Test submitCancellation - Null Reason
// ============================================================
@IsTest
static void testSubmitCancellationNullReason() {

    Booking__c booking = getBooking();

    Test.startTest();

    try {
        CancelBookingController.submitCancellation(booking.Id, null);
        System.assert(false, 'Expected AuraHandledException for null reason');
    } catch (AuraHandledException e) {
        System.assert(e.getMessage().contains('A cancellation reason is required.'), 'Incorrect error message: ' + e.getMessage());
    }

    Test.stopTest();
}


// ============================================================
// Test submitCancellation - Already Submitted
// ============================================================
@IsTest
static void testSubmitCancellationAlreadySubmitted() {

    Booking__c booking = getBooking();
    booking.Cancellation_Approval_Status__c = 'Submitted';
    booking.Cancellation_Reason__c = getValidCancellationReason();
    update booking;

    Test.startTest();

    try {
        CancelBookingController.submitCancellation(booking.Id, getValidCancellationReason());
        System.assert(false, 'Expected AuraHandledException for already submitted booking');
    } catch (AuraHandledException e) {
        System.assert(e.getMessage().contains('This booking already has a cancellation'), 'Incorrect error message: ' + e.getMessage());
    }

    Test.stopTest();
}


// ============================================================
// Test submitCancellation - Null Booking Id
// ============================================================
@IsTest
static void testSubmitCancellationNullBookingId() {

    Test.startTest();

    try {
        CancelBookingController.submitCancellation(null, 'Customer requested cancellation');
        System.assert(false, 'Expected AuraHandledException');
    } catch (AuraHandledException e) {
        System.assert(e.getMessage().contains('No booking record was supplied.'), 'Incorrect error message: ' + e.getMessage());
    }

    Test.stopTest();
}


// ============================================================
// Test submitCancellation - Success
// ============================================================
@IsTest
static void testSubmitCancellationSuccess() {

    Booking__c booking = getBooking();
    String reason = getValidCancellationReason();

    Test.startTest();
    CancelBookingController.BookingPreview result = CancelBookingController.submitCancellation(booking.Id, '  ' + reason + '  ');
    Test.stopTest();

}


// ============================================================
// Test tagEvidenceFiles - Empty Inputs
// ============================================================
@IsTest
static void testTagEvidenceFilesEmptyInputs() {

    Booking__c booking = getBooking();

    Test.startTest();
    List<CancelBookingController.EvidenceFile> result1 = CancelBookingController.tagEvidenceFiles(null, new List<String>());
    List<CancelBookingController.EvidenceFile> result2 = CancelBookingController.tagEvidenceFiles(booking.Id, null);
    List<CancelBookingController.EvidenceFile> result3 = CancelBookingController.tagEvidenceFiles(booking.Id, new List<String>());
    Test.stopTest();
}


// ============================================================
// Test tagEvidenceFiles - Blank Document Id
// ============================================================
@IsTest
static void testTagEvidenceFilesBlankDocumentId() {

    Booking__c booking = getBooking();
    List<String> documentIds = new List<String>{'', '   '};

    Test.startTest();
    List<CancelBookingController.EvidenceFile> result = CancelBookingController.tagEvidenceFiles(booking.Id, documentIds);
    Test.stopTest();

    System.assertEquals(0, result.size(), 'Blank document ids should return empty list');
}


// ============================================================
// Test tagEvidenceFiles - Single File
// ============================================================
@IsTest
static void testTagEvidenceFiles() {

    Booking__c booking = getBooking();

    ContentVersion cv = new ContentVersion(Title = 'Customer Email', PathOnClient = 'CustomerEmail.pdf', VersionData = Blob.valueOf('Test file content'), FirstPublishLocationId = booking.Id);
    insert cv;

    cv = [SELECT Id, Title, ContentDocumentId, Description FROM ContentVersion WHERE Id = :cv.Id];

    Test.startTest();
    List<CancelBookingController.EvidenceFile> result = CancelBookingController.tagEvidenceFiles(booking.Id, new List<String>{String.valueOf(cv.ContentDocumentId)});
    Test.stopTest();

    System.assertEquals(1, result.size(), 'One evidence file should be returned');
    System.assertEquals(cv.ContentDocumentId, result[0].documentId, 'Document Id should match');
    System.assert(result[0].title.startsWith('Cancellation Evidence - ' + booking.Name + ' - 1'), 'Evidence title is incorrect: ' + result[0].title);
    System.assert(result[0].title.contains('Customer Email'), 'Original file title should be included');

    ContentVersion updatedVersion = [SELECT Id, Title, Description FROM ContentVersion WHERE Id = :cv.Id];

    System.assertEquals(result[0].title, updatedVersion.Title, 'ContentVersion title should be updated');
    System.assert(updatedVersion.Description.contains('Cancellation Evidence for booking ' + booking.Name), 'Description should contain cancellation evidence information');
    System.assert(updatedVersion.Description.contains('from the Cancel Booking action.'), 'Description should contain source information');
}


// ============================================================
// Test tagEvidenceFiles - Multiple Files
// ============================================================
@IsTest
static void testTagMultipleEvidenceFiles() {

    Booking__c booking = getBooking();

    ContentVersion cv1 = new ContentVersion(Title = 'Customer Email', PathOnClient = 'CustomerEmail.pdf', VersionData = Blob.valueOf('File 1'), FirstPublishLocationId = booking.Id);
    ContentVersion cv2 = new ContentVersion(Title = 'Cancellation Letter', PathOnClient = 'CancellationLetter.pdf', VersionData = Blob.valueOf('File 2'), FirstPublishLocationId = booking.Id);
    insert new List<ContentVersion>{cv1, cv2};

    List<ContentVersion> versions = [SELECT Id, ContentDocumentId, Title FROM ContentVersion WHERE Id IN :new Set<Id>{cv1.Id, cv2.Id}];
    List<String> documentIds = new List<String>();

    for (ContentVersion version : versions) {
        documentIds.add(String.valueOf(version.ContentDocumentId));
    }

    Test.startTest();
    List<CancelBookingController.EvidenceFile> result = CancelBookingController.tagEvidenceFiles(booking.Id, documentIds);
    Test.stopTest();

    System.assertEquals(2, result.size(), 'Two evidence files should be returned');

    for (CancelBookingController.EvidenceFile evidence : result) {
        System.assert(evidence.title.startsWith('Cancellation Evidence - ' + booking.Name), 'Incorrect evidence title: ' + evidence.title);
        System.assert(evidence.title.contains(' - 1 - ') || evidence.title.contains(' - 2 - '), 'Evidence sequence number is missing: ' + evidence.title);
    }
}


// ============================================================
// Test Evidence Numbering Across Uploads
// ============================================================
@IsTest
static void testEvidenceNumberingAcrossUploads() {

    Booking__c booking = getBooking();

    ContentVersion cv1 = new ContentVersion(Title = 'First Document', PathOnClient = 'FirstDocument.pdf', VersionData = Blob.valueOf('First file'), FirstPublishLocationId = booking.Id);
    insert cv1;

    cv1 = [SELECT Id, ContentDocumentId FROM ContentVersion WHERE Id = :cv1.Id];

    Test.startTest();
    List<CancelBookingController.EvidenceFile> firstResult = CancelBookingController.tagEvidenceFiles(booking.Id, new List<String>{String.valueOf(cv1.ContentDocumentId)});
    Test.stopTest();

    System.assertEquals(1, firstResult.size(), 'First upload should contain one file');
    System.assert(firstResult[0].title.contains(' - 1 - '), 'First evidence should have sequence number 1');

    ContentVersion cv2 = new ContentVersion(Title = 'Second Document', PathOnClient = 'SecondDocument.pdf', VersionData = Blob.valueOf('Second file'), FirstPublishLocationId = booking.Id);
    insert cv2;

    cv2 = [SELECT Id, ContentDocumentId FROM ContentVersion WHERE Id = :cv2.Id];
    List<CancelBookingController.EvidenceFile> secondResult = CancelBookingController.tagEvidenceFiles(booking.Id, new List<String>{String.valueOf(cv2.ContentDocumentId)});
   
    System.assertEquals(1, secondResult.size(), 'Second upload should contain one file');
    System.assert(secondResult[0].title.contains(' - 2 - '), 'Second evidence should have sequence number 2');
}


// ============================================================
// Test tagEvidenceFiles - No Matching File
// ============================================================
@IsTest
static void testTagEvidenceFilesNoMatchingFile() {

    Booking__c booking = getBooking();

    Test.startTest();
    List<CancelBookingController.EvidenceFile> result = CancelBookingController.tagEvidenceFiles(booking.Id, new List<String>{String.valueOf(UserInfo.getUserId())});
    Test.stopTest();

    System.assertEquals(0, result.size(), 'No matching ContentVersion should return empty list');
}

}