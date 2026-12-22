# DMA 执行通路微架构

本文描述 `DmaCore` 的当前源码组织。2026-11-25，带独立源、目的 SG 的默认
2、8 通道整颗 DMA 均达到综合 setup 目标。core 和 AXI 为 1 GHz，寄存器为
500 MHz。此结论对应 64-bit 内存口的标准配置，使用 SRAM 边界负载模型。
配置、源码标识、CDC/RDC 与回归数据见[验证记录](../../verification/dma/results.md)。
本文的路径采用整理后的主工作区。体系结构语义以
[系统规范](../../model/modeling/docs/spec.md)及
[命令合同](../../model/modeling/docs/copy-engine.md)为准；未来配置与尚未实现的
模块见 [架构计划](architecture.md)。最新实测单列在 [性能说明](performance.md)。

## 1. 范围、层次和边界

当前实现：1..8 个物理 channel、一套共享 linear/SG Copy、Fill、Write32/64、Wait32/64、Timestamp、Fence32/64 和 Trap 执行资源，
直连配置有三个异步时钟域；双口配置有独立的 Work 和 Admin 寄存器时钟域，共四个。配置不可通过软件改变 channel 数。命令记录为 96B，错误事件
为 24B。正常完成不写 event；软件通过后继 Fence 的内存标记确认完成。
Fence 保证本 channel 的先前任务已退休再发标记；它不是跨 channel/global barrier，
也不替平台实现 cache coherence。平台仍须满足其事务完成与内存可见性合同。

顶层静态配置支持 32/64-bit AXI4-Lite 数据接口及 32/64/128/256/512-bit 普通内存数据
接口；内存地址仍为 64-bit。默认 profile 为寄存器 32-bit、内存 64-bit。
默认内存口使用普通读写，AWATOP 为零。AXI5 profile 可按 32 位和 64 位分别启用 Atomic 和 Semaphore，两种宽度共享执行单元及 R/B 回执槽。
数据宽度、burst 上限、每 channel 保留槽、读写 outstanding 和 CDC 深度的依赖
见 [配置说明](configuration.md)。合法配置与完成物理资格检查是两件事。
外围权限检查、CPU 和
firmware RTL 仍未在这个切片实现。

### 1.1 目录是职责分组，不全是实例包含关系

`my_common_cell::RegisterPort` 定义字节地址、写使能、数据和访问结果。总线前端拥有 AXI 握手状态，
DMA 的 channel 和 ring 拥有寄存器及读写副作用。模块实例、接口类型和共享算法的关系如下。

| 关系 | 例子 | 对硬件的含义 |
| --- | --- | --- |
| 实例包含 | `core.control.registers.channels[i].owner.command_ring` | 真正的 module instance 层次 |
| 类型/接口依赖 | AxiLiteRegisterFrontend 与 DuplexMailbox 之间使用 RegisterPort | 同一协议，两端各有自己的实例/状态，不是类型声明拥有使用者 |
| 共享算法 | 多处调用 `my_common_cell::RoundRobin::select` | 每个调用者拥有自己的候选与授权状态，没有一个隐藏的全局仲裁 module |

上一次目录图只展示了部分包含关系，不能替代这里的协议、状态和共享资源关系。
现在不为每个算法函数再加一个 wrapper module，也不把所有 arbitration 收进一个
跨职责的 controller。进一步拆分 `DmaExecutionEngine` 时应以真实寄存器切点和状态归属为
依据；当前 admission/decode/控制请求状态机确实还在同一模块中。

### 1.2 实际实例树与源码

```text
DmaConfigured
└─ dma: DirectDma 或 ManagedDma              integration/direct.veryl / managed.veryl
   ├─ config_port（直连）或 work_port、admin_port（双口）
   │  ├─ frontend: AxiLiteRegisterFrontend
   │  ├─ crossing: DuplexMailbox
   │  └─ target: DmaRegisterBridge           只读发现信息、独立响应槽
   └─ core: DmaCore                       core.veryl
      ├─ channels: DmaChannels               control/channels.veryl，连线接口
      ├─ control: DmaControl                 control/control.veryl
      │  └─ registers: DmaRegisterBank
      │     ├─ admin: DmaAdminRegisters
      │     └─ channels[i].owner: ChannelRegisters
      │        ├─ command_ring: RingRegisters
      │        └─ event_ring: RingRegisters
      ├─ datapath: DmaDatapath                   datapath/datapath.veryl
      │  ├─ producers[c].active.fetch           ChannelFetch，私有描述符 FIFO
      │  │  └─ slots: OrderedSlotPool           预留行数与消费顺序
      │  └─ execution: DmaExecutionEngine        datapath/execution/engine.veryl
      │     ├─ maintenance: DmaContextMaintenance  context Drain/Abort
      │     ├─ segments: CopySegments            datapath/execution/copy/segments.veryl
      │     └─ copy: CopyWindow                 datapath/execution/copy/window.veryl
      │        ├─ pending[c].slots: OrderedSlotCursors  每个 channel 的分配与退休游标
      │        └─ buffers: Ram1R1W              按 channel 保留行的共享 RAM
      ├─ transport: DmaMemoryCdc
      │  ├─ fetch_crossing: AsyncQueue          窄描述符读请求
      │  ├─ read_crossing: AsyncQueue           执行读地址和身份
      │  ├─ write_crossing: AsyncQueue          执行写请求和数据
      │  └─ response_crossing: AsyncQueue       完整 burst 回执
      └─ endpoint: DmaAxiMaster                  memory/axi/endpoint.veryl
         ├─ reader: DmaAxiRead                   AR/R、按 ID 组装数据
         ├─ writer: DmaAxiWrite                  AW/W/B、按 ID 归还写回执
         ├─ native_atomic.collect: AtomicWordReturn  启用原子操作时合并 R/B
         └─ result: ReadyValidSlice
```

主要实现入口：[顶层][top]、[寄存器桥接](../../rtl/src/dma/control/registers/port.veryl)、
[全局 bank](../../rtl/src/dma/control/registers/bank.veryl)、
[channel owner](../../rtl/src/dma/control/registers/channel/channel.veryl)、
[ring owner](../../rtl/src/dma/control/registers/channel/ring.veryl)、[共享引擎][engine]、
[burst window][window]、[内存端点][endpoint]、
[每 channel 预取](../../rtl/src/dma/datapath/fetch.veryl)和 [AXI 读通道](../../rtl/src/dma/memory/axi/read.veryl)、[写通道](../../rtl/src/dma/memory/axi/write.veryl)各自实例化的 `my_common_cell::KeyedSlotPool`。

协议与公共声明入口：
[RegisterBus/RegisterPort][register-protocol]、[RegisterState][register-state]、
[RegisterAccess][access]、[CommandState][command]、[DmaMemory/DmaMemoryPort][memory]、
[生成的 layout][layout]。package 提供类型、常量和函数，不创建 module 实例；
interface 则有真实连线实例，例如 `source_port/target_port`、`requests/transactions`。
这些 interface 本身不增加存储或仲裁。Veryl package 的名字不等同于源文件目录。

### 1.3 顶层框图

