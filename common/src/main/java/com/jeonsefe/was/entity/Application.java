package com.jeonsefe.was.entity;

public class Application {
    private Long applicationId;
    private Long listingId;
    private Long userId;
    private int receiptNo;
    private int policyVersion;
    private Verdict verdict;

    public Application() {
    }

    public Application(Long listingId, Long userId, int receiptNo, int policyVersion, Verdict verdict) {
        this.listingId = listingId;
        this.userId = userId;
        this.receiptNo = receiptNo;
        this.policyVersion = policyVersion;
        this.verdict = verdict;
    }

    public Long getApplicationId() { return applicationId; }
    public void setApplicationId(Long applicationId) { this.applicationId = applicationId; }
    public Long getListingId() { return listingId; }
    public void setListingId(Long listingId) { this.listingId = listingId; }
    public Long getUserId() { return userId; }
    public void setUserId(Long userId) { this.userId = userId; }
    public int getReceiptNo() { return receiptNo; }
    public void setReceiptNo(int receiptNo) { this.receiptNo = receiptNo; }
    public int getPolicyVersion() { return policyVersion; }
    public void setPolicyVersion(int policyVersion) { this.policyVersion = policyVersion; }
    public Verdict getVerdict() { return verdict; }
    public void setVerdict(Verdict verdict) { this.verdict = verdict; }
}
