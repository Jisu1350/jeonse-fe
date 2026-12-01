package com.jeonsefe.was.verify;

import java.io.InputStream;
import java.net.InetAddress;
import java.net.URI;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.regex.Pattern;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;
import org.springframework.web.reactive.function.client.WebClient;
import org.yaml.snakeyaml.Yaml;

import com.jeonsefe.was.dataaccessor.ApplicationDao;
import com.jeonsefe.was.entity.Application;
import com.jeonsefe.was.entity.Verdict;

import jakarta.annotation.PostConstruct;

/**
 * 지시서 5-2 (세트 4, F5) + 세트 1의 "판정 먼저 저장 → 판정 전달(3초, 재전송 최대 2번)".
 * 판정 전달은 HTTP로 Internal L4(로컬: internal-lb nginx)를 거쳐 InternalController에 간다.
 */
@Service
public class PipelineExecutor {

    private static final Logger log = LoggerFactory.getLogger(PipelineExecutor.class);
    private static final String REGISTRY = "registry";
    private static final Pattern PASS_RULE = Pattern.compile("^\\s*\\w+\\s*==\\s*\\S+\\s*$");

    private final HttpVerificationAdapter adapter;
    private final ApplicationDao applicationDao;
    private final WebClient webClient;
    private final String internalLb;
    private final String configSource;
    private final String configPath;
    private final Duration verdictTimeout;
    private final int retryMax;
    private final long retryIntervalMs;
    private final long retryUntilMs;
    private final String server = hostname();
    /** 등기부 보류 결과를 이어서 처리할 스레드 (verify.threads). gateway가 결과를 보내면 바로 200을 주고 뒤에서 남은 단계를 돈다. */
    private final ThreadPoolExecutor registryResultPool;

    private volatile List<ValidatorStep> steps = Collections.emptyList();
    private volatile long loadedMtime = -1L;

    public PipelineExecutor(HttpVerificationAdapter adapter,
                            ApplicationDao applicationDao,
                            WebClient.Builder webClientBuilder,
                            @Value("${internal-lb}") String internalLb,
                            @Value("${config.source}") String configSource,
                            @Value("${config.path}") String configPath,
                            @Value("${verdict.timeout-ms}") long verdictTimeoutMs,
                            @Value("${verdict.retry-max}") int retryMax,
                            @Value("${verdict.retry-interval-ms}") long retryIntervalMs,
                            @Value("${verdict.retry-until-ms}") long retryUntilMs,
                            @Value("${verify.threads}") int threads) {
        this.adapter = adapter;
        this.applicationDao = applicationDao;
        this.webClient = webClientBuilder.build();
        this.internalLb = internalLb;
        this.configSource = configSource;
        this.configPath = configPath;
        this.verdictTimeout = Duration.ofMillis(verdictTimeoutMs);
        this.retryMax = retryMax;
        this.retryIntervalMs = retryIntervalMs;
        this.retryUntilMs = retryUntilMs;
        AtomicInteger seq = new AtomicInteger();
        this.registryResultPool = new ThreadPoolExecutor(threads, threads, 60L, TimeUnit.SECONDS,
                new LinkedBlockingQueue<>(),
                r -> {
                    Thread t = new Thread(r, "registry-result-" + seq.incrementAndGet());
                    t.setDaemon(true);
                    return t;
                });
        this.registryResultPool.allowCoreThreadTimeOut(true);
    }

    // ───────────── 실행 ─────────────

    public void run(Long applicationId) {
        Application app = applicationDao.findById(applicationId);
        if (app == null) {
            return;
        }
        runFrom(app, 0);
    }

    /** 등기부 보류 결과 (세트 2). IN_PROGRESS가 아니면 무시. */
    public void onRegistryResult(Long applicationId, Verdict verdict) {
        Application app = applicationDao.findById(applicationId);
        if (app == null || app.getVerdict() != Verdict.IN_PROGRESS) {
            log.info("등기부 결과 무시 app={} verdict={} (진행 중 아님)", applicationId, verdict);
            return;
        }
        // 남은 단계(업체 3종, 각 40~60초)는 뒤에서 돈다. 여기서 기다리면 gateway의 전달이 내부 LB 타임아웃(60초)에 걸려 재전송 → 같은 신청이 두 번 돈다.
        registryResultPool.execute(() -> {
            if (verdict == Verdict.FAIL) {
                saveAndSend(app, Verdict.FAIL);
                return;
            }
            runFrom(app, 1);   // registry는 항상 첫 단계 → 다음 단계부터
        });
    }