下图采用直连配置，静态配置为 8 槽、深度 8。双口配置为 Work 和 Admin 分别例化前端与 mailbox，两个端口在 core 域访问同一份 channel 状态。Admin 可独立观察可读寄存器。打开固件写使能后，两个端口可同拍写不同 channel；若同拍争用同一 channel 的写口，Work 优先，Admin 返回 SLVERR。

```mermaid
flowchart LR
    SW["软件 AXI4-Lite"] --> FE
    subgraph REG["reg_clk：寄存器域"]
        FE["frontend：AW/W 配对、AR、方向 credit"]
    end
    FE --> MB["config_port.crossing：请求/响应 mailbox"]
    subgraph CORE["core_clk：核心域"]
        BANK["control.registers：全局与 channel/ring 寄存器"]
        CTX["execution.contexts：每 channel 一个命令上下文"]
        FETCH["各 channel：描述符预取和私有 FIFO"]
        FETCH -->|"就绪队头"| ENG["execution：仲裁、执行、退休"]
        TIME["平台 timer_available / timer_value"] -->|"Timestamp 采样"| ENG
        WIN["execution.copy：8 行/channel 的 burst window"]
        RAM["共享 1R1W RAM + 一个 prepared cache"]
        LIFE["DmaControl：global reset 收集、通知保持"]
        BANK -->|"配置、游标、动作"| ENG
        CTX <--> ENG
        ENG <--> WIN
        WIN <--> RAM
        ENG -->|"advance、clear、状态"| BANK
        ENG --> LIFE
        BANK --> LIFE
        FETCH -->|"预取请求，channel 间 RR"| ISSUE["datapath：每拍选一笔，执行优先"]
        ENG -->|"执行请求（含 burst window）"| ISSUE
    end
    MB <--> BANK
    ISSUE -->|"slot 0 读"| FQ["fetch_crossing：深度 8"]
    FQ --> AR
    ISSUE -->|"执行读"| QR["read_crossing：深度 8"]
    ISSUE -->|"写和原子操作"| QW["write_crossing：深度 8"]
    subgraph BUS["bus_clk：内存接口域"]
        RD["reader：AR tracker + R burst assembly"]
        WR["writer：AW / W / B 独立队列"]
        MERGE["R/B receipt RR + result register"]
        AR["endpoint：选择 AR，背压时保持已发出的地址"]
        AR --> RD
        RD --> MERGE
        WR --> MERGE
    end
    QR --> AR
    QW --> WR
    MEM["集成平台内存接口"] <--> RD
    MEM <--> WR
    MERGE --> QRET["response_crossing：深度 8"]
    QRET -->|"channel、slot 路由回执"| ENG
    QRET -->|"slot 0：描述符回执"| FETCH
    LIFE --> IRQ["每 channel 通知 + 独立 device fatal 通知"]
```

core 每拍可发一笔请求。执行请求优先，预取请求在 channel 间轮询。三个请求 FIFO 在 bus 域独立出队。执行写与任一来源的读可以同拍被接收。R/B 回执共用一条返回队列。

## 2. 状态、存储和身份

### 2.1 每份状态只有一个权威 owner

| 状态/资源 | 权威 owner | 容量/组织 | 释放边界 |
| --- | --- | --- | --- |
| channel enable、configured、ring_context、IRQ 配置 | ChannelRegisters | 每 channel 一份 | channel clear |
| ring base/capacity/producer/consumer | 两个 RingRegisters | 每 channel 一对 | channel clear；正常按各自软/硬件游标推进 |
| phase、control_address、错误前缀/状态 | `datapath.execution.contexts[c]` | 每 channel 一个 `CommandState::Context` | 终态转 Idle 或 clear；park 保留 |
| 执行中的描述符及操作数 | `engine.descriptor` | 共享执行器一份；获 grant 时装入 | 终态释放；park 交给本 channel |
| 暂停命令的描述符及操作数 | `engine.parked_descriptor[c]` | 每 channel 一份；让出引擎时写入 | Resume 后获 grant 时读回；reset 清除 phase 后旧值失效 |
| 当前执行授权 | `engine.locked/owner/cursor` | 全机一份 | 命令终态、安全 park、shutdown/fatal |
| burst 元数据和状态 | CopyWindow | SLOTS 行/channel；扁平 row=`channel*SLOTS+slot` | 写成功按序退休，或完成取消后的 clear |
| 读回的 payload | `copy.buffers` | `(SLOTS*C) × BURST_BITS`，一读一写端口 | 对应 row 安全复用；不靠清零 RAM 内容释放 |
| prepared/加载中的写数据 | CopyWindow | 全机一个 BURST_BITS cache，带 channel/slot | 已发写或失去当前 owner；权威数据仍在 RAM |
| 已承诺 payload 请求数 | `copy.debt[c]` | 每 channel 可表示 0..SLOTS 的 counter | 自己的 terminal receipt，R→W 同拍可净变化为零 |
| 描述符 FIFO、组装偏移和在途读 | `ChannelFetch` | 每 channel 独立；每条已开始取数的描述符预留一行 | 收到最后一段或首个错误后标记该行就绪；执行接受或 reset 后释放行 |
| 执行控制访问 | `contexts[c].phase` | WordReturn/PublishReturn | 自己的 slot SLOTS+1 回执 |
| global reset 收集集合 | `DmaControl.global_pending` | C bit | 每 channel clear；集合归零才 global clear |
| IRQ 输出 | channel 寄存器及全局 fatal | C+1 根线 | 由当前 cause、enable 和 mask 组合产生 |

`RegisterState` 是这些对象之间的 live view，不在 `DirectDma` 再维护一份影子
register bank。command consumer 的推进表示**描述符已接受**，不是命令已完成；
完成仍由 Fence 或错误路径表达。

### 2.2 请求身份与空间身份不能混淆

| 字段 | 当前编码 | 用途 |
| --- | --- | --- |
| 内部 `Tag.channel` | 3 bit，实际合法范围 `< CHANNEL_COUNT` | 归还给哪个物理 channel |
| 内部 `Tag.slot` | `ceil(log2(SLOTS+2))` bit；0=预取，1..SLOTS=burst row，SLOTS+1=执行控制 | 归还哪份在途责任 |
| `Request.selector` | 32 bit | ring/source/destination/Fence 的 context selector |
| AXI ARUSER/AWUSER | 35 bit：`{channel[2:0], selector[31:0]}` | 集成平台进一步处理身份与地址空间 |
| AXI ID | 2*c=预取，2*c+1=执行 | 同方向同 ID 保序；不同 ID 可乱序，R beat 可交织 |

默认 profile 的内部请求 622 bit，回执 523 bit；寄存器 mailbox 请求 106 bit、响应 66 bit。
请求与回执随 burst 容量和 slot 身份位宽变化；寄存器 mailbox 保持内部 64-bit 数据格式。
这些是 packed 字段的逻辑宽度，不是物理面积估计。DMA 不在这里实现
Function/PASID 查表、MMU、ATS/PRI 或 fault tag 的平台映射。

### 2.3 容量和物理实现边界

