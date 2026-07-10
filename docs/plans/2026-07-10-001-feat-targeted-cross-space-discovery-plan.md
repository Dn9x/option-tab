---
title: "feat: Targeted cross-Space window discovery"
type: feat
status: completed
date: 2026-07-10
origin: docs/brainstorms/targeted-cross-space-window-discovery-requirements.md
---

# feat: Targeted cross-Space window discovery

## Overview

Replace the current `AccessibilityWindowProvider` (which only sees windows on the active Space) with a targeted cross-Space discovery pipeline. Only a configurable whitelist of multi-window applications — browsers, Finder, terminals — receives the expensive CG + AX brute-force discovery path; every other app keeps the lightweight current-Space AX enumeration. The work also adds Screen Recording onboarding and monitoring, a hybrid SLPS + AX raise path for cross-Space focus, a status-bar whitelist menu, and whitelist-aware filtering in the switching model.

## Problem Frame

On macOS 14+, `kAXWindowsAttribute` returns only the windows on the active Space. `option-tab2` currently relies on that attribute, so users cannot see or switch to windows that live on other Spaces (e.g., a Chrome window on a second Space). The reference project `option-tab` solves this with `CGWindowListCopyWindowInfo` + `_AXUIElementCreateWithRemoteToken` brute-force + SkyLight/SLPS focusing, but it scans a single application at a time. `option-tab2` scans all running apps on every hotkey; copying the reference design verbatim would be too slow.

The agreed direction (see origin doc) is therefore:

- Scan only a whitelist of applications that users actually multi-window.
- Use `CGWindowListCopyWindowInfo` as the authoritative window set and brute-force AX only for the windows that AX cannot already see.
- Cap brute-force attempts and enforce a time budget so a hotkey cannot hang.
- Degrade gracefully when Screen Recording is denied.

## Requirements Trace

- **R1, R2** — Permissions and menu state: request Screen Recording at launch, poll both Accessibility and Screen Recording state, and expose status/menu actions.
- **R3, R4, R11** — Whitelist: default list of target apps, status-bar menu to view/remove/add targets, changes take effect on the next scan.
- **R5, R6, R8** — Discovery: CG authoritative set, AX brute-force only for missing windows (≤100 per missing window, ≤500 total or 150 ms per hotkey), 500 ms brute-force cache, ghost filtering, dedup by `CGWindowID`.
- **R7** — Performance: discovery runs off the main thread; target is <300 ms average/P95 from hotkey to overlay.
- **R9** — Focus: deminimize via AX; hybrid SLPS + AX raise when both identifiers are present; SLPS-only fallback for CG-only entries; AX-only fallback for current-Space AX-only entries.
- **R10** — Filtering: target apps are shown even with a single window; non-target apps keep the existing “only if >1 window” filter.
- **Success Criteria** — Chrome 4-window scenario (1 minimized, 2 current Space, 1 other Space) lists all four; latency target; Finder tabs do not become separate entries (see Unit 2 `realCGWindowIDs` / `kAXStandardWindowSubrole` filtering and Unit 4 test scenarios); Screen Recording revocation degrades cleanly.

## Requirements

The following requirements are carried forward from the origin document. They are restated here so the plan can be read without opening the requirements doc.

- **R1.** The app must request Accessibility permission at launch and actively request Screen Recording permission during first-launch onboarding. Until Screen Recording is granted, the app must not call content-capture APIs; it falls back to current-Space + minimized windows.
- **R2.** The status-bar menu must expose a “Request / Open Screen Recording Settings” entry and reflect live authorization state.
- **R3.** A default whitelist of target applications must be provided.
- **R4.** The whitelist must cover common multi-window apps (Chrome, Safari, Finder, Edge, Firefox, Warp/Terminal, etc.).
- **R5.** Discovery must use CG as the authoritative window set and AX brute-force only to fill missing elements, with a per-missing-window limit of 100 attempts and a single-hotkey budget of 500 attempts or 150 ms.
- **R6.** Results must be deduplicated by `CGWindowID` and filtered for ghost windows (layer 0, alpha > 0, non-empty bounds) when CG data is available.
- **R7.** Window discovery must run off the main thread; hotkey-to-overlay latency target is 10-run average <300 ms and 100-run P95 <300 ms.
- **R8.** A 500 ms per-pid brute-force cache may be used for consecutive hotkeys.
- **R9.** Focus must deminimize via AX, then use SLPS + AX hybrid when both identifiers are present, SLPS-only when only `CGWindowID` is present, and AX-only for current-Space AX-only windows.
- **R10.** Target apps must be shown even with a single window; the “only >1 window” filter applies only to non-target apps.
- **R11.** The status-bar menu must provide a whitelist submenu (view/remove targets) and an entry to add the current frontmost app; changes take effect immediately.

