# TaskManager ("Taskmanager")

A macOS menu bar utility (SwiftUI) that monitors network throughput, processor usage, storage and memory, with a full monitoring window (overview; Network: activity, interfaces, data usage, connections; Processor: CPU activity, process table and inspector; Storage: overview, categories, explorer, largest files, devices & volumes, history; Memory: overview, processes) and settings. Displayed name: **Taskmanager**.

## Layout

```
TaskManager.xcodeproj           Xcode project (folder-reference based: new files under Sources/ are picked up automatically)
Sources/
  App/         @main entry point, scenes (main Window, MenuBarExtra, Settings Window — a plain `Window`, not a `Settings` scene, so the app-menu item has no gear icon), AppEnvironment + AppDelegate
  Models/      Plain Sendable value types, preference enums, SwiftData `HourlyUsage` and `StorageSnapshotRecord`
  Services/    Data collection, persistence and @Observable models
  Views/       SwiftUI views: Main/, MenuBar/, Settings/, Storage/ (storage + memory pages), Components/ (each primary view has a #Preview)
  Utilities/   Formatting helpers (RateFormatter, byte counts, StorageFormatter)
  Assets.xcassets  Includes `DownloadSeries` / `UploadSeries` and `CPUUserSeries` / `CPUSystemSeries`, `Storage*` category and `Memory*` chart colors (validated for CVD + contrast, light & dark)
```

## Architecture

