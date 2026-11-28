package com.jeonsefe.was.verify;

/** validators.yaml의 한 단계 (지시서 3-3, 6-3). 로직 없음. */
public class ValidatorStep {
    private String name;
    private String url;
    private String dependsOn;
    private String passRule;
    private int sinceVersion;

    public String getName() { return name; }
    public void setName(String name) { this.name = name; }
    public String getUrl() { return url; }
    public void setUrl(String url) { this.url = url; }
    public String getDependsOn() { return dependsOn; }
    public void setDependsOn(String dependsOn) { this.dependsOn = dependsOn; }
    public String getPassRule() { return passRule; }
    public void setPassRule(String passRule) { this.passRule = passRule; }
    public int getSinceVersion() { return sinceVersion; }
    public void setSinceVersion(int sinceVersion) { this.sinceVersion = sinceVersion; }
}
