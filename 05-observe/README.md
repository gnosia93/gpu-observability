# 05. 메트릭 관찰

nccl-tests 가 돌고 있는 동안 Grafana 의 **GPU & EFA Observability** 대시보드를 보면서 아래 실습을 진행합니다.

```bash
kubectl port-forward -n monitoring svc/kube-prometheus-stack-grafana 3000:80
# http://localhost:3000  (admin / workshop1234!)
```

대시보드 우측 상단 시간 범위는 `Last 15 minutes`, 새로고침 `10s` 를 권장합니다.

## 대시보드 구성

| Row | 패널 | 관찰 포인트 |
|---|---|---|
| Overview | GPU 수, 평균 Util, 총 전력, 최고 온도, EFA 총 송신 | 한눈에 상태 확인 |
| GPU 사용률 | GPU Util, SM/Tensor Active, FB Used, DRAM Active | "바쁜 것" vs "연산하는 것" 의 차이 |
| 전력/온도/클럭 | Power, Temp, SM Clock | 부하 패턴, 스로틀링 |
| 인터커넥트 | PCIe TX/RX, NVLink TX/RX | 노드 내부 GPU 간 / GPU↔NIC 데이터 경로 |
| 네트워크 | EFA TX/RX, EFA RDMA, ENI TX/RX, EFA 에러 | EFA vs TCP 경로 비교 |
| 워크로드 매핑 | Pod 별 GPU Util | 어떤 Pod 가 어떤 GPU 를 쓰는지 |

---

## 실습 1. "GPU Util 100%" 의 함정

EFA Job 실행 중 **GPU Utilization** 과 **SM Active / Tensor Active** 패널을 비교하세요.

- `DCGM_FI_DEV_GPU_UTIL` 은 큰 메시지 구간에서 거의 100% 근처까지 올라갑니다.
- 반면 `DCGM_FI_PROF_SM_ACTIVE` 는 훨씬 낮고, `PIPE_TENSOR_ACTIVE` 는 거의 0 입니다.

**왜?** GPU_UTIL 은 "샘플 구간 동안 커널이 하나라도 실행 중이었던 시간 비율" 입니다.
NCCL 통신 커널은 소수의 SM 만 점유한 채 네트워크를 기다리며 오래 실행되므로, GPU_UTIL 은 높지만 실제 연산 자원은 거의 놀고 있습니다.

> 학습 워크로드에서 GPU 효율을 판단할 때는 GPU_UTIL 보다 **SM_ACTIVE / TENSOR_ACTIVE** 를 보는 것이 정확합니다.

Prometheus(`localhost:9090`) 또는 Grafana Explore 에서 직접 확인:

```promql
avg by (node) (DCGM_FI_DEV_GPU_UTIL)
avg by (node) (DCGM_FI_PROF_SM_ACTIVE) * 100
avg by (node) (DCGM_FI_PROF_PIPE_TENSOR_ACTIVE) * 100
```

## 실습 2. nccl-tests 의 메시지 크기 sweep 패턴 읽기

nccl-tests 는 8B → 2GB 로 메시지 크기를 키우며 측정하고, 이를 `TEST_LOOPS` 회 반복합니다.

- **EFA TX/RX** 패널에서 톱니 모양(점점 증가하다 다음 loop 에서 리셋) 패턴이 보입니다.
- 작은 메시지 구간은 **latency 바운드**(대역폭 낮음), 큰 메시지 구간은 **bandwidth 바운드**(링크 한계에 근접) 입니다.
- 패널의 피크 값과 Launcher 로그의 큰 메시지 `busbw` 를 비교해 보세요.

```promql
# 노드별 EFA 송신 대역폭 (Gbps)
sum by (node) (rate(efa_hw_counter_total{counter="tx_bytes"}[1m])) * 8 / 1e9
```

> 대시보드의 EFA 수치는 노드의 모든 EFA 트래픽(wire bytes)이고, busbw 는 NCCL 알고리즘 기준의 환산값이라 정확히 일치하지는 않습니다. 추세와 상한을 비교하는 용도로 보세요.

## 실습 3. EFA vs TCP Socket 비교