| 资源 | 静态容量（括号内为默认值） | 含义 |
| --- | --- | --- |
| core→bus 预取地址、执行读地址、写请求三个 FIFO | 各 REQUEST_DEPTH（8） | 接收即产生事务义务，尚未到 AXI 也计债 |
| bus→core 回执 FIFO | RECEIPT_DEPTH（8） | 每个内部请求一个完整 receipt，不是每 beat 一个 |
| reader pending | READ_OUTSTANDING（8） | AR 后等待 terminal R 的按 ID 排队的共享 tracker |
| writer addresses/data/responses | 地址、数据 FIFO 与共享 B tracker 各 WRITE_OUTSTANDING（8） | 同一个请求一次性保留三队列容量，分别在 AW/WLAST/B 释放 |
| reader / writer receipt register | 各 1 | 保持完整回执并施加背压 |
| 合并 result register | 1 | 仲裁后稳定保持，防止背压时被新候选替换 |
| burst RAM | `SLOTS*BURST_BYTES`/channel（512B）；默认 8 channel 为 4KiB | 固定保留配额，park 的 channel 不占掉 peer 的配额 |

RAM 为一个共享 1R1W owner，并非 8 个独立执行引擎。FIFO storage 仍参与综合。
control-budget 综合只给 RAM 保留边界负载模型；不能把 placeholder 的零面积和
边界延迟当成 SRAM 的真实属性，见 [memory-budget](memory-budget.md)。

## 3. 仲裁：位置、粒度、授权和背压

| 位置/代码 | 候选 | 选择规则 | 何时前进/保持 |
| --- | --- | --- | --- |
| [AxiLiteRegisterFrontend][frontend]：`choose_write/dispatch/prefer_read` | 配对完成的 AW+W 与 AR | 双方都有时按 prefer_read 交替；单方就绪即可选 | dispatch 更新偏好；一次只推进一个内部 register operation |
| [DmaDatapath][datapath] 的 core 请求入口 | 执行请求与各 channel 的描述符预取 | 执行请求优先；预取之间按 channel 轮询 | 只有预取实际入队才推进预取游标。执行队列满且引擎保持 valid 时，即使预取队列有空间，本拍也不能发起新预取 |
| [DmaExecutionEngine][engine]：`eligible/choice/chosen` | 合法 Idle 新任务、可运行 Copy、待重试的标量访问或条件等待 | `RoundRobin<8>::select(eligible,cursor)`；超出实例数的 bit 恒零 | grant 时锁存 owner，并按实际 C 回绕 cursor；健康 command 保持授权 |
| [CopyWindow][window]：`read_choice/write_choice` | 当前 channel 的 Read/Write 行 | 从退休 head 起找第一个对应状态行 | head 只在按序写退休时前进；这是有序优先选择，不是每 cycle 轮换 slot |
| [CopyWindow][window]：`selected_slot/memory.valid` | prepared write、可直接转发的 R、候选读 | prepared write 优先；可用返回直通其次；然后发读 | 写数据尚在同步 RAM 加载中时，可继续发其它读；stop_issue 关闭所有新发射 |
| [DmaAxiMaster][endpoint] 的 AR | 已跨域的执行读与预取读 | 新竞争时执行读优先 | 已经拉高 ARVALID 的预取遇到背压时保持地址和 ID，直到握手。执行写可独立走 AW/W |
| `DmaAxiMaster`：`selected/write_deferred/result` | reader receipt、writer receipt | 首次竞争选 R；若 B 因这次握手等待，下一个可用 grant 给 B | 两路持续有效时交替；合并入口停顿时保留优先权，result 寄存器保持已选回执 |

寄存器 bank 的 `matched` 选择是**地址译码**，地址窗口互斥，不是多个请求者争抢
一个资源，因此不应叫仲裁。

### 3.1 Channel grant 的精确定义

`eligible[c]` 要求：没有全局阻塞、没有该 channel shutdown，enable=1，没有停止
错误/fatal，且处于上述可运行状态。`locked=0` 才采纳 choice；锁存后 `selected`
只取 owner，**不组合穿透 RR 到地址计算**。

正常 Copy 从接受已预取的描述符到全部 payload 退休都保留授权；不会每 burst 重新仲裁。
普通外部 AXI 背压也不会自动让出授权。已锁定 owner 的 enable 被清零时，
请求会暂停，但 enable↓ 本身不是 yield/reset；不能据此期待立即调度 peer。PageFault 只有排空旧事务、保留好状态后
才 park 并让出。WordIssue 恢复及已停放 Copy 再次参加同一个 RR。

这提供命令边界的轮询机会，不提供按字节分时或有界抢占。长 Copy 可以让 peer
等待很久；若平台一直不返回某笔请求，没有有限的调度/完成延迟保证。
多个 channel 不会把同一个 memory master 的峰值带宽乘以 channel 数。

### 3.2 请求分流与背压

core 在交付请求时只检查目标 FIFO 的空间。slot 0 的读进入预取队列，其余读进入执行读队列。写请求（包括原子操作）连同数据进入写队列。只有写队列保存完整写数据。读队列保存地址、selector、tag、size 和 length。这样 AXI 读额度用尽时，已排队的写仍可进入 writer。反过来，写方向的停顿也不会占住读队列的出口。

bus 每拍最多接收一个读和一个写。执行读优先于预取，已提出且被反压的 AR 保持来源和地址。两类读共享 tracker，读额度耗尽时均等待。同一队列仍严格按入队顺序出队。不同方向的先后关系由发起者保证，例如 Copy 只有在收到读回执后才能提交相应写，Fence 要等本 channel 的前序命令退休。reset 从 core 接受请求起就要等到相应回执，不能根据单个 FIFO 是否为空判定排空。

这个结构只消除读写共用队首造成的阻塞。若 core 当前提供的请求遇到目标队列已满，发起者仍会受反压。core 每拍最多交付一个请求、收回一个回执。等频满速 Copy 若每个 burst 有 N 拍，每拍平均需要各 2/N 个请求和回执。默认 N=8 有余量，单拍小事务、描述符和 SG 元数据争用需单独评估。

## 4. Register path 与软件可见提交边界

1. frontend 分别保留 AW、W、AR，每个方向 credit 一直占到对应 B/R 被软件接收。
2. 配对的写与读经本地选择，形成一个 RegisterBus::Request，保留原 AXI 地址和 lane。
3. DuplexMailbox 以各两级同步的请求/响应握手传递完整 payload；不拆开 valid/data。
4. bank 对全局及 channel/ring owner 求候选结果；真正 `commit` 才修改权威状态。
5. bank 锁存 Response，响应 mailbox 返回 frontend，后者保持 B/R 直到 AXI 接收。

上电复位异步清除 bank 的 `accepting`。core 复位释放后的第一个上升沿置位
`accepting`，此后可接收请求。若请求在复位释放时已经有效，它会等到握手才提交。
正常运行时，上一笔响应被接收的同一拍即可接收下一笔请求。

`RegisterAccess::leaf` 只是纯访问计算：窗口、RO/WO、32/64-bit lane、strobe、保留位
检查；不产生第二份存储。32-bit bus 写 64-bit 配置值时，两半各自提交；软件必须
在禁用/配置期写完整，再 enable，硬件不推测一个跨 transaction 的“软件原子写”。
详细地址矩阵见 [register-interface](register-interface.md)。

