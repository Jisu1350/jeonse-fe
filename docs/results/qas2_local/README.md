# 로컬 QAS2 결과 (12/1, VirtualBox VM 6GB / PC 8GB)

| 파일 | 내용 |
|---|---|
| qas2_local_20261201_102412.csv | 1차: 차단기 재열림(빠른 오류 5%)으로 900초 실패. 차단기 열림 4번. 중간에 VM 멈춤(clock leap 5m13s) |
| qas2_local_20261201_105942.csv | 무효: mock 재시작 직후 시작(등기부 down 미적용) |
| qas2_local_20261201_111103.csv | 2차(차단기 보낸 순서 기준 수정 후): 4800건 모두 처리, 706.9초, 차단기 열림 1번, F3 바로 처리 0. 처리 중 속도 초당 9.5건. VM 멈춤으로 600초 초과 |
| qas2_local_20261201_113000.csv | 중단: VM 멈춤 |
| qas2_local_20261201_114015.csv | 중단: WAS 끄고 gateway만 측정했지만 VM 멈춤 |
| gateway_1차실패.log | 1차 gateway 로그 (BREAKER_OPEN/CLOSED 반복, clock leap) |

결론: 로컬은 PC 메모리 부족(85~88%)으로 VM이 멈춰 복구 시간을 신뢰할 수 없음. QAS2 판정은 AWS 결과로 함.
