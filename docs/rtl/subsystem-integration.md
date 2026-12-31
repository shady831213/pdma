# Managed 子系统的配置和时钟域

[ManagedSubsystem](../../subsystem/src/managed.veryl) 保留 DMA 的 Work、Admin、core 和 bus 四个时钟域。
[ManagedReference](../../integration/subsystem/managed_reference.veryl)
固定为两通道、PF 0 和 VF 1，四个 32 位寄存器口和 64 位 AXI4。
[当前行为](subsystem.md)和[系统规范](../../model/modeling/docs/spec.md)仍是验证依据。
DirectDma、固件管理命令和软件的资源回收义务不变。

## 参数归属

平台通过 Veryl 依赖直接例化 `pdma_subsystem::ManagedSubsystem`，也可选择其中的
独立部件。参考板的[总线配置](../../integration/subsystem/profile.veryl)和物理顶层
只在本包作为根工程时参与构建。CPU、地址翻译、中断控制器和复位控制器都留在平台。

| 决定者 | 传入值 | 由此确定 |
| --- | --- | --- |
| DMA 配置 | 1..8 个 channel、Work/Admin 宽度、存储总线类型及宽度、原子能力、预取与各项容量 | 沿用 [DMA 约束](configuration.md)，共享同一份输入。AXI ID 位宽、数据通路行数和各 FIFO 位宽从中派生 |
| 管理硬件 | Function 数、PF 编号、Context 容量、各寄存器块基址 | 通道窗口、IRQ 矩阵、失败位图和寄存器范围。所有 Function 均按完整编号校验，首版沿用从 0 连续编号 |
| 参考平台 | 各寄存器窗口大小、CPU 地址可达范围、内存布局、时钟连接及外部定时器 | 固件 BSP、验证平台、集成顶层及其实际引脚 |
| 软件 | 可分配的资源、授权策略、控制环、表项与通道的生命周期 | 固件读取实际容量。用户通过现有发现和控制接口取得资源 |

- `Reg` 选择 32 或 64 位 Work 和 Admin 接口。`Mem` 指定内存接口，地址为
  64 位。每个通道的预取和执行各占一个 ID，平台应提供至少
  `ceil(log2(2 × CHANNELS))` 位。原子能力默认关闭，启用时需连接 `awatop`
  并提供相应的 AXI5 返回语义。使用 Timestamp 时由平台提供计时器。
- PF 管理口和固件管理口保持
  32 位，用一次写提交维护请求。平台若选 64 位 DMA 寄存器口，需复核
  CPU 对 Admin 的窄访问与字节选通，不能直接放大管理口。
- Context 容量 0 只露出容量寄存器。非零时使用 contract 的表布局函数。
  当前 1..8 个通道的失败位图占一个字。管理头 12 字节、每项 16 字节、
  位图 4 字节，参考板的 4 KiB 页可放 255 项。该上限只反映地址空间。
  现有查表为并行比较和选择，大容量实例的可用上限需实测。
- `FIRMWARE_BASE`、`WINDOW_BASE`、`CONTROL_BASE`、`CONTEXT_BASE` 为管理端口
  本地字节偏移。用 contract 计算各段范围，允许空洞，禁止重叠、错位和超出
  32 位地址空间。集成方须同步调整平台译码及固件地址。
- 后续需要让 RTL、固件、测试和实现流程读取同一份平台配置。
  尺寸由 Veryl 包、contract 和 DMA 已有计算规则产生。仿真仍用独立
  的软件权限和内存期望值核对结果。不能从 DUT 内部读出预期身份。

## 三档外部集成测试

[独立集成测试](../../verification/subsystem/profiles/src/configuration.veryl)
从外部工程例化三个配置。每个配置同时发起四路读，核对 Work 的通道数、
Admin 的原子能力、固件口的 Context 容量和 PF 对最后一个窗口的读权限，
并通过管理口授权，核对外部身份及内存结果。测试移动了窗口和表基址。中间档把管理 PF 设为 2，复位后的
owner 为 0，因此读取应返回权限错误，不能误报地址未映射。

