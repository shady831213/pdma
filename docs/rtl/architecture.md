# PDMA Copy Engine RTL 架构设计输入

当前 DMA 执行通路 RTL 的逐模块、状态机、流水和时序说明见 [已实现微架构](microarchitecture.md)，
最新吞吐/延迟测量见 [性能说明](performance.md)。本文件的目标设计条目不自动代表已实现。

状态：微架构设计草案，2026-11-12 更新。寄存器访问和最小 Linear Copy/Fence32/64 切片已有实现，
完整 DMA、参数范围和性能目标仍需收敛。
本文区分已经确认的目标、已有体系结构约定和
尚待评审的微架构选择；不宣称完整 Copy Engine RTL 已实现或已经满足时序。规范入口仍是
[system specification](../../model/modeling/docs/spec.md)。
涉及寄存器提交协议的变化，必须先同步 contract、Host/Firmware 和 model 测试，不能只改 RTL。

项目定位为面向虚拟化系统的可编程 Copy Engine。当前 RTL 仍只实现 DMA core；
Function/context 外围、firmware 资源管理与 PCIe/SoC 集成保持既定职责划分，
不因定位调整而扩大本阶段范围，也不把模型能力描述为已经完成的硬件虚拟化支持。

本轮具体草案：

| 文档 | 内容 |
| --- | --- |
| [寄存器接口](register-interface.md) | 32/64 位单 leaf 访问、提交、权限和跨域返回 |
| [内存接口](memory-interface.md) | AXI5 事务责任、ID、atomic、RESP/USER 和可见性 |
| [共享数据通路](datapath.md) | 阶段与状态归属、保留窗口、吞吐预算和等价性问题 |
| [Reset 与 CDC](reset-cdc.md) | 关闭/排空协议、跨域责任、通知和 timer |

