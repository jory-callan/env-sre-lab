# 可观测性设计（observability best practices）

本文记录本环境可观测性的设计原则与落地约定，按 **指标（Metrics）→ 日志（Logs）→ Trace** 三章组织。
组件清单与部署方式见同级 [README.md](README.md)，各子目录的 README 记录具体安装细节，本文只讲“为什么这么做、以后新增采集时怎么做”。

## 0. 通用原则

1. **单一写入路径**：所有信号最终写入 VictoriaMetrics 生态（VMSingle / VLSingle / VTSingle），采集侧只负责“发现 + 抓取/接收 + 转发”，不在采集器里做长期存储。
2. **不重复采集**：同一种数据只允许一个采集来源。重复采集会导致同名指标/日志双份入库，Dashboard 出现锯齿、告警计数翻倍，而且排查“为什么数字对不上”的代价远高于省下的接入工作。
3. **显式钉版本**：所有镜像 tag 在 values 中显式声明，不使用浮动 `latest`；chart 升级时先看渲染差异，再决定是否跟随。
4. **标签即约定**：指标依赖 `job` / `instance` / `node` / `namespace` / `pod`；日志依赖 `log_source` 与 `kubernetes.*`。新增采集必须沿用已有标签，不另造命名。
5. **先有面板与告警，再接数据源**：接入前先确认现有 Dashboard 和告警规则用的是哪套指标名，避免接入后“有数据但面板还是空”。
6. **命名约定（只统一文件夹，不统一资源名）**：
   - 采集器目录统一 `collect-` 前缀：`collect-fluent-bit` / `collect-otel` / `collect-vector`
   - 临时最小化测试目录统一 `test-` 前缀：`test-vlogs-vector` 等，测完删除命名空间
   - 测试目录内的 K8s 资源统一 `test-` 前缀；生产组件资源保持各自 Helm chart 默认命名

## 1. 指标（Metrics）

### 1.1 分层模型

| 层 | 数据源 | 采集方式 | 说明 |
|----|--------|----------|------|
| 宿主机 | **node-exporter** | VMAgent 抓取 | CPU / 内存 / 磁盘 / 文件系统（含 inode）/ 网卡 / load。`node_*` 是事实标准指标名 |
| K8s 对象 | **kube-state-metrics** | VMAgent 抓取 | Deployment / Pod / Node / PVC 等对象状态，`kube_*` |
| 容器 / Pod 资源 | **kubelet / cAdvisor** | VMAgent 抓取 | `container_*`，容器 CPU / 内存 / 文件系统 |
| 中间件 / 业务 | **ServiceMonitor / PodMonitor** | VMAgent 抓取 | 目标自行暴露 Prometheus 格式的 `/metrics` |
| 无 Prometheus 端点的场景 | **Telegraf** | 暴露 `prometheus_client` 后由 VMAgent 抓取 | 仅作补充，见 1.3 |

链路：

```
node-exporter ─┐
kube-state-metrics ─┤
kubelet/cAdvisor ─┼─> VMAgent（抓取 + relabel）──> VMSingle ──> Grafana / VMAlert
VMServiceScrape/VMPodScrape 目标 ─┘
```

### 1.2 抓取声明：VM 原生 CRD 优先，兼容 Prometheus CRD

- 运行在 VM 栈上的采集，**优先用 VM 原生 CRD：`VMServiceScrape` / `VMPodScrape`**，不手写 `scrape_config`、不修改 VMAgent 的 `extraArgs`。
- 需要沿用以 Prometheus 生态声明的目标时，`ServiceMonitor` / `PodMonitor` / `PrometheusRule` 仍可用：VM Operator 的 converter 会把它们转换成 `VMServiceScrape` / `VMPodScrape` / `VMRule`。VMAgent 已配置空选择器 + `selectAllByDefault: true`，跨命名空间自动发现。
- 前提是集群已安装 Prometheus Operator CRD（`install.sh` 调用 `kube-prometheus-stack/only-install-crd.sh`，只装 CRD 不部署 Prometheus）。
- **同一个目标不能同时启用 `VMServiceScrape` 和 `ServiceMonitor`**，否则同一份指标会被抓两次。node-exporter 以 `vmScrape` 为准，chart 的 `prometheus.monitor` 仅作为备用配置保留、默认关闭。

