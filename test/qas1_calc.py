# QAS1 회차 값 계산 (qas1_run.sh가 회차마다 부름)
# 사용: python test/qas1_calc.py <EVENT 로그 파일> <T0 ms> <WINDOW 초> <OBSERVE 초> <LIMIT 초>
# 출력(한 줄): verdicts_in_window,max_delay_s,resent_count,unmatched,pass
#
# 규칙 (지시서 13-2 QAS1):
#  - T0 <= at < T0+WINDOW 인 VERDICT_SAVED 마다
#    같은 app 의 CONFIRM_DONE 중 at 이 더 늦은 것 가운데 가장 이른 것과 짝짓기
#  - 지연 = CONFIRM_DONE.at - VERDICT_SAVED.at
#  - 회차 값 = 지연의 최대값. 짝 없는 판정이 하나라도 있으면 무한대(실패)
#  - T0 <= at < T0+OBSERVE 구간의 VERDICT_RESENT 개수도 셈
import re
import sys

log_path = sys.argv[1]
t0 = int(sys.argv[2])
window_ms = float(sys.argv[3]) * 1000
observe_ms = float(sys.argv[4]) * 1000
limit_s = float(sys.argv[5])

EVENT = re.compile(r"EVENT (\w+) (.*)")

saved = []      # (app, at)
done = {}       # app -> [at, ...]
resent = 0

with open(log_path, encoding="utf-8", errors="ignore") as f:
    for line in f:
        m = EVENT.search(line)
        if not m:
            continue
        kind = m.group(1)
        kv = dict(p.split("=", 1) for p in m.group(2).split() if "=" in p)
        try:
            at = int(kv.get("at", ""))
        except ValueError:
            continue
        app = kv.get("app")
        if kind == "VERDICT_SAVED" and t0 <= at < t0 + window_ms:
            saved.append((app, at))
        elif kind == "CONFIRM_DONE":
            done.setdefault(app, []).append(at)
        elif kind == "VERDICT_RESENT" and t0 <= at < t0 + observe_ms:
            resent += 1

delays = []
unmatched = 0
for app, at in saved:
    later = [d for d in done.get(app, []) if d >= at]
    if later:
        delays.append((min(later) - at) / 1000.0)
    else:
        unmatched += 1

if not saved:
    max_delay = "NA"
    passed = False
elif unmatched > 0:
    max_delay = "inf"
    passed = False
else:
    value = max(delays)
    max_delay = f"{value:.3f}"
    passed = value <= limit_s

if len(saved) < 20:
    print(f"  WARN: 판정 부족 ({len(saved)}건 < 20)", file=sys.stderr)

print(f"{len(saved)},{max_delay},{resent},{unmatched},{str(passed).lower()}")
