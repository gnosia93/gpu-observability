# 04. nccl-tests 실행

[nccl-tests](https://github.com/NVIDIA/nccl-tests) 는 NCCL 집합 통신(AllReduce, AllGather, ReduceScatter, AllToAll ...) 성능을 측정하는 벤치마크입니다.
Kubernetes 에서는 **MPI Operator** 의 `MPIJob` 으로 Launcher 1개 + Worker N개를 띄우고, Launcher 가 `mpirun` 으로 Worker 들에 프로세스를 실행합니다.

```
Launcher (system 노드) ──ssh──▶ Worker-0 (GPU 노드 1, GPU x4) ◀──EFA──▶ Worker-1 (GPU 노드 2, GPU x4)
```

컨테이너 이미지는 EFA installer(libfabric), aws-ofi-nccl, NCCL, Open MPI, nccl-tests 가 포함된
`public.ecr.aws/hpc-cloud/nccl-tests` 를 사용합니다. 직접 빌드하려면
[awsome-distributed-training 의 nccl-tests Dockerfile](https://github.com/aws-samples/awsome-distributed-training/tree/main/micro-benchmarks/nccl-tests) 을 참고하세요.

## 1. MPI Operator 설치

```bash
kubectl apply --server-side \
  -f https://raw.githubusercontent.com/kubeflow/mpi-operator/v0.6.0/deploy/v2beta1/mpi-operator.yaml

kubectl get pods -n mpi-operator
kubectl get crd mpijobs.kubeflow.org
```

## 2. EFA 로 nccl-tests 실행

```bash
source env.sh
envsubst '$NCCL_IMAGE $NP $GPU_PER_NODE $GPU_NODE_COUNT $EFA_PER_NODE $EFA_RDMA' \
  < 04-nccl-tests/mpijob-efa.yaml | kubectl apply -f -

kubectl get pods -o wide -w
```

Worker 2개가 각각 다른 GPU 노드에 `Running` 이 되면 Launcher 가 생성됩니다.

```bash
kubectl logs -f $(kubectl get pod -l training.kubeflow.org/job-name=nccl-tests-efa,training.kubeflow.org/job-role=launcher -o name)
```

> 실행 중에 바로 Grafana 대시보드를 열어 두세요 ([05. 메트릭 관찰](../05-observe/README.md)).

### mpirun 주요 옵션

| 옵션 | 의미 |
|---|---|
| `-np ${NP} -npernode ${GPU_PER_NODE}` | 전체 프로세스 수 = GPU 수, 노드당 GPU 수만큼 (1 프로세스 = 1 GPU) |
| `FI_PROVIDER=efa` | libfabric 이 EFA provider 사용 |
| `FI_EFA_USE_DEVICE_RDMA` | GPUDirect RDMA 사용 (p4d/p5 만 `1`) |
| `FI_EFA_USE_HUGE_PAGE=0` | 노드에 hugepage 를 할당하지 않았으므로 비활성화 |
| `NCCL_DEBUG=INFO` | NCCL 이 선택한 네트워크/토폴로지 로그 출력 |
| `--mca pml ^cm,ucx --mca btl tcp,self` | MPI 자체(부트스트랩) 통신은 TCP 사용. GPU 데이터는 NCCL 이 처리 |
| `-b 8 -e 2G -f 2` | 메시지 크기 8B → 2GB, 2배씩 증가 |
| `-g 1 -c 1 -n 100` | 프로세스당 GPU 1개, 결과 검증, 100회 반복 측정 |

### EFA 사용 여부 확인 (로그)

```bash
kubectl logs <launcher-pod> | grep -E 'NET/OFI|Using network|Selected Provider' | sort -u | head
```

정상이라면 다음과 같은 줄이 보입니다.

```
NCCL INFO NET/OFI Selected Provider is efa
NCCL INFO Using network Libfabric      # 또는 AWS Libfabric
```

`Using network Socket` 이 보이면 EFA 가 아닌 TCP 로 동작하고 있는 것입니다.

### 결과 읽는 법

```
#       size         count      type   redop    root     time   algbw   busbw #wrong
#        (B)    (elements)                               (us)  (GB/s)  (GB/s)
  2147483648     536870912     float     sum      -1   xxxxx    x.xx   xx.xx      0
# Avg bus bandwidth    : x.xxxx
```

- **algbw** = 데이터 크기 / 시간
- **busbw** = algbw × 2(n-1)/n (AllReduce 기준) — 하드웨어 링크 대역폭과 비교 가능한 값
- 큰 메시지(수백 MB 이상) 구간의 busbw 가 노드 간 네트워크 대역폭에 의해 결정됩니다
- `#wrong` 은 0 이어야 합니다

## 3. 비교 실험: TCP Socket 으로 실행

EFA Job 을 지운 뒤, NCCL 내장 Socket 트랜스포트로 다시 돌려 봅니다.

```bash
kubectl delete mpijob nccl-tests-efa

envsubst '$NCCL_IMAGE $NP $GPU_PER_NODE $GPU_NODE_COUNT' \
  < 04-nccl-tests/mpijob-socket.yaml | kubectl apply -f -

kubectl logs -f $(kubectl get pod -l training.kubeflow.org/job-name=nccl-tests-socket,training.kubeflow.org/job-role=launcher -o name)
```

## 4. (선택) 다른 집합 통신 테스트

Launcher 의 `NCCL_TEST` 환경 변수를 바꿔 다른 패턴을 실행할 수 있습니다.

| 바이너리 | 패턴 | 대표 사용처 |
|---|---|---|
| `all_reduce_perf` | AllReduce | DDP 그래디언트 동기화 |
| `all_gather_perf` | AllGather | FSDP/ZeRO 파라미터 수집 |
| `reduce_scatter_perf` | ReduceScatter | FSDP/ZeRO 그래디언트 분산 |
| `alltoall_perf` | AllToAll | MoE expert parallel |
| `sendrecv_perf` | Send/Recv | Pipeline parallel |

```bash
envsubst '$NCCL_IMAGE $NP $GPU_PER_NODE $GPU_NODE_COUNT $EFA_PER_NODE $EFA_RDMA' \
  < 04-nccl-tests/mpijob-efa.yaml \
  | sed 's/value: all_reduce_perf/value: alltoall_perf/' \
  | kubectl apply -f -
```

## 트러블슈팅

| 증상 | 원인 / 조치 |
|---|---|
| Worker `Pending` (Insufficient vpc.amazonaws.com/efa) | EFA device plugin 미동작 또는 이전 Job/test pod 가 EFA 점유 → `kubectl get pods -A -o wide` 확인 |
| Launcher 가 ssh 연결 실패 반복 | Worker 의 sshd 기동 전. `launcherCreationPolicy: WaitForWorkersReady` 로 대부분 해결, 재시도 대기 |
| `Using network Socket` | 이미지에 aws-ofi-nccl 없음, 또는 `/dev/infiniband` 미주입 (EFA 리소스 요청 누락) |
| `fi_getinfo failed` / `No EFA devices` | 노드에 EFA 인터페이스 없음 → 01 단계의 Placement Group/EFA 확인 |
| busbw 가 기대보다 매우 낮음 | GPU 노드가 서로 다른 AZ/Placement Group, 또는 Socket 으로 동작 중 |

다음: [05. 메트릭 관찰](../05-observe/README.md)