[04 의 3번](../04-nccl-tests/README.md#3-비교-실험-tcp-socket-으로-실행) 으로 Socket Job 을 실행하고 같은 대시보드를 봅니다.

| 패널 | EFA Job | Socket Job |
|---|---|---|
| EFA TX/RX | 높음 | ~0 |
| ENI (커널 TCP/IP) TX/RX | ~0 (MPI 부트스트랩 정도) | 높음 |
| 노드 CPU 사용률 (`node_cpu_seconds_total`) | 낮음 | 높음 (커널 네트워크 스택 처리) |
| nccl busbw (로그) | 높음 | 낮음 |

```promql
# 노드별 CPU 사용률 (%)
100 - avg by (node) (rate(node_cpu_seconds_total{mode="idle", node=~".+"}[1m])) * 100

# ENI 송신 대역폭 (Gbps)
sum by (node) (rate(node_network_transmit_bytes_total{device=~"ens.*|eth.*"}[1m])) * 8 / 1e9
```

**포인트:** EFA 트래픽은 OS bypass(SRD 프로토콜, 사용자 공간에서 NIC 직접 접근)라서 커널 네트워크 통계에 나타나지 않습니다.
"네트워크 모니터링에 트래픽이 안 보인다 = 통신을 안 한다" 가 아니라는 점, 그리고 **EFA 는 디바이스 카운터로 따로 봐야 한다** 는 점이 핵심입니다.

두 결과의 Avg bus bandwidth 를 기록해 보세요.

| 인스턴스 | EFA Avg busbw | Socket Avg busbw | 배수 |
|---|---|---|---|
| (직접 기록) | | | |

## 실습 4. 노드 내부 경로: PCIe / NVLink

- **g5/g6** (NVLink 없음): 노드 내부 GPU 간 통신과 GPU↔EFA 통신 모두 PCIe 를 경유 → **PCIe TX/RX** 가 크게 증가, NVLink 패널은 No data
- **p4d/p5** (NVSwitch): 노드 내부 통신은 **NVLink TX/RX** 로, 노드 간 통신은 GPUDirect RDMA 로 EFA 가 GPU 메모리를 직접 읽기 때문에 **EFA RDMA Read/Write** 패널이 증가

```promql
sum by (node) (DCGM_FI_PROF_PCIE_TX_BYTES) / 1e9      # GB/s
sum by (node) (DCGM_FI_PROF_NVLINK_TX_BYTES) / 1e9    # GB/s (p4d/p5)
sum by (node) (rate(efa_hw_counter_total{counter="rdma_read_bytes"}[1m])) / 1e9
```

> g5 에서 `EFA_RDMA=0` 이면 NCCL 이 GPU 메모리 → 호스트 메모리(bounce buffer) → EFA 경로를 쓰므로 PCIe 트래픽이 더 늘어납니다.

## 실습 5. 전력 / 온도 / 클럭

- 통신 위주 워크로드라 전력은 TDP(A10G 150W, A100 400W, H100 700W) 대비 낮게 유지됩니다.
- **SM Clock** 이 부하 중 떨어진다면 전력/온도 스로틀링을 의심합니다.

```promql
# TDP 대비 전력 사용 비율 (A10G 예시)
DCGM_FI_DEV_POWER_USAGE / 150 * 100

# 클럭 스로틀 원인 비트마스크 (0 이면 정상, counters CSV 에 포함된 경우에만 수집)
DCGM_FI_DEV_CLOCK_THROTTLE_REASONS
```

## 실습 6. Pod ↔ GPU 매핑

**Pod 별 GPU Util** 패널에서 `default/nccl-tests-efa-worker-0`, `worker-1` 이 각각 4개 GPU 에 매핑된 것을 확인합니다.
dcgm-exporter 가 kubelet 의 pod-resources API(`/var/lib/kubelet/pod-resources`)를 조회해 GPU UUID ↔ Pod 를 연결한 결과입니다.

```promql
count by (namespace, pod, node) (DCGM_FI_DEV_GPU_UTIL{pod!=""})
```

## 실습 7. (도전) 알림 규칙 만들어 보기

아래 조건을 PrometheusRule 로 작성해 보세요.

1. GPU 온도 85°C 초과 5분 지속
2. XID 에러 발생 (`DCGM_FI_DEV_XID_ERRORS > 0`)
3. GPU 를 할당받았는데 10분간 SM Active < 5% (유휴 GPU 낭비)
4. EFA `rx_drops` 증가

<details>
<summary>예시 답안</summary>

```yaml
apiVersion: monitoring.coreos.com/v1
kind: PrometheusRule
metadata:
  name: gpu-efa-alerts
  namespace: monitoring
spec:
  groups:
    - name: gpu
      rules:
        - alert: GPUHighTemperature
          expr: DCGM_FI_DEV_GPU_TEMP > 85
          for: 5m
        - alert: GPUXidError
          expr: DCGM_FI_DEV_XID_ERRORS > 0
        - alert: GPUAllocatedButIdle
          expr: avg_over_time(DCGM_FI_PROF_SM_ACTIVE{pod!=""}[10m]) < 0.05
          for: 10m
    - name: efa
      rules:
        - alert: EFARxDrops
          expr: rate(efa_hw_counter_total{counter="rx_drops"}[5m]) > 0
          for: 5m
```

</details>

다음: [06. 정리](../06-cleanup/README.md)
