# Portal 多镜像性能基准

在已解锁、有录屏权限的 macOS 图形会话，从项目根目录执行。使用 Swift 5 模式、-O、CAPTURE_E2E 和独立进程，不替换或重启 Portal.app。测试会短时显示合成窗口，多路提醒会响铃。尽量保持电源模式、显示缩放和前台活动一致，避免移动鼠标、锁屏或切换空间。只记录数字，不保存像素。

```sh
bash Tests/perf.sh probe 1 freeze
bash Tests/perf.sh > /private/tmp/portal-live.csv
bash Tests/perf.sh 10 1 560 dockwatch moving 10
```

- probe 用动态源检查冻结后交付到 Card 的平均帧率。超过 1 fps 返回非零并显示 RED。这个门槛用于识别后台持续处理，属于诊断假设，产品没有承诺该指标。先检查同源 show 能稳定交付，再解释低值。首次编译耗时另计。
- 无参数依次跑空载、1/5/10/20 路 × 展开、收纳、冻结、收纳监控、展开监控、隐藏，再补静态、大窗、十个独立窗口及各自的空载，最后重复空载。每行使用新进程，失败时保留前面的行。对比版本时建议重复至少三轮，按场景比较各轮中位数并保留范围。
- 单场景依次传镜像数、来源窗口数、请求宽度（点，高为一半）、状态（show/dock/freeze/dockwatch/watch/hide）、内容（moving/still）、采样秒数。实际来源尺寸输出到 stderr。多来源属于同一合成应用。默认每 1/12 秒交替深灰色，变化低于监控阈值，监控场景采样后统一切亮。选区均为相对窗口左上偏移 (20,60) 的 240 × 120 点，按最多五列四行摆放。冻结会取消监控。
- 无法录屏可用 `REPLAY=1 bash Tests/perf.sh probe 1 freeze`。需要图形会话，按 2 倍分辨率复用内存位图，从 Frames.render 注入，跳过 SCStream。该模式只用于检查下游逻辑，单独保存，禁止与真实流混合比较。

## 读数

测试等待所有首帧并设置状态，预热 900 ms。每行 sec 为 ps 两次采样间隔。cpu、wsCPU 为测试进程及整个 WindowServer 的累计 CPU 秒差除以实测墙钟秒数乘 100，100% 等于一个逻辑核心。rss、wsRSS 为末次驻留集 MiB，不能相加当作物理占用，也不覆盖全部共享显存。deviceGPU 为 ioreg AGXAccelerator Device Utilization % 约每 0.2 秒采样的均值，包含桌面、合成源和其他应用。空载保留来源及测试进程。系统级数据需结合空载漂移解读。

fps 和 minFPS 是各路主线程收到裁剪帧的平均与最小速率，按 Swift 实际观察时长计算，不代表显示器刷新率。still 在首帧后可无更新。alertsMs 为每张卡从发出切色指令，经 Python 转发、来源重绘、捕获、350 ms 持续变化定时，到观察到提醒计数为 1、窗口可见且未收纳的毫秒数。约每 5 ms 检查一次，包含主线程调度，不测声音或屏幕实际呈现。-1 表示 3 秒内未观察到。一次切色触发的多张卡相关，不能当作独立重复实验。监控前误报、缺失首帧、提醒超时、真实流未成功停止均会导致脚本失败。

## 阶段 0

原参数继续使用旧口径。新增独立入口 `bash Tests/perf.sh phase0 check` 可在 Linux 运行，无需录屏、Swift 或窗口系统。执行计划、历史导入、原生单例、采样边界和未测范围见[阶段 0 基准说明](../docs/MULTI_MIRROR_BASELINE.md)。

## 候选版本

运行 `bash Tests/core.sh` 编译 Swift 状态检查。Linux 另用内存来源执行 CaptureHub 集成检查，不依赖图形框架。旧 probe 阈值保留用于历史对照。候选原生路径通过 `CAPTURE_E2E` 在 Card 接收时计数，关闭全部后等待共享会话回收。真实流和 REPLAY 结果分开保存。阶段 0 的 native 用例可核对候选版本的隐藏后重新展开、冻结与后台零投递。测试限制见[进度记录](../docs/MULTI_MIRROR_STATUS.md)。
