# 企业级电商微服务系统 Kubernetes Pod 部署规划

架构汇总与示例数量基线 · 无高可用单业务节点版

**现阶段不做任何高可用和备份措施。**

本文汇总当前讨论确定的电商微服务架构及 Kubernetes Pod 规划。本版按无高可用前提编制（1 台控制平面：阿里云 ECS；1 台工作节点：acrosswall）：业务微服务与其余组件均按单实例部署。数量是用于方案讨论的示例基线，不代表所有生产环境都应采用相同副本数或拓扑；第 4 节的 Kubernetes 基础设施按实际部署统计。

**当前部署阶段（2026-12-27 记录，2026-12-29 复核，2026-12-30 20:04 CST 复核）：** 第 1 节 12 个业务微服务与 BFF、第 2 节 13 个平台应用与中间件、第 3 节 4 个 PostgreSQL 和第 4 节 4 个 Kubernetes 基础设施，共 33 个 Pod，已全部部署在 acrosswall 节点（WSL2 工作节点 connor），**仅用于功能验证，不设 RPS 目标**。资源规格见《物理服务器配置》第 3 节，与本文的示例数量基线一致。

**2026-12-30 20:04 CST 复核：** 33 个 Pod 全部 Running（当前状态见《物理服务器配置》附录 A），资源规格与《物理服务器配置》第 3 节一致；acrosswall 节点配置以《物理服务器配置》第 1.3.2 节为准（12 核、可分配内存 58.76 GiB）。计入控制平面 4 个静态 Pod 后为 37 个；该节点上另有 3 个 `default` 命名空间工作负载（`acrosswall-site`、`cwl-mirror`、`hello-nginx`），不在本文清单内，全集群实际 40 个 Pod（`ecom-app` 12、`ecom-platform` 13、`ecom-db` 4、`kube-system` 8、`default` 3），全部 Running、无未就绪 Pod。

## 1. 业务微服务与 BFF：12 Pods

10 个业务微服务，每个服务部署 1 个副本；商城 BFF（面向店铺前端）和后台 BFF（面向管理控制台）由业务团队负责，各按单实例部署。12 个 Pod 已部署在命名空间 `ecom-app`，各自 1 个 Deployment 和 1 个 ClusterIP Service（端口 8080），镜像 `docker.io/ecom/<服务名>:0.1.0`，`imagePullPolicy: Never`（镜像在 acrosswall 上用 Jib 构建后导入 containerd，节点上没有 Docker）。

| 团队 | 微服务 | Pod 数量 |
| --- | --- | --- |
| 商品与用户团队 | User Service | 1 |
| 商品与用户团队 | Product Service | 1 |
| 商品与用户团队 | Pricing Service | 1 |
| 商品与用户团队 | Promotion Service | 1 |
| 交易团队 | Cart Service | 1 |
| 交易团队 | Order Service | 1 |
| 交易团队 | Inventory Service | 1 |
| 交易团队 | Payment Service | 1 |
| 履约团队 | Shipping Service | 1 |
| 履约团队 | Notification Service | 1 |
| 业务团队 | 商城 BFF | 1 |
| 业务团队 | 后台 BFF | 1 |
| 合计 | 10 个微服务 + 2 个 BFF | 12 |

## 2. 平台应用与中间件：13 Pods

由平台团队负责部署和运营；在无高可用前提下，各组件按单实例部署。