    private void runFrom(Application app, int startIndex) {
        List<ValidatorStep> plan = planFor(app.getPolicyVersion());
        Verdict result = Verdict.PASS;
        for (int i = startIndex; i < plan.size(); i++) {
            Verdict v = adapter.call(plan.get(i), app.getApplicationId());
            if (v == Verdict.WAITING) {
                return;                 // 등기부 보류: 결과는 나중에 onRegistryResult로
            }
            if (v == Verdict.FAIL) {
                result = Verdict.FAIL;
                break;
            }
        }
        saveAndSend(app, result);
    }

    /** 판정 먼저 저장 → 판정 전달 */
    private void saveAndSend(Application app, Verdict verdict) {
        applicationDao.saveVerdict(app.getApplicationId(), verdict);
        event("VERDICT_SAVED", app, "verdict=" + verdict);

        Map<String, Object> body = new LinkedHashMap<>();
        body.put("applicationId", app.getApplicationId());
        body.put("verdict", verdict.name());

        // 12/1 AWS QAS1 kill에서 발견: 죽은 WAS는 ALB가 502를 즉시 돌려줘서 재전송 2번이 10ms 안에 모두 죽은 서버로 감
        // (ALB가 헬스체크로 빼기 전 약 10초 동안). → 재전송 사이에 verdict.retry-interval-ms를 두고,
        //   retry-max번을 넘어도 판정 저장 뒤 verdict.retry-until-ms까지는 계속 재전송 (QAS1 기준 20초 안)
        long start = System.currentTimeMillis();
        for (int attempt = 0; ; attempt++) {
            try {
                webClient.post().uri(internalLb + "/internal/verdicts")
                        .bodyValue(body)
                        .retrieve()
                        .toBodilessEntity()
                        .timeout(verdictTimeout)
                        .block();
                return;
            } catch (RuntimeException e) {
                long elapsed = System.currentTimeMillis() - start;
                if (attempt >= retryMax && elapsed + retryIntervalMs >= retryUntilMs) {
                    break;
                }
                event("VERDICT_RESENT", app, "attempt=" + (attempt + 1) + " reason=" + reason(e));
                sleepQuietly(retryIntervalMs);
            }
        }
        // 판정은 이미 저장돼 있어 다음 판정의 continueFrom이 이어서 처리함
        event("VERDICT_SEND_FAILED", app, "");
    }

    /** sinceVersion ≤ policyVersion인 단계를 dependsOn 순서로. registry는 항상 첫 단계. */
    private List<ValidatorStep> planFor(int policyVersion) {
        List<ValidatorStep> picked = new ArrayList<>();
        for (ValidatorStep s : steps) {
            if (s.getSinceVersion() <= policyVersion) {
                picked.add(s);
            }
        }
        List<ValidatorStep> ordered = topoSort(picked);
        ordered.sort((a, b) -> Boolean.compare(!REGISTRY.equals(a.getName()), !REGISTRY.equals(b.getName())));
        return ordered;
    }

    // ───────────── 설정 읽기 ─────────────

    @PostConstruct
    void init() {
        if (!"file".equals(configSource)) {
            log.warn("config.source={} 는 아직 구현 전 (S3는 AWS 단계에서). file로 읽습니다.", configSource);
        }
        reload();
    }

    /** config.reload-interval-ms마다 파일 수정 시각을 보고, 바뀌었으면 reload() */
    @Scheduled(fixedDelayString = "${config.reload-interval-ms}", initialDelayString = "${config.reload-interval-ms}")
    void watch() {
        try {
            long mtime = Files.getLastModifiedTime(validatorsFile()).toMillis();
            if (mtime != loadedMtime) {
                reload();
            }
        } catch (Exception e) {
            log.warn("validators.yaml 확인 실패 : {}", e.toString());
        }
    }

