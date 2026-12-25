# 워크샵 공통 환경 변수 — 모든 단계에서 `source env.sh` 후 진행합니다.

export AWS_REGION=us-west-2
export CLUSTER_NAME=gpu-obs-workshop
export K8S_VERSION=1.34          # aws eks describe-cluster-versions 로 지원 버전 확인

# GPU 인스턴스 (EFA 지원 타입이어야 함)
#   g5.12xlarge : A10G x4, EFA x1 (100Gbps), GPUDirect RDMA 미지원  ← 기본값(저비용)
#   p4d.24xlarge: A100 x8, EFA x4 (400Gbps), GPUDirect RDMA 지원
#   p5.48xlarge : H100 x8, EFA x32 (3200Gbps), GPUDirect RDMA 지원
export GPU_INSTANCE_TYPE=g5.12xlarge
export GPU_NODE_COUNT=2
export GPU_PER_NODE=4
export EFA_PER_NODE=1
export EFA_RDMA=0                # p4d/p5 는 1, g5/g6 는 0

# GPU 노드가 배치될 AZ(AZ1)와 컨트롤 플레인용 보조 AZ(AZ2)
# AZ1 은 반드시 GPU_INSTANCE_TYPE 을 제공하는 AZ 여야 합니다 (00-prerequisites 참고)
export AZ1=us-west-2b
export AZ2=us-west-2c

export NCCL_IMAGE=public.ecr.aws/hpc-cloud/nccl-tests:latest
export NP=$((GPU_PER_NODE * GPU_NODE_COUNT))
