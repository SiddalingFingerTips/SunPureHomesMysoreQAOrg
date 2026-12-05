public class DialercontrollerOld {
    public string leadIds = '';
    
    public DialercontrollerOld(ApexPages.StandardSetController controller) {
        for(sobject so : controller.getSelected()) {
            leadIds = leadIds + ',' + so.get('id');
        }
    }
    
    public pagereference direct() {
        pagereference p = new pagereference('/lightning/n/Dialer?0.source=alohaHeader');
        return p;
    }
}