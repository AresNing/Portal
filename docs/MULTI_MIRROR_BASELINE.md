# 阶段 0 · 合成回放与对照采样

[验收协议](MULTI_MIRROR_PLAN.md#三性能验收协议)给出门槛。[独立入口](../scripts/mirror_baseline.py)只处理合成标记、匿名事件和数字，不读取个人桌面。客户端对照固定为 0.2.0 的 `323bd180e0f1917c5c6948f1689bbb5d00aa28b8`。交接点 `18746de` 只增加设计和计划。原生结果须另附工具版本和实测构建 SHA。

## 云端复现

仓库根目录运行，Python 3.10+ 标准库。原始结果保存在仓库外，重复运行使用新目录。

```sh
out=$(mktemp -d)
python3 scripts/mirror_baseline.py check --raw "$out/check.jsonl"
python3 scripts/mirror_baseline.py matrix > "$out/matrix.jsonl"
wc -l "$out"/*.jsonl
printf '%s\n' '{"kind":"events","events":[[0,"source",1],[5,"receive",0,1],[7,"commit",0,1],[9,"visible",1]]}' |
  python3 scripts/mirror_baseline.py analyze
```

- `check` 比对预期结果。故障注入只有准确命中预期错误才通过。输出每例原始事件或选区标记、观测和汇总。出现不符退出 1。
- `matrix` 生成执行清单，不执行原生工作。每个 case 三轮，每轮两个构建交错，每个构建先运行保留来源的零卡空载再运行对应负载。candidate 是待填构建，在没有新版时用同一对照的探针开关校准，不得宣称优化。保留清单行号关联记录。
- `analyze` 从标准输入逐行分析 JSON，对应行号输出。无输入、坏样本或检出事件或画面违规时退出 1。统计摘要不判定产品达标，缺失、噪声、失败须按协议另记。原始行保留，不覆盖异常样本。

## 矩阵与合成源

576 组核心负载来自 1/5/10/20 卡 × same 同窗同区、regions 同窗异区、windows 同进程多窗、apps 独立进程 × 560×280、1280×640 点 × static 静止、moving 移动、video 视频式整幅变化 × 展开、收纳、冻结、隐藏、展开监控、收纳监控。单卡保留退化对照。另有 28 组 20 卡扩展，覆盖返回来源、非当页、混合、全部恢复、睡眠唤醒、异常重试和资源压力。混合按卡序循环展开、收纳监控、预览、隐藏和冻结，预览为计划需求，旧版不支持的功能标未测。

清单中的来源为 [应用序号, 窗口序号]，窗口号全局唯一。选区为左上原点 [x,y,240,120] 点，允许重叠。原生合成进程固定缩放、背景和更新节奏（建议 moving 12 Hz、video 30 Hz，记录实际提交）。用相同的合成坐标图案标记两角和内容序号，避开插值边缘，序号在每个选区可解码。静态只提交一次，恢复测试再切色一次后不动。只保留解码后的匿名标记，不能落盘画面、标题、真实指纹或音频。

先逐卡校验首帧，错误卡不得计入成功。将期望的清单 card 对象、实际投递卡号 observed_card、期望内容 serial 和实际解码 marker 送入 `kind=frame`。marker 为 [左上 RGB, 右下 RGB, 序号]，逻辑点 (u,v) 编码为 [窗口号,u mod 251,v mod 251]。相同选区用投递身份额外区分。此编码仅覆盖清单内的有限测试点。

## 回放格式与判定边界

`kind=events` 的 events 是单卡、按单调毫秒排序的 [时间,动作,参数…]。将实际观测拆成以下事件。合成短例在两次切色间保持静止，不能直接用此判据判定连续视频的传输延迟。

| 动作 | 参数与含义 |
|---|---|
| source | 来源已提交的序号 |
| receive / commit / cache | 代次、序号。分别为写入最后接收帧、提交实时图、写普通缓存。占位与历史缓存不得当作实时提交 |
| visible | 首次展示时读出的序号。只在应当显示正确实时图时发出，另记占位响应。隐藏切色后展开、提醒置前、框选结束分别回放 |
| hide / freeze | 隐藏或冻结。旧版后台接收单独计数，不当作未来零交付达标证据 |
| watch / changed / fallback | 开始监控、比较达标、回落。使用已完成的比较结果，单帧达标也启动 350 ms 计时 |
| alert / deadline | 实际提醒携带代次和序号。观察结束插入 deadline 检测漏报，同刻先处理回落或中断 |
| pause / missing / closed / sleep / timeout / revoke | 中断、待确认、关闭、睡眠、超时、撤权。每次使回放代次加一并取消候选。关闭和撤权清除普通记录与监控 |
| verified / instance | 前者表示完成同源复核，后者带同 PID 的原、新实例序号。不同实例禁止自动恢复 |
| callback / stop | 旧回调抵达本身无副作用。stop 表示旧回调实际干扰当前流，带代次和序号 |

回放代次从 0 开始，是简化的失效标记。用例同时包含旧版行为样本和设计要求的反例。监控恢复重计、旧回调隔离等只检查输入时序，不实现生产状态机。原生仍需分别记录授权、绑定、订阅、会话、流和监控版本，独立验证真实像素、缓存擦除、冻结遮蔽、停止完成与权限提示次数。

## 原生采样接口（待 macOS 执行）

在隔离、已授权的合成会话，使用[构建流程](RELEASING.md)及计划中的本地入口。新增的 phase0 native 从清单选择单例，输出独立的原生 JSONL。下面的 analyze 输入是通用离线接口，不能将原生原始行直接当作 analyze 输入。记录日期、机器、系统、屏幕、缩放、电源、热状态、编译参数、工具版本、命令、case、轮次、探针开关和失败原因。以下每种 kind 单独一行。

1. **时间窗**。phase 输入 times、action、stable、cleanup，单位单调毫秒。首次建流请求至首帧全部验证后切换状态为 startup，action 起前 1000 ms 为 grace 对照窗（保留旧 900 ms 点），其后至 stable 为 settle。冻结应立即停，展开和监控不应停，此窗仅对齐采样。稳定起点取宽限结束和实际停流完成或有效首帧稳定的较晚者。旧版持续交付按运行稳定计，停止失败另报，不能移动窗口消除失败。steady 至少 30 秒，cleanup 从删除开始记录至回调、流、缓存释放或超时。空载复用配对时长。
2. **资源**。resources 输入 rows，每行为 [单调毫秒, Portal 累计 CPU 秒, WindowServer 累计 CPU 秒, RSS 字节, 物理占用字节, 普通缓存字节, 来源缓冲字节, WindowServer RSS 字节, 整机 GPU 百分比]。按阶段独立提交，保留边界采样。由进程计数器读取 CPU 和内存，系统 GPU 采样单独留原始时间戳。启动提高采样频率并对比开关探针前后波动。缺项标未测，禁止补零。CPU 为累计秒差除墙钟秒差 × 100%，报告全窗平均与相邻采样峰值。GPU 和 WindowServer 不归因给 Portal。
3. **配对**。compare 输入 rounds，每轮对象的 baseline 和 candidate 各为 [空载 rows, 负载 rows]，同一 case 至少三轮稳态。noise 为重复空载校准的 CPU 百分点噪声上界。逐轮扣空载，再按中位数算 1 − 新净值 / 旧净值。分母不高于噪声时只报绝对值并重测。
4. **延迟**。latency 输入 count 卡数及 batches，每次独立触发一行卡序毫秒数组，超时或错图填 null，原始记录保留原因。每路径至少 100 次，按首张、末张、每卡分别统计最近秩 P50、P95、最大值和失败数。失败排在末尾，分位点落到失败时为 null。分别提交首次建流、重新创建、宽限热恢复、预热、冷恢复有无缓存、监控展开、当页与全部展开。旧版无冷休眠时不填冷恢复。
5. **端点**。输入事件或监控确认至首次可见占位、缓存或新图提交为响应，至匹配身份、选区和序号的新图提交为实时就绪。预热另测下一次变化。切色指令、来源提交、捕获到达、指纹完成、定时器到期及执行、正确图提交、窗口置前分别打点。提醒总延迟从切色指令到正确图提交且已置前，两者取晚，保留旧口径。程序提交不代表显示器呈现。

## 执行记录

2026-12-24，Codex Cloud Linux，Python 3.12.14，工具首版，命令见上。通过 658 项（604 项布局与标记、47 项事件与错图、7 项时间窗与统计），失败 0。生成 7,248 行计划，已核对配对来源和轮次。故障样本被检出属于工具通过。

未测 Portal 客户端、单卡真实冻结交付、旧图是否复现、ScreenCaptureKit、原生权限与恢复、所有实际资源和延迟、打包及图形验收。尚无可用的原生对照分母，阶段 0 验收保持开放。

## 接入仓库测试入口（dbc2408）

在 Cloud 上执行以下命令。第一条同步检查临时探针的插入点、604 组标记布局、采样窗口和异常计数器，再运行上面的回放。历史导入检查了 39 行，全部短于 30 秒。20 路收纳监控的 4 批最慢值中最大为 878 ms，仅用于核对导入。dry-run 不编译、不打开窗口。

```sh
bash Tests/perf.sh phase0 check
bash Tests/perf.sh phase0 history
bash Tests/perf.sh phase0 matrix > /tmp/portal-plan.jsonl
bash Tests/perf.sh phase0 native 20-apps-560-moving-dockwatch --dry-run
```

### 原生执行准备

仅用于隔离的 Apple Silicon macOS 图形环境，要求 Python 3.10+、Xcode 和测试进程录屏授权。使用临时目录编译，系统可能需要对新生成的二进制重新授权。下列命令尚未执行。每条会启动合成窗口，监控提醒可能响铃。公开客户端和旧版 perf.sh 参数不受影响。

```sh
out=$(mktemp -d)
bash Tests/perf.sh phase0 native 1-same-560-moving-freeze > "$out/freeze.jsonl"
bash Tests/perf.sh phase0 native 1-same-560-static-open --selection > "$out/selection.jsonl"
bash Tests/perf.sh phase0 native 20-regions-560-static-hide > "$out/hide.jsonl"
bash Tests/perf.sh phase0 native 20-windows-560-moving-mixed > "$out/mixed.jsonl"
bash Tests/perf.sh phase0 native 20-apps-560-video-dockwatch --idle > "$out/idle.jsonl"
bash Tests/perf.sh phase0 native 20-apps-560-video-dockwatch > "$out/alert-001.jsonl"
bash Tests/perf.sh phase0 report "$out"/alert-*.jsonl
```

- 用矩阵的 case 指定单次负载。576 个核心配置与 4 个混合配置有原生入口。旧版没有预唤醒，混合配置中预览位明确替换为展开，标注 mixed-legacy-no-preview，不能当作预览验收。其余 24 个扩展配置只有清单。首次建流沿用 Portal.start 顺序调用，记录整批启动到各卡提交和每张卡请求时刻，不等价于并发冷恢复。
- 合成源为独立测试进程。只选校验过的可执行路径、PID、窗口编号和尺寸。为避免重叠选区的两角冲突，原生使用区域左上 7 位黑白码（固定高位、5 位来源或区域号、1 位切色序号），与离线 RGB 标记分开。只在首帧及切色后解码。静止、12 Hz 与 30 Hz 均在 light 时只切一次再停止。窗口可见性首轮在全批完成后检查，不能拿检查时间推断首次可见延迟。
- 通过测试构建临时副本读取接收、实际提交、候选、定时器执行、置前事件，保持原始 receive 闭包。插入点改变时拒绝编译。使用 --counters off 对照逐帧计数开销，仍保留边界探针。由 candidate 加 350 ms 可推算计划到期时间。source_draw 表示合成源绘制调用完成，receive 位于裁剪后。切色后不得以旧图置前。框选取消调用真实 showSelection 和 finish(nil)，不选取桌面来源。
- 每次输出一份 JSONL。首行是构建和配置，后续为 uptime 秒、卡序号、事件和数值，或 sample。portal 和 ws 各为 [累计 CPU 秒, RSS 字节]，gpu 为系统百分比，缺失为 null。按 50 ms 加命令耗时轮询，峰值只代表观测区间。宽限满 1 秒后另留 250 ms 观察旧版持续运行，稳态记录 30.5 秒，实际样本跨度不足 30 秒判失败。新停流逻辑接入时必须改为依据真实停止完成信号。采样不足两点的短窗标未测。物理占用、缓存、来源缓冲和裁剪前回调尚缺探针。
- report 只聚合同配置、同提交、同计数模式的非空载原生文件。每文件算一次独立触发，失败或首行后截断整批按未完成，少于 100 次或有失败返回非零。请保留原始文件，跨版本另按上文配对。未提交的工作树差异需另存补丁与工具版本。
- 进度调整后，阶段 1–6 的开发先行，原生编译、图形验证与性能验收集中到最后。以上旧版口径对应独立阶段 0 补丁。当前候选版对无需求卡另查零投递、清理后的会话数和重新展开后的标记。详见[验收记录](MULTI_MIRROR_STATUS.md)。