| 组件 | Pod 数量 | 部署说明 |
| --- | --- | --- |
| Spring Cloud Gateway | 1 | API 网关；已用业务镜像 `docker.io/ecom/gateway:0.1.0` 替换 nginx 占位 Pod（`imagePullPolicy: Never`），按 `/api/shop/**`、`/api/admin/**` 转发到两个 BFF，不剥离前缀（见《物理服务器配置》第 4.3 节） |
| Keycloak | 1 | 身份认证与授权；realm `ecom`，realm 角色已写入 ID token（`roles` 客户端作用域的 realm roles mapper `id.token.claim=true`，见《物理服务器配置》第 4.3 节） |
| cloudflared | 1 | 连接 Cloudflare Tunnel；本阶段使用独立 Tunnel 部署（见《物理服务器配置》第 4.3 节）；单 Pod，2026-12-30 实测 4 条连接（`cloudflared_tunnel_ha_connections 4`，连接状态见《物理服务器配置》附录 B）；6 条入口规则（`xinxi.space`、`shop`、`auth`、`api`、`admin`、`grafana`）加兜底 404 |
| nginx | 1 | 前端静态站点入口；两个 server 块——`server_name _` 的默认块（响应 `shop.xinxi.space` 和根域 `xinxi.space`，反代 `frontend/shop/`）与 `admin.xinxi.space` 块（反代 `frontend/admin/`），`/api` 反代 Spring Cloud Gateway，`/media` 反代 SeaweedFS `images` 桶（不做 fallback），其余路径做 History 路由的 SPA fallback |
| Kafka | 1 | KRaft 单节点，主题副本因子设为 1 |
| Redis | 1 | 单主节点，无副本；承载购物车数据；开启 AOF + RDB 持久化；maxmemory-policy 设为 noeviction |
| Elasticsearch | 1 | 单节点（discovery.type=single-node），副本数设为 0；`ecom-products` 索引的 0 副本是手动设置的，product-service 重建索引时仍会用默认的 1 副本（见《物理服务器配置》第 5.3 节） |
| SeaweedFS | 1 | 单节点（weed server -s3），无副本、无纠删码冗余 |
| Prometheus | 1 | 指标采集 |
| Grafana | 1 | 监控可视化；已接入 Keycloak OAuth（客户端 `grafana`），公网入口 `grafana.xinxi.space` 由 Cloudflare Access 保护（见《物理服务器配置》第 4.3 节） |
| Loki | 1 | 日志存储；采集链路已配置，但应用日志尚未送达（见《物理服务器配置》第 5.3 节） |
| Tempo | 1 | 分布式追踪存储 |
| OpenTelemetry Collector | 1 | 遥测数据收集 |
| 合计 | 13 | 各组件单实例 |

## 3. PostgreSQL：4 Pods

采用 4 个 PostgreSQL 集群，每个集群 1 个 Pod（单实例，无 Standby）。

| 集群 | 承载的逻辑数据库 | Pod 数量 |
| --- | --- | --- |
| PostgreSQL A | Order、Inventory | 1 |
| PostgreSQL B | User、Product、Pricing、Promotion、Shipping、Notification | 1 |
| PostgreSQL C | Payment | 1 |
| PostgreSQL D | Keycloak | 1 |
| 合计 | 4 个集群 | 4 |

说明：Database per Service 表示业务数据所有权和逻辑隔离，不要求每个微服务都拥有独立的物理数据库实例。同一 PostgreSQL 集群可以承载多个独立逻辑数据库。本阶段不要求自动选主和故障切换。Cart Service 的购物车数据存放在 Redis，不占用 PostgreSQL 逻辑数据库。Keycloak 的用户、凭据和客户端配置持久化在独立的 PostgreSQL D 集群中。

## 4. Kubernetes 基础设施：4 Pods

本节按 kubeadm 部署的集群统计节点级组件：1 台控制平面（阿里云 ECS）+ 1 台工作节点（acrosswall），组件配置与当前集群一致。CoreDNS 和 kube-proxy 由 kubeadm 部署；CNI、CSI、Metrics Server 按实际安装情况计数。

| 组件 | Pod 数量 | 作用 / 实际部署 |
| --- | --- | --- |
| CoreDNS | 2 | kubeadm 默认 2 个副本；已移除控制平面污点容忍，2 个都运行在工作节点（acrosswall） |
| CNI | 0 | bridge 插件静态配置，由容器运行时调用，无 CNI Pod |
| kube-proxy | 2 | DaemonSet，容忍所有污点；控制平面（ECS）和工作节点（acrosswall）各 1 个 |
| CSI | 0 | 未安装 CSI 驱动，持久卷使用 hostPath |
| Metrics Server | 0 | kubeadm 不安装，当前未安装 |
| 合计 | 4 | CoreDNS 2 + kube-proxy 2 |

说明：CoreDNS 和 kube-proxy 是 kubeadm 部署的插件。CNI 使用 bridge 插件的静态配置，由容器运行时调用，没有 CNI Pod，也不提供 NetworkPolicy；改用 Flannel、Calico、Cilium 等 DaemonSet 型 CNI 会新增 2–3 个 Pod。控制平面组件（etcd、kube-apiserver、kube-controller-manager、kube-scheduler）以静态 Pod 方式运行在控制平面节点，共 4 个，未计入本表；计入后全集群共 37 个 Pod。Metrics Server 未安装，因此 kubectl top 不可用，基于 CPU/内存的 HPA 也无法工作；扩缩容只能手动调整副本数。资源用量目前也没有完整的替代来源：未安装 node-exporter，Prometheus 仍只有自身、otel-collector 和 CoreDNS 三个 scrape target；业务 Pod 通过 OTLP 上报的 JVM、Hikari、HTTP 和进程 CPU 指标已由 otel-collector 转发到 Prometheus（2026-12-30 确认），可作为 Pod 级用量的替代来源，但节点级的 CPU、内存、磁盘仍无指标，需要时应先补装 metrics-server 或 node-exporter。