Ring 配置要求 power-of-two capacity、合法 alignment、范围不溢出；指针按 32-bit
计数差判断占用，用 capacity mask 得 entry 地址。enable 后 configured 锁存，
base/capacity/ring_context 不能靠临时 disable 随意重绑定；reset clear 解除配置生命周期。
base、capacity、软件游标各自判定写入是否合法。缩小 capacity 必须容得下当前占用；
command producer 可前进的距离以空余槽数为限，event consumer 则以已发布条目数为限。
动作寄存器在 core commit 给出单周期 pulse；AXI 写响应表示该请求已提交，并不表示
软件 reset 的 drain 已完成，完成要读 reset busy。

```mermaid
sequenceDiagram
    participant SW as AXI-Lite master
    participant FE as frontend (reg)
    participant MB as mailbox
    participant BK as bank/owner (core)
    SW->>FE: AW 和 W，各自握手，可任意先后
    FE->>FE: 配对并选择 register operation
    FE->>MB: 锁存 Request；保持直到接收
    MB->>BK: 同步后 request_valid
    BK->>BK: commit：更新 owner 或触发动作
    BK-->>MB: 锁存 Response
    MB-->>FE: 同步后 response_valid
    FE-->>SW: BVALID/BRESP；保持到 BREADY
    Note over SW,BK: reset 写已提交不等于 drain 已完成
```

## 5. Channel 命令状态机

状态定义在 [CommandState][command]，组合 next 和顺序更新在 [DmaExecutionEngine][engine]。
以下状态在 `contexts[c]` 内逐 channel 保存，计算资源由 selected owner 共享。

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Copy: 队头获授权，合法非零 Linear Copy 或 Fill
    Idle --> WalkSegments: 任一端为 SG，长度非零
    WalkSegments --> Copy: 两端已验证，当前连续区间就绪
    Copy --> WalkSegments: 当前区间成功退休，命令仍有剩余字节
    WalkSegments --> PrepareEvent: 列表几何、范围或读取错误
    Idle --> WordIssue: 合法 Wait、Write、Fence 或 Timestamp
    Idle --> Idle: 合法零长度 Copy、Fill 或 Trap
    Idle --> PrepareEvent: 可解码但不支持或参数错误
    Idle --> Stopped: 队头取数失败或非法编码
    Copy --> Idle: 全部按序退休
    Copy --> PrepareEvent: stopping error，前缀固定且债务排空
    Copy --> Stopped: protocol error，债务排空
    WordIssue --> WordReturn: 请求 FIFO 接收
    WordReturn --> Idle: 写成功或 Wait 条件成立
    WordReturn --> RetryWait: Wait 条件不成立，让出引擎
    RetryWait --> WordReturn: 再次获授权并发起读
    RetryWait --> Idle: Abort 丢弃匹配任务
    WordReturn --> ParkWord: PageFault
    ParkWord --> WordIssue: 软件 RESUME
    ParkWord --> Idle: Abort 丢弃匹配任务
    WordReturn --> PrepareEvent: 永久读写错误
    PrepareEvent --> Publish: event 地址、容量、几何合法
    PrepareEvent --> Stopped: event 配置坏或满
    Publish --> PublishReturn: event 写请求接收
    Publish --> Stopped: event 配置/容量失效
    PublishReturn --> Publish: 分段写成功，未写完 24B
    PublishReturn --> Stopped: 完整写回或 event write 失败
