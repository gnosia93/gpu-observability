# 03. Observability 스택

```
GPU Node ──┬─ dcgm-exporter  :9400  (GPU)          ─┐
           ├─ efa-exporter   :9101  (EFA hw_counters)├─▶ Prometheus ─▶ Grafana
           └─ node-exporter  :9100  (CPU/ENI/...)   ─┘
```

## 1. kube-prometheus-stack (Prometheus + Grafana + node-exporter)

```bash
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update

helm upgrade -i kube-prometheus-stack prometheus-community/kube-prometheus-stack \
  -n monitoring --create-namespace \
  -f 03-observability/kube-prometheus-stack-values.yaml

kubectl get pods -n monitoring
```

[`kube-prometheus-stack-values.yaml`](kube-prometheus-stack-values.yaml) 포인트:

- `serviceMonitorSelectorNilUsesHelmValues: false` — `release` 라벨 없이도 모든 ServiceMonitor/PodMonitor 수집
- 모니터링 컴포넌트는 `role: system` 노드에 배치, node-exporter 만 전체 노드에 배치
- node-exporter 메트릭에 `node` 라벨 추가 → GPU 메트릭과 같은 키로 비교

## 2. dcgm-exporter (GPU 메트릭)

```bash
helm repo add gpu-helm-charts https://nvidia.github.io/dcgm-exporter/helm-charts
helm repo update

helm upgrade -i dcgm-exporter gpu-helm-charts/dcgm-exporter \
  -n monitoring \
  -f 03-observability/dcgm-exporter-values.yaml

kubectl get pods -n monitoring -l app.kubernetes.io/name=dcgm-exporter -o wide
```

메트릭 직접 확인:

```bash
kubectl port-forward -n monitoring svc/dcgm-exporter 9400:9400 &
curl -s localhost:9400/metrics | grep -E '^DCGM_FI_(DEV_GPU_UTIL|PROF_SM_ACTIVE|DEV_POWER_USAGE)' | head
kill %1
```

### 주요 DCGM 메트릭

| 메트릭 | 단위 | 의미 |
|---|---|---|
| `DCGM_FI_DEV_GPU_UTIL` | % | 커널이 실행 중인 시간 비율 (nvidia-smi 의 GPU-Util) |
| `DCGM_FI_PROF_SM_ACTIVE` | 0~1 | SM 이 최소 1개 warp 를 실행 중인 비율 (실제 연산 활용도에 더 가까움) |
| `DCGM_FI_PROF_PIPE_TENSOR_ACTIVE` | 0~1 | Tensor Core 파이프 활용률 |
| `DCGM_FI_PROF_DRAM_ACTIVE` | 0~1 | HBM/GDDR 메모리 인터페이스 활용률 |
| `DCGM_FI_DEV_FB_USED` | MiB | GPU 메모리 사용량 |
| `DCGM_FI_DEV_POWER_USAGE` | W | 전력 |
| `DCGM_FI_DEV_GPU_TEMP` | °C | 온도 |
| `DCGM_FI_DEV_SM_CLOCK` | MHz | SM 클럭 (스로틀링 확인) |
| `DCGM_FI_PROF_PCIE_TX/RX_BYTES` | B/s | PCIe 대역폭 |
| `DCGM_FI_PROF_NVLINK_TX/RX_BYTES` | B/s | NVLink 대역폭 (p4d/p5) |
| `DCGM_FI_DEV_XID_ERRORS` | code | 마지막 XID 에러 코드 (하드웨어/드라이버 이상) |

## 3. efa-exporter (EFA 메트릭)

EFA 는 커널 TCP/IP 스택을 우회(OS bypass)하므로 node-exporter 의 `node_network_*` 에는 EFA 트래픽이 보이지 않습니다.
[`efa-exporter.yaml`](efa-exporter.yaml) 은 `/sys/class/infiniband/<dev>/ports/<port>/hw_counters/*` 를 읽어
`efa_hw_counter_total{device,port,counter}` 로 노출하는 작은 Python DaemonSet 입니다.

```bash
kubectl apply -f 03-observability/efa-exporter.yaml
kubectl get pods -n efa-exporter -o wide

POD=$(kubectl get pod -n efa-exporter -o jsonpath='{.items[0].metadata.name}')
kubectl exec -n efa-exporter $POD -- python3 -c \
  "import urllib.request;print(urllib.request.urlopen('http://localhost:9101/metrics').read().decode())" | head -30
```

주요 counter: `tx_bytes`, `rx_bytes`, `tx_pkts`, `rx_pkts`, `send_bytes`, `recv_bytes`, `rdma_read_bytes`, `rdma_write_bytes`, `rx_drops`

## 4. Grafana 대시보드 등록

Grafana sidecar 가 `grafana_dashboard=1` 라벨이 붙은 ConfigMap 을 자동으로 로드합니다.

```bash
kubectl create configmap gpu-efa-dashboard -n monitoring \
  --from-file=03-observability/dashboards/gpu-efa-dashboard.json \
  --dry-run=client -o yaml | kubectl apply -f -
kubectl label configmap gpu-efa-dashboard -n monitoring grafana_dashboard=1 --overwrite
```

## 5. Grafana 접속

```bash
kubectl port-forward -n monitoring svc/kube-prometheus-stack-grafana 3000:80
```

- URL: http://localhost:3000
- ID / PW: `admin` / `workshop1234!`
- Dashboards → **GPU & EFA Observability**

(선택) NVIDIA 공식 대시보드도 추가: Dashboards → New → Import → ID `12239` → Prometheus 데이터소스 선택

## 6. 수집 확인

Prometheus 타깃 상태 확인:

```bash
kubectl port-forward -n monitoring svc/kube-prometheus-stack-prometheus 9090:9090
```

http://localhost:9090/targets 에서 `dcgm-exporter`, `efa-exporter` 타깃이 GPU 노드 수(2개)만큼 `UP` 인지 확인합니다.

이 시점에는 GPU 가 유휴 상태라 Util 0%, 전력은 idle 수준(A10G 기준 약 15~25W)입니다.

다음: [04. nccl-tests 실행](../04-nccl-tests/README.md)
