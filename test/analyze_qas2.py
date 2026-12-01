# QAS2 결과 정리: 회차별 표(Markdown), 요약, 그래프(PNG)
# 사용: python3 test/analyze_qas2.py test/results/qas2_<환경>_<날짜시각>.csv
# 만드는 파일: 같은 이름의 _summary.md, _graph.png
import csv
import math
import os
import sys

LIMIT_S = 600.0        # 합격 기준 (QAS2: 10분 안에 보류 전부 처리)
CALC_S = 569.0         # 계산값 (4,800건 ÷ 초당 10회 + 응답 지연 등)
REQUIRED_PASS = 19

csv_path = sys.argv[1]
base = os.path.splitext(csv_path)[0]
env = "AWS" if "_aws_" in os.path.basename(csv_path) else "로컬 docker-compose"

with open(csv_path, encoding="utf-8") as f:
    rows = list(csv.DictReader(f))
if not rows:
    print("결과 행이 없습니다.")
    sys.exit(1)


def rec(r):
    v = r["recovery_s"]
    return math.inf if v in ("inf", "", "NA") else float(v)


total = len(rows)
passed = sum(1 for r in rows if r["pass"] == "true")
finite = [rec(r) for r in rows if rec(r) != math.inf]
avg = sum(finite) / len(finite) if finite else float("nan")
mx = max(finite) if finite else float("nan")
f3_direct = sum(int(r["f3_direct"] or 0) for r in rows)
if total >= 20:
    verdict = "합격" if passed >= REQUIRED_PASS else "기준 미달"
else:
    verdict = f"{total}회 중 {passed}회 합격"

summary = (f"QAS2 ({env}): {total}회 중 {passed}회 합격(기준 {LIMIT_S:.0f}초), "
           f"복구 시간 평균 {avg:.1f}초·최대 {mx:.1f}초 (계산값 {CALC_S:.0f}초), "
           f"복구 중 새 요청이 바로 처리된 수 {f3_direct}건(0이어야 F3) → {verdict}")

lines = ["# QAS2 결과", "", summary, "",
         "| 회차 | 복구 시간(초) | 합격 | 차단기 열림 | 보류(복구 시작 때) | F3 새 요청 | 바로 처리(0이어야 함) |",
         "|---|---|---|---|---|---|---|"]
for r in rows:
    lines.append(f"| {r['run']} | {r['recovery_s']} | {'O' if r['pass'] == 'true' else 'X'} | "
                 f"{r['breaker_open_count']} | {r['pending_at_rec']} | {r['f3_sent']} | {r['f3_direct']} |")
lines += ["", "- 4,800건은 빠르게 넣고 복구 시간만 잰다 (T_rec = 등기부 up, T_end = 그 전에 보류된 건이 모두 DONE).", ""]
md = "\n".join(lines)
with open(base + "_summary.md", "w", encoding="utf-8") as f:
    f.write(md)
print(md)
print(f"저장: {base}_summary.md")

try:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from matplotlib import font_manager
except ImportError:
    print("matplotlib이 없어 그래프는 건너뜀 (sudo apt install python3-matplotlib)")
    sys.exit(0)

for name in ("Malgun Gothic", "AppleGothic", "NanumGothic", "Noto Sans CJK KR"):
    if any(name == f.name for f in font_manager.fontManager.ttflist):
        matplotlib.rcParams["font.family"] = name
        break
matplotlib.rcParams["axes.unicode_minus"] = False

runs = [int(r["run"]) for r in rows]
cap = max([LIMIT_S * 1.5] + [d * 1.1 for d in finite])
heights = [cap if rec(r) == math.inf else rec(r) for r in rows]
colors = ["#E24B4A" if (h > LIMIT_S) else "#378ADD" for h in heights]

fig, ax = plt.subplots(figsize=(10, 4.5))
ax.bar(runs, heights, color=colors)
ax.axhline(LIMIT_S, color="#E24B4A", linestyle="--", linewidth=1.5, label=f"기준 {LIMIT_S:.0f}초")
ax.axhline(CALC_S, color="#5F5E5A", linestyle=":", linewidth=1.5, label=f"계산값 {CALC_S:.0f}초")
for x, r in zip(runs, rows):
    if rec(r) == math.inf:
        ax.text(x, cap, "900초 초과", ha="center", va="bottom", fontsize=8)
ax.set_xlabel("회차")
ax.set_ylabel("복구 시간 (초)")
ax.set_title(f"QAS2 등기부 장애 후 보류 4,800건 처리 시간 - {env} ({passed}/{total} 합격)")
ax.set_xticks(runs)
ax.legend(loc="lower right")
fig.tight_layout()
fig.savefig(base + "_graph.png", dpi=150)
print(f"저장: {base}_graph.png")
