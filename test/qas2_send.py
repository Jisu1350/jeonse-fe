# QAS2 보조: gateway(POST /gateway/registry)에 정해진 속도로 요청을 보낸다.
# 사용:
#   python3 test/qas2_send.py <gateway URL> <id 파일> <초당 건수> [stop 파일]
#   - id 파일: 한 줄에 "applicationId receiptNo"
#   - stop 파일을 주면: 그 파일이 생길 때까지 id를 처음부터 다시 돌며 계속 보냄 (F3 확인용 새 요청)
#     안 주면: 파일의 id를 한 번씩 다 보내고 끝
# 출력(마지막 한 줄): sent,waiting,pass,fail,error
import json
import os
import sys
import threading
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor

url = sys.argv[1].rstrip("/") + "/gateway/registry"
ids = [tuple(line.split()) for line in open(sys.argv[2], encoding="utf-8") if line.strip()]
rate = float(sys.argv[3])
stop_file = sys.argv[4] if len(sys.argv) > 4 else None

counts = {"sent": 0, "waiting": 0, "pass": 0, "fail": 0, "error": 0}
lock = threading.Lock()


def send(app_id, receipt_no):
    body = json.dumps({"applicationId": int(app_id), "receiptNo": int(receipt_no)}).encode()
    req = urllib.request.Request(url, data=body, headers={"Content-Type": "application/json"}, method="POST")
    key = "error"
    try:
        with urllib.request.urlopen(req, timeout=120) as res:
            v = json.loads(res.read().decode()).get("verdict", "")
            key = {"WAITING": "waiting", "PASS": "pass", "FAIL": "fail"}.get(v, "error")
    except Exception:
        key = "error"
    with lock:
        counts[key] += 1


interval = 1.0 / rate
start = time.monotonic()
i = 0
with ThreadPoolExecutor(max_workers=200) as pool:
    while True:
        if stop_file is None and i >= len(ids):
            break
        if stop_file is not None and os.path.exists(stop_file):
            break
        app_id, receipt_no = ids[i % len(ids)]
        target = start + i * interval
        wait = target - time.monotonic()
        if wait > 0:
            time.sleep(wait)
        pool.submit(send, app_id, receipt_no)
        with lock:
            counts["sent"] += 1
        i += 1

print("{sent},{waiting},{pass},{fail},{error}".format(**counts))