```

Copy 或 Fill 的 payload page fault **不改变外层 phase=Copy**，而是在 window 冻结，安全 parked 后
让出 locked；不能在图中误画成 command completion。Resume 不重新 fetch descriptor。

| 阶段 | 寄存器切点和副作用 |
| --- | --- |
| grant | 锁存 owner，下一拍才能使用该 context |
| ChannelFetch | 预取位置与软件可见 consumer 独立。各描述符的 AR 可先于前一条的 R 发出。同一 ID 的 R 按序填充；成功的最后一段或首个错误标记该行就绪。发生错误时停止发起新读，已发出的后继读仍须退债 |
| Idle（队头获授权） | 有效编码才 command_advance；malformed 不消费；Unsupported 消费后进入错误路径 |
| Idle→Copy | 注册 copy_start，window 下一边沿接收初始化 |
| Copy | Linear/Linear 对整条命令启动一次 window；SG 对每对连续区间启动一次。同一区间内的 burst 不经过 Fetch/Decode 或列表遍历。 |
| Idle→Idle（Trap） | 在接受队头的边沿推进 consumer，并向该 channel 发出一次 trap_executed；不占用 payload 端口 |
| Idle→WordIssue | 保存目标地址及 context。Wait 读取所选宽度的字并比较；Write/Fence 使用立即数；Timestamp 在这一拍锁存平台样本，重试复用该值 |
| PrepareEvent | 固定 event 起始地址；与后续请求 FIFO 输入之间有寄存器切点 |
| PublishReturn | 全部 24B 写成功后才 event_advance；部分写不能提前暴露 producer |

### Wait 与 context 维护

Wait 每次只发起一笔指定宽度的读。读返回时先截断到 32 或 64 位，再执行描述符指定的比较。条件为假时，channel 保存已接受的描述符并让出引擎，下一次获授权时重新读内存。同一 channel 的后继命令只能预取。条件为真且读已完成后，才允许后继命令执行。该顺序提供 channel 的 acquire 边界，系统内存的可见性仍由平台保证。读缺页进入 ParkWord，普通读错误产生 ReadError。

[DmaContextMaintenance](../../rtl/src/dma/datapath/execution/maintenance.veryl) 位于 core 时钟域。集成方在 `maint_valid && maint_ready` 边沿传入 `maint_context`、`maint_abort` 和覆盖目标 Function 的物理 channel 位图 `maint_channels`。直连配置可将请求输入置零。Function 所有权与 context 表由外层维护。

| 边界 | 硬件动作 |
| --- | --- |
| 接受请求 | 检查范围内所有已配置 ring 的 selector。匹配时返回 RingBound 与匹配位图，保留各个 channel。否则保存各 producer，并记录捕获时已空的 ring。该边沿阻止范围内的队头被执行接受；同边沿提交的 producer 更新属于下一批。 |
| 追赶快照 | consumer 首次到达所存 producer 后置位，并保持到本次结束。后续发布和计数回绕不会延长目标。配置互锁保持在捕获的 channel 上，reset 仍可受理。 |
| Drain | 等待全部旧队头消费、匹配的已接受命令退休。普通未满足的 Wait 保持 Busy；缺页阻塞目标退休或快照推进时返回 ChannelStopped。 |
| Abort | 快照之前的匹配队头消费后丢弃，不访问 payload。已开始执行的命令继续到退休或停放；已停放的匹配目标及让出的 Wait 可直接清理。Copy 的停放要求所有已发事务已返回。错误事件、IRQ 和 Fence 均不用于证明取消。 |
| 结束及恢复 | `maint_ready` 再次为高，`maint_status` 与 `maint_failed` 稳定到下一次请求。Success 才授权使用者结束原资源的生命周期。范围内 reset、已停止或无法推进的 channel 使请求失败，位图包含该次观察检测出的所有失败 owner；软件必须等实际 reset 完成才能按约定复用资源。 |

`RingBound` 是 DMA core 给集成方的结果。它的位图标识仍在使用该 context 的 ring 所属 channel。现有管理模型向软件返回资源忙（`Busy`）；软件在收到 `Failed` 时读取的 failed-channel 位图用于定位需要恢复的 channel。

外部请求方须在维护期间禁止发布新的目标引用，保留旧绑定直到成功。详细的提交、回绕与恢复义务见 [context 合同](../../model/modeling/docs/context-contract.md)。

### SG 遍历与退休边界

任一端选择 SG 时，`CopySegments` 先验证源范围，再验证目的范围。对 SG 从描述符指定的 index 和段内 offset 开始，只检查覆盖 copy length 的条目。空段跳过；计数不足报 LengthMismatch，加法溢出或段内 offset 越界报 InvalidLength。列表读使用 sg_context，按自然对齐的 4 或 8 字节读拼出一条 16 字节记录。未对齐或列表读失败（包括总线返回 PageFault）报 ListReadError。长度为零时直接退休。

每个 channel 保存两个 192-bit 游标、64-bit 命令余量、遍历状态和一个未归还的列表读标志。16B 表项拼装寄存器、列表读地址、读进度和段内起始偏移由持有 grant 的 walker 共享。旧 channel 的 reset 可以释放 grant；晚到的列表回执按 channel 消除原来的读债务，不能写入新 owner 的拼装寄存器。

`Locate` 锁存本段的起始偏移。对列表端点，它同时锁存表项地址、索引越界和地址计算溢出标志。`Read` 只在索引有效、整个表项的地址范围有效且满足对齐时才允许发出请求。索引已到达条目数时优先报告长度不匹配。合法表项沿用已有的读请求拍。

`Decode` 在同一拍计算首字节地址和扣除偏移后的可用长度，将两者写回 16B 拼装寄存器，同时锁存起点错误。`Apply` 取段余量与命令余量的较小值，只检查实际使用的地址范围，成功后更新该 channel 的游标。长度为零的段不会产生 payload 地址访问。每个被解码的端点条目多一拍，同一区间内各 burst 的发射间隔保持不变。

两个游标都有数据时，`SelectSide` 比较两端余量，在进入 `Offer` 的边沿将选择位存入当前 channel。两端余量在本区间退休前都保持稳定。`Offer` 用选择位取区间长度，退休时用同一个长度推进两端游标。缺页挂起期间，其他 channel 可以独立选择区间；恢复原 channel 时，它仍持有原来的选择。这一个状态位消除了从 64 位比较连续经过长度选择、地址更新的组合路径，沿用已有的流水拍。

验证完成后从原始位置重新遍历，软件须保持表项稳定。两个游标独立保留当前段地址、有效余量和下一条索引。取两端有效余量的最小值交给原有 CopyWindow；只有该区间所有写回执成功退休才推进两个游标。后续区间的 stopping error 前缀等于已完成区间长度加上当前 window 的成功前缀。payload 写缺页时保留 RAM 内数据，peer 可获授权；Resume 重试已有写，既不重读 payload 也不重取描述符。reset 发起后，即使旧 grant 已释放，尚未返回的 metadata 读也必须退债，才能清理 channel。

默认 profile 的 descriptor fetch 通常为 64B+32B 两个串行读；遇 4KiB 边界继续切分，始终不越界。
控制访问每 beat 为 `min(DATA_BYTES,8)` 字节，每笔不超过 BURST_BEATS；32-bit
memory 的 Fence64 因而是两个 beat。更宽的总线上，控制读写按窄传输 lane 排列。
每 channel 可以同时持有 slot 0 的预取读和 slot SLOTS+1 的执行写。Fetch/Publish 的失败不能
作为可恢复 payload fault：前者无法可信解码，后者破坏错误上报通路，均转 channel fatal。

## 6. Copy burst window 和流水组织

### 6.1 分段与 row 分配

`CopyWindow` 用各 channel 保留的地址和余量并行计算候选长度上限。
当前命令的 Copy/Fill 选择由引擎提供，只有持有 grant 的 channel 使用计算结果。
通道选择器位于边界比较之后，读尺寸选择和地址推进仍由所有通道共享。

```text
capacity(a) = min(4096 - a%4096, BURST_BYTES - a%DATA_BYTES)
limits[c]   = min(remaining[c], capacity(src[c]), capacity(dst[c]))  // Copy
limits[c]   = min(remaining[c], capacity(dst[c]))                    // Fill
limit       = limits[selected]
unit        = 最大的 2 的幂，满足 unit <= DATA_BYTES 且 floor((src+limit)/unit)*unit > src
amount      = floor((src+limit)/unit)*unit - src
row         = channel*SLOTS + tail
```

这里的地址运算表示逻辑上的半开区间，硬件只需要低位和进位。
`ByteSpan` 分别计算两个端点的可用空间，再选择最大的可精确结束的读尺寸。
首拍允许部分有效。若尾部不满一拍，后续行按更小的自然尺寸读取余数，禁止越过源范围。
Fill 无源读，跳过读尺寸选择，直接取 `amount = limit`。
候选值都是组合信号。分配被反压时游标保持不动，也不需要缓存或撤销候选值。

每行保存 `{read_size, source_or_pattern, destination, length}`。
Copy 记录读尺寸和源地址，Fill
将本行首字节对齐后的 64 位图案写入同一字段。tail、next_source/destination 和
remaining 在分配时同时前进。不能分配到尚未安全退休的行。`recovering` 时先清完保留 window，
然后才继续分配后面的新数据。

每行最多推进到下一个 4 KiB 页边界。对源、目的地址分别将低 12 位与
`amount` 相加，以第 13 位的进位选择当前页号或下一页号。两个端点可以在不同的行换页。

以 64 位总线、8 拍上限为例，从 `0x201` 向 `0x303` 复制 19 字节。
第一行读取 7 + 8 字节，在 RAM 中连续占 15 字节。对应写从 lane 3 开始，
三拍分别写 5、8、2 字节。第二行从 `0x210` 精确读取 4 字节，向 `0x312`
写入 4 字节。两行的总写字节数是 19，不能按总线拍数推算完成量。

每行保持自己的读写身份、缺页恢复和有序退休边界。相邻行可能在同一个目的总线字的
不同 lane 写入，行间不合并 W 拍。这样写缺页只需重放本行保留的数据。

### 6.2 每行状态机

```mermaid
stateDiagram-v2
    [*] --> Free
    Free --> Read: allocate 元数据
    Read --> Reading: read request 被 FIFO 接收
    Free --> Write: Fill 保留一行，图案来自已接受命令
    Reading --> Write: R 成功，数据保留到 RAM
    Reading --> Writing: R 成功且同边沿直接发 W 请求
    Reading --> Read: 读失败，保留重试位置
    Write --> Writing: 数据写请求被 FIFO 接收
    Writing --> Done: B 成功，尚不能按序退休
    Writing --> Free: B 成功且正好是退休 head
    Writing --> Write: 写失败，保留行和写操作数
    Done --> Free: 轮到 head，按序退休
