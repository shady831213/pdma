# Managed PDMA 子系统

本文区分目标接口和参考配置下已验证的控制通路与数据通路。软硬件可见行为以
[系统规范](../../model/modeling/docs/spec.md)为准。

## 集成边界

CPU 子系统由平台提供。PDMA 不要求特定的 CPU 实现、缓存、片内存储、
启动介质或中断控制器。参考软件先支持单核 RISC-V。换用另一颗 CPU 时，
集成方只需落实启动、地址可达性、设备内存属性、中断和复位约束。
直连模式仍只集成 `DirectDma`，不依赖管理硬件或固件。

```text
                     集成平台
  ┌───────────────────────────────────────────────────┐
  │ CPU 子系统                                          │
  │   Peripheral AXI4/5 ── 地址路由、协议转换 ──┐          │
  │   System AXI4/5 ──┬── 本地及系统资源        │          │
  │                   └── PF 控制内存访问       │          │
  │   中断控制器 ◀── 请求 doorbell、DMA fatal   │          │
  └───────────────────────────────────────────┼───────┘
                                              │
                  Managed PDMA                │
  PF ── 管理访问 ────▶ 管理寄存器 ◀──────────────┤
                         │                  └──▶ DMA Admin
  PF/VF ── Work ────▶ 权限窗口 ────────────────▶ ManagedDma
                         │                        │
                    owner / context ─────────▶ 访问身份解析
                                                  │
  PF ◀── 响应、事件通知     所有者 ◀── channel IRQ     ▼
                                       平台内存接口
```

- CPU 的两条 AXI 通路是逻辑分工，物理互连可共享。寄存器端由集成方将
  AXI4/5 访问转换为设备支持的 AXI4-Lite 事务。禁止用缓存或推测读改变
  寄存器副作用。访问者身份由可信端口或平台提供。
- CPU 访问 PF 控制环时使用独立的控制内存配置，保持 PF + Default/PASID
  的身份。启用时冻结配置。CPU 取指、栈、普通系统访问不自动继承 PF 身份。
  DMA 数据通路按 channel 和 context 查找身份。地址翻译仍归平台。
- RV32 参考板可以使用低 4 GiB 内的控制内存。访问高地址时，平台提供
  可达映射并保持映射生命周期。禁止截断地址。发布环条目、更新指针、
  敲 doorbell 及消费端读取之间的顺序见[控制通道](../../model/modeling/docs/control-channel.md)。
  两条总线共享时钟或共用 fabric 都不能替代排序和必要的缓存维护。
- CPU 子系统接收控制请求和 DMA fatal 中断。普通数据中断交付给对应的
  channel owner，控制响应和异步事件分别通知 PF。CPU 厂商的中断编号、
  控制器与向量注册放在板级代码。参考板的 PLIC 将请求脉冲接到源 1，将 DMA fatal 电平接到源 2。
