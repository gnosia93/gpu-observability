# 06. 정리

GPU 인스턴스 과금을 막기 위해 반드시 수행하세요.

```bash
source env.sh

# 1. 워크로드
kubectl delete mpijob --all
kubectl delete -f 03-observability/efa-exporter.yaml --ignore-not-found

# 2. Helm 릴리스
helm uninstall dcgm-exporter -n monitoring
helm uninstall kube-prometheus-stack -n monitoring

# 3. 클러스터 (VPC, NAT Gateway, 노드그룹, Placement Group 포함, 약 10~15분)
eksctl delete cluster --name $CLUSTER_NAME --region $AWS_REGION --wait
```

삭제 확인:

```bash
aws eks list-clusters --region $AWS_REGION
aws ec2 describe-instances --region $AWS_REGION \
  --filters "Name=tag:eks:cluster-name,Values=$CLUSTER_NAME" "Name=instance-state-name,Values=running,pending" \
  --query 'Reservations[].Instances[].InstanceId'
aws cloudformation list-stacks --region $AWS_REGION \
  --query "StackSummaries[?contains(StackName, '$CLUSTER_NAME') && StackStatus!='DELETE_COMPLETE'].[StackName,StackStatus]"
```

> CloudFormation 스택이 `DELETE_FAILED` 로 남으면 콘솔에서 남은 리소스(ENI, Security Group, Load Balancer 등)를 확인한 뒤 다시 삭제하세요.