## Scope Boundaries

- No change to global hotkey / Event Tap registration (`EventTapController`, `KeyEventMapper`, `SwitcherEventPolicy`).
- No sandbox or App Store compatibility work; the app stays non-sandboxed and uses private SPI.
- No full onboarding UI panel; launch-time permission prompting uses the existing alert pattern plus the status menu.
- No persistence for the whitelist in this iteration; changes are in-memory and lost on restart.
- No SwiftUI rewrite of the overlay.
- `OptionTabCore` models are extended, not replaced, and no new Core dependencies on AppKit/AX are introduced.

### Deferred to Separate Tasks

- Persist whitelist edits across launches (UserDefaults / plist).
- Build a richer onboarding / preference panel.
- Automated latency measurement harness (manual timing for now).

## Context & Research

### Relevant Code and Patterns

- `Sources/OptionTabApp/AppDelegate.swift` — owns the window provider, overlay, model, and status item; triggers background scan on hotkey.
- `Sources/OptionTabApp/AccessibilityWindowProvider.swift` — current AX-only provider; defines `RuntimeWindowItem`, `RuntimeWindowGroup`, `RuntimeFocusTarget`, per-app timeouts, and slow-app cooldown. These runtime types will move to a shared location owned by the new discovery service.
- `Sources/OptionTabApp/SwitcherOverlayWindowController.swift` — `NSPanel`-based overlay; needs a key-window handoff guard before raise.
- `Sources/OptionTabCore/OptionTabCore.swift` — `WindowSnapshot`, `AppWindowGroup`, `WindowSwitchingModel`, and the `visibleItems` filter.
- `Sources/OptionTabCore/WindowInclusionPolicy.swift` — role filter (`.window` only).
- `Tests/OptionTabCoreTests/WindowSwitchingModelTests.swift` and `WindowPolicyTests.swift` — existing unit-test conventions.

### Reference Patterns

The adjacent repo `option-tab/optiontab/Services/` already solved the same cross-Space problem and is the primary pattern source:

- `AXPrivate.swift` — private SPI declarations (`_AXUIElementGetWindow`, `_AXUIElementCreateWithRemoteToken`, SkyLight/SLPS, `CGSCopySpacesForWindows`).
- `WindowListService.swift` — CG authoritative set, AX brute-force, CG-only fallback, dedup, ghost filter, brute-force cache.
- `CGWindowSnapshot.swift` — CG enumeration, Spaces helpers, `realCGWindowIDs` for Finder-tab filtering.
- `WindowRaiser.swift` — hybrid / SLPS-only / AX-only raise paths and the deminimize helper.
- `PermissionsService.swift` — polling both Accessibility and Screen Recording, callbacks, settings URLs.

### External References

None required; local reference patterns are strong and the problem space is macOS-private SPI territory with no authoritative public documentation.

## Key Technical Decisions