这是同一套设计的不同视角，不新增 Rust runtime、通用 pipeline 组合子或软件命令。
微架构工作的状态归属、物理资源分析和验证原则见
[RTL microarchitecture working principles](../../AGENTS.md#rtl-microarchitecture-working-principles)。

## 已确认的设计输入

| 项目 | 本轮决定 |
| --- | --- |
| 设计语言和工具 | 使用 Veryl 和原生测试；共享 [my-veryl](https://github.com/shady831213/my-veryl) 工具及 [my-veryl-cells](https://github.com/shady831213/my-veryl-cells) 单元，平台实现环境的信息在仓库外维护 |
| 工具版本 | PDMA 固定 external/my-veryl 子模块和工具配方；单元通过原生 Veryl 依赖及 Veryl.lock 固定版本。更新须单独验证，不自动跟随上游 |
| 内存接口 | AXI5 master；需要明确选择 atomic 支持及相关事务属性 |
| 寄存器接口 | AXI4-Lite slave，数据位宽在实例化时选择 32 或 64 位 |
| 时钟 | 寄存器 slave 500MHz（2ns）、core 与 bus master 各 1GHz（1ns）；三个域没有相位关系保证，等频也按异步跨域设计 |
| 物理复位 | 三个域均异步置位、分别相对本域时钟同步释放；不要求三个域在同一时刻释放 |
| 物理目标 | 12nm、Genus 综合，禁止 ULVT；具体允许库、PVT 和 IO 预算仍需落实，目标频率不代表已实现时序收敛 |
| 跨域检查 | 使用 VC SpyGlass 分别执行 CDC 与 RDC；仿真和综合 STA 不能替代这两项检查 |
| 内存数据位宽 | 实例参数，按 AMBA 合法档位约束；不能把数据位宽误当作地址、descriptor 或 atomic operand 的位宽 |
| channel/context | 实例参数；数量影响真实存储和访问结构，不只是 generate 次数 |
| 吞吐 | 无不合理的内部吞吐损失；在声明的工作条件下，zero-delay 外部系统不能被内部周期性空泡限速 |

2026-11-11 决定：上述目标替代此前暂用的 22nm/500MHz 评估目标。本轮已基于
Genus 建立首个 12nm 评估结果，见 [最小闭环评审](minimal-loop-review.md)；旧结果
保留其原有配置含义，不缩放旧 slack 或混用面积。
2026-11-16 的共享 Copy/Fence 切片已完成 1..8 channel 功能回归，以及 2/8 channel
的上述频率、非 ULVT、CDC/RDC 和控制逻辑/RAM 边界预算检查；详见
[多 channel 结果](../../verification/dma/results.md#2026-11-16-multichannel-closure)。
该结果仅覆盖当时的 32-bit 寄存器、64-bit 普通内存 profile，不外推到其它位宽、完整
指令集、真实 SRAM 本征时序或布局布线签核。
后续的控制面/执行/传输边界和静态参数依赖见[配置设计](configuration.md)；
新配置的功能和实现结果必须分别记录，不能继承旧 profile 的 PPA 结论。
禁止 ULVT 必须覆盖允许库选择、映射前禁用以及最终实际映射单元的库身份与阈值属性
审计，不能仅检查库文件名。不能为达到 1GHz 默许 ULVT 或放宽约束。
通用流程和设计约束进入仓库；商业工具部署、工艺库输入与原始报告留在私有配置和
输出目录。当前流程能力及待完成的资格验证见 [实现检查](../../impl/dma/README.md)。

2026-10-29 用户明确：**先只做 DMA RTL，收敛后再考虑 CPU、外围组件和子系统**。
当前范围是 DMA 自有寄存器、channel、共享执行、内存端口、通知及 reset/维护边界。
现有 DMA 内部 Drain/Abort 语义保留，用 testbench 驱动它的控制接口；不实现外围的
ContextRequest MMIO、context table、Function/window 路由、PF control channel 或 CPU。

保留后续 direct DMA 和 firmware-managed 集成的边界。后者的 Function/window/context 管理
仍在 DMA 外围，生命周期策略仍由 firmware 承担；不把 Function/PASID 表塞回 DMA core。
当前不增加 PCIe、MMU、逻辑 channel 超售、NPU 或 firmware 失效后的完整设备救援机制。

## 本阶段 DMA top 的边界

接口名称尚未冻结，首阶段按下列实际责任定义端口，不先实例化一个完整子系统：

| DMA 边界 | 当前需要表达的内容 | 明确留在外部的部分 |
| --- | --- | --- |
| 寄存器访问 | 一个 32/64 位 AXI4-Lite slave，覆盖 DMA discovery/admin/channel map | Function/PF/VF 权限窗口、PF control 与 boot 寄存器 |
| 内存访问 | 一个 AXI5 master；请求保留 channel 与完整 ContextId，响应保留错误原因 | selector 到 Function/PASID/ch_tag 的映射、MMU、内存实体与 CPU cache 协调 |
| Context 维护控制 | 完整 ContextId、Drain/Abort、受理/忙状态、结果及失败 channel 集合 | ContextRequest MMIO 编码、context valid/owner 表、Destroy 策略与 firmware 请求队列 |
| 通知 | 每 channel 一根高有效 IRQ 线及独立的 DMA-wide fatal IRQ 线 | 中断控制器、CPU ISR、Function 路由与 PCIe MSI |
| 时间 | core 域一致的 64 位外部样本；无 timer 配置下 Timestamp 按既有 Unsupported 语义 | timer 实体、计时单位及异步源的快照适配 |
| 时钟/复位 | reg/core/bus 三域及各域同步释放；软件 reset 仍走责任排空 | 平台冷复位协调、电源管理与任意单域热复位恢复 |

维护控制是 DMA 内已有行为的硬件接口，不新增 Host/VF 可写的维护寄存器，也不是
firmware 的命令队列。首版只需一个在途维护操作，结果交接与 reset 的独立受理必须
明确；外围未来把它接到自己的寄存器，而不是让 DMA 解析 PF control descriptor。
本阶段的验证端直接驱动该接口，检查 producer frontier、引用保留和 reset 打断维护。

DMA 输出的 channel/context selector 需要稳定地随 AR/AW 交付。它们不是最终的
MMU 身份；后续外围可做映射，而普通直连适配可以按其平台约定使用或忽略 selector。
因此没有必要现在为 DMA 添加 Function/PASID 表、预留 control context slot 或 K 参数。
本阶段的结构参数是 channel 数、总线宽度/ID/缓冲容量及既有能力开关；最终取值需验证。

testbench 承担寄存器 driver、memory responder、fault/timer 注入和通知接收，使用
独立期望检查。它不实现另一套 DMA engine，也不为了驱动这些接口先造 CPU/firmware。

## 时钟域的职责

下图是直连配置。双口配置将寄存器前端分别接到 Work 和 Admin 时钟域，每个前端通过独立的请求与响应 mailbox 进入 core。两端可以同时访问各自的寄存器，见[寄存器端口配置](configuration.md#register-ports)。

```mermaid
flowchart LR
    HOST[Host 或 Firmware MMIO] --> REG[reg_clk: AXI4-Lite 前端]
    REG --> REQQ[跨域寄存器请求]
    REQQ --> CORE[core_clk: 寄存器所有者与 DMA 执行]
    CORE --> RSPQ[跨域寄存器响应]
    RSPQ --> REG
    CORE --> MEMQ[跨域内存请求与数据]
    MEMQ --> BUS[bus_clk: AXI5 事务端点]
    BUS --> MEMR[跨域返回与完成]
    MEMR --> CORE
    BUS <--> FABRIC[平台 fabric / MMU / memory]
    CORE -.停止与排空握手.-> BUS
    BUS -.排空确认.-> CORE
```

| 所有者 | 持久状态与责任 | 不承担的责任 |
| --- | --- | --- |
| reg_clk 前端 | 独立接收 AW/W/AR、请求缓冲、响应缓冲、访问尺寸与字节使能转换 | 不另存一套可被软件直接读到的 channel 状态，不自行判定 reset 完成 |
| core_clk 各硬件对象 | channel/ring/IRQ 状态、接受任务、执行进度、维护状态；外围自己的 window/context 寄存器 | 不把一次跨域请求入队视为外部访问完成 |
| bus_clk 读端点 | AR 提交、ID 与返回匹配、R beat 接收、读完成及错误 | 不决定命令是否可以退休或 context 是否可以销毁 |
| bus_clk 写端点 | AW/W 关联、数据保持、B 返回、写完成及错误 | 不把 AW 或 W 接受视为写入已完成 |
| bus_clk atomic 端点 | atomic 操作编码、返回数据与写响应的共同生命周期 | 不把没有软件 old-value 输出解释成不需要接收 R 响应 |
| 跨域通道 | 有界数据 custody、credit、关闭边界与确认 | 不拥有 channel 分配或软件恢复策略 |

建议真实寄存器状态与所属对象留在 core 域，reg 域只作总线适配。写响应在 core
接受该操作后返回；reset 写的接受和 reset 完成是两件事。读响应是 core 域形成的
一致快照，而不是逐位同步一个正在变化的多位寄存器。控制请求的推进不依赖数据流水的 READY。

软件 channel/DMA reset 是逻辑清理协议，不能通过直接复位跨域 FIFO 来丢弃旧事务。
三个域均采用异步复位、相对本域时钟同步释放。发送侧完成本地复位后可以暂存请求，
接收侧完成本地复位后才消费，发送侧持有消息直到 ACK；不额外互等 `up` 标志。
若未来增加真实初始化操作，应由对应 owner 控制接收能力，不能把复位释放当作该操作已完成。
异步置位/同步释放定义的是复位电气时序，不自动意味着可以在有 outstanding 时任意
独立复位某一域。冷复位的系统协调、独立停钟和恢复仍需定义平台约束；任何尚有义务
的域停钟，都不能用 timeout 伪造成功排空。

## 寄存器 32/64 位共同协议

具体访问矩阵、ContextRequest 编码建议、跨域提交路径和实施范围见
[寄存器接口设计草案](register-interface.md)。寄存器访问切片已有 native 实现与测试，
未修改现有 wire contract；数据执行、生命周期集成和物理验证仍待完成。

DMA 自身的动作寄存器是 32 位，64 位的是 ring base 配置。外围 `ContextRequest`
虽然目前要求完整 64 位写，但不属于本阶段 DMA map；其格式改版留到外围阶段，
不再作为 DMA 编码前置条件。

具体草案建议 ring 地址分段写后由 channel enable 发布。64 位端口仍一次选中一个 leaf，不合并相邻
寄存器；平台桥接必须保留低地址位和 byte lane，不能无条件套用任意宽度转换器。
这些建议已有具体矩阵和错误规则，但仍未修改当前 contract；不宣称已支持两种物理接口。

## 命令、流水与资源归属

逻辑数据通路仍是 channel 提供候选、仲裁选中一个任务、Fetch/恢复、opcode 执行、退休。
每个 channel 是硬件状态所有者；各级通过数据和显式状态交互，不让后级调用前级推进。
一条健康命令内部持续发射数据工作，不因一个 chunk 完成就重走候选、仲裁和 Fetch。

| 资源 | 所有者 | 生命周期终点 |
| --- | --- | --- |
| 候选与保持的 grant | 仲裁/接收边界 | 被下一级真正接受或因生命周期变化撤销；不是新命令的执行完成 |
| 原始命令与 context 引用 | channel | 最终成功、停止错误的清理完成，或安全取消；park/wait 不释放 |
| SG/Linear 游标与已完成进度 | channel 执行状态 | 命令退休或 reset/Abort 清理 |
| 正常数据流缓冲 | 对应 read/transform/write 段 | 下一所有者接受；不能同时有两份可独立修改的权威状态 |
| 缺页保留数据 | channel 的保留资源 | 写成功或安全取消；写故障恢复不能重新读取并变换源数据 |
| 已接受的总线事务 | 对应 bus 读/写/atomic 端点 | 所需返回全部消费，错误和结果已交付，ID 才可复用 |
| 错误事件发布 | channel 的事件生产接口 | producer 只在成功发布后推进；失败走既有 fatal 语义 |

命令接受必须是可指出的本地状态提交点：建立命令/context 归属与推进 consumer 之间
不能有对维护逻辑可见的空隙。候选、预取、消费 descriptor、开始执行和最终完成需要
明确区分。Abort 与该接受点有确定先后；同周期事件优先级必须写成 next-state 规则。

本轮仍是一套共享执行能力，不因增加 channel 数就复制完整执行单元。读、变换、写可
流水重叠；这与是否复制 command engine 是不同问题。寄存器表、RAM 端口、credit 和
仲裁必须围绕实际访问需求设计，不能照着 Rust 的 Vec/struct 数量直接例化。

## AXI5 atomic 与排序

AXI5 是协议选择，端到端 atomic 支持仍需由配置和平台保证。PDMA 的 atomic32/64
发现能力不能仅凭总线名称置位；请求、操作数、返回和错误都必须完整处理。

Arm IHI0022H 的 E1.1 区分仅写响应的 AtomicStore，以及带旧值读取返回的
AtomicLoad/Swap/Compare。后者还有 B 响应；总线资源不能因先收到某一种响应就提前释放。
Compare 的结果需要检查返回旧值；Compare 的数据组织也不同于普通写事务。
依据：[AXI/ACE specification](https://developer.arm.com/-/media/Arm%20Developer%20Community/PDF/IHI0022H_amba_axi_protocol_spec.pdf)。

建议映射审查：

| PDMA 操作 | AXI5 实现方向 | 必须保留的语义 |
| --- | --- | --- |
| Add/Subtract、And/Or/Xor | 合适的原生 atomic 操作；Subtract/And 可进行位宽内操作数变换 | 环绕算术、操作位宽和规定的 memory order |
| Exchange | AtomicSwap | 即便软件不接收 old value，也必须排空协议返回 |
| CompareExchange | AtomicCompare | 不匹配不是访问错误；不得伪造成功更新 |
| SEM Signal/Wait | 读值、条件检查和 CAS 重试的有界执行 | overflow 不修改；仅 count>0 才消费；竞争失败释放 grant 后重试 |
| Wait/Fence | 普通读写配合规定的可见性和排序 | Wait 成功是 acquire；Fence 是同 channel 的 release，不是全设备 barrier |

上表不冻结 AWATOP 编码或 burst 波形；按选定的协议 issue、VIP 配置和操作位宽完成
合法性矩阵。普通 atomic Add 不能直接替代有 overflow 拒绝语义的 SEM Signal。
Acquire/release 还需要内部发射/退休约束及平台可见性，不能只映射成一个未经验证的 USER 位。

## reset、维护和故障的跨域证明

**Reset 关闭边界。** core 停止该 scope 的新命令及新内存工作，在独立控制通路通知
bus 域关闭。关闭确认必须覆盖跨域通道中尚不可见的旧请求、已保持的 AXI offer、读写
outstanding、未交付的完成和保留任务。可以用有界 credit 或发射水位证明覆盖，但不能
只把同步过来的 FIFO empty 与一个 outstanding 计数为零相与。

已经承诺的总线传输按协议完成；不因 reset 撤回保持中的 VALID、丢弃 W 数据或复用 ID。
尚未承诺的旧工作可以取消，但必须归还实际占用的资源。core 只有在所有受影响端点和
保留状态完成清理后才能清 busy。peer channel 状态保留；不能用全局清空 FIFO 实现单 channel reset。

**Context 维护。** producer frontier、consumer 到达 frontier、accepted task 清零和
bus 事务排空是不同事实。普通 Wait 可令 Drain 一直 pending；Reset 可以中断其目标，
但不能清掉清理义务。Destroy 仍由 firmware 在清理成功后撤销 valid。

**PageFault 响应接口。** 当前 DMA 顶层用 2 位 RUSER/BUSER 携带原因码。
编码由 PDMA 的集成接口定义，平台适配层负责转换并保留原因。对每个读数据拍和写响应，
[读通路](../../rtl/src/dma/memory/axi/read.veryl)、
[写通路](../../rtl/src/dma/memory/axi/write.veryl)和
[原子返回通路](../../rtl/src/dma/memory/axi/atomic_return.veryl)采用以下分类。

| RRESP 或 BRESP | 对应的 RUSER 或 BUSER | 单拍分类 |
| --- | --- | --- |
| OKAY | 0 | 成功 |
| SLVERR、DECERR | 0 | 永久访问错误 |
| SLVERR、DECERR | 1 | PageFault |
| EXOKAY | 任意 | 协议错误，当前端点不发独占访问 |
| OKAY | 非零 | 协议错误 |
| SLVERR、DECERR | 2、3 | 协议错误 |

[响应矩阵测试](../../rtl/src/tests/memory/response_codes.veryl)覆盖三条路径的全部组合。
协议错误优先于缺页恢复。普通读 burst 中只要有一个失败拍报告永久错误，整笔读就不能
按 PageFault 重试。平台进行位宽转换时应保持失败原因。payload 访问可保留进度等待
resume，descriptor、SG 表和 event 等 metadata 访问沿用各自的错误处理规则。

可重试标记还必须包含明确的系统承诺：标记为 PageFault 的写事务没有已生效的目标
写入，atomic 没有已生效的更新；否则单一原因码不足以支持安全重试。读 burst 须定义
错误数据的丢弃边界并接收完规定的返回；写 burst 仍须完成 W/B 协议收尾。返回 R/B
两路的 atomic 必须一致描述同一操作的结果，并收齐所需返回后才能释放事务资源。
这些是待落实的集成约束，不能从 AXI 的 error 响应本身推导“没有副作用”。

RID/BID 与本地事务表负责关联 DMA 请求；fault report 的 ch_tag 则仍由平台携带并
保持到软件处理结束。RUSER/BUSER 不取代平台/MMU 向软件报告和修页的路径。透明
ATS+PRI 保持事务的配置不向 DMA 暴露这种终止，仍属于另一种平台适配方式。

**多 outstanding 下的保留状态。** fault 后必须停止新发射并交代已有访问的结果。
如果允许后发的写先完成，就不能只保存一个 committed-prefix 和单个 scratch 后全部重放。
需要记录并跳过这些已提交访问，或给出能够排除这种情况的真实发射/提交结构。
这是编码前必须完成的 transaction-window 设计，不以“丢弃后续流水”代替。
恢复只重试未完成工作；已经消费的 semaphore、atomic 更新、Timestamp 样本均不能重做。
重叠访问已经明确由软件负责：不检查、不拒绝，也不保证特定覆盖顺序；同 channel
命令顺序和安全重试仍保证。永久错误的 prefix 已提出“报告时已确认连续前缀”的快照
规则，不作为重试起点；仍需同步规范。具体影响和推导见 [datapath](datapath.md)。

## 吞吐要求与容量评估

用外部端口能力定义参考值，不能把内部设计瓶颈放进分母后宣称达到峰值。
令 R/W 为外部可用读/写字节率，M 为若两者共享物理 memory 时的聚合字节率：

`T_copy_reference = min(R, W, M / 2)`；独立读写后端没有共同 M 限制时去掉该项。

core 数据通路和 CDC 稳态服务率必须达到这个参考值，或明确给出受支持频率比的限制。
三个域存在同步延迟，不意味着必须每次等 credit 往返才发下一 beat。
“zero-delay”指外部持续接受、无额外处理等待；不假设违反协议的组合环路或零 CDC 延迟。

验收至少分别测：

- 长、对齐 Linear Copy 的启动、稳态、收尾；足够供给后是否持续接收 R 和发送 W。
- back-to-back burst、边界切分、非对齐头尾和独立 src/dst SG 边界。
- 小命令串的 descriptor/调度开销，不能用长传输峰值掩盖逐命令空泡。
- 多 channel 争用、独立 read/write backpressure、错频/错相、park/resume 和 reset。
- FIFO 占用、请求/返回空泡的原因、每单位时间有效 payload 字节数，而不只统计总线 beat 数。

buffer 和 outstanding 深度应从端口往返延迟、时钟比、burst 大小和完整响应义务推导。
内存请求窗口满时反压是合法的；无外部阻塞时因内部控制反复启动导致的固定空泡不应被接受。
若要求所有频率比都不成为瓶颈，则资源无有限上界，因此必须明确工作频率区间。

## 可配置规模与参考案例

AXI 数据总线宽度具有协议限定档位；atomic 操作数仍按 PDMA 的 32/64 位能力处理。
AMD AXI MCDMA 展示了共享 DMA 资源下的多 channel 配置，MM2S/S2MM 各可到 16 个 channel；
这是结构和测试规模的参考，不代表 PDMA 的上下限已经确定。
来源：[PG288 Product Specification](https://docs.amd.com/r/1.1-English/pg288-axi-mcdma/Product-Specification)。

Intel DSA 将 WQ、engine 和 group 区分配置，并通过能力提供最大数量；不能把 WQ 数
直接解释为执行单元数，也不能把 PASID 标识空间大小当作物理 context table 深度。
来源：[DSA User Guide，3.2.5](https://cdrdv2-public.intel.com/759709/353216-004-intel-data-streaming-accelerator-user-guide.pdf)。

2026-11-13 确认：下一版 RTL 以 `CHANNEL_COUNT` 参数支持 1–8 的所有整数，首版资格
上限定为 8 channel；这不是修改模型或 contract 的永久上限。各配置的验证状态见
[验证记录](../../verification/dma/results.md)。其余维度继续按下表开展资源与验证扫描：

| 维度 | 设计与验证候选 |
| --- | --- |
| channel 数 C | 2 用于日常开发、仿真和综合；1 保留回归，4 作中间扩展检查，8 必须最终收敛；3/5/6/7 检查非二次幂索引、仲裁与生命周期 |
| context 数 K | 外围阶段再评估；本阶段 DMA 只保留 32 位 selector 和已有维护语义，不实例化 K 项表 |
| master data width | 按协议档位建参数合法性矩阵，优先测窄、中、宽代表点，再覆盖承诺的全部档位 |
| slave data width | 32 与 64，执行相同的软件场景和提交语义检查 |
| clocks | 相同频率不同相位、非整数比、core 较慢、bus 较慢；物理停钟另有恢复协议 |

本阶段预算必须分别列出：C 份 channel/任务保留状态，读/写/atomic
outstanding，跨域 FIFO，以及故障后仍须保留的数据。单块 scratch 是否可服务全部
parked channel 取决于实际分配与容量保证，不能由模型里的一个常量得出结论。
1GHz core/bus、500MHz reg 的评估也必须覆盖大 C 的选择网络和宽数据路径；
外围的 K 项授权表留到后续。
参数能展开不等于
该规模已获得功能或时序支持。generic RAM 的综合结果不能冒称已经绑定 SRAM 宏的 PPA。

2-channel 配置用于缩短开发反馈周期，不能替代 8-channel 的验收。最终必须在 8-channel
配置完成混合业务、独立 reset、park/resume、共享资源压力、随机时钟/背压、吞吐、
CDC/RDC 和综合时序检查；按配置独立记录结果，不能只证明最大配置能展开。

slot/buffer 的所有权、容量保证和释放条件应落实既有模型的语义。当前模型每 channel
保存 accepted command、游标和必要的读数据，park 释放共享执行占用；它没有 RTL 的
八 burst 并发窗口或一个可配置的全局 buffer 池。RTL 可以选择不同的物理存储组织，
但必须兑现保留数据不被覆盖、旧责任退出前不复用，以及健康 peer 的推进要求。
共享池若会引入原模型没有的资源饥饿或改变可观察的 admission/reset 行为，应先明确
系统合同并补模型边界测试，不能只在 RTL 中悄悄改变语义。无需把 RAM 端口、逐拍
时序或每个物理 slot 原样复制进功能模型。

## 验证衔接与编码前剩余决定

Rust model 是可观察行为参考，继续保留硬件、firmware、Host 和 platform 的责任边界。
局部 ready/valid、CDC 队列、仲裁和事务跟踪用原生 RTL 测试；组合验证使用 VIP 的
transaction/monitor 观察，与输入驱动的 memory/事件预期比较。不能另造总线执行器替代
VIP，也不能用 DUT 自己报告的值生成同一项检查的 expected。

跨 channel 的合法交织、周期和 burst 划分不要求逐拍等同于 Rust step。
无竞争场景比较最终数据与系统状态；有竞争场景检查明确的 happens-before、身份和
允许结果，不把某条模型调度轨迹冒称唯一结果。总线握手、所有返回排空、CDC/RDC 和
物理约束另有 RTL 验证，不能由 model PASS 推导。

以下是 2026-11-12 设计草案的切片状态和实施顺序。当前各命令的实现见
[执行通路微架构](microarchitecture.md)，按配置测得的结果见[验证记录](../../verification/dma/results.md)。

| 项目 | 已形成的草案 | 仍需落实的门槛 |
| --- | --- | --- |
| 寄存器 | 32/64 位前端、reg/core CDC、对象自有存储及七项原生测试；32 位最小切片已连接执行、IRQ/lifecycle owner | 扩展配置仍须连接对应事务 owner，不能把 action/clear 端口本身当作排空证明 |
| AXI5 | slot 责任、ID 生命周期、原子映射、reason 编码 | 精确协议 profile、参数组合、VIP 检查与返回异常测试 |
| Reset/CDC | 请求接收前计债、Close/Drain/Open；最小切片已有 VC SpyGlass 审阅、实际初始化和同拍断言、跨域约束 | 扩展并发 scope 后重新验证；当前映射不代替物理 CDC/reset 签核 |
| 数据通路 | owner/阶段接口、任务和事务分层、软件重叠义务及已确认的错误时刻 prefix 快照 | 持续扩展并验证实际返回交错 |
| 性能/PPA | 最小切片已有 burst window、异步 FIFO 和 zero-delay 数据，见吞吐评审 | 其它对齐/参数档位、完整功能与后端物理签核 |

不要把已经形成设计建议写成已经完成实现验证。尚未闭合的数据通路优化，不阻塞
其它已明确对象的独立设计，但也不能据此宣称可以直接冻结完整高吞吐执行 engine。

建议先实现的验证切片仍包含两个 channel 共享执行能力，贯通 Copy、Fence/Trap 和
reset；这是验证顺序建议，不删除其余 DMA 命令。managed 模式仅保留接口边界，
CPU/外围/子系统实现与资格验证在 DMA 收敛后另行开展。
目录、原生 Veryl manifest 和寄存器切片已有设计源文件及可执行测试，见
[RTL 入口](../../rtl/README.md)。[最小 Copy 切片](minimal-copy.md) 接入了一个有界
普通内存端点和执行/reset owner，已加入有界 burst window、读写重叠与异步队列；
完整 AXI5 atomic、多 channel 和全部配置/对齐方式的吞吐闭合仍未实现。
局部测试通过不能代替完整 DMA、CDC/RDC 或物理实现验证。

## 后续执行顺序

2026-11-11 联合评审确定：当前最小切片的闭环及实例化时序约束完成后，下一轮先处理
core↔bus 的吞吐流水组织，以及随结构调整而来的 CDC/时序约束复核，再继续扩展功能。
该迭代的结构与资格记录见 [最小切片](minimal-copy.md) 和
[吞吐评审](throughput-review.md)。
本轮保留低请求率寄存器桥；持续 DMA 通路已采用有界异步 FIFO、八个在途 burst
slot、保留数据和回执容量，以及读写重叠，没有继续逐 burst 串行等待。

这一轮必须证明没有不合理的周期性 bubble。参考
[pcie_modeling](https://github.com/shady831213/pcie_modeling) 的实际 Veryl 测试与 UVM
zero-delay testcase 构建方式：局部测试验证连续 valid/ready 与存储交接；系统场景
在合法的最小外部延迟和持续供给下检查完整通路。量化每类空泡的原因，不把内部资源
配置不足或反复重启控制流程自动解释为合理开销。详细验收要求见
[验证要求](../../verification/dma/requirements.md#throughput-and-bubble-qualification)。

约束复核保留当前原则：异步通路有绝对延迟预算，同步链级间及同步后汇聚逻辑保持
正常本域时序；只有硬件明确允许 N 周期后采样的路径才讨论 multicycle，并核对 hold。
结构变化后重新审查 CDC/RDC、实例约束绑定和综合结果，不自动沿用 mailbox 的例外。

以下是工作依赖和验收边界，不是已经完成的实现。先闭合每一切片所需的设计决定，
再实现和验证；不以一次冻结完整 DMA 或扩展外围子系统作为开工条件。

1. **落实事务与资源微架构。** 在内存接口、数据通路、reset 草案中明确模块接口和
   状态 owner，画出 core/bus 跨域请求、返回及 credit 通路。为 slot/ID、buffer、
   parked channel 列出分配/释放条件、RAM 端口和容量预算；定出首个验证配置及
   参数合法性约束。error prefix 已于 2026-11-12 与正式规范对齐；其它涉及外部行为的
   改动先补合同和模型边界测试。产物应足够直接实现端点，不能只保留概念状态图。
2. **实现内存事务端点及排空。** 先贯通普通读写、请求/回执 CDC、有界 credit 和
   AXI ID 关联；用真实握手测试 AW/W 独立背压、返回交错、错误、关闭和 outstanding
   排空。reset 必须覆盖已 offer 但尚未握手的请求。资源不足只能反压，不能丢责任。
   atomic 的返回/排序需求须在第一步预留，其执行覆盖在后续命令阶段补齐。
3. **贯通两个 channel 的最小 DMA 通路。** 连接现有寄存器、候选/仲裁、descriptor
   fetch、Linear Copy、Fence、Trap、error event 和通知 owner。共享一条执行通路，
   每条 command 的 chunk 在内部推进。同步完成 channel/DMA reset 和 payload
   fault/park/resume；验收包括一个 channel 停顿或 reset 时另一个仍能推进，
   reset 完成前所有旧责任退出、恢复后不重放已成功写入。
4. **覆盖完整 DMA 命令与维护。** 增加独立源/目的 SG、Write、Fill、Wait、Atomic、
   Semaphore、Timestamp，补齐 Drain/Abort、fatal 和 event 写失败交汇。测试直接驱动
   DMA 维护接口；不依赖实现 firmware 或 context table。复用模型的语义场景和独立
   检查器，允许合法的事务拆分、跨 channel 交织和周期差异。
5. **收敛参数、吞吐和物理实现。** 每个切片都做局部资源/关键路径检查，完整通路后
   再跑代表与最大配置、三时钟比、非对齐/短任务/长 Copy 等矩阵。以外部吞吐参考
   解释每类空泡，结合实际存储端口和时序决定规格；完成 CDC/RDC、协议与实现验证。
   DMA core 收敛后，再规划外围硬件、firmware 和子系统的 RTL 集成。

最小切片的设计、验证和综合已形成可运行闭环；上列顺序是完整 DMA 的后续依赖，
不要求先把所有草案细化完再运行硬件。最初的单 channel、单笔 burst 基线现已扩展为
八个在途 burst slot 和读写重叠。RAM 边界预算及层次优化的资格记录见
[综合评审](memory-budget-review.md)；双 channel 共享执行与独立生命周期仍待实现。
