@IsTest
private class ChannelPartnerServiceTest {

    private static Channel_Partner__c partner(String name, String partnerName) {
        return new Channel_Partner__c(Name = name, Channel_Partner_Name__c = partnerName,
            Channel_Partner_Type__c = 'Individual', Channel_Partner_Status__c = 'Active',
            Mobile__c = '9876543210', PAN__c = 'ABCDE1234F', RERA_Registration_No__c = 'RERA-1');
    }

    private static Channel_Partner__c reload(Id id) {
        return [SELECT Name, Channel_Partner_Name__c, Channel_Partner_ID__c FROM Channel_Partner__c WHERE Id = :id];
    }

    @IsTest
    static void nameAndPartnerNameStayInStep() {
        Channel_Partner__c cp = partner('Sri Homes', null);
        insert cp;
        Channel_Partner__c r = reload(cp.Id);
        Assert.areEqual('Sri Homes', r.Channel_Partner_Name__c, 'Name copied to Channel Partner Name');
        Assert.isTrue(r.Channel_Partner_ID__c.startsWith('CP-'), 'CP number kept in its own field');

        update new Channel_Partner__c(Id = cp.Id, Name = 'Sri Homes LLP');
        Assert.areEqual('Sri Homes LLP', reload(cp.Id).Channel_Partner_Name__c, 'Name edit flows to Channel Partner Name');

        update new Channel_Partner__c(Id = cp.Id, Channel_Partner_Name__c = 'Sri Realty');
        Assert.areEqual('Sri Realty', reload(cp.Id).Name, 'Channel Partner Name edit flows to Name');
    }

    @IsTest
    static void blankNameTakesPartnerName() {
        List<Channel_Partner__c> rows = new List<Channel_Partner__c>{ partner(null, 'Only Partner Name') };
        ChannelPartnerService.syncName(rows, null);
        Assert.areEqual('Only Partner Name', rows[0].Name, 'Blank Name filled from Channel Partner Name');
    }
}