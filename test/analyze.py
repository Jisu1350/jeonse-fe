# QAS1 결과 정리: 회차별 표(Markdown), 요약, 그래프(PNG)
# 사용: python test/analyze.py test/results/qas1_<날짜시각>.csv
# 만드는 파일: 같은 이름의 _summary.md, _graph.png
import csv
import math
import os
import sys

LIMIT_S = 20.0
REQUIRED_PASS = 19

csv_path = sys.argv[1]
base = os.path.splitext(csv_path)[0]

rows = []
with open(csv_path, encoding="utf-8") as f:
    for row in csv.DictReader(f):
        rows.append(row)

if not rows:
    print("결과 행이 없습니다.")
    sys.exit(1)


def delay_value(text):
    if text == "inf":
        return math.inf
    if text in ("", "NA"):
        return None
    return float(text)


total = len(rows)
passed = sum(1 for r in rows if r["pass"] == "true")
finite = [delay_value(r["max_delay_s"]) for r in rows]
finite = [d for d in finite if d is not None and d != math.inf]
resents = [int(r["resent_count"]) for r in rows]
verdicts = [int(r["verdicts_in_window"]) for r in rows]

avg_delay = sum(finite) / len(finite) if finite else float("nan")
max_delay = max(finite) if finite else float("nan")
avg_resent = sum(resents) / len(resents)
ok = "합격" if (passed >= REQUIRED_PASS and total >= 20) else ("기준 미달" if total >= 20 else "진행 중(20회 미만)")

fault = rows[0].get("fault") or "kill"
target = rows[0].get("target") or "local"
env_name = {"local": "로컬 docker-compose", "aws": "AWS"}.get(target, target)
fault_name = {"kill": "kill(프로세스 죽임)", "pause": "pause(응답 없음)"}.get(fault, fault)
send_failed = sum(int(r.get("send_failed") or 0) for r in rows)

summary = (
    f"QAS1 ({env_name}, 장애 {fault_name}): {total}회 중 {passed}회 합격(기준 20회 중 {REQUIRED_PASS}회), "
    f"회차별 최대 지연 평균 {avg_delay:.2f}초·최대 {max_delay:.2f}초, 재전송 평균 {avg_resent:.1f}건, "
    f"전송 실패(VERDICT_SEND_FAILED) {send_failed}건 → {ok}"
)

lines = ["# QAS1 결과", "", summary, "",
         "| 회차 | 죽인 WAS | 판정 수(10초 안) | 최대 지연(초) | 재전송 | 짝 없음 | 합격 |",
         "|---|---|---|---|---|---|---|"]
for r in rows:
    warn = " ⚠" if int(r["verdicts_in_window"]) < 20 else ""
    lines.append(
        f"| {r['run']} | {r['killed_was']} | {r['verdicts_in_window']}{warn} | {r['max_delay_s']} | "
        f"{r['resent_count']} | {r['unmatched']} | {'O' if r['pass'] == 'true' else 'X'} |"
    )
lines += ["", "⚠ = 판정 20건 미만 (측정 재료 부족)", ""]
md = "\n".join(lines)

with open(base + "_summary.md", "w", encoding="utf-8") as f:
    f.write(md)
print(md)
print(f"저장: {base}_summary.md")

# ---- 그래프 ----
try:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from matplotlib import font_manager
except ImportError:
    print("matplotlib이 없어 그래프는 건너뜀 (pip install matplotlib)")
    sys.exit(0)

for name in ("Malgun Gothic", "AppleGothic", "NanumGothic", "Noto Sans CJK KR"):
    if any(name == f.name for f in font_manager.fontManager.ttflist):
        matplotlib.rcParams["font.family"] = name
        break
matplotlib.rcParams["axes.unicode_minus"] = False

runs = [int(r["run"]) for r in rows]
cap = max([LIMIT_S * 1.5] + [d * 1.1 for d in finite])
heights, colors = [], []
for r in rows:
    d = delay_value(r["max_delay_s"])
    if d is None:
        heights.append(0)
        colors.append("#B4B2A9")
    elif d == math.inf:
        heights.append(cap)
        colors.append("#E24B4A")
    else:
        heights.append(d)
        colors.append("#378ADD" if d <= LIMIT_S else "#E24B4A")

fig, ax = plt.subplots(figsize=(10, 4.5))
ax.bar(runs, heights, color=colors)
ax.axhline(LIMIT_S, color="#E24B4A", linestyle="--", linewidth=1.5, label=f"기준 {LIMIT_S:.0f}초")
for x, r in zip(runs, rows):
    if r["max_delay_s"] == "inf":
        ax.text(x, cap, "짝 없음", ha="center", va="bottom", fontsize=8)
ax.set_xlabel("회차")
ax.set_ylabel("회차별 최대 지연 (초)")
ax.set_title(f"QAS1 {env_name} · {fault} : 확정 중단 시간 ({passed}/{total} 합격)")
ax.set_xticks(runs)
ax.legend()
fig.tight_layout()
fig.savefig(base + "_graph.png", dpi=150)
print(f"저장: {base}_graph.png")