```

Fill 在接受命令时把图案低 1、4 或 8 字节复制成一个 64 位图案字。分配行时，
用本行目的地址与命令起始地址之差的低三位旋转图案，保存结果并进入 Write。首次
发出和缺页重试都从该行取同一个字，重复到本次请求所需的宽度。跨页和非整图案
尾部沿用相同的字节顺序。Fill 复用 Copy 的 B 回执、按序退休及错误前缀逻辑，
无需读取源数据或访问 payload RAM。

图中的“失败→Read/Write”不会自动继续重试：PageFault 同时设置 frozen，permanent
error 设置 error_code，二者均关闭新 issue。只有软件 Resume 或 reset 生命周期允许
后续处理。clear 只在责任排空后将全部行状态置 Free；RAM 内容本身不需要 reset。

### 6.3 数据通路与反压

```mermaid
flowchart LR
    ALLOC["allocate：元数据 / tail / remaining"] --> READ["选择 Read 行"]
    READ --> ISSUE["一个请求入口，valid/ready"]
    ISSUE --> BUS["FIFO → AXI → terminal receipt"]
    BUS --> RET["按 channel/slot 消费 receipt"]
    RET -->|"R 成功"| SAVE["1R1W RAM 写口"]
    RET -->|"可直通且有 credit"| ISSUE
    SAVE --> LOAD["RAM 同步读 → loading → prepared"]
    LOAD --> ISSUE
    RET -->|"B 成功"| DONE["Done / head retirement"]
    DONE -->|"同边沿释放和重新分配"| ALLOC
```

它是一条有 retained window 的 request/receipt 流水，不是“每行都串行等 R→B 后
才处理下一行”。多个 row 的读、写可以同时在不同流水位置；同一行仍先读后写。

* 快路径：R receipt 可直接成为同拍 write request，且同时保存到 RAM；不经过
  同步 RAM 回读。必须没有旧 writable/prepared/loading 冲突。
* 回退路径：先读 RAM，一拍进入 loading，再把有效读数据保存到 prepared_data。
  prepared 带 owner/slot，可在背压下保持；不会把无效期 RAM 输出当有效数据。
* successful head B 可在本拍退休并复用同一 row，下一周期发新 Read，避免额外的
  Done→Free→Allocate 空泡。非 head 成功先存 Done。
* 同拍 R 完成和 W 被接收时，debt 保持不变；不能误认为 read 责任归还后没有新 write。
* prepared cache 失效只丢弃可重建副本，不能销毁权威 RAM 数据。

### 6.4 同一 core 边沿的优先级

| 同时发生 | 结果 |
| --- | --- |
| clear 与 start | clear 优先，不能开始新工作 |
| cancel 与 start | 不开始；不能靠初始化清掉既有债务 |
| selected receipt 报错与新 issue | stop_issue 当拍阻止新接收 |
| terminal receipt 与发送新请求 | debt 按二者组合更新，不做两个互相覆盖的赋值 |
| successful head B 与 allocate 同行 | 先视为退休，最终行状态为 Read，metadata 属于新 chunk |
| R 成功与 direct W 接收 | 最终行状态 Writing，不落回 Write；数据仍落 RAM |
| error 快照后又有 successful receipt | 可用于 drain/实际内存完成，不能扩大冻结的错误前缀 |

## 7. Memory endpoint 与 transaction 责任

### 7.1 Read lane

AR 握手占用一个空闲 tracker 行，保存 tag、lane、size、length 和 beat 游标，
并追加到该 ID 的队尾。不同 ID 的 R beat 可逐拍交织。每次普通 R 握手只使用
RID 对应的队头。若没有匹配事务，返回 orphan 回执并触发 device fatal，
不能退掉其它事务的债务。原子操作的 R 由原子返回逻辑接收，不进入普通读流水。

| AXI 数据位宽 | R 握手沿 | 下一拍（回执缓冲可用） |
| --- | --- | --- |
| 32、64 位 | 查表、对齐、拼接并写入部分数据或完整回执 | 完整回执可参加返回仲裁 |
| 128、256、512 位 | 查表，`lookup` 锁存数据、响应、tag、暂存行、lane、偏移和末拍判定 | 对齐、拼接并写入部分数据或完整回执 |

宽口在查表和数据移位之间增加一级 Forward slice。下游可接收时每拍可替换
一个 beat。末拍等待回执缓冲时，其内容保持，普通 R 入口反压。部分 burst 按
ID 或按 tracker 行暂存，取行数较小者。连续 beat 按接收顺序读到上一拍写入的
部分数据。

每个 tracker 的 `positions` 保存下一次 R 握手所需的 lane、有效字节掩码和连续偏移。
AR 握手时用 `ByteLanes::locate` 算好首拍。每次接收非末拍时用原始起点、传输尺寸和
下一拍序号更新该行。第 i 拍（i > 0）的偏移为 `i*unit - src%unit`。
RID 只选择已经准备好的位置，当前拍的移位无需再等位置计算。停顿、其它 ID 的
返回和原子操作的 R 均不推进这一行。异常超长的 burst 饱和后保持最后的位置，
防止游标回绕覆盖首拍。
`unpack_bytes` 清除无效字节，`ByteWindow::place` 将有效数据移入该行。

匹配的 RLAST 握手即可释放 tracker。即使下一笔 AR 复用该行，拼接也只使用
随 beat 保存的身份和位置。Core 仍需等到收到完整回执才解除对应债务，
因此 reset drain 不能只看 tracker 是否为空。

任意 beat 的 permanent error 会使整笔读失败；PageFault 分类要求相应错误响应和
USER=1，并且该 burst 不能混入使它成为永久错误的响应。RID、RLAST 位置、EXOKAY
及非法 USER/response 组合被识别为 protocol_error。

### 7.2 Write lane

写请求同时预留 AW、W 和 B tracker。地址和数据 FIFO 都携带 tracker 行号。
W 按请求顺序发送，可先于 AW。Fence32 按 lane 形成四字节 strobe，
Fence64 为八字节。Copy/Fill 使用全宽写，拍数为
`ceil((dst%DATA_BYTES + amount)/DATA_BYTES)`，允许与读拍数不同。
`ByteWindow::extract` 从连续字节行取数，首拍从目的 lane 开始，行内偏移恒为零。
W 按 FIFO 顺序发送，整条写通路只需一份 `following`。只有下游接收非末拍时才
预计算下一拍的位置。首拍直接用队首提供的地址和尺寸，连续两笔写之间无需
额外的准备拍，也不会沿用上一笔留下的位置。
末拍再与 `end_lane` 生成的掩码取交集，零表示写到字尾。单拍写同时受首尾限制。
`end_lane` 和数据共享同一写请求 FIFO，遇到停顿时随请求一起保持。

512 位端口需要从默认 4,096 位的 burst 中选择一拍，再按传输大小和起始地址对齐。
[写通路](../../rtl/src/dma/memory/axi/write.veryl)把选出的 WDATA、WSTRB、WLAST
和 tracker 行号一起送入一级 Forward slice。下游停顿时保留整拍，恢复后可在同一时钟沿
发送当前拍并接收下一拍。较窄端口旁路这一级。

最后一拍进入 slice 时即可释放数据 FIFO 的队首。只有外部 AW 握手和
`WVALID && WREADY && WLAST` 才分别置位对应行的 `addressed`、`written`。
因此末拍停顿时，即使 FIFO 已空，tracker 仍保留原始 tag，reset 也必须继续等回执。
BID 选择本 ID 最老的一行，两项握手都完成且回执可接收时才能退债。
不同 ID 的 B 可逆序到达，同 ID 的第二笔写不能越过第一笔。

### 7.3 回执合并与返回

reader/writer 各有一个存放完整回执的 Forward slice，再经 RR 和一个合并 Forward slice，最后进
bus→core AsyncQueue。合并寄存器防止在 core 背压时，后来出现的候选替换已经承诺
的 receipt。R/B 允许彼此交错，core 按 tag 找到权威 owner，不能依赖“最近发出的 channel”。

```mermaid
sequenceDiagram
    participant C as core/window
    participant Q as write_crossing
    participant W as write endpoint
    participant AX as AXI slave
    participant R as receipt FIFO
    C->>Q: valid && ready：从此计债
    Q->>W: 一个 request，一次性保留 AW/W/B 容量
    par 独立 AXI lane
        W->>AX: W0 ... WLAST，可先于 AW
    and
        W->>AX: AW
    end
    AX-->>W: B；仅 W 完成不足以结束
    W-->>R: 完整 terminal receipt，经合并寄存器
    R-->>C: receipt 被消费：解除该 tag 的责任
