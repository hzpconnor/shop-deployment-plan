# others/k8s/ecom：acrosswall 功能验证环境

平台应用与中间件 13 个 Pod（命名空间 `ecom-platform`）+ PostgreSQL 4 个 Pod（命名空间 `ecom-db`），全部运行在 acrosswall 节点（工作节点 connor）。

**仅用于功能验证，不设 RPS 目标。** 资源规格、节点资源和与规划基线的差异见《物理服务器配置规划》第 5 节。

## 现状（2026-12-29 复检）

| 项目 | 现状 |
| --- | --- |
| 拓扑 | 控制平面在阿里云 ECS（节点 `izwz9a0zvcp4lgmkh4fk07z`，内网 172.28.230.166）；工作节点 `connor` 在 acrosswall WSL2，节点 IP 10.10.0.2，通过 WireGuard `wg0` 与 ECS 互通。节点上没有 kubeconfig，`kubectl` 需在 ECS 上执行 |
| 宿主机 | Windows 11 Home（CONNOR，HASEE PB50_70RF），i7-9750H 6 核 12 线程，63.8 GB 内存；WSL2 `memory=60GB`，发行版 `Ubuntu-26.04`，虚拟盘 `D:\WSL\Ubuntu-26.04\ext4.vhdx`（位于 D: SATA SSD，宿主机侧占用 9.73 GB） |
| 节点 | 12 核、可分配内存 58.76 GiB、swap 15 GiB（未使用）、根分区 216 G（已用 30 G、可用 176 G） |
| Pod | 节点 23 个：ecom 17（`ecom-platform` 13 + `ecom-db` 4）、CoreDNS 2、kube-proxy 1、`default` 命名空间 3（`acrosswall-site`、`cwl-mirror`、`hello-nginx`，NodePort 30082 / 30081 / 30080，不在本目录清单内） |
| 资源 | 全节点 CPU requests 7.03 核（58.6%）/ limits 17.80 核（148%）；内存 requests 7.81 GiB（13.3%）/ limits 13.52 GiB（23.0%） |
| 存储 | 12 个 hostPath PV 全部 Bound；SeaweedFS 21 个预分配卷文件约 21 GiB（未写入），guest 内计入已用 |
| 监控 | 未安装 metrics-server / node-exporter，`kubectl top` 不可用；Prometheus 只抓 `prometheus`、`otel-collector`、`coredns` 三个 target |
| cloudflared | 4 条连接中 3 条注册成功，connIndex=2 持续 QUIC 拨号失败；公网入口仍可访问 |
| 重启 | 2026-12-29 08:16–08:42 WSL 启动 3 次，08:42 之后全部 Pod 重启；`kubelet.service` 未声明 `After=containerd.service`，每次启动先失败一次 |

完整数据与待处理项见《物理服务器配置规划》第 3、5.3、5.4 节。

## 目录

| 路径 | 内容 |
| --- | --- |
| `00-namespaces.yaml` | `ecom-platform`、`ecom-db` 两个命名空间 |
| `10-pv.yaml` | 12 个 hostPath PV（集群级，目录 `/var/lib/ecom/*`） |
| `db/postgres-{a,b,c,d}.yaml` | PostgreSQL A/B/C/D |
| `platform/*.yaml` | 13 个平台组件 |
| `bootstrap-secrets.sh` | 在 ECS 上创建命名空间、生成并创建 Secret |
| `site/` | 模拟商城主页（`index.html`、商品图片）和上传脚本 |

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
scp -r others/k8s/ecom ecs-user:~/k8s/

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

Cloudflare 控制台 → Zero Trust → 网络（Networks）→ 隧道（Tunnels）→ 选中集群用的 Tunnel（ID `f9650047-…`）→ 公共主机名（Public Hostname）→ 添加公共主机名：

| 子域 | 域 | 类型 | URL |
| --- | --- | --- | --- |
| shop | xinxi.space | HTTP | `nginx.ecom-platform.svc.cluster.local:80` |
| auth | xinxi.space | HTTP | `keycloak.ecom-platform.svc.cluster.local:8080` |
| api | xinxi.space | HTTP | `spring-cloud-gateway.ecom-platform.svc.cluster.local:8080` |

- 路径留空；不需要勾选“无 TLS 验证”（源站是 HTTP）。
- 保存后 Cloudflare 自动创建 DNS 记录；cloudflared Pod 在集群内解析这些 Service 名称。
- 验证：`curl -s https://shop.xinxi.space/ | head`；`curl -s https://auth.xinxi.space/realms/master/.well-known/openid-configuration` 的 issuer 应为 `https://auth.xinxi.space/realms/master`。
- 宿主机上承载 ssh.acrosswall.com 的 Tunnel 是另一个，不受影响。

## 模拟商城主页

`site/index.html` 是一个无后端的单页应用：首页、商品详情（`/products/1`）、购物车（`/cart`），商品图片在 `site/img/`。它用来验证 nginx 的静态文件代理、SPA fallback 和 `/media/` 图片路径。

```bash
scp -r others/k8s/ecom/site ecs-user:~/k8s/ecom/
ssh ecs-user 'bash ~/k8s/ecom/site/upload.sh'
```

上传后：`/` 返回主页，`/products/1` 等路径回退到主页（客户端路由），`/media/p1.svg` 返回图片并带一年 immutable 缓存头。

## Keycloak 生产模式

Keycloak 以 `start`（生产模式）运行。TLS 在 Cloudflare 边缘终止，集群内仍是 HTTP：

- `KC_HTTP_ENABLED=true`：集群内监听 HTTP。
- `KC_PROXY_HEADERS=xforwarded`：信任 cloudflared 发来的 `X-Forwarded-Proto`、`X-Forwarded-Host`，据此生成 `https://` 的公网 URL。
- `KC_HOSTNAME=https://auth.xinxi.space`、`KC_HOSTNAME_STRICT=true`：公网主机名固定为 `auth.xinxi.space`。Keycloak 生成的链接、issuer 和回调地址校验都只用这个主机名；用其它主机名访问不会被直接拒绝，但登录流程会跳到 `auth.xinxi.space`。
- 两个探针的 `httpGet` 带 `Host: auth.xinxi.space` 头。

更换主机名时改 `platform/keycloak.yaml` 里的 `KC_HOSTNAME` 和两个探针的 Host 头，然后重新 apply。

引导管理员是临时账号（`admin`，密码在 `~/ecom-secrets/keycloak-admin-password`）：登录 `https://auth.xinxi.space/admin/` 后创建正式管理员，再删除临时账号。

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
# Keycloak：master realm（带公网 Host 头）
kubectl -n ecom-platform exec deploy/nginx -- wget -qO- --header='Host: auth.xinxi.space' http://keycloak.ecom-platform.svc.cluster.local:8080/realms/master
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

- Redis、Elasticsearch、SeaweedFS 管理接口均未启用认证，仅限集群内访问。
- 保留期：Prometheus 3 天、Loki 24 小时、Tempo 24 小时。
- 未安装 metrics-server 和 node-exporter，节点与 Pod 的资源用量没有采集；Prometheus 只抓自身、otel-collector 和 CoreDNS。
- 无高可用、无备份；WSL 或 Windows 重启会让全部 Pod 重启。