| 通道 | Function 数 | PF | Context 项 | Work/Admin 位宽 | 内存位宽 | 原子能力 |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | 1 | 0 | 0 | 32 | 32 | 关闭 |
| 3 | 3 | 2 | 5 | 64 | 128 | 32 |
| 8 | 4 | 0 | 1 | 64 | 512 | 32 和 64 |

测试将四个时钟接在一起，用[寄存器访问器](../../verification/subsystem/profiles/src/register_access.veryl)
和[内存应答器](../../verification/subsystem/profiles/src/profile_memory.veryl)
直接驱动引脚。检查关闭窗口和其他 Function 的访问被拒绝，授权后在末通道执行
Copy 和 Fence，按字节检查数据及写选通，再关窗、复位通道，并在有表时使最后一个
Context 失效。带表配置还要检查 PASID 和 AtomicSwap，三通道先交付 32 位操作的 R，
八通道先交付 64 位操作的 B。第二个响应推迟 32 拍。另一次启动在首个响应后
请求停机，检查另一响应未返回时不能确认停机，且后续 Fence 不执行。
带固件、独立时钟和随机反压的验证见[两通道参考板回归](../../verification/subsystem/README.md)。

## 四个时钟域

Host 侧 Work 与 PF 管理口共用 Work 时钟，
CPU 侧 Admin 与固件管理口共用 Admin 时钟。平台可把时钟接在一起。
平台同时断言四域的异步复位，再在各域同步释放。运行时禁止单独复位其中一个域。若 PF 与 Work 的总线时钟不同，平台在接入前适配。

```text
Work 域    Work 地址权限检查 ── 已有 DMA Work 跨域 ──┐
           PF 前端 ────────── 独立请求和响应 ───────┤
Admin 域   Admin ─────────── 已有 DMA Admin 跨域 ─┤ core 域
           固件前端 ───────── 独立请求和响应 ───────┤ 管理寄存器、维护、复位
                                                   │ DMA core、IRQ 路由
bus 域     AR / AW 身份保持 ← 本地查表 ← 发布及确认 ──┤
           AXI 主端 ←────── 已有 DMA 请求与返回 FIFO ┘
```

### 谁提交一次变更

[ManagementRegisters](../../subsystem/src/management/registers.veryl) 在 core 域拥有
管理状态。[ManagedControl](../../subsystem/src/management/controller.veryl)
为 PF 和固件分别例化一个 [ManagementEndpoint](../../subsystem/src/management/endpoint.veryl)，
各用独立的双向邮箱传输完整请求和响应。需要更新其他域的写由
[ManagementCommit](../../subsystem/src/management/commit.veryl) 发起。
请求在邮箱里一直保留到所有目标域返回确认。发布一旦发起就必须完成，
期间目标域可以先看到新值，core 在确认后才更新寄存器并返回成功。
软件以写响应为生效凭据，不能依赖不同域在同一时刻切换。
读值、副作用、权限与错误均在寄存器所属域一次决定。已产生的响应保留到握手。
`admin_work_write_enable`、维护请求、结果、失败位图和 DMA 的停机信号
在 core 内直接连接，保留现有的同拍冲突优先级。

1. **通道授权**。core 向 Work 域发布完整的通道号、owner 和 open。
   Work 域本地校验，在各自的 AR/AW 地址握手处锁定结果。关窗写成功时，
   Work 已禁止新地址。之前接受的地址和拆开的 W 仍须正常排空。
   关窗保留访存和 IRQ 的 owner。重新绑定前，使用者完成 Work 同步，
   固件等待 DMA reset 成功。新 owner 在 bus 和 Work 两处生效后才允许开窗。
