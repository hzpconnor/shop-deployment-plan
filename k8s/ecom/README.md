# k8s/ecom：acrosswall 功能验证环境

平台应用与中间件 13 个 Pod（命名空间 `ecom-platform`）+ PostgreSQL 4 个 Pod（命名空间 `ecom-db`），全部运行在 acrosswall 节点（工作节点 connor）。

**仅用于功能验证，不设 RPS 目标。** 资源规格、节点资源和与规划基线的差异见《物理服务器配置规划》第 5 节。

## 目录

| 路径 | 内容 |
| --- | --- |
| `00-namespaces.yaml` | `ecom-platform`、`ecom-db` 两个命名空间 |
| `10-pv.yaml` | 12 个 hostPath PV（集群级，目录 `/var/lib/ecom/*`） |
| `db/postgres-{a,b,c,d}.yaml` | PostgreSQL A/B/C/D |
| `platform/*.yaml` | 13 个平台组件 |
| `bootstrap-secrets.sh` | 在 ECS 上创建命名空间、生成并创建 Secret |

## 组件与镜像

| 组件 | Pod 数 | 镜像 |
| --- | --- | --- |
| Spring Cloud Gateway（占位） | 1 | `docker.io/library/nginx:1.30-alpine` |
| Keycloak | 1 | `quay.io/keycloak/keycloak:26.6.0` |
| cloudflared | 1 | `docker.io/cloudflare/cloudflared:2026.12.1` |
| nginx | 1 | `docker.io/library/nginx:1.30-alpine` |
| Kafka | 1 | `docker.io/apache/kafka:4.4.0` |
| Redis | 1 | `docker.io/library/redis:8.8-alpine` |
| Elasticsearch | 1 | `docker.elastic.co/elasticsearch/elasticsearch:9.6.0` |
| SeaweedFS | 1 | `docker.io/chrislusf/seaweedfs:3.99` |
| Prometheus | 1 | `docker.io/prom/prometheus:v3.12.0` |
| Grafana | 1 | `docker.io/grafana/grafana:12.4.0` |
| Loki | 1 | `docker.io/grafana/loki:3.7.0` |
| Tempo | 1 | `docker.io/grafana/tempo:2.10.0` |
| OpenTelemetry Collector | 1 | `docker.io/otel/opentelemetry-collector-contrib:0.167.0` |
| PostgreSQL A / B / C / D | 4 | `docker.io/library/postgres:18.4-alpine` |

Spring Cloud Gateway 的业务镜像尚未构建，公共仓库也没有可用镜像，本阶段用 nginx 占位（标签 `ecom.platform/placeholder: "true"`），资源配额与规划一致。

## 前置条件（acrosswall 节点）

1. 持久卷目录 `/var/lib/ecom/{pg-a,pg-b,pg-c,pg-d,redis,kafka,elasticsearch,seaweedfs,prometheus,grafana,loki,tempo}` 已创建，属主与各镜像运行用户一致。
2. `/etc/sysctl.d/99-ecom.conf`：`vm.max_map_count=1048576`、`vm.overcommit_memory=1`。
3. docker.io 走 daocloud 镜像（containerd `/etc/containerd/certs.d/docker.io/hosts.toml`）；quay.io、docker.elastic.co 直连。

## Secret（不进仓库）

| Secret | 命名空间 | key | 用途 |
| --- | --- | --- | --- |
| `postgres-a-secret` … `postgres-d-secret` | ecom-db | `password` | 各 PostgreSQL 实例的 `postgres` 密码 |
| `keycloak-secret` | ecom-platform | `admin-password`、`db-password` | Keycloak 引导管理员、PostgreSQL D 密码 |
| `grafana-secret` | ecom-platform | `admin-password` | Grafana 管理员密码 |
| `seaweedfs-s3` | ecom-platform | `s3.json` | S3 身份：匿名只读 `frontend`、`images`；`ecom-backend` 读写 |
| `cloudflared-token` | ecom-platform | `token` | 独立 Cloudflare Tunnel 的 token |

`bootstrap-secrets.sh` 生成的凭据文件保存在 ECS 的 `~/ecom-secrets/`（权限 600）。

## 部署

```bash
# 本地：复制清单到 ECS
scp -r k8s/ecom ecs-user:~/k8s/

# ECS：命名空间和 Secret
bash ~/k8s/ecom/bootstrap-secrets.sh

# ECS：持久卷和组件
kubectl apply -f ~/k8s/ecom/10-pv.yaml
kubectl apply -f ~/k8s/ecom/db -f ~/k8s/ecom/platform
```

## 部署后的一次性操作

### SeaweedFS 桶

桶需要用 `weed shell` 创建。3.99 的 `s3.bucket.create` 只支持 `-name`；实测卷按集合 `frontend`、`images` 分配（集合名与桶名一致）。

