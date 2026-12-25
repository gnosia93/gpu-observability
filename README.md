# EKS GPU Observability 워크샵

EKS 위에 **EFA 지원 NVIDIA GPU 인스턴스 2대**를 띄우고, **nccl-tests** 로 노드 간 집합 통신(AllReduce 등) 부하를 발생시키면서
**Prometheus + Grafana** 대시보드로 GPU / EFA 메트릭을 관찰하는 핸즈온 워크샵입니다.

## 아키텍처

```mermaid
flowchart LR
  subgraph VPC
    subgraph system["system 노드그룹 (m6i.xlarge x2)"]
      P[Prometheus]
      G[Grafana]
      MPI[MPI Operator]
      L[nccl-tests Launcher]
    end
    subgraph pg["gpu-efa 노드그룹 (단일 AZ + Placement Group)"]
      subgraph N1["GPU Node 1"]
        W1[nccl Worker]
        D1[dcgm-exporter]
        E1[efa-exporter]
      end
      subgraph N2["GPU Node 2"]
        W2[nccl Worker]
        D2[dcgm-exporter]
        E2[efa-exporter]
      end
    end
  end
  L -- ssh / mpirun --> W1 & W2
  W1 <-- "EFA (SRD, OS bypass)" --> W2
  D1 & D2 & E1 & E2 -- scrape --> P
  P --> G
```

## 구성 요소

| 구성 요소 | 역할 |
|---|---|
| eksctl (`efaEnabled: true`) | 클러스터, EFA SG, Placement Group, NVIDIA/EFA device plugin 자동 구성 |
| EKS AL2023 NVIDIA AMI | NVIDIA 드라이버 + EFA 커널 모듈 사전 설치 |
| kube-prometheus-stack | Prometheus, Grafana, node-exporter |
| dcgm-exporter | GPU 메트릭 (Util, SM/Tensor Active, 메모리, 전력, 온도, PCIe/NVLink) |
| efa-exporter (직접 작성) | `/sys/class/infiniband/*/hw_counters` → EFA 송수신/RDMA 바이트 |
| MPI Operator + nccl-tests | 2노드 AllReduce 벤치마크 (EFA vs TCP Socket 비교) |

## 진행 순서

| 단계 | 내용 | 예상 시간 |
|---|---|---|
| [00. 사전 준비](00-prerequisites/README.md) | 도구 설치, 쿼터/AZ 확인 | 10분 |
| [01. EKS 클러스터 생성](01-eks-cluster/README.md) | eksctl 로 system + gpu-efa 노드그룹 생성 | 25분 |
| [02. GPU / EFA 확인](02-gpu-efa-setup/README.md) | device plugin, nvidia-smi, fi_info 검증 | 10분 |
| [03. Observability 스택](03-observability/README.md) | Prometheus/Grafana, dcgm-exporter, efa-exporter, 대시보드 | 15분 |
| [04. nccl-tests 실행](04-nccl-tests/README.md) | MPI Operator, EFA / Socket MPIJob | 20분 |
| [05. 메트릭 관찰](05-observe/README.md) | 대시보드 해석, PromQL 실습, 비교 분석 | 30분 |
| [06. 정리](06-cleanup/README.md) | 리소스 삭제 | 15분 |

## 비용 주의

GPU 인스턴스는 비쌉니다. 기본값 `g5.12xlarge` x2 만으로도 시간당 약 $11 이상(us-west-2 온디맨드 기준, 변동 가능)이 발생하며,
p4d/p5 는 그보다 훨씬 비쌉니다. **워크샵이 끝나면 반드시 [06. 정리](06-cleanup/README.md) 를 수행하세요.**

## 빠른 시작

```bash
git clone <this-repo> && cd gpu-observability
vi env.sh          # 리전, AZ, 인스턴스 타입 수정
source env.sh
```