## 5. Pod 数量汇总

| 分类 | Pod 数量 |
| --- | --- |
| 业务微服务与 BFF | 12 |
| 平台应用与中间件 | 13 |
| PostgreSQL | 4 |
| Kubernetes 基础设施 | 4 |
| 总计 | 33 |

**当前合计：33 Pods**（规划口径，33 个已全部部署并 Running；计入控制平面 4 个静态 Pod 后为 37 个，集群当前实际 Pod 数见《物理服务器配置》附录 A）

## 6. 不计入上述 Pod 数量的组件

| 组件 | 不计入原因 |
| --- | --- |
| Cloudflare CDN / DNS / Tunnel 服务端 | Cloudflare 提供的托管网络能力 |
| Kubernetes Service | Kubernetes API 资源，不是 Pod |
| OpenFeign | 应用内部 Java 库 |
| Spring Cloud LoadBalancer | 应用内部 Java 库 |
| Spring Security | 应用内部 Java 库 |
| Resilience4j | 应用内部 Java 库 |
| Harbor | 镜像仓库；使用托管服务或集群外部署，不占用这 2 台主机。业务镜像不经过镜像仓库：在 acrosswall 上用 Jib 构建后直接导入 containerd，清单用 `imagePullPolicy: Never` |
| React / Vue 前端静态站点 | 静态文件存放在 SeaweedFS，由 nginx Pod 提供站点访问与 SPA fallback |

## 7. 架构与部署说明

