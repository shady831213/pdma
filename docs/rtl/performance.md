# DMA RTL 性能：稳态、任务延迟与内部切点

## 错位传输与整条任务的带宽

使用下文相同的双口配置，分别例化 1、2、8 个物理通道。每次由一个通道提交
16 KiB Copy 和 Fence。三种通道数下，表中的任务周期数逐项相同。
[错位测试](../../verification/dma/tests/dut/copy/unaligned_throughput.svh)
把源的起点放在 lane 1，把目的起点放在最后一个 lane。R/W 两列只计 payload
握手。任务耗时从描述符读到 Fence，吞吐按有效复制字节数除以该周期数。

| AXI 位宽 | R 拍 | W 拍 | 错位任务周期 | 错位 B/周期 | 对齐任务周期 |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 32 | 4101 | 4689 | 4774 | 3.43 | 4182 |
| 64 | 2053 | 2345 | 2409 | 6.80 | 2113 |
| 128 | 1029 | 1177 | 1243 | 13.18 | 1091 |
| 256 | 517 | 593 | 659 | 24.86 | 579 |
| 512 | 261 | 297 | 365 | 44.89 | 325 |

读写两侧分别计算起始位置和拍数。读侧必须精确结束，短尾部可能需要窄读。
写侧需要额外的部分拍，因为相邻行独立持有和重试，不能把两行合并成一个写事务。
从 32 位增至 512 位，这个错位场景的整条任务吞吐提高约 13.1 倍。
这组结果只覆盖指定的错位模式和零附加延迟，不能代表所有 offset 和存储延迟。

