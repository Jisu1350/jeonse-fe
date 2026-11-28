package com.jeonsefe.was.entity;

public class PendingRequest {
    private Long requestId;
    private Long applicationId;
    private Long listingId;
    private int receiptNo;
    private PendingStatus status;

    public Long getRequestId() { return requestId; }
    public void setRequestId(Long requestId) { this.requestId = requestId; }
    public Long getApplicationId() { return applicationId; }
    public void setApplicationId(Long applicationId) { this.applicationId = applicationId; }
    public Long getListingId() { return listingId; }
    public void setListingId(Long listingId) { this.listingId = listingId; }
    public int getReceiptNo() { return receiptNo; }
    public void setReceiptNo(int receiptNo) { this.receiptNo = receiptNo; }
    public PendingStatus getStatus() { return status; }
    public void setStatus(PendingStatus status) { this.status = status; }
}
