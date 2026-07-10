---
date: 2026-07-10
topic: targeted-cross-space-window-discovery
---

# 跨 Space 窗口发现改造（指定应用 + 实时扫描）

## Problem Frame

`option-tab2` 当前在 `Sources/OptionTabApp/AccessibilityWindowProvider.swift` 中仅通过 `kAXWindowsAttribute` 枚举窗口。macOS 14+ 上该属性**只返回当前 active Space 的窗口**，因此用户看不到位于其他 Space 的窗口（Chrome/Finder 等多窗口应用尤其明显）。

参考项目 `option-tab` 通过 `CGWindowListCopyWindowInfo` + `_AXUIElementCreateWithRemoteToken` brute-force + SkyLight 聚焦解决了该问题，但它是在**指定单个应用**的上下文中使用。`option-tab2` 需要在每次热键时扫描**所有应用**，如果直接照搬「每个应用 brute-force 1000 次」的方案，热键响应会非常卡顿。

本方案的目标：在保留跨 Space 发现能力的同时，把扫描范围限制到日常真正会多开窗口的**指定应用**，并大幅降低 brute-force 次数，使实时扫描在热键时足够快。

## Requirements

### 权限与降级
- R1. 应用启动时请求 Accessibility 权限，并在启动引导/首次启动时主动请求 Screen Recording 权限；启动引导中需向用户说明 Screen Recording 用途（用于获取其他 Space 窗口的完整标题）。未取得 Screen Recording 授权前，不得调用需要该权限的内容捕获接口；`CGWindowListCopyWindowInfo` 的元数据调用是否触发弹窗、返回字段是否受限，需在实现中实测。没有 Screen Recording 时回退到仅当前 Space + 最小化窗口。
- R2. 状态栏菜单提供「请求/打开 Screen Recording 设置」入口，并实时反映授权状态。

### 扫描策略
- R3. 热键触发时**实时**扫描窗口，但只扫描**目标应用列表（whitelist）**中的应用；不在列表中的应用不进入 CG 跨 Space 扫描流程。
- R4. 默认目标应用列表覆盖日常高频多窗口应用：Chrome、Safari、Finder、Edge、Firefox、Warp/Terminal 等（具体 bundle ID 在规划中确定）。
- R5. 对每个目标应用采用 **以 CG 为权威集合、AX brute-force 补元素** 的发现策略：
  - 前置条件：仅当已取得 Screen Recording 授权时执行以下跨 Space 步骤；未取得授权时按 R1 回退。
  1. 标准 AX 枚举（当前 Space），通过 `_AXUIElementGetWindow` 把每个 AX 元素映射到 `CGWindowID`；同时识别最小化窗口（优先读取 `kAXMinimizedAttribute`，`AXMinimizedWindows` 仅作为应用支持的补充）；
  2. `CGWindowListCopyWindowInfo(.optionAll, ...)` 按 `kCGWindowOwnerPID` 过滤并枚举该应用的所有顶层窗口（含其他 Space），得到 authoritative 窗口集合；
  3. 对 CG 集合中已有 `CGWindowID` 但缺少对应 AX 元素的窗口，使用 `_AXUIElementCreateWithRemoteToken` brute-force 尝试获取其 AX 元素，单个缺失窗口尝试上限 **100**，且单次热键总尝试数不超过 **500**（或整体发现阶段时间预算 **150 ms**），超限时停止并保留 CG-only 条目。
- R6. 以 `CGWindowID` 为权威键去重；过滤 ghost 窗口时，只保留 `CGWindowListCopyWindowInfo` 中同时满足 layer 为 0、alpha > 0、bounds 非空且面积合理的真实顶层窗口；无 Screen Recording 时退化为仅使用 AX 侧可用信息，不过滤或仅做轻量启发式过滤。

### 性能
- R7. 窗口发现必须在非 MainActor 的后台队列执行（不得阻塞主线程）；热键到 overlay 显示的延迟目标：10 次手工测试平均 < 300 ms，100 次自动化采样 P95 < 300 ms（在默认白名单全部启用且单个缺失窗口 brute-force 上限 100 的前提下）。
- R8. 允许对最近 500 ms 内的扫描结果做进程级缓存，以应对用户连续按热键的场景，但缓存不是必须依赖项。

### 聚焦
- R9. 聚焦前若窗口已最小化，先通过 AX `kAXMinimizedAttribute` 执行 deminimize；随后按以下优先级选择聚焦路径：
  - 有 AX 元素且带 `CGWindowID`：使用 SLPS + AX Raise 的 hybrid 路径实现跨 Space 聚焦；
  - 仅有 `CGWindowID` 但无 AX 元素（CG-only 兜底）：使用 SLPS-only 路径做跨 Space 聚焦；
  - 无 `CGWindowID` 的当前 Space 窗口：使用 AX-only 聚焦。

### UX / 范围
- R10. 非目标应用仍可用轻量 AX 枚举显示其当前 Space 的窗口（保持现有行为），但不进行跨 Space 扫描；`WindowSwitchingModel.visibleItems` 的「只显示 >1 个窗口的应用」过滤仅适用于非目标应用。目标应用即使只有 1 个窗口也应显示，以保证跨 Space 单窗口可被切换。
- R11. 状态栏菜单提供「跨 Space 扫描目标」子菜单，列出当前目标应用列表并支持直接移除；同时提供「将当前应用加入扫描目标」入口。列表变更即时生效，持久化可在后续迭代补充。