```

## 8. Fault、error、fatal 和 reset

### 8.1 三类终态边界

| 类别 | 立即动作 | 排空/保留 | 软件观察与恢复 |
| --- | --- | --- | --- |
| payload/Fence PageFault | 停止该工作的新 issue | 收齐已承诺请求；保留 descriptor、row 和成功读数据 | safe park 后 faulted=1；不发 fault event/IRQ；修复后 Resume |
| stopping command error | 固定 error_code，停止新 issue | 固定成功连续前缀；收齐债务再写 event | error 及其 IRQ 可先于 event 可见；producer 标记发布；需 channel reset |
| channel fatal | command read 或错误报告不可用 | 停止该 channel；保留诊断 | fatal 状态及通知；需 channel reset |
| device fatal | malformed transaction/protocol violation | 全局停止新 issue；继续必要的回执责任处理 | 独立 fatal/notification；需 DMA reset |

`bytes_completed` 只表示识别 stopping error 时已确认成功的连续逻辑前缀。
不是“成功 byte 总数”，也不是“前缀以外未写过”。错误之后先前已发出的写仍可能
成功。前缀由 `failure_successes/failure_head/error_prefix` 的冻结集合逐行求出，
晚到成功 receipt 不改变它。

### 8.2 PageFault 的 channel 状态

```mermaid
stateDiagram-v2
    Running --> Frozen: 某 receipt PageFault
    Frozen --> Parked: debt=0，RAM loading 已退出，无 stopping/protocol error
    Parked --> Recovering: 软件 Resume
    Recovering --> Running: 保留 window 全部退休
    Recovering --> Frozen: 再次 PageFault
    Running --> Closing: reset
    Frozen --> Closing: reset
    Parked --> Closing: reset
    Recovering --> Closing: reset
    Closing --> Cleared: 本 channel 责任全部归还
```

Copy/Fill 的 window 报告安全停放，或 Wait/Write/Fence/Timestamp 在 WordReturn
收到缺页回执时，`suspending` 使执行描述符在释放 grant 的同一边沿写入所属
channel 的槽。Wait 读成功但比较为假时也使用这个槽，进入可再次仲裁的 RetryWait；
标量读写缺页则进入 ParkWord，等待软件 Resume。Timestamp 保留首次接受命令时的
采样值。A 让出引擎后，B 可使用自己的保留行，仍受共享 FIFO 和 AXI 的背压影响。

### 8.3 软件 reset 状态与时序

1. action commit 的周期已进入 `shutdown = closing | reset_request | reset_all`，
   当拍阻止新 issue；下一边沿锁存 closing。
2. 已被 core 请求 FIFO 接收的所有请求继续走完，包括还在跨域 FIFO、未到 AXI 的请求。
3. closing owner 可以释放执行 grant；其回执仍按 channel/slot 消费。预取 pending、执行控制 phase
   以及 `copy.debt` 各自保留义务，不能只看当前 AXI 引脚是否空闲。
4. `clear[c] = closing[c] && !waiting(contexts[c].phase) && copy_drained[c] && !fetching[c] && !segment_debt[c]`。
   清除只影响 c 的寄存器/上下文/row valid/cache owner，不 reset 共享 FIFO/endpoint。
5. global reset 用 global_pending 收集各 channel clear。新 reset 与旧 clear 同拍时
   新请求优先保留 closing，避免全局收集遗漏一次确认。

```mermaid
sequenceDiagram
    participant SW as Software
    participant CS as CSR owner
    participant EN as channel lifecycle
    participant Q as queues/endpoints
    SW->>CS: RESET.request=1
    CS->>EN: commit pulse：立即 shutdown
    EN->>EN: closing=1；busy=1；停止新 issue
    CS-->>SW: AXI write response
    Note over EN,Q: 之前接受的请求仍可能继续 AW/W/AR
    Q-->>EN: terminal receipts，按 owner/slot 逐项解除责任
    EN->>EN: control 不等待且 payload debt=0
    EN->>CS: clear：清配置/指针/状态
    SW->>CS: 读 RESET
    CS-->>SW: busy=0，才允许资源复用