```bash
kubectl -n ecom-platform exec -i deploy/seaweedfs -- weed shell -master=localhost:9333 <<'EOF'
s3.bucket.create -name frontend
s3.bucket.create -name images
EOF

# 建桶后必须重启：3.99 的 S3 网关对启动之后新建的桶，GET 对象返回 NoSuchBucket
# （PutObject、ListBucket、HeadBucket 正常），重启 Pod 后恢复
kubectl -n ecom-platform rollout restart deploy/seaweedfs
```

对象通过 S3 API 写入（SigV4 签名，`ecom-backend` 凭据）；3.99 的 `weed shell` 没有 `fs.put` 命令：

```bash
kubectl -n ecom-platform port-forward svc/seaweedfs 8333:8333 &
AK=$(cat ~/ecom-secrets/seaweedfs-access-key)
SK=$(cat ~/ecom-secrets/seaweedfs-secret-key)
curl --aws-sigv4 "aws:amz:us-east-1:s3" --user "$AK:$SK" -X PUT -H 'Content-Type: text/html' \
  --data-binary @index.html http://localhost:8333/frontend/index.html
```

### Cloudflare 入口

| 主机名 | 目标 |
| --- | --- |
| shop.example.com | `http://nginx.ecom-platform.svc.cluster.local:80` |
| api.example.com | `http://spring-cloud-gateway.ecom-platform.svc.cluster.local:8080` |
| auth.example.com | `http://keycloak.ecom-platform.svc.cluster.local:8080` |

## 访问

所有 Service 都是 ClusterIP，不对集群外暴露。需要直接访问时，在 ECS 上端口转发，再从本地建 SSH 隧道：

```bash
# ECS
kubectl -n ecom-platform port-forward svc/grafana 3000:3000
# 本地
ssh -L 3000:localhost:3000 ecs-user
```

Grafana 和 Keycloak 的管理员密码在 ECS 的 `~/ecom-secrets/`。

## 验证命令

```bash
# PostgreSQL：逻辑数据库
kubectl -n ecom-db exec deploy/postgres-a -- psql -U postgres -c '\l'
# Redis
kubectl -n ecom-platform exec deploy/redis -- redis-cli ping
# Kafka：主题列表（建主题、收发消息用 kafka-topics.sh / kafka-console-*.sh）
kubectl -n ecom-platform exec deploy/kafka -- /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list
# Elasticsearch：集群健康
kubectl -n ecom-platform exec deploy/nginx -- wget -qO- http://elasticsearch.ecom-platform.svc.cluster.local:9200/_cluster/health
# Keycloak：master realm
kubectl -n ecom-platform exec deploy/nginx -- wget -qO- http://keycloak.ecom-platform.svc.cluster.local:8080/realms/master
# nginx：站点根路径、SPA fallback、图片 404
kubectl -n ecom-platform exec deploy/nginx -- wget -qO- http://nginx.ecom-platform.svc.cluster.local/
kubectl -n ecom-platform exec deploy/nginx -- sh -c 'wget -S -O /dev/null http://nginx.ecom-platform.svc.cluster.local/products/123 2>&1 | head -n 3'
kubectl -n ecom-platform exec deploy/nginx -- sh -c 'wget -S -O /dev/null http://nginx.ecom-platform.svc.cluster.local/media/missing.png 2>&1 | head -n 3'
# cloudflared：隧道连接
kubectl -n ecom-platform logs deploy/cloudflared | grep 'Registered tunnel connection'
# 遥测链路：向 OTel Collector 发 OTLP（4318），再查 Loki / Tempo / Prometheus
kubectl -n ecom-platform port-forward svc/otel-collector 4318:4318 &
curl -X POST http://localhost:4318/v1/logs -H 'Content-Type: application/json' \
  -d '{"resourceLogs":[{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"ecom-verify"}}]},"scopeLogs":[{"logRecords":[{"timeUnixNano":"1798354202000000000","body":{"stringValue":"hello"},"severityText":"INFO"}]}]}]}'
```

注意事项：

- 修改 ConfigMap 后需要重启对应 Deployment（`kubectl -n ecom-platform rollout restart deploy/<名称>`），Pod 不会自动重新加载。
- Tempo 的标签搜索有索引延迟，刚写入的 trace 可能要等几十秒才能搜到；按 trace ID 查询（`/api/traces/<id>`）即时可用。

## 功能验证阶段的简化

- Redis、Elasticsearch、SeaweedFS 管理接口、Keycloak（`start-dev`）均未启用认证，仅限集群内访问。
- 保留期：Prometheus 3 天、Loki 24 小时、Tempo 24 小时。
- 无高可用、无备份；WSL 或 Windows 重启会让全部 Pod 重启。