### 1.3 宿主机指标：node-exporter 做底座

- **node-exporter 是宿主机指标的默认且唯一来源**：`node_cpu_seconds_total`、`node_memory_*`、`node_disk_*`、`node_filesystem_*`（`node_filesystem_files` 即 inode）、`node_network_*`、`node_load*`。
- 以 DaemonSet + `hostNetwork` + `hostPID` 运行，每节点一个实例，ServiceMonitor 由 VM Operator 转换后由 VMAgent 抓取。
- 镜像 tag 显式钉死（当前 `v1.12.1`），不使用 chart 的浮动默认值。
- 文件系统采集已排除 `/dev`、`/proc`、`/sys`、kubelet Pod 目录等噪声挂载点，避免 inode 序列基数爆炸。
- 已有的 `kubernetes-views-nodes` 等 Dashboard 直接使用 `node_*`，接入后无需改面板。

### 1.4 中间件：Telegraf 只补缺口

> **“node-exporter 做底座 + Telegraf 补中间件”是合理的组合，但前提是 Telegraf 只补 exporter 覆盖不到的部分，且不碰宿主机指标。**

具体约束：

1. **不逐个接入官方 exporter**：MySQL / Redis / PostgreSQL / Kafka / Nginx 等不再分别部署 `mysqld_exporter`、`redis_exporter` 之类的独立 exporter，避免采集器数量膨胀、版本与凭证分散管理。这类中间件统一用 Telegraf 的对应 input 插件。
2. **Telegraf 不采宿主机指标**：禁用 `inputs.cpu` / `inputs.mem` / `inputs.disk` / `inputs.diskio` / `inputs.net` / `inputs.system` 等主机采集插件。这些数据已经由 node-exporter 提供，且两边指标名不同（`cpu_usage_user` vs `node_cpu_seconds_total`），同时开启会造成同义指标双份与面板/告警口径分裂。
3. **Telegraf 输出用 `outputs.prometheus_client` 暴露端口，由 VMAgent 抓取**：不直写 `/api/v1/write`。这样 `up`、relabel、job/instance 标签和目标健康状态都统一由 VMAgent 管理，链路可观测、可排障。
4. **按目标部署**：每个中间件实例（或其命名空间）一份 Telegraf Deployment / sidecar，不做“大 DaemonSet 扫全集群”，避免单点故障与权限耦合。
5. **命名与标签统一**：Telegraf 指标使用带业务前缀的 measurement 名，并保留 `job` / `instance` / `namespace` 标签；对应关系写进对应中间件的 README，避免 Grafana 里出现无法解释的指标名。

### 1.5 环境标识：用标签，不造指标

- 用 **`env` 标签**标识机器/集群所属环境，取值固定为 `demo` / `dev` / `staging` / `prod`。
- 该标签由 VMAgent 的 `spec.externalLabels` 统一注入，作用于本集群写入的全部指标，不需要在每个 exporter 上重复配置。
- **不要为“环境”单独造一条指标**（例如 `node_env{env="prod"}`）：环境是维度，标签才能用于 `sum by (env)`、告警过滤和多环境对比；单独造指标只会增加基数且无法参与聚合。
- 多集群接入同一 VMSingle 时，`env` 是区分数据的唯一可靠依据，必须与 `cluster` 等标签一起规划好。

### 1.6 基数与保留