- **Keep the existing background-queue concurrency model.** `WindowDiscoveryService.windowGroups()` will be called from `AppDelegate`’s existing `sessionPreparationQueue`. Internally it parallelizes per-app CG/brute-force work on its own concurrent queue with a global deadline, so the hotkey path stays synchronous from the caller’s point of view and matches the current `timedRuntimeGroup` pattern.
- **CG authoritative, AX brute-force fills gaps.** `CGWindowListCopyWindowInfo(.optionAll, ...)` gives the authoritative window list per pid. Standard AX enumerates current-Space windows. Brute-force runs only for CG entries that lack a matching AX element, so the number of attempts scales with “missing windows,” not with a fixed 1000.
- **Budgets: 100 attempts per missing window, 500 total attempts or 150 ms total discovery time per hotkey.** When the budget is exhausted, remaining CG entries are kept as CG-only and focused via SLPS-only fallback.
- **Use `CGWindowID` as the primary identity when available; fallback to a sequential ID for AX-only entries.** This gives stable IDs across scans and makes deduplication straightforward.
- **Screen Recording is optional.** When denied, the app falls back to current-Space AX + minimized windows. CG helpers may still be called for diagnostics/title fallbacks after implementation-time testing, but the cross-Space path is gated. (Apple calls this the Screen Capture API; the user-facing name is Screen Recording.)
- **Whitelist is in-memory.** Defaults are hard-coded; status-bar menu supports add/remove of the current frontmost app. Persistence is intentionally deferred.
- **Default whitelist bundle IDs** (to be verified at build time):
  - `com.google.Chrome`
  - `com.apple.Safari`
  - `com.microsoft.edgemac`
  - `org.mozilla.firefox`
  - `com.apple.finder`
  - `com.apple.Terminal`
  - `dev.warp.Warp-Stable`
  - `com.googlecode.iTerm2`
- **Hybrid raise on a background queue.** The SLPS + AX sequence runs off the main thread, mirroring `WindowRaiser`. The overlay must relinquish key-window status before the raise fires.
- **Whitelist-aware filtering lives in `WindowSwitchingModel`.** Passing the whitelist set into `visibleItems(from:)` keeps the decision explicit and testable without leaking provider logic into Core.

## Open Questions

### Resolved During Planning

- **Concurrency model:** Keep caller-side background queue; provider internally parallelizes and caps total time.
- **Window identity:** `CGWindowID` when available, sequential fallback otherwise.
- **Default whitelist:** Pre-fill with common browsers/Finder/terminals; verify bundle IDs during implementation.
- **Persistence:** Deferred; whitelist changes are in-memory for this iteration.
- **Filtering responsibility:** `WindowSwitchingModel.visibleItems(from:targetBundleIdentifiers:)`.

### Deferred to Implementation

- Exact behavior of `CGWindowListCopyWindowInfo` without Screen Recording (field redaction, prompt behavior) — gate cross-Space use behind permission and test during implementation.
- Whether fullscreen windows carry `kCGWindowLayer == 0` and therefore pass the Finder-tab membership filter; adjust `realCGWindowIDs` / `isAtLeastNormalLevel` if necessary.
- Whether 100 brute-force attempts per missing window is sufficient in practice; tune after latency tests.
- Exact latency measurement protocol and baseline hardware.
- Whether the current overlay panel can become key and needs the `canBecomeKey` guard; verify during implementation.

## High-Level Technical Design

> *This illustrates the intended approach and is directional guidance for review, not implementation specification. The implementing agent should treat it as context, not code to reproduce.*

```
Hotkey (main thread)
  │
  ▼
AppDelegate.startPreparingSession()
  │
  ▼
sessionPreparationQueue ──► WindowDiscoveryService.windowGroups()
  │                              │
  │                              ├── For each regular running app:
  │                              │     ├── Is target app AND Screen Recording granted?
  │                              │     │     ├── Standard AX enumeration (current Space)
  │                              │     │     ├── CGWindowListCopyWindowInfo → authoritative window set
  │                              │     │     ├── Brute-force AX for missing CGWindowIDs (budgeted)
  │                              │     │     ├── Dedup by CGWindowID, ghost-filter CG-only entries
  │                              │     │     └── Combine into RuntimeWindowGroup
  │                              │     └── Else:
  │                              │           └── Lightweight AX enumeration only
  │                              │
  │                              └── Enforce global 500-attempt / 150 ms budget
  │
  ▼
main thread ──► WindowSwitchingModel.visibleItems(from:groups, targetBundleIdentifiers:whitelist)
  │
  ▼
SwitcherOverlayWindowController.show(...)
  │
  ▼ (on Option release)
AppDelegate.finishSelection()
  │
  ├── overlay.hideImmediate(relinquishingKey: true)
  │
  └── WindowRaiser.raise(runtimeItem)
        ├── AX + CG  → hybrid SLPS + AX on background queue
        ├── CG only  → SLPS-only fallback
        └── AX only  → AX raise + activate
```