12 月 16 日的 8 通道 × 512 位[映射时序复核](../../verification/dma/results.md#mapped-timing-and-area-with-byte-realignment)
在 core 和 bus 均为 1 GHz 的约束下通过。该配置的错位任务用时 365 拍，
按目标频率折算为 44.89 GB/s。综合只计入 RAM 端口负载，实际带宽还需结合
SRAM 时序、布线和外部存储系统验证。

12 月 18 日引入公共槽位接口后，双口 8 通道 × 512 位的[原始版本](../../verification/dma/results.md#managed-eight-channel-512-bit-setup)
在多轮优化后仍差 4.9 ps。12 月 23 日复核的版本把每通道的长度上限计算移到通道选择之前，
读传输尺寸选择和地址推进仍然共享。两版都经过相同的三轮优化后，核心最差裕量
由 −26.5 ps 提高到 +1.3 ps，总线为 0.0 ps，详见[同条件对比](../../verification/dma/results.md#wide-copy-window-timing)。
15 档配置的 105 个周期测量值和 158 组错位传输记录均保持不变。

与 `030fc85d` 的测量基线相比，15 档配置的对齐短任务、长任务、连续流、SG 和
两个种子的全通道批量共 90 个周期数逐项相同。[带宽回归](../../verification/dma/README.md#copy-bandwidth-matrix)
分别检查对齐和错位任务，保留对齐连续流每增加一拍传输一个完整总线字的要求。

### 不同起点的影响

双通道配置额外跑了 158 组 16 KiB Copy，仍按描述符到 Fence 的时间计算。
保持生产 RTL 快照不变，在独立测试台里只替换源和目的的起始 lane。
对每个字节宽度 `W`，遍历 `(i, (3*i+1) % W)`，再补
`(0,W-1)`、`(W-1,0)`、`(W-1,W-1)`、`(1,1)`、`(W-1,1)`、
`(W/2,W/2+1)`、`(W/2+1,W/2)` 和 `(1,W-1)`，重复组合只测一次。
这覆盖了两端各自所有 lane。组合没有穷举，结果不计入正式覆盖数据库。

| AXI 位宽 | 组合数 | 最短至最长周期 | 实测有效 B/周期 |
| ---: | ---: | ---: | ---: |
| 32 | 10 | 4,183–4,784 | 3.42–3.92 |
| 64 | 15 | 2,114–2,426 | 6.75–7.75 |
| 128 | 23 | 1,092–1,309 | 12.52–15.00 |
| 256 | 39 | 580–765 | 21.42–28.25 |
| 512 | 71 | 326–483 | 33.92–50.26 |

512 位时，`(1,1)` 只需 33 行。`(32,33)` 的目的端每次先到达 4 KiB
边界，最后一段可用空间为 63 字节。为避免越界读取，源端要用
32、16、8、4、2、1 字节的传输逐步收尾。这一组合用了 65 行、281 个 R 拍、
317 个 W 拍。每行都有独立的发射、回执和释放开销。所有组合的 R/W 拍数和
行回执数均与按字节地址独立计算的结果相符。

## 2026-12-15 位宽扩展与有效 Copy 带宽

使用 [Work/Admin 配置](../../rtl/profiles/managed-8ch-512.json)，两侧寄存器均为
64 位，AXI5，每通道 8 个 slot，每 burst 最多 8 拍，读写各 8 笔 outstanding。
core 和 bus 等频、相位独立，目标周期 1 ns，VIP 零附加延迟。下表固定 8 个
物理 channel，先只在一个 channel 上发命令，再让 8 个 channel 各提交一份
16 KiB Copy 和 Fence。每个字节只计一次。读写流量相加会高估复制带宽。

| AXI 位宽 | 64 B 拍数 | 16 KiB 拍数 | 64 KiB 拍数 | 16 KiB SG 拍数 | 每增加一拍复制的字节数¹ | 64 KiB B/拍 | 8 路整批拍数² | 8 路整批 B/拍 |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 32 | 102 | 4,182 | 16,470 | 4,893 | 4 | 3.98 | 33,564 | 3.91 |
| 64 | 73 | 2,113 | 8,257 | 2,512 | 8 | 7.94 | 16,988 | 7.72 |
| 128 | 67 | 1,091 | 4,163 | 1,515 | 16 | 15.74 | 8,805 | 14.89 |
| 256 | 63 | 579 | 2,115 | 1,003 | 32 | 30.99 | 4,709 | 27.83 |
| 512 | 63 | 325 | 1,093 | 750 | 64 | 59.96 | 2,677 | 48.96 |

1. 对齐 linear Copy 从首次描述符 AR 到 Fence B 的增量速率为
   `(65536 - 16384) / (cycles_64K - cycles_16K)`。两个长度共用启动和收尾成本。
   另逐拍检查实际传输宽度、写字节使能和 payload 区间的空拍。该速率适用于
   持续数据流。短任务主要受固定开销限制，例如 256 和 512 位的 64 B 任务均用 63 拍。
2. 整批从最早的描述符 AR 到最后一次 Fence B。取 seed 19、41 中较慢的一次，
   32 位的另一笔为 33,563 拍，其余宽度两次相同。单任务用 seed 19。
   这里的 B/拍在 1 GHz 时数值等于十进制 GB/s。[综合复查](../../verification/dma/results.md#mapped-timing-and-area-with-independent-requests)
   覆盖了表中的 8 通道 × 512 位配置。8 通道 × 64 位的双口综合使用 32 位寄存器，
   与表中固定的 64 位寄存器不同。位宽曲线来自仿真，实际平台还受 SRAM 时序、
   布线、存储延迟和读写流量是否共享物理带宽等条件限制。

同一宽度下，1、2、8 个物理 channel 的单路测试拍数相同。各通道同时提交时，
下表按参与通道数累计有效字节，除以整批时间。命令级仲裁共享一套执行资源。

| 每路 16 KiB，整批 B/拍 | 32 位 | 64 位 | 128 位 | 256 位 | 512 位 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1 路 | 3.92 | 7.75 | 15.02 | 28.30 | 50.41 |
| 2 路 | 3.91 | 7.73 | 14.94 | 28.03 | 49.57 |
| 8 路 | 3.91 | 7.72 | 14.89 | 27.83 | 48.96 |

256 位扩到 512 位时，单路 64 KiB 和 8 路整批的有效速率分别达到原来的
1.94 倍和 1.76 倍。整批中每 16 KiB 还要付出一次
命令交接和 Fence 的成本。以 64 位对照，8 路共 16,988 拍，其中 16,384 拍传输
payload，192 拍读描述符，412 拍没有 R 握手。每次交接间隔 37 拍。

### 8 通道 × 512 位的 2,677 拍花在哪里

以第一笔描述符 AR 为第 0 拍，到最后一笔 Fence B 为止，按 R 通道观察 seed 19。
2,048 拍是 payload。另有 192 拍传输描述符，437 拍没有 R 握手。两种等价的
分解只能选一种相加，不能把重叠的读写或元数据开销重复扣除。

| 区间 | 拍数 | 观察 |
| --- | ---: | --- |
| 首个 payload R 之前 | 30 | 包含首通道 Copy 和 Fence 的 24 拍描述符 |
| 8 条命令的 payload R | 2,048 | 8 × 256 个满宽 beat |
| 传输期间的其他 channel 描述符 R | 168 | 7 × 2 条 × 12 拍，均在第一条 Copy 的读区间 |
| 相邻 Copy 的间隔 | 273 | 7 × 39 拍，期间包括旧写排空、换主及下条命令的启动 |
| 最后一个 payload R 之后 | 158 | 末尾写排空与 8 条 Fence，终点为最后的 Fence B |

第一条 Copy 的最后一个 R 在第 453 拍，最后一个 W 在 474，B 在 475。
core 收到末笔写回执后才交接执行权，下一条命令在第 492 拍发出 AR，第 493 拍收到 R。
两个 R 之间有 39 拍没有 payload。该间隔出现在命令边界，长命令内部不会每个 burst
重复付出这个代价。预取把后续描述符的延迟部分隐藏在当前 Copy 内，但取指仍按最多
8 B/拍读取 96 B 的 descriptor，扩宽 payload 总线不会同比缩短这部分开销。

### 分离读写请求的作用

原共用执行队列在 8 × 512、seed 19 遇到读 tracker 耗尽。一个不能出队的读挡住了
已有数据的写。首通道 WREADY 持续有效，256 拍都写满字节，写区间却有 150 个
间隔拍，超过同时观测到的 144 拍竞争读。该次在校验失败时停止，没有整批时间。
分流后，256 个 payload burst 从最后一个 R 到首个 W 都是 14 拍，原先最长 20 拍。
首通道读写区间现在各有 168 拍间隔，全部可由实际观察到的其他描述符读解释。
另用 seed 41 做完整对照，改前、改后均为 2,677 拍。分流解决了局部阻塞，
没有加快这批任务。以后的优化应分别检查命令间排空成本和描述符读取效率。

复现见[带宽矩阵](../../verification/dma/README.md#copy-bandwidth-matrix)。

## 2026-12-14 宽口读返回和写数据流水

以下均为 Work/Admin 双口配置，单个通道提交对齐 Copy 和 Fence。零延迟 VIP
使用目标时钟、无抖动、seed 19，每通道 8 个 burst 槽，读写各 8 笔 outstanding。
任务延迟从首笔描述符 AR 到 Fence B。读写区间只统计 16 KiB Copy 的 payload。

| 通道 × 内存位宽 | 新增寄存位置 | 读区间（拍） | 写区间（拍） | 16 KiB 任务（拍） | 64 B 任务（拍） |
| --- | --- | ---: | ---: | ---: | ---: |
| 8 × 64 | 无 | 2,048 | 2,048 | 2,113 | 73 |
| 3 × 128 | 无 | 1,024 | 1,024 | 1,089 | 65 |
| 3 × 128 | R 查表后 | 1,024 | 1,024 | 1,091 | 67 |
| 8 × 512 | 无 | 256 | 256 | 321 | 59 |
| 8 × 512 | R 查表后 | 256 | 256 | 323 | 61 |
| 8 × 512 | R 查表后、W 输出前 | 256 | 256 | 325 | 63 |

各组的读、写区间均每拍传送一个 beat。3 × 128 的基线取自 12 月 11 日同配置回归。
最后三行使用相同的 [8 × 512 配置](../../rtl/profiles/managed-8ch-512.json)。
W 输出前增加寄存后，32 个 burst 从最后一拍 R 到第一拍 W 的间隔均从 13 拍
变为 14 拍。稳态读写各为 64 B/拍，计入取描述符和 Fence 后，
16 KiB 任务平均为 50.4 B/拍。两处寄存合计使两种长度的任务都增加 4 拍，
额外开销没有随 burst 数量线性增长。
这些周期数来自仿真，实际可达频率需要独立的时序检查。

## 2026-11-25 Write、Fill 与 Timestamp

零延迟 VIP、seed 19、64-bit 内存总线和每通道 8 个 burst 槽。表中的任务延迟从第一笔描述符 AR 到后继 Fence 的 B 回执；稳态带宽只统计 payload 握手。2、8 通道实例分别运行同一负载。

| 工作负载 | 实例通道数 | 读 beat | 写 beat | 写区间周期 | 描述符到 Fence（bus 周期） |
| --- | ---: | ---: | ---: | ---: | ---: |
| 单通道 16 KiB 对齐 Fill | 2 / 8 | 0 | 2048 | 2048 | 2094 |
| 单通道 16 KiB 对齐 Copy | 2 / 8 | 2048 | 2048 | 2048 | 2113 |

两例写带宽均为 8 B/bus cycle，Fill 只产生描述符读。多通道同时提交原有 Copy 负载时，2 通道 32 KiB batch 为 4238 周期，8 通道 128 KiB batch 为 16988 周期，均与上次匹配配置和种子的测量相同。

## 2026-11-20 每通道预取候选版

使用相同的 64-bit 内存接口、每通道 8 个 Copy row、两个方向各 8 笔 outstanding、零延迟 VIP 和 seed 19。默认每通道预留两个描述符行。下表给出第一笔描述符 AR 到最后一笔 Fence B 的 bus 周期数。

| 工作负载 | 11 月 19 日基线 | 每通道预取 |
| --- | ---: | ---: |
| 单通道活跃，16 KiB Copy + Fence | 2161 | 2113 |
| 单通道活跃，64 B Copy + Fence | 121 | 73 |
| 同通道预发布四组 64 B Copy + Fence | 526 | 285 |
| 两个通道各 16 KiB Copy + Fence | 4336 | 4238 |
| 八个通道各 16 KiB Copy + Fence | 17386 | 16988 |

单通道活跃、16 KiB 对齐 Copy 的 R 与 W 各用 2048 拍传完 2048 个 beat，core/bus 频率比 1:1 和 1:2 都满足这一条件。多通道同时提交时，第一个 Copy 的区间内，另外一个通道的两个描述符占用 24 个 R beat，另外七个通道占用 168 个。VIP 按实际握手和 ID 逐拍计数。两种配置的 R 都没有未解释的空拍，W 相对连续 payload 的总间隔也没有超过这些实测的竞争读周期。任务级时长包含实际竞争时间。

保持两通道配置，把每通道预取深度降到 1，四组短任务耗时 325 拍。在单通道活跃、等频的长 Copy 中出现 4 拍 R 间隔和 5 拍 W 间隔，该配置未通过零气泡验收。后继 Fence 的描述符必须等待前一行释放，这也是选择默认深度 2 的依据。

## 历史测量

日期：2026-11-16。对象为当时的 1..8-channel 共享 Copy/Fence 切片；硬件行为基线
`8365c8c1`，共享 cells/工具迁移后的生成结果已核对等价。这里是 RTL/VIP 仿真结果，
不是 Rust modeling 的运行速度，也不是已制造芯片的测量。
[2026-11-12 throughput review](throughput-review.md) 的 120/2160-cycle 数字属于较早
单 channel 实现；下面的 121/2161-cycle 数字对应当时的多 channel RTL。

2026-11-18 复核：控制面/执行/传输拆分及参数化后的默认 2、8-channel profile，
在相同的总线宽度、容量、时钟、seed=19 和 VIP 设置下重新运行上述场景，结果保持一致：
16KiB 为 2161 cycles、64B 为 121 cycles、四任务 batch 为 526 cycles，
两种 channel 数的全局 batch 分别为 4336/17386 cycles。读写 payload 均无空泡。
8-channel 内部观测的跨域延迟和两周期 grant→issue 也未变化。验证范围及新的
实现资格状态见 [本轮结果](../../verification/dma/results.md)；这些测量不能外推为
不同数据宽度、slot/credit/FIFO 容量下的性能保证。下面保留原测量定义与明细。
本轮八个种子中，8-channel 全局 batch 的观测范围为 17386..17398 cycles；
17386 是上述匹配种子的比较值，不是所有随机地址与相位下的固定延迟合同。

2026-11-19 在 `9500c28c` 上复测默认 2、8 通道的对齐 16KiB Copy。
两种配置的读、写各在 2048 周期内传完 2048 个 beat，从 descriptor 到 Fence
均为 2161 周期。另在单通道、单 slot、256-beat 上限的配置完成一次 2KiB Copy，
观察到一个完整读 burst 和一个完整写 burst；该用例只测量 burst 内带宽。

## 测量配置与边界

* 本轮新编译 2、8-channel 配置，seed=19；每个配置分别执行 long、short、batch、
  half-core ratio、multichannel throughput 和 observer-disabled 正常场景。
* 目标时钟：reg 500MHz，core/bus 各 1GHz；保持独立相位、jitter=0。ratio 场景仅将
  core 降为 500MHz。实现仍是三个异步域，不假定同频等于同步。
* memory VIP：持续 READY、最小合法响应延迟、32 项外部 outstanding 容量。
  “zero-delay”不等于 AXI 请求发出的同一组合周期必须返回响应。
* payload 为双方对齐的 Linear Copy；独立 source/destination buffer。每笔 Copy
  后有一个 Fence，任务 checker 检查 Fence 到来时内存和身份均正确。
* 普通吞吐场景要求 payload 区间读/写各 **零 bubble**，没有为此次测量调宽门槛。
* 本轮没有更改 DUT、重跑综合或声称新的 PPA signoff；只增加可关闭的被动时序观测。

数据由 [VIP performance callback](../../verification/dma/env/coverage/performance.svh)
和 [可选内部 observer](../../verification/dma/env/coverage/pipeline_timing.sv) 获得。
观察者不驱动 ready、寄存器、memory 或 completion，不改变 DUT 调度。没有
`+PDMA_INTERNAL_TIMING` 时，它的两个 initial 进程直接结束，没有逐周期采样成本。

## 1. 先定义指标

| 指标 | 起止点 | 含什么、不含什么 |
| --- | --- | --- |
| payload 吞吐 | 第一个到最后一个实际 R/W beat，跨度加 1 cycle | 区间内所有空泡；不含启动和收尾 |
| descriptor→Fence | Copy 首笔 descriptor AR 握手 → 后继 Fence 写 transaction 完成 | Copy/Fence fetch、CDC、命令/数据执行、收尾、可能的其它 channel 调度 |
| submission→Fence | 软件发布当前任务 → Fence transaction 完成 | 还包含 MMIO 及调度等待；不等于 host 轮询最终读到结果的时间 |
| batch 吞吐 | 第一条 Copy 首 descriptor → 最后一条 Fence 完成 | 包含命令边界开销；分子只算 Copy payload |
| same-burst R→W | 该 burst 最后 R beat → 对应第一 W beat | 数据返回、共享处理、再次跨域和写 endpoint；允许其它 burst 并行 |
| core request roundtrip | core 请求 FIFO 接收 → core 消费对应 receipt | 含队列等待、外部服务和返回，不是一个纯组合逻辑延迟 |

外部 64-bit data port 每方向峰值为 8 B/bus-cycle。1GHz 时对应 **8 GB/s Copy
payload**；同时读和写合计的总线数据流量可以是 16 GB/s，但不能称作 16 GB/s
有效 Copy 带宽。这里 GB 为十进制，KiB 为 1024B。

## 2. 单 channel 活跃：稳态很好，短任务仍有明显固定成本

在 2-channel 和 8-channel DUT 上只使用一个 channel，本轮测量相同：

| 场景 | 每方向 payload beats/span | payload bubbles | descriptor→Fence | 有效 Copy 带宽，包含该区间开销 |
| --- | --- | --- | --- | --- |
| 16KiB，core/bus 1GHz | 2048 / 2048 cycles | 0 / 0 | 2161 bus cycles = 2161ns | 16384/2161 = **7.582 GB/s** |
| 64B，core/bus 1GHz | 8 / 8 cycles | 0 / 0 | 121 bus cycles = 121ns | 64/121 = **0.529 GB/s** |
| 16KiB，core 500MHz、bus 1GHz | 2048 / 2048 cycles | 0 / 0 | 2202 bus cycles = 2202ns | 16384/2202 = **7.441 GB/s** |
| 同 channel 预发布 4×64B Copy/Fence | 每个 payload 仍为 8/8 | 各 0 / 0 | 第一 descriptor→最后 Fence：526 cycles | 256/526 = **0.487 GB/s** |

16KiB 和 64B 两个同频单任务分别有 `2161-2048=113`、`121-8=113` cycles 的区间
开销。这是当前输入/时钟/平台下的测量关系，不是所有地址/负载下的常数合同。
其来源包含两条 96B descriptor 的 fetch、grant/address/decode 切点、跨域、payload
收尾和 Fence；不能把全部 113 cycles 都归给仲裁。

四任务 batch 刻意在 channel disabled 时预发布，再一次 enable，避免软件逐条
MMIO 供给不足污染命令边界数据。`526 - 4*121 = 42` cycles 是这些单任务区间之间
额外的总边界时间。单个 payload 没空泡，不代表连续小任务可以不付出启动/收尾成本。

## 3. 多 channel：共享的是同一份带宽，Fence 也参加仲裁

每个 channel 各发 16KiB Copy + Fence：2-channel 共 32KiB，8-channel 共 128KiB。
每个 Copy 自己的 payload 仍为 8 B/cycle、零空泡，但整个命令的 grant 不在 burst
之间轮换，Fence 是后继独立命令。因此 A 的 Copy 做完后可能先执行 B 的 Copy，
再轮到 A 的 Fence；不能把 Fence 延迟完全解释成 A 的数据仍未写完。

| 配置 | 各 channel 的 descriptor→Fence，bus cycles，按 channel 顺序 |
| --- | --- |
| 2 | 4283，2214 |
| 8 | 17015，14946，12877，10808，8739，6670，4601，2532 |

新加的 whole-batch 汇总直接取所有 metrics 的最早 descriptor 时间和最晚 Fence
时间，不以某个 channel 的窗口冒充全局窗口：

| 配置 | 总 Copy payload | 首 descriptor→末 Fence | aggregate 有效 Copy 带宽 |
| --- | --- | --- | --- |
| 2 channels | 32768B | 4336ns | **7.557 GB/s** |
| 8 channels | 131072B | 17386ns | **7.539 GB/s** |

以上不是每 channel 各有这份带宽；它是所有 channel 共用 master 的总有效速率。

后入选 channel 的起算点更晚，故这列不能直接作 channel 公平性比较；应结合共同
提交起点和 whole-batch 结束点。最早 channel 的 Fence 约 17µs 并不与 payload
8GB/s 矛盾：它在等待本轮其它命令及自己的后继 Fence 授权。

仲裁只有 command-boundary RR，没有抢占/time slice，也不承诺任意外部 stall 下
有界 latency。共享请求 FIFO 的 head-of-line、同 ID 响应顺序还会产生其它排队影响。

## 4. 内部 latency 的实际测量

内部 observer 按 `(channel,slot)` 匹配请求和回执，先处理 terminal receipt，再处理
同边沿 slot 复用，避免把 R→W 直通误认为同一请求尚未结束。它检查未拥有的回执、
重复返回、提前复用以及仿真结束时未归还的请求；统计本身不代替任务/协议 checker。

下表为同频 16KiB 单活跃 channel；2/8 配置结果一致。

| 区间 | 实测 min / mean / max | 样本与解释 |
| --- | --- | --- |
| grant latch → 首 control issue | 2 / 2 / 2 ns，即 2 core cycles | Copy、Fence 各一次；包括 Idle 地址保存切点 |
| window 接收 start → 首 payload issue | 2 / 2 / 2 ns，即 2 core cycles | 1 次；初始化后 allocate，再 issue |
| core issue → bus endpoint 接收 | 4.180 / 4.180 / 4.180 ns | 各类请求；含 request FIFO 跨域及其输出，不含后续 AW/W 队列服务 |
| receipt 入返回 FIFO → core 消费 | 4.820 / 4.820 / 4.820 ns | 各类回执；不含前面的 reader/writer slice 和 merge slice |
| control read roundtrip | 15 / 17 / 19 ns | 4 次：两条 descriptor，各 64B+32B 两段 |
| control write roundtrip | 13 / 13 / 13 ns | Fence 一次 |
| payload read roundtrip | 19 / 43.016 / 68 ns | 256 次；burst 在有序 R lane 排队，故不是固定 19ns |
| payload write roundtrip | 20 / 20 / 20 ns | 256 次；本场景没有额外写排队 |
| last R → first W，同一个 burst | 12 / 12 / 12 bus cycles | VIP 独立观测全部 256 个 burst |

只有 64B 的单 burst 时，payload read roundtrip 为 19ns、write 为 20ns；不出现长任务
填充 window 时的 68ns 读排队。这个差异正说明“通路固定延迟”和“请求响应时间”
不能混为一谈。roundtrip 也不能简单相加成为任务时间，因为许多请求重叠执行。

core 降为 500MHz 时，同一 observer 的结果：

| 区间 | min / mean / max，ns |
| --- | --- |
| grant → first issue；window start → first issue | 两者均 4 / 4 / 4，即仍为 2 core cycles |
| core issue → endpoint | 5.019 / 5.019 / 5.019 |
| 返回 FIFO → core，control 与 payload read | 8.981 / 8.981 / 8.981 |
| 返回 FIFO → core，payload write | 7.981 / 9.958 / 9.981 |
| control read roundtrip | 20 / 22 / 24 |
| control write roundtrip | 18 / 18 / 18 |
| payload read roundtrip | 24 / 36.281 / 66 |
| payload write roundtrip | 24 / 25.977 / 26 |

这些小数包含指定异步相位与接收边沿取整。两级同步器不等于完整 FIFO 通路只有
两个周期：指针可见性、输出寄存器、valid/ready 接收也在路径上。其它时钟比、
jitter、FIFO 占用和外部背压必须重新测量，不能外推这里的 min/max 为体系结构界限。

## 5. 对性能的判断与尚未覆盖范围

当前长且对齐的 Copy 已能持续填满普通 64-bit 总线；在这类 profile 下，继续减少
payload 内部逻辑延迟不一定增加稳态带宽。更明显的成本在：

1. 小任务固定成本：每个 Copy/Fence 都要抓取完整 96B descriptor，且控制访问串行。
2. 命令级授权：长命令保持 engine，增加 peer 与后继 Fence 的等待。
3. 该次测量早于错位数据重排。新通路的读写拍数可不同，需单独测量有效字节和整条任务耗时，见[行分段](microarchitecture.md#61-分段与-row-分配)。
4. 有限窗口及共享队头：外部长延迟、方向背压可能使 8 行保留窗口或 FIFO 不足以持续供给。

这次没有测得随机/最坏平台延迟下的完整性能曲面、unmatched alignment 的性能基线，
也没有延迟 SLA。每个 channel 的 row 配额不代表外部独立带宽。错误/park/reset 场景
的正确性已另外验证，不能把上述 zero-delay latency 用作它们的超时界限。

既有控制预算综合在目标时钟达到最差 setup slack 0ps，即无额外整体余量；该结果
不包含真实 SRAM intrinsic timing、布线/时钟树、MTBF 或实际 workload 功耗。RTL
吞吐无 bubble 与物理时序签核是两件事。

## 6. 复现

工具配置使用受信任的私有环境文件；部署路径和原始商业工具报告不进入公共仓库。
例如生成 8 通道 immutable snapshot 后：

```sh
PDMA_CHANNEL_COUNT=8 bash rtl/flow/snapshot.sh "$snapshot"
bash verification/dma/flow/compile.sh "$snapshot" "$build"
bash verification/dma/flow/run.sh "$build" "$run" pdma_zero_delay_long_test 19 +PDMA_INTERNAL_TIMING
```

short、batch、ratio 分别使用 `pdma_zero_delay_short_test`、
`pdma_zero_delay_batch_test`、`pdma_zero_delay_ratio_test`；多 channel 使用
`pdma_multichannel_throughput_test`。输出目录必须新建；各 case 可独立并行。

VIP 输出 `COPY_THROUGHPUT`、`COPY_END_TO_END`、`COPY_HANDOFF`、`COPY_BATCH`，
多 channel 汇总输出 `COPY_MULTI_BATCH`；内部 observer 输出 `PDMA_INTERNAL_TIMING`。
普通运行省略 plusarg，保持原有任务检查而不启用内部采样。
