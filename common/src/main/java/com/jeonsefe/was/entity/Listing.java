package com.jeonsefe.was.entity;

public class Listing {
    private Long listingId;
    private int currentTurn;
    private Long confirmedApplicationId;
    private int failStreak;

    public Long getListingId() { return listingId; }
    public void setListingId(Long listingId) { this.listingId = listingId; }
    public int getCurrentTurn() { return currentTurn; }
    public void setCurrentTurn(int currentTurn) { this.currentTurn = currentTurn; }
    public Long getConfirmedApplicationId() { return confirmedApplicationId; }
    public void setConfirmedApplicationId(Long confirmedApplicationId) { this.confirmedApplicationId = confirmedApplicationId; }
    public int getFailStreak() { return failStreak; }
    public void setFailStreak(int failStreak) { this.failStreak = failStreak; }
}