- 抓取间隔默认 20s（VMAgent），node-exporter 30s；新增目标遵循同一量级，不要为单个目标单独调到 1s。
- VMSingle 保留 7d；高基数指标（URL path、用户 ID、容器 ID 等）在 `metricRelabelings` 中 drop 或聚合后再入库。
- 告警规则使用 `defaultRules` 中的 kube-prometheus 与 VM 官方规则集，新增规则统一用 `PrometheusRule`（由 converter 转 `VMRule`），不要直接写 `VMRule`。

## 2. 日志（Logs）

### 2.1 链路

```
容器 stdout /stderr ─┐
节点文件日志 ─────────┼─> Fluent Bit（DaemonSet）─> OTel Collector ─> VLSingle
systemd journal ─────┘        OTLP/HTTP :4318         LogsQL 查询
```

- **采集端只保留 Fluent Bit**。不启用 `vlagent`：它和 Fluent Bit 都能采 Pod 日志，同时开启会重复入库。若未来去掉 Fluent Bit，再切到 `vlagent.k8sCollector`。
- 中间统一经过 OTel Collector，而不是 Fluent Bit 直写 VLSingle：Collector 负责批量、重试、限流、属性加工，后续换后端或多发时只需改 Collector。
- 日志 Resource 保持为空，不伪造 `k8s.pod.*`；可靠 Pod 信息以 `kubernetes.*` 日志属性为准（Fluent Bit 的 OTel output 无法为每条记录生成 Pod 级 Resource）。

### 2.2 约定

- 每条日志必须带 `log_source=container|node|systemd`，用于区分来源与分别统计。
- 应用日志输出 JSON，关键字段固定命名（`level`、`msg`、`trace_id`、`span_id`），便于 LogsQL 过滤与和 Trace 关联。
- 不要让应用和采集器同时写同一份日志文件；`/var/log/containers` 与容器 stdout 只保留一条采集路径。
- VLSingle 保留 7d；高噪声日志（health check、debug）在 Fluent Bit 或 Collector 侧过滤，不入库。
- 日志中禁止写入密码、Token、完整请求体等敏感信息。

## 3. Trace

### 3.1 链路

```
应用 SDK / OTel Collector ──OTLP──> VTSingle :10428
                                     └─ Jaeger 兼容查询：/select/jaeger/api/services
```

- **VictoriaTraces 没有采集 agent**（没有 `vtagent` 这类组件）。trace 只能由应用 SDK 或 OTel Collector 通过 OTLP 直接写入 VTSingle。
- 不在采集侧做“trace 落盘再转发”，避免多一跳；OTel Collector 只做采样、批处理和属性加工。
- 当前 OTLP/HTTP 写入与 Jaeger 查询共用 10428 端口，对外通过 `traces.demo.internal` 暴露。

### 3.2 约定

- Trace 与日志通过 `trace_id` / `span_id` 关联：应用日志带这两个字段，Grafana 里可从日志跳转到 trace。
- 采样策略在 OTel Collector 统一配置（头部采样或尾部采样），应用侧不各自实现一套。
- Span 名称使用稳定的低基数命名（HTTP 路由模板、RPC 方法名），不要把参数拼进 span name。
- Span 属性中禁止写入敏感数据；大对象只记录大小与摘要。

## 4. 当前落地状态

| 能力 | 状态 |
|------|------|
| 宿主机指标（node-exporter） | 已启用，镜像 `v1.12.1`，抓取走 VM 原生 `VMServiceScrape`；ServiceMonitor 配置保留但关闭 |
| 环境标签 | VMAgent `externalLabels.env: demo`，切换环境只改这一处 |
| K8s 对象指标（kube-state-metrics） | 已启用 |
| 容器指标（kubelet / cAdvisor） | 已启用 |
| 中间件指标（Telegraf） | 尚未接入，按 1.4 约束执行 |
| 日志（Fluent Bit → OTel → VLSingle） | 已部署，采集中 |
| Trace（OTLP → VTSingle） | 已部署，等待应用接入 |
