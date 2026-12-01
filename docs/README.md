# JEONSE:FE 설계 문서

- 구현 기준: `7_구현지시서_AI용.md` (이 문서와 그림이 다르면 그림이 맞음)
- 숫자 기준: `JEONSE_FE_최종_QAS_상수.md`
- 그림 원본: EA 모델 (11/28 확정, 빈 곳 G1~G7 반영)

## Runtime View (views/1_runtime, 13장)
| 파일 | EA 그림 이름 |
|---|---|
| cmp0_overall.png | 0. 전체구조 |
| cmp1_confirm_set1.png | 1. 확정처리(세트1) |
| cmp2_registry_set2.png | 2. 등기부 호출 경로(세트2) |
| cmp3_verify_start_set3.png | 3. 검증시작(세트3) |
| cmp4_verify_server_set4.png | 4. 검증 서버 내부(세트4) |
| cmpF2_apply.png | F2. 접수 |
| sd_S1_apply.png | S1. 신청과 접수번호 발급 |
| sd_S2_order_F1.png | S2. 순서지키기(기능F1) |
| sd_S3_confirm_failover_set1.png | S3. 확정서버 장애 중 확정 (세트1) |
| sd_S4_registry_recovery_set2.png | S4. 등기부 업체 장애와 복구 (세트2) |
| sd_S5_succession_set3.png | S5. 연속 탈락 후 승계 (세트3) |
| sd_S6_add_step_set4.png | S6. 새 검증 단계 추가 (세트4) |
| sd_S7_result.png | S7. 결과확인 |

## Module View (views/2_module, 6장)
| 파일 | EA 그림 이름 |
|---|---|
| pkg_module_view.png | Module View (패키지) |
| class_confirm.png | 클래스_확정 |
| class_apply.png | 클래스_접수 |
| class_result.png | 클래스_결과조회 |
| class_registry_breaker.png | 클래스_등기부차단 |
| class_verify_config.png | 클래스_검증설정 |

## Allocation View (views/3_allocation, 1장)
| 파일 | EA 그림 이름 |
|---|---|
| deployment.png | 배치도 |

## Test (views/4_test, 1장)
| 파일 | EA 그림 이름 |
|---|---|
| test_quality.png | 품질 테스트 |