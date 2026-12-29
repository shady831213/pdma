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
  控制器与向量注册放在板级代码。参考板已接入请求脉冲和响应通知，DMA fatal 中断接入留待后续。
- 平台负责上电及独立复位控制。Managed partial reset 先停止接收新工作并
  排空外部协议义务，再由平台执行物理复位。已经给出的 VALID、拆开的
  AW/W、跨域队列、读写返回以及原子操作所需的两条返回都要纳入证明。
  不能等待 Wait 条件成立或依赖存活的固件。CPU 一同复位时另需平台
  处理 CPU 自身的流量。细节见[复位约定](../../model/modeling/docs/reset.md#managed-subsystem-reset)。

## 可运行的管理通路

[ManagedReference](../../integration/subsystem/managed_reference.veryl) 把两通道 `ManagedDma`
和 [ManagementRegisters](../../subsystem/src/management/registers.veryl)
接在一起。参考实例的寄存器、core 和 bus 使用同一时钟，CPU 在验证环境内。
原 DMA 的独立时钟端口保留。参考顶层向可信 PF 提供独立的管理端口和
[受窗口保护的 Work 端口](../../subsystem/src/management/work.veryl)。

| 使用者 | 参考板字节地址 | 实际访问 |
| --- | --- | --- |
| Firmware | `0x1000_0000` 起 | DMA Admin 口的 discovery，读取通道数 |
| Firmware | `0x1100_0000` 起 | 启动状态与 Admin 对 Work 的写权限 |
| Firmware | `0x1100_1000` 起 | 各通道的 open 与 owner |
| Firmware | `0x1100_2000` 起 | 读取控制通道配置，写响应和事件 doorbell |
| Firmware | 默认从 `0x4000_0000` 起的 1 MiB | 映射 PF 共享内存，仅支持 Default |
| Host PF | 管理口局部偏移 `0x2000` 起 | 配置 bootstrap、内存属性和 enable，写请求 doorbell |
| Host PF | 管理口局部偏移 `0`、`0x1000` 起 | 读取启动状态和自身窗口的 ready |
| Host PF | Work 口的 discovery 和 channel 区域 | 可读公开配置，只读写已打开且归 PF 所有的 channel |

PF 的管理口和固件的管理口各用一个 32 位 AXI4-Lite 前端。两个前端分别保存响应，读数据在
请求被接受时采样。同一拍写入与观察同一字段时读到旧值。接受写入的边沿
更新寄存器，响应被阻塞时不重复提交。窗口保存 owner 和 open，关闭只清 open。
写 owner 前固件还须保证旧流量已排空。硬件只能检查窗口是否关闭。
启用 Admin 写入后，软件必须自行串行化对同一 Work 状态的修改。

PF Work 口按生成的 channel 基址和步长过滤窗口。基址之前的区域沿用 DMA
Work 口的译码规则，允许只读 discovery，Admin 不可见。AR、AW 各用一级独立的
寄存切片，在地址握手时锁定授权结果。已接受的地址不会因窗口随后改变
而重新译码。未授权地址映射到最后一个窗口之外，由 DMA 返回总线错误，
不会访问原寄存器。写数据与地址可独立交付。关闭窗口只阻止新的地址获准，
不撤销已经接受的传输。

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
成功回复后软件才能释放旧缓冲区。参考板只实现 PF 0。跨 Function 的协调
见[模型约定](../../model/modeling/docs/function-isolation.md)。

参考板由 Terminus 加载 ELF，在 CPU 本地 RAM 启动。固件读取真实 DMA discovery，
按 schema 给出的 stride 逐个关闭窗口，再发布 Ready。PF 在独立端口观察启动状态。
Ready 不授权任何 channel。参考镜像随后进入 WFI 等待 PF 发起请求。
启动策略能上报 WindowSetup 失败。若 CPU 本身陷入异常或无法写回报告，
Host 必须对等待设置上限。启动路径和权限验证见[复现步骤](../../verification/subsystem/README.md)。

## 控制环与通知

1. PF 在共享内存分配描述符和三组环条目。PF 在 enable 前写完 bootstrap
   的低、高两个字以及地址属性。硬件在接受 enable 时检查属性，失败时配置仍可改。
   一旦启用，只有子系统复位能解除冻结。RTL 暴露 mode 和 PASID。
   参考 CPU 平台只接入 PF 0 的 Default 地址空间。
2. PF 先写请求，再发布 producer，最后敲请求 doorbell。每个写一操作产生
   一个时钟周期的脉冲。独立的中断接收器必须锁存请求。多个通知可合并，
   接收端依据环游标确定实际工作量。DMA 数据通道 IRQ 保持原有电平语义。
3. Terminus 的 PLIC 把请求交给固件。ISR 执行 claim、置待处理标志、complete。
   主程序首次唤醒时验证队列，后续沿用已接受的几何配置。检查工作标志和
   执行 WFI 之间关闭全局中断分派，保持外部中断局部使能，防止丢失唤醒。
4. 响应环有空位时，固件读取一条请求，推进命令 consumer，通知 PF 命令空间
   已释放。PF 必须检查游标。此时请求可以仍在执行。响应环满时保留未接受
   的请求，PF 释放响应槽后再次敲请求 doorbell。
5. AcquireChannel 选择编号最小的空闲通道，先写 owner 再打开窗口。
   ResetChannel 和 ReleaseChannel 都先校验归属，关闭窗口，经 Admin 对相应
   通道的 reset 写 1，随后轮询至读回 0。前者保留分配并重开窗口，软件必须
   重新配置通道。后者释放分配并保持窗口关闭。其余通道的窗口和配置不变。
6. 固件写完整条响应后发布响应 producer，随后通知 PF。无效 Function、
   通道越界、未分配或资源耗尽均有独立错误响应。当前服务串行执行，
   若访存一直无法排空，控制请求也会等待。非法内存配置、未支持的操作
   或访问失败会停止服务。平台负责超时恢复，超时不等于排空成功。

RTL 只处理配置和通知。固件与 PF 各自拥有对应的游标和队列操作。

## 参考系统的共享内存和中断

Terminus 和 RTL 仿真器在同一台机器的不同进程中运行。每次仿真独占一份
文件映射。PF 软件通过 JarvisUK 分配内存，固件经控制窗口访问，DMA 通过
AXI 从端访问。同一地址对应同一份字节。控制窗口只在启用且地址属性匹配时
对固件开放。CPU 本地 RAM 和 PF 共享内存彼此独立，DMA 不能访问 CPU RAM。
[参考板配置](../../firmware/reference/platform.toml)给出两者的基址和大小，默认分别为
256 KiB 和 1 MiB。修改板级地址空间需要重新准备镜像。每次仿真可在既有 PF
窗口内指定或随机选择分配范围，控制环和 DMA buffer 共用一个分配器。CPU MMIO、请求中断和停止握手走进程间消息通道。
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

[验证说明](../../verification/subsystem/README.md)记录了检查点和复现命令。
联合仿真不建立 CPU 指令和总线周期的定量关系，也不模拟缓存一致性。

## 后续验收

1. 补齐有流量时的 channel 回收、错误事件和 DMA fatal 处理。验证其他
   Function 的 Work、IRQ 及访存身份隔离。引入独立时钟后单独验证 CDC/RDC。
2. 验证独立于固件的 quiesce 和再次启动。覆盖半笔寄存器写、背压、乱序返回、
   原子操作和外部停顿。任何旧事务都不能借用重启后的 owner 或映射。
