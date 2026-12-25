# 02. GPU / EFA 확인

eksctl 이 GPU + `efaEnabled` 노드그룹에 대해 두 개의 device plugin 을 자동 설치합니다.

| DaemonSet | 노출하는 리소스 |
|---|---|
| `nvidia-device-plugin-daemonset` | `nvidia.com/gpu` |
| `aws-efa-k8s-device-plugin-daemonset` | `vpc.amazonaws.com/efa` |

## 1. Device plugin 확인

```bash
kubectl get ds -n kube-system | grep -Ei 'nvidia|efa'
```

노드별 할당 가능 리소스:

```bash
kubectl get nodes -l role=gpu \
  -o custom-columns='NAME:.metadata.name,GPU:.status.allocatable.nvidia\.com/gpu,EFA:.status.allocatable.vpc\.amazonaws\.com/efa'
```

예상 출력 (g5.12xlarge):

```
NAME                          GPU   EFA
ip-192-168-x-x.ec2.internal   4     1
ip-192-168-x-x.ec2.internal   4     1
```

### (문제 시) device plugin 수동 설치

```bash
# NVIDIA device plugin
helm repo add nvdp https://nvidia.github.io/k8s-device-plugin
helm upgrade -i nvdp nvdp/nvidia-device-plugin -n kube-system \
  --set-string nodeSelector.role=gpu

# EFA device plugin
helm repo add eks https://aws.github.io/eks-charts
helm upgrade -i efa eks/aws-efa-k8s-device-plugin -n kube-system \
  --set-string nodeSelector.role=gpu
```

## 2. 테스트 Pod 로 GPU / EFA 동작 확인

```bash
source env.sh
envsubst '$NCCL_IMAGE' < 02-gpu-efa-setup/efa-test-pod.yaml | kubectl apply -f -
kubectl wait --for=jsonpath='{.status.phase}'=Succeeded pod/efa-test --timeout=10m
kubectl logs efa-test
```

> nccl-tests 이미지가 커서(수 GB) 첫 pull 에 몇 분 걸립니다. 이후 단계에서는 캐시가 사용됩니다.

확인 포인트:

- `nvidia-smi` — GPU 모델(A10G / A100 / H100), 드라이버/CUDA 버전
- `nvidia-smi topo -m` — GPU 간 연결(PIX/PHB/SYS 또는 NV#). g5 는 NVLink 가 없어 PCIe 경유
- `/dev/infiniband/uverbs0` — EFA 디바이스가 컨테이너에 주입됨
- `fi_info` 출력에 `provider: efa` 가 보이면 정상

```
provider: efa
    fabric: efa
    domain: rdmap0s27-rdm
    version: ...
    type: FI_EP_RDM
    protocol: FI_PROTO_EFA
```

정리:

```bash
kubectl delete pod efa-test
```

다음: [03. Observability 스택](../03-observability/README.md)