## Success Criteria
- Chrome 4 窗口场景（1 最小化、2 当前 Space、1 其他 Space）下，overlay 能列出全部 4 个窗口。
- 连续 10 次热键，在默认白名单全部启用且单个缺失窗口 brute-force 上限 100 的前提下，每次从按下到 overlay 显示的平均延迟 < 300 ms；自动化 100 次采样 P95 < 300 ms。
- Finder 多 tab 不会变成独立窗口条目。
- Screen Recording 被撤销后，应用仍能用当前 Space 窗口正常工作。
- 用户在使用默认白名单应用（浏览器/Finder/终端）切换多窗口时，感受不到明显卡顿，也不会感知到窗口遗漏。

## Scope Boundaries
- 不修改全局热键/Event Tap 的注册方式。
- 不引入沙盒或 App Store 兼容改造；改造后仍按当前非沙盒分发。
- 不实现完整的「偏好设置面板」；用户可通过状态栏菜单临时管理白名单，复杂配置 UI 延后。
- 不替换现有 `OptionTabCore` 的模型；仅在 `OptionTabApp` 层扩展 `RuntimeWindowItem` 携带 `cgWindowID` 和可选的 AX 元素。

## Key Decisions
- **指定应用白名单 vs 全应用扫描**：限制到高频多窗口应用后，避免对所有运行应用做跨 Space 扫描；默认白名单可包含 5 个以上应用，因此延迟目标从硬性的 <200 ms 放宽为 **10 次平均 < 300 ms / 100 次 P95 < 300 ms**，并设置单次热键 brute-force 总预算（500 次或 150 ms）防止最坏情况卡顿。
- **以 CG 为权威集合、AX brute-force 补元素**：`CGWindowListCopyWindowInfo` 提供跨 Space 的 authoritative 窗口集合；brute-force 只用来为当前 Space AX 看不到的窗口补 AX 元素，调用次数与“缺失窗口数”成正比，通常远小于 1000。
- **单个缺失窗口 brute-force 上限 100**：为每个缺失窗口尝试 100 个候选 AX ID；若仍找不到，则保留 CG-only 条目并用 SLPS-only 聚焦。
- **实时扫描 + 短缓存**：保证窗口列表新鲜度，同时通过 500 ms 缓存覆盖连击场景。
- **Screen Recording 可选**：没有该权限时回退到仅当前 Space + 最小化窗口；CG 跨 Space 数据缺失时，去重/ghost 过滤能力相应退化。
- **预填充白名单 + 状态栏轻量扩展**：默认白名单是预填充的初始列表（常见浏览器/Finder/终端），用户可通过状态栏菜单查看、移除已有条目或将当前 frontmost 应用加入扫描目标；复杂偏好设置面板延后，持久化可在后续迭代补充。

## Dependencies / Assumptions
- macOS 13+（与当前 `Package.swift` 最低版本一致）。
- 应用以非沙盒形式分发；使用私有 SPI（`_AXUIElementCreateWithRemoteToken`、SkyLight/SLPS 等）。其中 **SLPS** 指 SkyLight 私有 API（如 `_SLPSSetFrontProcessWithOptions`、`SLPSPostEventRecordTo`），用于跨 Space 窗口聚焦。
- Screen Recording 授权后，`CGWindowListCopyWindowInfo(.optionAll, ...)` 能返回完整的其他 Space 窗口信息（含标题）。未取得授权时可能返回受限元数据（windowID、ownerPID、bounds 等），需在实现中实测以确定回退策略。

## Outstanding Questions

### Resolve Before Planning
*已解决：*
- 默认白名单预填充为常见浏览器/Finder/终端，且全部保留；
- 非目标应用仍轻量显示其当前 Space 窗口；
- 用户可通过状态栏菜单查看、移除或添加扫描目标；
- Screen Recording 权限在启动引导时主动请求。

### Deferred to Planning
- [R1][Technical] 实测未取得 Screen Recording 授权时 `CGWindowListCopyWindowInfo` 是否触发弹窗、返回哪些字段，以确定回退策略是否可以放宽。
- [R4][Technical] 默认目标应用列表的具体 bundle ID（Chrome、Safari、Finder、Edge、Firefox、Warp/Terminal 等）及其命名来源。
- [R5][Technical] 单个缺失窗口 brute-force 上限 100 是否足够；是否需要按应用或按缺失窗口数动态调整；未找到 AX 元素时保留 CG-only 条目的策略。
- [R5][Technical] Screen Recording 授权状态的运行时监测机制（轮询频率/事件回调）及撤销后的立即降级行为。
- [R6][Technical] ghost 过滤在 Screen Recording 被拒绝时的退化策略（保留 vs 丢弃）。
- [R7][Technical] 延迟测量协议（起始/结束事件、硬件基线、缓存冷热、离群值处理）。
- [R9][Technical] hybrid 聚焦是否需要先验证 overlay 的 `canBecomeKey` 在 `orderOut` 前已释放；SLPS-only 聚焦的可靠性。

## Alternatives Considered
- **全应用 brute-force 1000**：能覆盖所有窗口，但热键延迟不可接受（已被排除）。
- **后台周期索引**：定时扫描所有应用并缓存，可降低热键延迟，但实现复杂且窗口列表可能陈旧；与「实时」需求冲突，暂不采用。
- **纯 CG 枚举 + 应用激活后再解析 AX**：无需 brute-force 私有 SPI，但跨 Space 聚焦后需要二次解析 AX，用户体验不够稳定；因此保留 brute-force 补 AX 元素。

## Next Steps

`Resolve Before Planning` 已清空，进入 `/ce:plan` 进行结构化实现规划。