- 平台负责上电及独立复位控制。Managed partial reset 先停止接收新工作并
  排空外部协议义务，再由平台执行物理复位。已经给出的 VALID、拆开的
  AW/W、跨域队列、读写返回以及原子操作所需的两条返回都要纳入证明。
  不能等待 Wait 条件成立或依赖存活的固件。CPU 一同复位时另需平台
  处理 CPU 自身的流量。细节见[复位约定](../../model/modeling/docs/reset.md#managed-subsystem-reset)。

## 可运行的管理通路

[ManagedSubsystem](../../subsystem/src/managed.veryl) 把 `ManagedDma` 和
[ManagedControl](../../subsystem/src/management/controller.veryl) 接在一起，
负责 Work 权限、访存身份、IRQ 路由和停机确认。管理寄存器位于 core 域，
通过[带确认的跨域更新](subsystem-integration.md#四个时钟域)发布授权、表项和通知。
[ManagedReference](../../integration/subsystem/managed_reference.veryl)
选择两通道、32 位寄存器、64 位 AXI4 的板级配置，CPU 在验证环境内。
PF 和 Work 共用 Work 时钟，固件管理口和 Admin 共用 Admin 时钟。
参考顶层的管理端口只接可信 PF。PF 0 和 VF 1
共用[受窗口保护的 Work 端口](../../subsystem/src/management/work.veryl)。

| 使用者 | 参考板字节地址 | 实际访问 |
| --- | --- | --- |
| Firmware | `0x1000_0000` 起 | DMA Admin 口的通道数、通道复位、全局复位、fatal 状态与 IRQ 使能 |
| Firmware | `0x1100_0000` 起 | 启动状态与 Admin 对 Work 的写权限 |
| Firmware | `0x1100_1000` 起 | 各通道的 open 与 owner |
| Firmware | `0x1100_2000` 起 | 读取控制通道配置，写响应和事件 doorbell、事件错误状态 |
| Firmware | `0x1100_3000` 起 | Context 容量、结果、维护请求、表项及失败位图 |
| Firmware | 默认从 `0x4000_0000` 起的 1 MiB | 映射 PF 共享内存，仅支持 Default |
| Host PF | 管理口局部偏移 `0x2000` 起 | 配置 bootstrap、内存属性和 enable，写请求 doorbell，读事件错误状态 |
| Host PF | 管理口局部偏移 `0`、`0x1000` 起 | 读取启动状态和自身窗口的 ready |
| PF 或 VF | Work 口的 discovery 和 channel 区域 | 可读公开配置，只读写已打开且归请求者所有的 channel |

PF 的管理口和固件的管理口各用一个 32 位 AXI4-Lite 前端。两个前端分别保存响应，读数据在
请求被接受时采样。同一拍写入与观察同一字段时读到旧值。接受写入的边沿
更新寄存器，响应被阻塞时不重复提交。窗口保存 owner 和 open，关闭只清 open。
写 owner 前固件还须保证旧流量已排空。硬件只能检查窗口是否关闭。
启用 Admin 写入后，软件必须自行串行化对同一 Work 状态的修改。

平台在汇聚 Work 访问前鉴别请求者，向 `work_cfg` 的 AR 和 AW 分别提供
`work_ar_function` 和 `work_aw_function`，随各自地址保持到握手。
二者可不同。平台必须将 W 与对应 AW 正确配对，包括 W 先到的情况。
只接 PF 0 时将两个输入接零。控制请求里的目标 Function 只用于资源管理，
不改变请求者身份，也不会将 PF 管理口授权给 VF。

Work 口按生成的 channel 基址和步长过滤窗口。基址之前的区域沿用 DMA
Work 口的译码规则，允许只读 discovery，Admin 不可见。AR、AW 各用一级独立的
寄存切片，在地址握手时锁定授权结果。已接受的地址不会因窗口随后改变
而重新译码。未授权地址映射到最后一个窗口之外，由 DMA 返回总线错误，
不会访问原寄存器。写数据与地址可独立交付。关闭窗口只阻止新的地址获准，
不撤销已经接受的传输。

### DMA 访存与中断归属

[FunctionRouting](../../subsystem/src/memory/routing.veryl) 分别从 DMA 的
ARUSER、AWUSER 取出 channel，从 bus 域副本查找 Function。
[FunctionInterrupts](../../subsystem/src/management/interrupts.veryl) 在 core 域按保留的 owner 分发通道电平。
`memory_ar_function` 随 AR 交付，`memory_aw_function` 随 AW 交付。
两者可同时属于不同 Function。Work 口此刻的访问者与这两个输出无关。
DMA 保留原始地址和 context，平台在各自握手时采样身份并选择地址空间。
W 先到时平台须等到匹配的 AW 才能决定写入哪个空间。后续数据和响应必须
沿用已接受事务的身份。

[ContextTable](../../subsystem/src/management/context/table.veryl) 负责固件侧表项、维护请求和结果。
固件写 valid 时将完整表项发送给 bus 域，等待确认后才回复。
[MemoryContexts](../../subsystem/src/memory/contexts.veryl) 在 bus 域独立解析读、写选择器。
`CONTEXTS=0` 保留按 Function 选择默认空间的配置，仅接受选择器 0。
容量非零时，全表共享一套编号，包括第 0 项。每次取命令、访问 SG、读写
payload 或写事件都要用完整选择器匹配有效表项，并校验其 owner 与通道 owner 相同。
PF 的控制队列和事件队列使用独立的控制内存配置，不占用表项。

[MemoryIdentity](../../subsystem/src/memory/identity.veryl) 在读、写两路分别绑定
首次出示的 Function 与授权结果。参考板只接受编号 0 和 1。超出范围的 owner
即使低位与已有编号相同，也不能打开 Work 授权或获得访存授权。
地址被反压时保持整组身份，期间发布新表项不能把原先拒绝的请求改成授权。
握手后的下一笔可立即使用新的查表结果。这个保护只覆盖出示到握手之间的
稳定性。固件和使用者仍须遵守后文的停提、排空和重绑约束。

平台在 AR 和 AW 握手时分别采样 `memory_ar_access` 和 `memory_aw_access`。
`allowed=0` 要求平台把事务送到错误响应端，禁止读出数据或修改存储。仍须接收
配套的 W，并按协议返回 R 或 B 错误。已授权的访问由 Function、`pasid_valid`
和 20 位 PASID 一起选址。PASID 0 和无 PASID 是两个空间。参考平台只验证
地址空间的选择，地址翻译和真实的访问权限仍由集成方提供。

每个通道的中断电平只出现在 `irq[owner][channel]`。外部中断控制器保留
已经收到的通知，不能在重绑后把旧通知交给新 owner。全局 fatal 独立送往固件。
关闭 Work 不清 owner，不能截断旧访存或改投中断。固件须等通道 reset 完成，
确认旧通道已排空且中断源已清除，才能重新绑定。软件在此期间保留旧映射和缓冲区。

### 重置或释放前的 Work 写入同步

通道使用者先停止提交、轮询和中断处理，等待已经进入的处理函数退出。
在窗口仍然打开时，使用者经原 Work 路径有序读取该通道的 `WORK_SYNC`
（相对通道基址 `0x50`，32 位只读，恒为 1，无副作用）。只有读取成功且值正确，
才可通知 PF 请求重置或释放。读取失败时保留资源，禁止据此重绑。
若多个请求源的写入没有统一的顺序保证，各自都需要同步。

集成方必须保证读响应返回前，同一顺序域内在先的 Work 写入已在目标寄存器生效。
PCIe 平台可采用[同设备读回](https://docs.kernel.org/driver-api/device-io.html)
排空 posted write，桥接到 AXI4-Lite 时仍须保持这一顺序。读写通道独立，
仅收到写地址时，读请求就可能先完成。寄存器本身不跟踪总线事务，
PF 代读、Admin 读和管理口的 doorbell 都不能替代使用者的同步。

读回不等待 DMA 任务结束。固件仍须关闭窗口并等待 DMA reset 排空在途访存，
成功回复后软件才能释放旧缓冲区。VF 通过平台通路通知 PF。控制请求中的
Function 校验可以阻止旧 owner 操作已经转授给其他 Function 的通道。
同一 Function 重新取得同一通道时，硬件和固件无法区分两次授权。PF 须在
重新分配前完成或作废旧授权下的管理请求。跨 Function 的协调见
[模型约定](../../model/modeling/docs/function-isolation.md)。

参考板由 Terminus 加载 ELF，在 CPU 本地 RAM 启动。固件读取真实 DMA discovery，
按 schema 给出的 stride 逐个关闭窗口，使能 DMA fatal 中断，再发布 Ready。PF 在独立端口观察启动状态。
Ready 不授权任何 channel。参考镜像先检查硬件状态，再进入 WFI 等待中断。
启动策略能上报 WindowSetup 失败。若 CPU 本身陷入异常或无法写回报告，
Host 必须对等待设置上限。启动路径和权限验证见[复现步骤](../../verification/subsystem/README.md)。

## 控制环与通知

1. PF 在共享内存分配描述符和三组环条目。PF 在 enable 前写完 bootstrap
   的低、高两个字以及地址属性。硬件在接受 enable 时检查属性，失败时配置仍可改。
   一旦启用，只有子系统复位能解除冻结。RTL 暴露 mode 和 PASID。
   参考 CPU 平台只接入 PF 0 的 Default 地址空间。
2. PF 先写请求，再发布 producer，最后敲请求 doorbell。每个被接受的写一操作在
   Admin 域产生一拍请求脉冲。响应和事件脉冲在 Work 域产生。独立的中断接收器必须锁存请求。多个通知可合并，
   接收端依据环游标确定实际工作量。DMA 数据通道 IRQ 保持原有电平语义。
3. Terminus 的 PLIC 把请求交给固件。ISR 执行 claim、置待处理标志、complete。
   主程序观察到 enable 后验证队列，后续沿用已接受的几何配置。检查工作标志和
   执行 WFI 之间关闭全局中断分派，保持外部中断局部使能，防止丢失唤醒。
4. 响应环有空位时，固件读取一条请求，推进命令 consumer，通知 PF 命令空间
   已释放。PF 必须检查游标。此时请求可以仍在执行。响应环满时保留未接受
   的请求，PF 释放响应槽后再次敲请求 doorbell。
5. 参考板由 PF 0 管理，控制请求可以为 PF 0 或 VF 1 指定通道归属。
   AcquireChannel 选择编号最小的空闲通道，先写目标 owner 再打开窗口。
   目标越界返回 InvalidFunction。对已分配通道指定其他有效目标执行复位或
   释放时返回 PermissionDenied，窗口和 DMA 状态保持不变。
   ResetChannel 和 ReleaseChannel 都先校验归属，关闭窗口，经 Admin 对相应
   通道的 reset 写 1，随后轮询至读回 0。前者保留分配并重开窗口，软件必须
   重新配置通道。后者释放分配并保持窗口关闭。其余通道的窗口和配置不变。
6. 固件写完整条响应后发布响应 producer，随后通知 PF。无效 Function、
   通道越界、未分配或资源耗尽均有独立错误响应。当前服务串行执行，
   若访存一直无法排空，控制请求也会等待。命令或响应环配置非法、未支持的操作
   或控制事务失败会停止服务。平台负责超时恢复，超时不等于排空成功。

RTL 只处理配置和通知。固件与 PF 各自拥有对应的游标和队列操作。

## Context 生命周期

1. PF 为指定 Function 申请 Context。固件验证属性，写入空闲项的 owner 和属性，
   最后置 valid。表项有效期间不可改写 owner 或属性。示例系统的 4 KiB 窗口
   能放下 12 字节表头、最多 255 个 16 字节表项和一个 32 位失败位图。
2. 使用者停止提交目标 Context 的新引用，同步此前的 Work 写，并排除旧请求、
   缺页处理和重用的竞争。PF 在整个维护和回收期间保持这个约束。
3. 固件校验完整 ID 和目标 Function，向[维护寄存器](register-interface.md#外围-context-维护请求)
   一次写入动作和索引。外围按保留的 owner 产生通道范围，DMA 在接收时捕获
   producer 边界。Drain 等待已提交工作，Abort 还会丢弃未启动及已挂起的目标任务。
   已在执行的命令仍遵守 DMA 的命令级边界。
4. 正在使用的 ring 绑定返回 ContextBusy。通道停止时外围锁存失败位图，
   固件返回 MaintenanceFailed 和所属失败通道中的第一个编号。恢复前保留绑定。
   软件可复位故障通道后重试。DMA 复位不会清除外部表。
5. Drain 和 Abort 成功均保留绑定。DestroyContext 先执行 Drain，
   成功且确认设备健康后由固件清 valid，再向 PF 回复。仅此时允许复用编号。
   详见[系统合同](../../model/modeling/docs/context-contract.md)。

若固件等待 DestroyContext 的 Drain 时观察到全局故障，固件关闭窗口、
通知 PF 并向请求方返回 DeviceFailed，保留有效绑定。PF 可以继续发起
ResetDma。即使已经收到故障事件和失败响应，软件仍须保留在途访问需要的
映射及存储，等复位完成再重试回收。[联合仿真用例](../../verification/subsystem/tests/dma/context_fatal_test.svh)
将一笔写响应阻塞至固件读到复位忙，随后检查原绑定仍能执行 Drain。

## 故障范围与恢复

| 故障示例 | 先由谁处理 | 保留的状态与恢复动作 |
| --- | --- | --- |
| Copy 源数据读失败 | 通道使用者通过通道 IRQ 读取 DMA 错误事件 | 停止该通道，PF 请求 ResetChannel。其他通道仍可工作 |
| 命令取数失败 | 通道使用者读取通道 fatal 寄存器 | 无可靠的任务 ID。恢复范围仍为该通道 |
| 全局内部错误 | 固件读取 DMA fatal，再通过独立事件环通知 PF | 关闭所有 Work 窗口，保留分配。PF 协调 ResetDma |
| PF 事件环已满、配置损坏或端口报告访存失败 | PF 在事件通知后先读 event_error | 固件保留首次错误并停止发布。PF 处理缺失的事件历史、修复环并发起 ResetEvents |

硬件先阻止故障范围内的新任务和新访存。固件不依赖响应环有空位来观察
全局故障。PLIC 对电平源的 claim 保留到主程序屏蔽中断源之后，避免 ISR
反复进入。固件在接受请求前和通道复位等待期间检查 sticky 状态。若故障早于
PF 配置控制环，先隔离，待接入后再报告。每次故障只尝试发布一次。
发布顺序是事件内容、producer、事件 doorbell。发布失败时先记录错误再通知。
PF 看到错误时不得把环内容当作完整历史，ResetEvents 不重放旧事件。

全局故障通知不证明在途访问已结束。PF 必须先停止所有相关使用者的活动，
保留旧映射和缓冲区。若窗口已关闭，平台仍须保证旧 Work 访问已排空，
被拒绝的读回不能充当同步。参考测试中 PF 没有未决的 Work 读写。
固件等待 ResetDma 真正完成，重新使能全局 IRQ 并复查故障，成功后窗口仍关闭。
ResetChannel 可重新打开保留的通道，使用者须重新配置。ResetDma 不清除
PF 事件错误，ResetEvents 也不复位 DMA。完整约定见[故障规范](../../model/modeling/docs/fatal-events.md)。

## 独立停机与物理复位

平台隔离新访问后，在 `core_clk` 域拉高 `quiesce_req`，保持到四域同时
断言异步复位。每个域再用本地时钟同步释放复位。禁止仅复位跨域握手的一端。
请求采样沿仍属于旧会话。core 一旦锁存请求，即使外部提前撤回请求也保持停机。
固件可以已经停止，控制环和中断不参与握手。四个时钟和总线响应端须保持工作。

```text
                     ┌→ Work 域截止  → Work 和 PF 排空   → 同步回 core ─┐
quiesce_req → core 锁存 ├→ Admin 域截止 → Admin 和固件排空 → 同步回 core ─┼→ quiesce_ack
                     └→ DMA 全局复位 → 各通道排空 → memory_drained ───┘
```

- [RegisterStop](../../subsystem/src/reset/register_stop.veryl) 分别向 Work 与
  Admin 同步停机电平。各域在观察到本地截止且两口都已空闲后才锁存排空回执。
  正常运行中的空闲不会提前满足这一条件。
- 每个 [QuiescePort](../../subsystem/src/reset/register_port.veryl)
  在端口处跟踪 AR 到 R、AW 到 B、W 到 B 的未完成数量。Work 的 AR、AW
  各有一个额外的授权切片，所以各自最多有两笔地址在途。本域截止沿之前或当拍
  已经拉高的 VALID 继续握手。此后只补齐已提出写事务缺少的另一半，
  接收方必须取走所有 R 和 B。端口不增加寄存器访问延迟。
- core 锁存停机前或当拍已发起的跨域更新必须等目标域确认并提交。
  此后 firmware 和 PF 端口尚未发起更新或本地提交的写返回 SLVERR。
  即使通知已经送达，写响应未取走也不能确认停机。Work 和 Admin
  继续通过 DMA 原有的复位期访问检查。停机期间的读回不能用来恢复运行。
- `ManagedDma.memory_stop` 复用 [DmaControl](../../rtl/src/dma/control/control.veryl)
  的全局复位路径，有在途全局复位时共同等待同一次清理。各通道交回已发出的
  访存后才置 `memory_drained`。即使 Wait 永远不满足，也不要求完成它或
  后继 Fence。这个信号只覆盖 DMA 内存主口，不能替代四个寄存器口的排空。
- ManagedSubsystem 在 core 域寄存上述条件的合取结果。确认保持到物理复位，旧会话无法重新开放。
  若对端不交付缺失的半笔写、永久拒收响应或内存不返回，确认保持低，
  平台看门狗负责升级处置。禁止把超时当作排空。平台还要独立处置 CPU、
  上游桥和中断控制器持有的事务或通知。

物理复位清除授权、Context 表和 PF 配置。平台在复位期间撤下请求，
同步释放复位后重新启动固件并建立控制环。单独执行 `ResetDma` 则保留
管理会话，不进入上述永久停机状态。

## 参考系统的共享内存和中断

Terminus 和 RTL 仿真器在同一台机器的不同进程中运行。每次仿真独占一份
文件映射。PF 软件通过 JarvisUK 分配内存，固件经控制窗口访问，DMA 通过
AXI 从端访问。同一 PF 地址对应同一份字节。控制窗口只在启用且地址属性匹配时
对固件开放。CPU 本地 RAM 和 PF 共享内存彼此独立，DMA 不能访问 CPU RAM。
[参考板配置](../../firmware/reference/platform.toml)给出两者的基址和大小，默认分别为
256 KiB 和 1 MiB。修改板级地址空间需要重新准备镜像。每次仿真可在既有 PF
窗口内指定或随机选择分配范围，PF 控制环和 PF DMA 缓冲区共用一个分配器。
VF 有独立的分配器和存储，可以使用与 PF 相同的地址。验证平台为 PF 和 VF
分别提供 Default 空间。启用 Context 表后，测试还可以按 Function 和 PASID
配置独立的 DMA 存储。固件的控制窗口只映射 PF 的 Default 空间。
CPU MMIO、两路中断和停止握手走进程间消息通道。
ISS 等待 MMIO 或进入 WFI 时，RTL 时钟仍可推进。

- **验证用 mailbox** 位于 CPU RAM。只有测试镜像携带该队列。vhost 通过
  mailbox_rs 读取请求，在仿真线程调用 SV 服务。一次 RPC 等待期间再次
  触发请求 doorbell。PLIC 接收中断，固件在恢复中断使能后执行 ISR。
  正常管理协议仍使用 PF 控制环，无需启动验证服务。
- **DMA 数据闭环** 使用普通镜像。PF 取得 channel 0 后通过 Work 提交两条
  Copy、Fence64 和 Trap。第一条 Copy 写入下一条空闲请求槽，第二条读取
  固件已写好的响应槽。PF 在对应 channel 的电平中断到达后确认原因、应答、
  检查 Fence 和复制内容，然后释放响应槽、发布下一条请求并敲 doorbell。
  固件从 DMA 写过的槽读出请求，返回匹配的标识并授予 channel 1。
- **VF 数据闭环** PF 为 VF 申请通道。VF 提交 Copy、Fence 和 Trap，
  检查复制结果、PF 同地址内容和两个中断处理器。第二次 Copy 的写响应被
  延迟到固件已关闭窗口且读到 reset busy 之后。Release 成功后，PF 重新
  申请同一通道并完成 Copy、Fence 和 Trap，验证访存及中断归属均已切换。
- **双通道交错** 暂停 VF 写响应，确认 PF 仍可取描述符。PF 写过 Work 后，
  VF 的 Fence 仍须使用 VF 访存身份。PF 中断处理结束后解除 VF 的 Trap
  屏蔽，确认待处理中断送达 VF。
- **并发 Work 访问** PF 和 VF 各有独立的 AXI-Lite 主端、寄存器模型和
  中断处理器。[测试平台](../../verification/subsystem/tb/bindings/work_fabric.sv)
  分别仲裁读写，写方向从 AW 或 W 首次提出请求起保持归属，直至 B 返回。
  两个主端并发读写同一通道时，分别检查两个方向的授权和响应。分属不同
  通道时，各自同时提交两轮 Copy、Fence 和 Trap，检查数据、完成标记及中断归属。

- 外部停机分别覆盖半笔寄存器写、阻塞的 B/R、未被接受的 AR 和未满足的
  Wait。双通道用例先扣住 VF 写响应并启动通道复位，让出引擎，再让另一个
  通道发写。请求停机后按 AWID 的逆序交还两笔 B，检查旧写仍未返回时
  不会提前确认。复位后重新启动的用例重新分配通道，执行 Copy、Fence 和 Trap。

- **缺页与维护** 在 VF 的 PASID 源读或默认空间目的写注入可恢复缺页。
  PF 发起 Drain，固件回复维护失败并指出 VF 通道。仅有管理权的 PF 在 Work
  口写该通道的 Resume 必须被拒绝，同时 PF 自己的通道须能完成复制。
  验证两条恢复路径。一条由 VF 修复映射并恢复原任务，再由 PF 重试 Drain。
  另一条由 PF 对挂起的任务发起 Abort，确认没有完成事件。验证平台只模拟
  对应访存的错误与修复，不实现 MMU。

- **跨域通知** 同时从 PF 和固件写 doorbell，核对接收域实际交付与写响应的先后。
  已送达的响应通知跨越停机，延后取走 B，复位后再次检查两个方向。

[验证说明](../../verification/subsystem/README.md)记录了检查点和复现命令。
联合仿真不建立 CPU 指令和总线周期的定量关系，也不模拟缓存一致性。

## 验收范围

[配置和时钟域](subsystem-integration.md)列出外部集成测试及其边界。
参考配置的独立时钟回归和三档绑钟测试覆盖不同场景。
[实现检查](../../impl/subsystem/README.md)复用 DMA 的接口、存储和跨域约束，
并覆盖管理端口、权限发布和停机握手。参考配置已核对逻辑综合、跨域路径和
[连续复制吞吐](subsystem-integration.md#参考配置验收)。管理逻辑的覆盖率仍需
单独验收。AXI5 的原子操作已在三通道和八通道
绑钟测试中验证 R/B 分离返回，独立时钟的参考板仍使用 AXI4。
