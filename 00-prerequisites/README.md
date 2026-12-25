# 00. 사전 준비

## 1. 도구 설치

| 도구 | 확인 명령 |
|---|---|
| AWS CLI v2 | `aws --version` |
| eksctl (최신) | `eksctl version` |
| kubectl (클러스터 버전 ±1) | `kubectl version --client` |
| helm v3 | `helm version` |
| envsubst (gettext) | `envsubst --version` |

macOS 기준:

```bash
brew install awscli eksctl kubectl helm gettext
```

자격 증명 확인:

```bash
aws sts get-caller-identity
```

## 2. 환경 변수

```bash
cd gpu-observability
vi env.sh
source env.sh
```

인스턴스 타입을 바꿀 경우 `GPU_PER_NODE`, `EFA_PER_NODE`, `EFA_RDMA` 도 함께 맞춰 주세요.

| 인스턴스 | GPU_PER_NODE | EFA_PER_NODE | EFA_RDMA |
|---|---|---|---|
| g5.12xlarge / g6.12xlarge | 4 | 1 | 0 |
| g5.48xlarge / g6.48xlarge | 8 | 1 | 0 |
| p4d.24xlarge | 8 | 4 | 1 |
| p5.48xlarge | 8 | 32 | 1 |

## 3. GPU 인스턴스 제공 AZ 확인

EFA 는 **단일 AZ + 클러스터 Placement Group** 이 필요합니다. 해당 인스턴스를 제공하는 AZ 를 확인해 `AZ1` 에 넣으세요.

```bash
aws ec2 describe-instance-type-offerings \
  --region $AWS_REGION \
  --location-type availability-zone \
  --filters Name=instance-type,Values=$GPU_INSTANCE_TYPE \
  --query 'InstanceTypeOfferings[].Location' --output text
```

EFA 지원 여부 확인:

```bash
aws ec2 describe-instance-types --region $AWS_REGION \
  --instance-types $GPU_INSTANCE_TYPE \
  --query 'InstanceTypes[].{type:InstanceType,efa:NetworkInfo.EfaSupported,maxEfa:NetworkInfo.EfaInfo.MaximumEfaInterfaces,gpus:GpuInfo.Gpus[0].Count}' \
  --output table
```

## 4. 서비스 쿼터 확인

GPU 인스턴스는 vCPU 기반 온디맨드 쿼터를 사용합니다.

| 인스턴스 패밀리 | 쿼터 이름 | 코드 |
|---|---|---|
| G, VT | Running On-Demand G and VT instances | `L-DB2E81BA` |
| P | Running On-Demand P instances | `L-417A185B` |

```bash
# G 계열 예시 (g5.12xlarge = 48 vCPU → 2대면 96 vCPU 이상 필요)
aws service-quotas get-service-quota --region $AWS_REGION \
  --service-code ec2 --quota-code L-DB2E81BA \
  --query 'Quota.Value'
```

부족하면 Service Quotas 콘솔에서 증설을 요청하세요. p4d/p5 는 온디맨드 용량이 부족한 경우가 많아
**ODCR(On-Demand Capacity Reservation)** 또는 **EC2 Capacity Blocks for ML** 사용을 권장합니다.

다음: [01. EKS 클러스터 생성](../01-eks-cluster/README.md)