```

若平台永不返回一笔已接收事务，本切片不承诺 reset 在有限时间成功；不能凭超时
伪造 drain 完成。三个物理 reset 必须一起异步拉低、分别按本域同步释放；单独热
复位一个 live clock domain 不受支持。软件 reset 与这些物理 reset 完全不同。

## 9. IRQ 与状态可见性

每个 channel 独立输出一根电平 IRQ。前序 Fence 写成功返回后，后继 Trap 在接受队头时
退休，置位 `ChannelRegisters` 的 sticky Trap。ACK 写一清除，重复 Trap 合并，
同拍 Trap 优先于 ACK。事件非空由 event producer 和 consumer 决定。
`irq_enable` 门控该 channel 的所有来源，两个 routine mask 分别门控非空和 Trap。
停止错误和 channel fatal 保持到 channel reset。寄存器一旦更新，IRQ 随即反映仍然
有效的来源。独立的 device-fatal 线由 `global_irq_enable && fatal` 驱动。

## 10. 流水寄存器切点和关键时序

### 10.1 不带背压的 core 启动边沿

| core 边沿 | 条件/动作 | 随后可见 |
| --- | --- | --- |
| F0 | 私有 FIFO 有空间，producer 已发布 | 为一条描述符预留行；各段被跨域队列接受时分别增加在途数 |
| Fn | 最后一段成功返回，或某段报错 | 标记目标行就绪；仅队头进入仲裁，较年轻的错误等待自己的顺序 |
| G0 | 引擎空闲，新命令或已恢复的 channel 获 grant | 锁存 owner 和执行描述符。新命令取自预取队头，恢复命令取自该 channel 的暂停槽 |
| G1（新命令） | 队头合法且仍允许接受 | consumer 推进；Copy/Fill 注册 copy_start，标量写保存写地址和操作数，Trap 更新 cause 并按 mask 请求通知 |
| G1（恢复命令） | 原命令重新获得引擎 | 标量写从 WordIssue 重试原值，Copy/Fill 从保留的 burst 窗口继续。consumer 保持原值 |

F0…Fn 可与另一命令执行重叠。各域时钟相位、反压和同一 channel 的前序任务决定实际启动延迟。

[ChannelFetch](../../rtl/src/dma/datapath/fetch.veryl) 的 `OrderedSlotPool` 用
`SlotPort` 传递分配和退休信号。预留时占用一行，分段回填由独立的 `fill` 游标推进。
`found` 表示队头已经预留，只有 `complete[oldest]` 同时有效时才能交给执行引擎。
队满时，即使本拍消费队头，也要到下一拍才能再次预留。

AXI 读写通道各有一个 `KeyedSlotPool`，通过 `SlotPortWith` 传递两份独立的 ID。
读通道在 AR 握手时用 ARID 分配行，逐拍用 RID 查询，接收对应的 RLAST 后释放。
写通道在接收写请求时用该请求的 ID 分配行，接收对应 B 响应时用 BID 退休。
两端 ID 可以不同。槽池只维护行的归属与顺序，传输标签、拍计数和数据由各通道保存。

[CopyWindow](../../rtl/src/dma/datapath/execution/copy/window.veryl) 直接使用
`OrderedSlotCursors`。尾行状态已经给出容量信息。仅当本拍退休的是这一行时，才允许同拍复用
已占用的尾行。其他行先完成只更新该行状态。清空时，窗口与预取各自在清除本地行状态的
同一边沿复位游标。

### 10.2 一笔 burst 的稳态直通时序

以下是 64 位内存口在目标等频、固定相位、无背压时的一次**实测对应路径**。
宽口在 R 握手后多一拍拼接，后续仲裁和跨域相位也会影响总延迟。异步端到端相位不必是
整数 bus cycle；不得将数值写成所有平台的固定延迟合同。

```text
bus t=0       最后一拍 R 握手；reader receipt 寄存器接收
bus t=1       RR 合并到 result 寄存器
bus t=2       result 进入 response FIFO
core t=6.820  core 消费 R receipt；同拍直通为 write request，进入 write_crossing
bus t=11     write endpoint 接收 request，三队列入队
bus t=12     第一拍 W 握手
```

这里两个跨域区间分别测得 4.820ns、4.180ns；组合为完整同 burst 的 last-R→first-W
12 bus cycles。其它 burst 的 R/W 可以并行，所以交接延迟 12 并不等于每个 burst
之间存在 12 拍 bubble。一次 shared return 仲裁竞争、RAM 回退、异步相位变化或
任意下游背压都会改变单笔延迟；详见 [实测与指标定义](performance.md)。

两个回执第一次同时就绪时，先释放 reader 的单项缓冲，下一拍 RLAST 可以连续握手，
当前 Copy 的数据也能及时送向写端。此时 B 仍保存在 writer 的回执缓冲中。
合并入口记录这笔实际被延后的 B；即使入口随后反压，它也会在入口恢复时优先交付。
单独交付一个 R 不改变下一次首次竞争的优先级。

### 10.3 同拍退休/复用与背压保持

```text
edge K:   接收 head 的成功 B；head 退休；若有剩余数据，tail 同行立即改写成新 Read
cycle K+: 新 row 的 metadata/Read 状态已有效；下一周期可发请求
edge K+1: 新 Read 被请求 FIFO 接收（若有 credit）
```

准备写数据的慢路径：RAM read enable 在 L0 采样，loading=1；L1 保存有效 RAM data，
prepared=1；随后才能发 prepared write。若 request ready=0，prepared_data/owner/slot
保持；释放当前授权后可以丢这个 cache，但必须留下 RAM 和 row 状态。

## 11. CDC、时序约束与验证映射

reg/core 用 DuplexMailbox；持续带宽的 core/bus 用 AsyncQueue。共享库实现两级
同步与 Gray pointer/握手协议，应用没有再叠加 up 信号。冷复位是域级合同；软件
reset 保持这些 transport 运行。

跨域约束由包资源提供，平台创建时钟并绑定实例。当前 profile 用 0.5ns crossing
预算，并保留同步链内部的正常本域时序；不是对整个异步 clock group 简单 false-path。
结构审阅/waiver 必须匹配实际 endpoint 和源配置，见 [constraints](constraints.md)。

| 设计义务 | 原生测试 / 系统验证 |
| --- | --- |
| AW/W 独立、word lane、RO/WO、CSR effect | `src/tests/registers`、`pdma_register_model_test` |
| malformed 与 Unsupported 的接受边界 | `DescriptorTest`、`pdma_malformed_command_test`、`pdma_unsupported_command_test` |
| slot 的 forward、reuse、冻结错误前缀 | `CopyWindowForwardTest`、`CopyWindowReuseTest`、`CopyWindowTest` |
| AXI 独立 lane、W-before-AW、不提前退债 | `MemoryStreamTest`、Fence memory tests、`pdma_w_first_fault_test` |
| fault/恢复、peer 运行、独立 reset | 原生 multichannel tests、`pdma_multichannel_park_test`、`pdma_multichannel_reset_test` |
| 错误报告与通知归属 | error/fatal/IRQ 系统场景、按 channel handler/checker |
| 吞吐、整任务延迟、内部 cut 延迟 | throughput 场景、VIP performance callbacks、可选 pipeline_timing observer |
| 生命周期不变量 | `verification/dma/checkers/lifecycle.sv` 和 package-owned passive CDC custody checker |
| CDC/RDC 静态审阅 | 2/8-channel source-bound reviews；不以功能仿真替代 |

本文不声称 gate-level/routed timing、SRAM 宏时序、模拟亚稳态 MTBF 或 whole-DMA
formal signoff。既有 setup 收敛是控制预算下的实现证据，不替代这些物理工作。

## 12. 当前值得继续审视的结构与性能限制

* `DmaExecutionEngine` 仍集中保存共享 admission、decode、控制事务和 channel 生命周期。
  文档把逻辑边界分开描述，但不能假称它们已是独立 module。
* 授权按整个 command 保持，不是 burst-level fairness；长命令、未返回的内存事务会
  延迟其它 channel。Fence 也作为独立命令重新参加 RR。
* 预取与执行读共享 AR 额度。prepared cache 是全机一份。
* 短任务仍有 descriptor/CDC/Fence 固定成本。错位传输需单独计量行边界的部分拍和精确读尾部。
* 内部债务和 reserved rows 提供正确性/恢复能力，不自动保证任意平台延迟下满带宽。
* 当前 DMA 合同的九类命令均有执行路径。Atomic 和 Semaphore 依赖所启用位宽的
  AXI5 原生原子操作。AXI4 exclusive 仍是可选的后续实现。管理子系统的 RTL 独立规划。

[top]: ../../rtl/src/integration/direct.veryl
[datapath]: ../../rtl/src/dma/datapath/datapath.veryl
[engine]: ../../rtl/src/dma/datapath/execution/engine.veryl
[command]: ../../rtl/src/dma/datapath/execution/command.veryl
[window]: ../../rtl/src/dma/datapath/execution/copy/window.veryl
[register-protocol]: https://github.com/shady831213/my-veryl-cells
[register-state]: ../../rtl/src/dma/control/registers/state.veryl
[access]: ../../rtl/src/dma/control/registers/access.veryl
[frontend]: https://github.com/shady831213/my-veryl-cells
[memory]: ../../rtl/src/dma/memory/port.veryl
[endpoint]: ../../rtl/src/dma/memory/axi/endpoint.veryl
[layout]: ../../rtl/src/dma/generated/contract.veryl
