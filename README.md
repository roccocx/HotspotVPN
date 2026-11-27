# 热点 VPN 共享 · Hotspot VPN Share

让连接手机热点的设备，自动经手机本机的 VPN 隧道出网——客户端零配置，连上热点就是隧道出口。

Share your phone's VPN tunnel with hotspot clients. Devices that join the hotspot automatically exit through the tunnel — zero configuration on the client side.

## 它解决什么问题

安卓原生热点**默认绕开 VPN**：热点客户端的流量被系统直接转发到上行接口（移动数据/WiFi），不进 VPN 的 TUN。更麻烦的是安卓 12 起，热点转发走 Tethering 模块的 **TC/eBPF 快速通道**，数据包在 TC 层就被直接转发，连 IP 路由栈都不进——只改路由表/iptables 的老办法在新框架上全部失效。这也是当年一批同类软件陆续死亡的原因：把某个时代的参数和路径写死，框架一变就全废。

本模块的应对是两条：

1. **摘除 BPF 快速转发**：热点开启后，把热点接口入方向的 `tether_upstream` BPF 程序摘掉，流量回落到经典转发路径。
2. **全部参数运行时探测、零硬编码**：热点接口名、热点网段、VPN 的 TUN 接口与路由表，全部在生效那一刻现查——系统自带的 tethering 路由规则就是现成的探测信号。各厂商、各版本怎么漂移都跟得上。

流量进入 TUN 之后由你自己的 VPN 客户端（sing-box、Clash、WireGuard 等）按其配置出网，本模块不关心隧道那一端。

## 环境要求

- 已 Root：KernelSU / Magisk / APatch 任一
- 安卓 10–16（BPF 摘除逻辑针对安卓 12+；更早版本无此快速通道，自动跳过）
- 任意 TUN 形态的 VPN 正在运行（sing-box / Clash / v2rayNG / WireGuard 等）
- 无 Root 不可用——这是系统机制决定的前提，不是功能取舍

## 工作方式

模块装好后无需任何操作，看门狗每 3 秒巡查一次：

- **热点开启** → 探测热点接口与网段 → 摘除其 BPF 转发程序 → 加策略路由（热点入接口 → 查 TUN 路由表，优先级压过系统自带规则）→ 放行 FORWARD 双向 → 对热点网段做 MASQUERADE → 按设置处理 IPv6
- **生效期间** → 每轮自检，规则被系统改动或 BPF 被重挂会自动修复
- **热点关闭** → 按生效时记录的参数逐条撤除规则，不留残留

## IPv6 说明

热点客户端通常会从上行网络拿到 IPv6 地址，其 IPv6 流量会绕开 IPv4 隧道直连。默认设置为**拦截**：丢弃热点接口的 IPv6 转发，客户端靠 Happy Eyeballs 自动回落到走隧道的 IPv4，不影响使用。WebUI 里可改为不处理（例如你的隧道本身完整支持 IPv6 时）。

## 使用

1. 在 Root 管理器里刷入模块 zip，重启（临时 Root 设备在下一次 Root 会话加载时生效）
2. 正常开 VPN、开热点即可，什么都不用点
3. 可选：模块 WebUI 查看实时状态（热点接口、网段、TUN、BPF 状态、规则是否生效），以及开关功能、切换 IPv6 模式

## 已测环境

| 设备 | 系统 | Root | VPN 客户端 |
|---|---|---|---|
| Redmi Turbo 3 | HyperOS（安卓 16） | KernelSU 3.3.1（LKM 临时 Root） | sing-box (SFA) |

欢迎在 Issues 里补充其他机型的实测结果。个别机型若热点硬件卸载无法关闭（流量不过 CPU），则本方案无解，会列入不支持清单。

## 许可

MIT

---

## English summary

Android tethering bypasses the phone's VPN by design, and since Android 12 the tethering fast path lives in TC/eBPF programs that never touch the IP routing stack — which is why route/iptables tricks from older tools silently stopped working.

This root module (KernelSU / Magisk / APatch) fixes both layers:

1. It detaches the `tether_upstream` BPF programs from the hotspot interface so client traffic falls back to the classic forwarding path.
2. It detects everything at runtime — hotspot interface, hotspot subnet, the VPN's TUN interface and routing table (the system's own tethering rule is the detection signal) — then policy-routes client traffic into the TUN table, opens FORWARD both ways, and MASQUERADEs the hotspot subnet.

A watchdog re-checks every 3 seconds, self-heals if the system re-attaches BPF or drops a rule, and removes everything when the hotspot turns off. IPv6 forwarding from the hotspot is dropped by default to prevent bypass leaks (clients fall back to tunneled IPv4); this can be changed in the WebUI.

Requires root and any TUN-based VPN app. Tested on Redmi Turbo 3 / HyperOS (Android 16) / KernelSU + sing-box. MIT license.