- `AppEnvironment.shared` owns all long-lived services (created once); every scene gets them via `.appEnvironment(_:)`, and views read them with `@Environment(Type.self)`. The menu bar and main window share one `NetworkMonitor`.
- `InterfaceCountersReader` reads 64-bit per-interface counters via `sysctl(NET_RT_IFLIST2)` (`if_msghdr2` / `if_data64`). Don't switch back to `getifaddrs`' `if_data` — it is 32-bit and wraps.
- `NetworkMonitor` (`@Observable`, MainActor) samples on a `Task` loop (reads happen off-main via `@concurrent`), computes rates from counter deltas over measured elapsed time, treats counter decreases as resets (delta 0), skips gaps (sleep/suspension), handles sleep/wake via `NSWorkspace`, tracks reachability with `NWPathMonitor`, keeps 1 h of fine samples + 24 h of minute averages, and forwards bytes to `UsageStore`.
- Aggregate totals sum physical interfaces only (`InterfaceCountersReader.countsTowardTotals`) to avoid double counting VPN/bridge/AWDL traffic, unless the user picks a preferred interface.
- `UsageStore` persists hourly totals with SwiftData, batching writes (≈ every 60 s, on sleep and quit).
- `ConnectionsReader` parses `net.inet.{tcp,udp}.pcblist_n`. Those record layouts are not in the public SDK; offsets were verified empirically and every read is bounds-checked. Process names for sockets come from `NSRunningApplication` — never fabricate names or per-app bandwidth.
- `ProcessorMonitor` (`@Observable`, MainActor) is independent of `NetworkMonitor`; both are owned by `AppEnvironment`, which is where future monitors (memory, disk, …) belong. System CPU comes from `host_statistics(HOST_CPU_LOAD_INFO)` tick deltas (`CPUStatsReader`), process/thread totals from `processor_set_statistics`; 1 h of history.
- The process table (`ProcessListReader`) lists every process via `sysctl(KERN_PROC_ALL)` and adds libproc details (`proc_pidpath`, `PROC_PIDTASKALLINFO`, `proc_pid_rusage` footprint). The kernel denies details for other users' processes — show "—", never estimate. `proc_taskinfo` CPU times are Mach absolute units (convert with `mach_timebase_info`). Per-process % CPU = CPU-time delta / wall-clock delta, relative to one core. Processes are keyed by `ProcessIdentity` (PID + start time) because PIDs are reused.
- Process sampling is demand-driven: views that show processes call `await processor.trackProcesses()` from `.task`; it stops when none are visible.
- `ProcessActions` only signals the current user's processes, re-checks the PID's start time before signalling, and never targets Taskmanager itself.
- Shared monitor infrastructure: `Sampling` (`SamplingSupport.swift`) provides the drift-free sleep loop, reset-safe counter deltas and sleep/wake observation; `TimeSeriesSample` (adopted by `BandwidthSample`, `CPUSample`) provides bucketed down-sampling for charts; `LiveChart` holds the chart marks/axes shared by `TrafficChart`, `CPUChart` and the per-process history. New monitors should reuse these rather than duplicating them.
- Storage: `StorageMonitor` (`@Observable`) refreshes capacity (`URLResourceValues`) and devices (`StorageDeviceService`: `getfsstat`, `diskutil … -plist` with a timeout, `vm.swapusage`) every 60 s, and records snapshots into `StorageHistoryService` — a **separate** SwiftData store (`ModelConfiguration("StorageHistory")`) so it never collides with `HourlyUsage`.
- The deep analysis (`StorageAnalyzer` + `StorageScanner`, `@concurrent`, `fts` with `FTS_PHYSICAL | FTS_XDEV`) measures allocated size (`st_blocks`), dedups hard links, treats packages as single items, reports APFS clone sharing (`ATTR_CMNEXT_PRIVATESIZE`) separately, and uses nested rules (own bytes) so nothing is counted twice. Unreadable folders are marked incomplete (shown as "≥"). The result is cached as JSON in Application Support. Deep scans touch TCC-protected folders, so the first one is user-initiated; scheduled scans only run after that, and app containers are skipped by default.
- System Data / unclassified = used − everything identified (clamped ≥ 0) — it is a remainder, never a measured figure. Storage never deletes anything; it only reveals in Finder and marks items "may be removable". Never fabricate sizes (e.g. per-snapshot sizes aren't available; SMART is shown only when reported).
- `MemoryMonitor` uses `host_statistics64(HOST_VM_INFO64)` with Activity Monitor's definitions (app = internal − purgeable; used = app + wired + compressed) and `kern.memorystatus_vm_pressure_level`. Memory always uses binary units (`settings.memoryFormatter`); storage follows the user's decimal/binary setting (`settings.storageFormatter`). Per-process memory reuses `ProcessorMonitor`'s process table.
- `StorageWarningCenter` evaluates threshold-based storage/memory warnings and posts opt-in, rate-limited notifications. In-window navigation to a sidebar item goes through the `openSidebarItem` environment action.
- `MenuBarLabel` renders the status item to a template `NSImage` via `ImageRenderer` (needed for the two-line layout).
- Do not name a type `TaskManager` — it collides with the module name.

## Build settings to be aware of

- macOS only (`SUPPORTED_PLATFORMS = macosx`), deployment target **macOS 14.0** — gate newer APIs with `#available`. Note `SceneBuilder` doesn't support `if #available`.
- `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` — types are MainActor by default. Mark background/value types `nonisolated` explicitly.
- Version: `MARKETING_VERSION` in `TaskManager.xcodeproj/project.xcproj` (also drives the DMG name and installer background).
- There is no test target yet; add one (Swift Testing) before writing tests.
- Approachable concurrency is enabled. Hardened Runtime is on. **App Sandbox is off** (deliberately: the sandbox blocks all of libproc, which per-process CPU monitoring needs). The app is distributed as a Developer ID DMG, not via the Mac App Store.

## Conventions

- Swift Concurrency (async/await, `Task`) — no Combine.
- `@Observable` instead of `ObservableObject`; `@State private var` for view state.
- PascalCase types, camelCase members, 4-space indentation, no force unwraps.
- User-facing strings must be localizable (`LocalizedStringKey`, `String(localized:comment:)`); use locale-aware formatters for numbers and byte counts.
- Use system colors/materials and SF Symbols; keep the UI restrained and native (no card-heavy dashboards).
- Tests use Swift Testing (`@Test`, `#expect`); UI tests use XCUIAutomation.
- Keep changes scoped to the requested task.

## Tooling

- Installer (DMG) and app icon: use the `make-installer` skill (`.claude/skills/make-installer/SKILL.md`), which drives `scripts/installer/make-installer.sh`. DMGs go to `releases/`. The app icon is generated from `scripts/installer/icon.swift` via `make-app-icon.sh` — don't hand-edit the PNGs.

- Prefer the `xcode-tools` MCP server: `BuildProject` to build, `XcodeRefreshCodeIssuesInFile` for quick diagnostics, `RenderPreview` for UI checks, `RunAllTests` / `RunSomeTests` for tests.
- `RunCodeSnippet` runs inside the app context — useful for probing system interfaces.
- Use `DocumentationSearch` for Apple APIs rather than relying on memory.
- The `xcode` agent (`.claude/agents/xcode.md`) handles build/fix/test loops.