## Implementation Units

The units below are dependency-ordered. The critical path is Units 1–2–3 → 4 → 5 → 7. A suggested priority tier is noted for each unit; if scope must be reduced, Unit 7 is the first candidate for deferral.

- [ ] **Unit 1: Permissions monitor and onboarding request** (P0 — foundation)

**Goal:** Track Accessibility and Screen Recording permission state, request Screen Recording at launch, and reflect state in the status menu.

**Requirements:** R1, R2

**Dependencies:** None

**Files:**
- Create: `Sources/OptionTabApp/PermissionsMonitor.swift`
- Modify: `Sources/OptionTabApp/AppDelegate.swift`

**Approach:**
- Poll `AXIsProcessTrusted()` and `CGPreflightScreenCaptureAccess()` every second. (Apple's API uses “Screen Capture”; the user-facing permission is “Screen Recording.”)
- Fire callbacks on transitions (granted → revoked, Screen Recording changed).
- Call `CGRequestScreenCaptureAccess()` once at launch; if denied, keep the app usable with current-Space fallback.
- Add status-bar entries: current Screen Recording state, “Request Screen Recording”, “Open Screen Recording Settings”.

**Patterns to follow:**
- `option-tab/optiontab/Services/PermissionsService.swift` (adapted to avoid `@Observable`/SwiftUI).
- Existing `AppDelegate` alert pattern for Accessibility.

**Test scenarios:**
- **Happy path:** When `CGPreflightScreenCaptureAccess()` returns `true`, the menu reports granted and the cross-Space path is enabled.
- **Edge case:** After the user denies Screen Recording, the app continues to show current-Space windows.
- **Error path:** Polling stops cleanly on app termination; no retain cycles.

**Verification:**
- Menu items match the live permission state.
- Launching without Screen Recording authorization does not crash and does not block the event tap.

---

- [ ] **Unit 2: Private SPI and Core Graphics helpers** (P0 — foundation)

**Goal:** Provide the private SPI declarations and value-typed CG helpers needed for cross-Space discovery and focus.

**Requirements:** None (foundational SPI used by Units 4 and 5)

**Dependencies:** None

**Files:**
- Create: `Sources/OptionTabApp/AXPrivate.swift`
- Create: `Sources/OptionTabApp/CGWindowSnapshot.swift`

**Approach:**
- Declare `_AXUIElementGetWindow`, `_AXUIElementCreateWithRemoteToken`, SkyLight/SLPS symbols, and Spaces helpers in `AXPrivate.swift`.
- Initialize `CGS_CONNECTION` at module load with a lazy fallback and a runtime availability/health check so SLPS calls degrade to AX-only if the connection cannot be established.
- Add an `AXElementBox` wrapper used only within the discovery queue; do not mark it Sendable or pass AX elements across isolation boundaries. Pass lightweight identifiers (`CGWindowID`, pid) across boundaries instead.
- In `CGWindowSnapshot.swift`, add `CGWindowSnapshot`, `CGWindowSnapshotProvider.snapshots(for:)`, ghost filter, `realCGWindowIDs(for:)`, and level helpers.
- Keep CG/Spaces helpers `nonisolated` so they can run off the main actor; keep AX element access on the discovery queue unless profiling proves it is safe to do otherwise.

**Patterns to follow:**
- `option-tab/optiontab/Services/AXPrivate.swift`
- `option-tab/optiontab/Services/CGWindowSnapshot.swift`

**Test scenarios:**
- **Integration:** The project compiles and links on macOS 13+ despite the private symbols.
- **Edge case:** `CGWindowSnapshotProvider.snapshots(for:)` returns an empty array when `CGWindowListCopyWindowInfo` returns `nil`.
- **Edge case:** The ghost filter, given stub snapshots with known `isOnscreen` / Space values, returns the expected keep/drop decision.

**Verification:**
- `swift build` succeeds.
- Unit tests for pure filter logic pass without requiring real windows.

---

- [ ] **Unit 3: Target application whitelist store and status-bar menu** (P0 — foundation)

**Goal:** Hold the default whitelist, expose it in the status menu, and let the user add/remove the current frontmost app.

**Requirements:** R3, R4, R11

**Dependencies:** Unit 1 (menu rebuild and permission-state labels)

**Files:**
- Create: `Sources/OptionTabApp/TargetApplicationStore.swift`
- Modify: `Sources/OptionTabApp/AppDelegate.swift`

**Approach:**
- In-memory store with a hard-coded default set of bundle identifiers.
- `isTarget(bundleIdentifier:)`, `addTarget(_:)`, `removeTarget(_:)`, `currentTargets()`.
- Rebuild the status menu when it opens so the whitelist submenu reflects the current state.
- “Add current app” entry is disabled when the frontmost app is OptionTab itself or already in the list.
- Verify default bundle IDs at build time (or against a known-good reference list) and log mismatches.
- Add the status-bar tooltip note about the whitelist behavior here.
- Update `README.md` with the whitelist/Screen-Recording explanation.

**Patterns to follow:**
- Existing `AppDelegate.installStatusItem()` NSMenu construction.

**Test scenarios:**
- **Happy path:** Default list contains Chrome, Safari, Finder, and terminal/browser entries.
- **Edge case:** Adding the current frontmost app updates `isTarget` and the menu.
- **Edge case:** Removing a target takes effect on the next hotkey scan.
- **Edge case:** OptionTab cannot add itself to the whitelist.

**Verification:**
- Status menu shows the current targets with checkmarks or a removable list.
- A removed target is no longer scanned cross-Space.
- README and tooltip accurately describe the whitelist behavior.

---

- [ ] **Unit 4: Cross-Space window discovery service** (P0 — core feature)

**Goal:** Replace the current AX-only provider with a targeted CG + AX brute-force discovery service that respects performance budgets.

**Requirements:** R5, R6, R7, R8

**Dependencies:** Unit 2 (SPI and CG helpers), Unit 3 (whitelist store)

**Files:**
- Create: `Sources/OptionTabApp/WindowDiscoveryService.swift` (canonical home for `RuntimeWindowItem`/`RuntimeWindowGroup`)
- Create: `Sources/OptionTabApp/RuntimeWindowModels.swift` (alternative: place shared runtime types here instead of inside the service)
- Modify: `Sources/OptionTabApp/AccessibilityWindowProvider.swift` (deprecate; migrate reusable helpers as needed)
- Modify: `Sources/OptionTabApp/AppDelegate.swift`
- Modify: `Sources/OptionTabApp/main.swift` (the existing `--diagnose-windows` flag uses the new service)

**Approach:**
- For each regular running app:
  - **Target app + Screen Recording granted:**
    1. Standard AX enumeration (current Space) + `_AXUIElementGetWindow` mapping.
    2. `CGWindowListCopyWindowInfo(.optionAll, ...)` filtered by pid → authoritative window set.
    3. Brute-force `_AXUIElementCreateWithRemoteToken` only for CG entries lacking an AX match; 100 attempts per missing window; stop if global budget (500 attempts or 150 ms) is exhausted.
    4. Dedup by `CGWindowID`; filter ghost CG-only entries; combine into `RuntimeWindowGroup`.
  - **Non-target app or no Screen Recording:** lightweight AX enumeration only (reuse current behavior).
- Cache brute-force results per pid for 500 ms.
- Preserve the existing slow-app cooldown and per-app timeout behavior as an implementation constraint; no separate requirement covers it.

**Execution note:** Characterization-first for the budget/dedup logic: write unit tests with injected stub data before wiring real AX/CG calls.

**Patterns to follow:**
- Existing `AccessibilityWindowProvider` timeouts and `slowAppSkipUntil` cooldown.
- `option-tab/optiontab/Services/WindowListService.swift` for the CG/AX brute-force algorithm.

**Test scenarios:**
- **Happy path:** A target app with 2 current-Space windows, 1 other-Space window, and 1 minimized window returns 4 items.
- **Edge case:** A non-target app with 1 current-Space window is not cross-Space scanned.
- **Edge case:** A non-target app with 2 current-Space windows is still shown.
- **Edge case:** Budget exhaustion stops brute-force and retains CG-only entries.
- **Edge case:** Screen Recording denied falls back to current-Space AX only.
- **Edge case:** Finder tab pages are filtered out using `realCGWindowIDs` / `kAXStandardWindowSubrole`.
- **Edge case:** Duplicate standard-AX and brute-force entries are deduplicated by `CGWindowID`.
- **Error path:** A slow/timed-out app returns nil or partial results without blocking the whole scan.

**Verification:**
- `--diagnose-windows` shows expected counts for target and non-target apps.
- The Chrome 4-window success criterion is met.

---

- [ ] **Unit 5: Runtime item model and window raiser** (P1 — focus behavior)

**Goal:** Extend runtime items to carry both AX and CG identifiers and raise windows via the correct cross-Space path.

**Requirements:** R9

**Dependencies:** Unit 2 (SPI and SLPS helpers), Unit 4 (`RuntimeWindowItem`/`RuntimeWindowGroup` home)

**Files:**
- Create: `Sources/OptionTabApp/WindowRaiser.swift`
- Modify: `Sources/OptionTabApp/RuntimeWindowModels.swift` (or `WindowDiscoveryService.swift`) to extend `RuntimeFocusTarget`
- Modify: `Sources/OptionTabApp/AppDelegate.swift`

**Approach:**
- Extend `RuntimeFocusTarget` (currently defined alongside `RuntimeWindowItem` in the provider) to cover:
  - `.hybrid(ax: AXUIElement, cgWindowID: CGWindowID)`
  - `.cgOnly(CGWindowID)`
  - `.axOnly(AXUIElement)`
- `WindowRaiser.raise(_:)`:
  - Deminimize via AX when an AX element is present and the window is minimized.
  - AX-only current-Space path: `kAXRaiseAction` + `app.activate()`.
  - Hybrid path: run SLPS set-front + make-key events + `kAXRaiseAction` on an operation queue. Verify whether SLPS / AX perform-action must run on the main thread; if so, dispatch the sequence to the main queue instead.
  - SLPS-only fallback: same without AX raise.

**Patterns to follow:**
- `option-tab/optiontab/Services/WindowRaiser.swift`

**Test scenarios:**
- **Happy path:** Item with AX + CG identifiers uses the hybrid raise path.
- **Edge case:** CG-only item uses SLPS-only fallback.
- **Edge case:** AX-only item uses AX raise + activate.
- **Edge case:** Minimized item is deminimized before raise.
- **Error path:** Closed or missing target window fails silently rather than crashing.

**Verification:**
- Selecting a window on another Space brings it forward and makes it key.

---

- [ ] **Unit 6: Whitelist-aware switching-model filtering** (P1 — filtering behavior)

**Goal:** Show target apps even when they have only one window, while keeping the existing “>1 window” filter for non-target apps.

**Requirements:** R10

**Dependencies:** Unit 3

**Files:**
- Modify: `Sources/OptionTabCore/WindowSwitchingModel.swift`
- Test: `Tests/OptionTabCoreTests/WindowSwitchingModelTests.swift`

**Approach:**
- Add `targetBundleIdentifiers: Set<String>` to `visibleItems(from:)` (and propagate through `startSession`).
- For each group:
  - If `bundleIdentifier` is in the set, include all windows.
  - Otherwise, include windows only when `group.windows.count > 1`.

**Patterns to follow:**
- Existing pure-function model in `OptionTabCore/OptionTabCore.swift`.

**Test scenarios:**
- **Happy path:** A target app with a single window appears in visible items.
- **Happy path:** A non-target app with a single window is omitted.
- **Happy path:** A non-target app with two windows is still shown.
- **Edge case:** An empty target set behaves exactly like the existing >1 filter.

**Verification:**
- `WindowSwitchingModelTests` pass.

---

- [ ] **Unit 7: Overlay key-window handoff** (P2 — polish / first deferral candidate)

**Goal:** Ensure the overlay panel does not stay the key window when we try to raise a cross-Space target.

**Requirements:** None (supports R9, owned by Unit 5)

**Dependencies:** Unit 5 (window raiser interface)

**Files:**
- Modify: `Sources/OptionTabApp/SwitcherOverlayWindowController.swift`
- Modify: `Sources/OptionTabApp/AppDelegate.swift`

**Approach:**
- Add a mutable `canBecomeKeyOverride` to the overlay panel and override `canBecomeKey` to return it.
- Add `hideImmediate(relinquishingKey:)` that sets the override to `false` and calls `orderOut(nil)`. Restore `canBecomeKeyOverride` to `true` only after `WindowRaiser.raise` completes (or before the next overlay show), so the overlay cannot steal key back during the raise.
- In `AppDelegate.finishSelection`, call the immediate hide *before* `WindowRaiser.raise`.
- Keep the animated `hide()` for `cancelSelection`.

**Patterns to follow:**
- `option-tab/optiontab/Overlay/OverlayPanel.swift` and `OverlayController.dismissPanelImmediate()`.

**Test scenarios:**
- **Integration:** Manual test — after selecting a cross-Space window, the destination app becomes key and is not greyed out.
- **Edge case:** `cancelSelection` still uses the fade-out animation.
- **Edge case:** Rapid confirm/cancel does not leave the panel in a non-key state.

**Verification:**
- Cross-Space focus works reliably in manual testing.

## System-Wide Impact

- **Interaction graph:**
  - `AppDelegate` coordinates `PermissionsMonitor`, `TargetApplicationStore`, `WindowDiscoveryService`, `WindowRaiser`, `SwitcherOverlayWindowController`, and `WindowSwitchingModel`.
  - `WindowDiscoveryService` is the new source of truth for `RuntimeWindowGroup`; `AccessibilityWindowProvider` is removed or reduced to a legacy helper.
- **Error propagation:**
  - A failure in one app’s discovery must not fail the whole scan; timeouts mark individual apps as slow.
  - Permission polling failures are logged but do not crash the app.
- **State lifecycle risks:**
  - `runtimeItemsByWindowID` must map to the same IDs used in `WindowSnapshot`. Using `CGWindowID` as the primary ID keeps this stable.
  - The overlay must relinquish key status synchronously before the async raise; otherwise the destination window may raise but stay inactive.
- **API surface parity:**
  - `WindowSwitchingModel.visibleItems(from:)` gains a new parameter; update `AppDelegate`, `main.swift --diagnose-windows`, and all tests.
- **Unchanged invariants:**
  - `EventTapController`, `KeyEventMapper`, `SwitcherEventPolicy`, and `OverlayLayout` are not modified.
  - Global hotkey behavior and event-consumption rules stay the same.

## Risks & Dependencies

| Risk | Mitigation |
|------|------------|
| Private SPI changes across macOS versions | Keep fallback paths (AX-only, CG-only); isolate SPI in dedicated files; test on target macOS versions. |
| Screen Recording denial leaves CG-only entries with empty/redacted titles | Use AX titles when available; fallback to app name; accept degraded cross-Space behavior. |
| Brute-force budget of 100 misses AX elements, leaving less-reliable CG-only focus | Tune after latency tests; success criterion still satisfied if CG sees the window; SLPS-only is best-effort. |
| Fullscreen windows may be filtered out by layer-0 / normal-level heuristics | Verify fullscreen window layer during implementation; relax membership check if needed. |
| Overlay panel keeps key window and prevents cross-Space raise | Add `canBecomeKey` override and immediate dismiss before raise. |
| Total discovery time exceeds the 300 ms target | Profile default whitelist; reduce defaults if needed; rely on cache for bursts; enforce 150 ms budget. |
| Finder tab pages leak as separate window entries | Filter AX elements against `realCGWindowIDs` and require `kAXStandardWindowSubrole`. |

## Sources & References

- **Origin document:** [docs/brainstorms/targeted-cross-space-window-discovery-requirements.md](docs/brainstorms/targeted-cross-space-window-discovery-requirements.md)
- **Reference code:** `option-tab/optiontab/Services/WindowListService.swift`, `CGWindowSnapshot.swift`, `WindowRaiser.swift`, `PermissionsService.swift`, `AXPrivate.swift`
- **Current code:** `Sources/OptionTabApp/AppDelegate.swift`, `Sources/OptionTabApp/AccessibilityWindowProvider.swift`, `Sources/OptionTabCore/OptionTabCore.swift`