2. **Context 发布**。固件写无效表项时只改 core 存储，写 valid 时以整项向
   bus 域提交。失效也需 bus 确认。更新未确认前不向固件返回成功，不暴露
   已完成状态，也不允许复用该项。保持读写查表独立，同拍查表与更新相撞时，
   该拍已出示的请求使用旧值。有效绑定仍须先完成 Drain 或 Abort 所要求的
   排空流程。Drain 或 Abort 成功只结束本次维护，不回收表项。
   正常运行中，只有固件在 Destroy 中完成 Drain、清除 valid 并收到确认后，
   才允许重新分配。
3. **访存**。[MemoryBindings](../../subsystem/src/memory/bindings.veryl)
   在 bus 域保存 owner 和 Context 副本，供 AR 和 AW 并行查找。每拍可分别接收一个
   AR 和一个 AW，不为每笔地址往返 core。反压期间各自保持首次决定，
   AW 与 W 的配对及后续响应继续由对应的总线端点负责。
4. **通知**。通道 IRQ 和 fatal 是 core 域电平。通道电平先在 core 按
   owner 路由，明确交给平台的时钟域。三个 doorbell 在目标域交付。
   跨域时使用有确认的事件传输，发送额度耗尽时反压发起写。
   不能对单拍脉冲直接做两级同步。控制内存配置同样要整组发布，
   在平台看到启用前保证其看到配套的地址空间。

### 停机与重启

core 接收停机请求，平台将请求保持到物理复位。各域锁存停机，分别封住新
请求并排空已出示的事务，再将本地完成电平送回 core。平台保持时钟和响应端可用。

- core 锁存停机后，尚未发起发布或本地提交的管理写返回错误。
  已经发起的发布继续交付并提交，响应和事件传输必须能独立于 CPU 执行结束。
- Work 和 Admin 域分别统计各自两个端口的义务。只有本域已看到停机，
  截止点前的 VALID、缺半笔的写、跨域请求和未取走的响应都清空，才能确认。
  运行中的瞬时空闲不能充当停机回执。
- DMA 继续用 `memory_stop` 和 `memory_drained`。bus 域必须保持旧身份，
  允许在途地址及 R/B 返回完成。core 等所有端口、发布、事件和 DMA 回执齐全，
  再锁存 `quiesce_ack`。CPU 自身和系统总线的排空由平台另行确认。
- 确认不依赖固件再执行一条指令，也不等待 Wait 条件变真。
  若总线不响应，保持未确认状态，由平台决定超时处置。

## 参考配置验收

[吞吐测试](../../verification/subsystem/README.md#managed-throughput)采用相同的双通道、
64 位 AXI4、1 GHz 总线及对齐的 16 KiB Copy。独立 DMA 和完整子系统都在每拍
读取 8 字节的同时写出 8 字节，持续复制带宽为 8 GB/s。两端有效载荷各占
2,048 拍，按描述符 AR 握手到 Fence 完成计为 2,113 拍。这个区间不包括
固件分配通道和软件写寄存器的时间。

在 0 和 3 个 Context 表项的配置下，分别让 PF 正常接收响应和延迟接收
另一个通道申请的门铃写响应。四组测量中的有效载荷均无气泡。
测试覆盖 PF 的 B 通道反压，不代表任意内存阻塞下都能维持满带宽。

[跨域检查](../../impl/subsystem/README.md)覆盖两种配置的完整参考顶层。
13 处跨域接口包含 DMA、管理寄存器、权限发布与停机回执。
两档映射后的最差建立时间裕量均为 0 ps，最小跨域预算裕量分别为
194.4 ps 和 197.4 ps。估算未计入 SRAM 本体的时序和面积。
布局布线后的时序、偏斜与同步器可靠性仍由集成方验收。

## 后续验收

- 单独分析管理逻辑的代码覆盖率和功能覆盖率，核对各个端口的停机边界。
- 扩展 AXI5、非默认 Function 和更大 Context 表的随机化集成回归。
  原子事务的两种返回次序目前只在上述绑定时钟的定向测试中覆盖。
