# 01. EKS 클러스터 생성

## 1. 설정 렌더링

```bash
source env.sh
envsubst < 01-eks-cluster/cluster.yaml > /tmp/cluster.yaml
cat /tmp/cluster.yaml
```

[`cluster.yaml`](cluster.yaml) 의 핵심은 `gpu-efa` 노드그룹입니다.

- `availabilityZones: ["${AZ1}"]` — EFA 는 같은 AZ, 같은 Placement Group 안에서만 통신합니다.
- `efaEnabled: true` — EFA SG, Placement Group, EFA 인터페이스, EFA device plugin 자동 구성
- `privateNetworking: true` — GPU 노드는 프라이빗 서브넷에 배치 (NAT Gateway 경유 외부 접근)
- `labels.role: gpu` — dcgm-exporter / efa-exporter / nccl worker 스케줄링에 사용

## 2. 클러스터 생성 (약 20~25분)

```bash
eksctl create cluster -f /tmp/cluster.yaml
```

> `InsufficientInstanceCapacity` 가 나오면 `AZ1` 을 다른 AZ 로 바꾸거나 Capacity Reservation 을 사용하세요.
> 노드그룹만 다시 만들려면 `eksctl delete nodegroup --cluster $CLUSTER_NAME --name gpu-efa` 후
> `eksctl create nodegroup -f /tmp/cluster.yaml --include gpu-efa` 를 실행합니다.

## 3. 확인

```bash
kubectl get nodes -L role,node.kubernetes.io/instance-type,topology.kubernetes.io/zone
```

예상 출력 (4대):

```
NAME                          STATUS   ROLE     INSTANCE-TYPE   ZONE
ip-192-168-x-x.ec2.internal   Ready    system   m6i.xlarge      us-west-2b
ip-192-168-x-x.ec2.internal   Ready    system   m6i.xlarge      us-west-2c
ip-192-168-x-x.ec2.internal   Ready    gpu      g5.12xlarge     us-west-2b
ip-192-168-x-x.ec2.internal   Ready    gpu      g5.12xlarge     us-west-2b
```

Placement Group 확인:

```bash
aws ec2 describe-instances --region $AWS_REGION \
  --filters "Name=tag:eks:nodegroup-name,Values=gpu-efa" "Name=instance-state-name,Values=running" \
  --query 'Reservations[].Instances[].{id:InstanceId,az:Placement.AvailabilityZone,pg:Placement.GroupName,efa:length(NetworkInterfaces[?InterfaceType==`efa`])}' \
  --output table
```

다음: [02. GPU / EFA 확인](../02-gpu-efa-setup/README.md)