- 公网网站域名 shop.example.com 通过 Cloudflare Tunnel 转发到 Kubernetes 内部的 nginx Service；nginx 负责前端路由处理，包括 History 路由所需的 SPA fallback。（功能验证环境实际使用 `shop.xinxi.space`；管理控制台 `admin.xinxi.space` 由同一个 nginx Pod 的第二个 server 块提供，已在 Cloudflare 配置公网主机名并启用 Access 策略，未认证请求 302 到 `connorhzp.cloudflareaccess.com`；根域 `xinxi.space` 与监控入口 `grafana.xinxi.space` 也在同一个 Tunnel 上，见《物理服务器配置》第 4.3 节。）
- nginx Pod 通过 Kubernetes 内部 Service 反向代理 SeaweedFS 提供前端静态文件（`frontend/shop/`、`frontend/admin/`），对前端静态文件中不存在的路径回退到对应 bundle 的 index.html；`/api` 前缀反代 Spring Cloud Gateway，`/media` 前缀反代 SeaweedFS `images` 桶且不做 fallback；默认 server 块（`server_name _`）同时响应 `shop.xinxi.space` 和根域 `xinxi.space`，`admin.xinxi.space` 由第二个 server 块提供；单实例部署，Pod 重启会造成前端站点短暂中断。
- api.example.com 可通过 Tunnel 暴露 Spring Cloud Gateway；auth.example.com 可通过 Tunnel 暴露 Keycloak。管理控制台应限制访问。（功能验证环境实际使用 `api.xinxi.space`、`auth.xinxi.space`；`api.xinxi.space` 由 Tunnel 直接指向网关 Service，不经过 nginx；`admin.xinxi.space` 与 `grafana.xinxi.space` 已用 Cloudflare Access 限制访问，未认证请求 302 到 `connorhzp.cloudflareaccess.com`。）
- 商城 BFF（前端聚合层）由业务团队负责，按单实例部署，为店铺前端提供聚合接口；对外暴露方式已确定为经 Spring Cloud Gateway 转发（`/api/shop/**` → `shop-bff.ecom-app.svc.cluster.local:8080`，不剥离前缀），Pod 重启或维护会造成前端请求中断。
- 后台 BFF 由业务团队负责，按单实例部署，为管理控制台提供聚合接口；对外暴露方式已确定为经 Spring Cloud Gateway 转发（`/api/admin/**` → `admin-bff.ecom-app.svc.cluster.local:8080`，不剥离前缀），并与管理控制台一样限制访问。
- 单个 cloudflared Pod 连接 Tunnel，无 Pod 级冗余；cloudflared 默认建立 4 条连接（2026-12-30 实测 4 条，连接状态见《物理服务器配置》附录 B）；同一个 Tunnel 承载 6 个主机名（根域、shop、auth、api、admin、grafana），Kubernetes Service 再将流量转发到后端应用 Pod。
- 静态文件存放在 SeaweedFS。SeaweedFS 提供对象存储和对象访问能力；nginx 反向代理 SeaweedFS 并补充 SPA fallback。生产环境还应明确对象读取权限、缓存策略、Content-Type、CORS 和错误处理。
- 商品图片存放在 SeaweedFS 的独立桶中，与前端静态文件分开；对象名带内容哈希，图片更新后 URL 随之变化，图片的 key、尺寸和排序保存在 Product 的逻辑数据库（PostgreSQL B）。图片由管理控制台经后台 BFF、Product Service 上传，后端校验类型（jpg / png / webp）和大小上限、去除 EXIF，并生成缩略图、列表图和原图，不使用预签名直传。浏览器通过 shop.example.com 的同源路径（如 /media/...）访问（功能验证环境为 `shop.xinxi.space`），由 nginx 转发到图片桶；该路径不做 SPA fallback，图片不存在时返回 404，源站设置长缓存（如一年，immutable）。前端静态桶和图片桶配置仅 s3:GetObject 的匿名读策略供 nginx 读取，写入由后端服务凭据完成；SeaweedFS 不对公网暴露。
- 全部业务与中间件 Pod 运行在 1 台工作节点（acrosswall）上，节点故障时所有组件同时中断。
- 单实例部署的配置要求：Kafka 主题副本因子需设为 1，内部主题（消费位移、事务日志）的副本因子和事务日志的最小同步副本数也需降为 1（默认副本因子 3 在单 Broker 下无法创建主题）；Elasticsearch 需设置 discovery.type=single-node（否则启动时的 discovery bootstrap 检查不通过），副本数需设为 0，节点需设置内核参数 vm.max_map_count=1048576（最低要求 262144；单节点发现模式下 bootstrap 检查默认只告警，建议在 JVM 选项中设置 -Des.enforce.bootstrap.checks=true 强制执行，写入 jvm.options.d 目录下的文件或环境变量 ES_JAVA_OPTS；该参数是 JVM 系统属性，写在 elasticsearch.yml 中不生效）；SeaweedFS 以 weed server -s3 单进程部署，不做副本和纠删码，没有冗余；每个 bucket 对应一个独立 collection，卷按 collection 分配，单卷大小上限由 -master.volumeSizeLimitMB 控制（weed server 下的参数名；独立 weed master 为 -volumeSizeLimitMB），卷数上限由 -volume.max 控制，生效值由镜像 entrypoint 注入（1024 MB、卷数上限 0、开启预分配），桶数量和卷大小按实际数据量规划（当前实测 21 个卷、每卷约 1 GiB，见《物理服务器配置》第 3.3、4.2、5.1 节）；Redis 开启 AOF（appendfsync everysec）和 RDB 快照，持久卷挂在 `/var/lib/ecom`，maxmemory 设为 128Mi（约为内存 limit 512Mi 的 25%），为 fork 期间的写时复制、分配器碎片和客户端缓冲留出余量，maxmemory-policy 设为 noeviction（内存写满时拒绝写入，而不是淘汰购物车数据），并为 Redis 内存使用率配置告警。
- 单实例部署的数据影响：Redis 开启持久化后，正常重启不丢失购物车数据，节点崩溃或断电最多丢失约 1 秒的写入；Keycloak 重启后内存中的会话和缓存会失效，用户需要重新登录。
- 业务微服务、中间件和数据库均按单实例部署，无法提供故障转移，Pod 重启或维护会造成业务中断，节点故障则全部中断。各组件的容量和 SLO 仍需进一步验证；后续如需高可用，再按组件提升副本数并扩展节点。
- 本清单未计入数据库 / 中间件 Operator、证书管理、CI/CD、镜像仓库（若自建）、控制平面 4 个静态 Pod 及其他运维组件。因此 33 是已列出组件的合计，不是完整集群最终 Pod 数量；计入控制平面 4 个静态 Pod 后为 37 个。其中镜像仓库和 CI/CD 按托管服务或集群外部署考虑，不占用这 2 台主机；业务镜像的构建和导入在 acrosswall 上完成，不引入额外的镜像仓库 Pod。

## 8. 关键口径

本次按无高可用方案重新核算：业务微服务 10 个各 1 个 Pod，合计 10 Pods；商城 BFF 和后台 BFF 各 1 个 Pod，共 2 个；平台应用与中间件 13 个组件各 1 个，合计 13 Pods；Kubernetes 基础设施按 kubeadm 部署的实际组件为 4 个（CoreDNS 2、kube-proxy 2）；四类已列项目的合计为 12 + 13 + 4 + 4 = 33 Pods，另有控制平面 4 个静态 Pod 未计入。33 个已全部部署并 Running（2026-12-30 20:04 CST 复核），计入控制平面 4 个静态 Pod 后为 37 个。数量按本文示例基线，资源规格按当前硬件核定（见《物理服务器配置》第 3 节），未经压测，仅用于规划；当前环境不设 RPS 目标。