    /** 읽기 → check → 통과하면 교체하고 true, 실패하면 이전 목록 유지하고 false */
    @SuppressWarnings("unchecked")
    public boolean reload() {
        Path file = validatorsFile();
        List<ValidatorStep> loaded = new ArrayList<>();
        long mtime;
        try (InputStream in = Files.newInputStream(file)) {
            mtime = Files.getLastModifiedTime(file).toMillis();
            Map<String, Object> root = new Yaml().load(in);
            for (Map<String, Object> m : (List<Map<String, Object>>) root.get("steps")) {
                ValidatorStep s = new ValidatorStep();
                s.setName(str(m.get("name")));
                s.setUrl(str(m.get("url")));
                s.setDependsOn(str(m.get("dependsOn")));
                s.setPassRule(str(m.get("passRule")));
                s.setSinceVersion(m.get("sinceVersion") == null ? 0 : Integer.parseInt(m.get("sinceVersion").toString()));
                loaded.add(s);
            }
        } catch (Exception e) {
            log.warn("EVENT CONFIG_REJECTED at={} server={} reason={}", System.currentTimeMillis(), server, e.toString());
            loadedMtime = fileMtime(file);
            return false;
        }
        loadedMtime = mtime;
        if (!check(loaded)) {
            log.warn("EVENT CONFIG_REJECTED at={} server={} reason=check", System.currentTimeMillis(), server);
            return false;
        }
        steps = Collections.unmodifiableList(loaded);
        log.info("EVENT CONFIG_RELOADED at={} server={} steps={}", System.currentTimeMillis(), server, loaded.size());
        return true;
    }

    /** 이름 중복 없음, dependsOn은 빈 문자열이거나 있는 이름, 순환 없음, url 형식, passRule 형식, sinceVersion ≥ 1 */
    private boolean check(List<ValidatorStep> candidate) {
        if (candidate.isEmpty()) {
            return false;
        }
        Set<String> names = new HashSet<>();
        for (ValidatorStep s : candidate) {
            if (s.getName().isEmpty() || !names.add(s.getName())) {
                return false;
            }
        }
        for (ValidatorStep s : candidate) {
            if (!s.getDependsOn().isEmpty() && !names.contains(s.getDependsOn())) {
                return false;
            }
            try {
                URI u = URI.create(s.getUrl());
                if (u.getScheme() == null || !(u.getScheme().equals("http") || u.getScheme().equals("https"))
                        || u.getHost() == null) {
                    return false;
                }
            } catch (IllegalArgumentException e) {
                return false;
            }
            if (!PASS_RULE.matcher(s.getPassRule()).matches()) {
                return false;
            }
            if (s.getSinceVersion() < 1) {
                return false;
            }
        }
        return topoSort(candidate) != null;
    }

    /** dependsOn 위상 정렬. 순환이 있으면 null. (dependsOn이 목록 밖이면 선행 없음으로 봄) */
    private List<ValidatorStep> topoSort(List<ValidatorStep> list) {
        Map<String, ValidatorStep> byName = new HashMap<>();
        for (ValidatorStep s : list) {
            byName.put(s.getName(), s);
        }
        List<ValidatorStep> out = new ArrayList<>();
        Set<String> done = new HashSet<>();
        Set<String> visiting = new HashSet<>();
        for (ValidatorStep s : list) {
            if (!visit(s, byName, done, visiting, out)) {
                return null;
            }
        }
        return out;
    }

    private boolean visit(ValidatorStep s, Map<String, ValidatorStep> byName, Set<String> done,
                          Set<String> visiting, List<ValidatorStep> out) {
        if (done.contains(s.getName())) {
            return true;
        }
        if (!visiting.add(s.getName())) {
            return false;   // 순환
        }
        ValidatorStep dep = byName.get(s.getDependsOn());
        if (dep != null && !visit(dep, byName, done, visiting, out)) {
            return false;
        }
        visiting.remove(s.getName());
        done.add(s.getName());
        out.add(s);
        return true;
    }

    // ───────────── 기타 ─────────────

    private Path validatorsFile() {
        return Path.of(configPath, "validators.yaml");
    }

    private long fileMtime(Path file) {
        try {
            return Files.getLastModifiedTime(file).toMillis();
        } catch (Exception e) {
            return -1L;
        }
    }

    private String str(Object o) {
        return o == null ? "" : o.toString();
    }

    private String reason(Throwable e) {
        String name = e.getClass().getSimpleName();
        if (e instanceof org.springframework.web.reactive.function.client.WebClientResponseException w) {
            return "http" + w.getStatusCode().value();
        }
        if (e.getCause() instanceof java.util.concurrent.TimeoutException) {
            return "timeout";
        }
        return name;
    }

    private void event(String type, Application app, String extra) {
        log.info("EVENT {} at={} server={} app={} listing={} {}",
                type, System.currentTimeMillis(), server, app.getApplicationId(), app.getListingId(), extra);
    }

    private static void sleepQuietly(long ms) {
        try {
            Thread.sleep(ms);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
    }

    private static String hostname() {
        String h = System.getenv("HOSTNAME");
        if (h != null && !h.isBlank()) {
            return h;
        }
        try {
            return InetAddress.getLocalHost().getHostName();
        } catch (Exception e) {
            return "unknown";
        }
    }
}
