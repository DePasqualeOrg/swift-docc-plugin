## Summary

Fix orphaned `docc` processes when the parent process dies unexpectedly.

When running `swift package preview-documentation` and then killing the parent process (e.g., closing the terminal, killing the shell with SIGKILL), the `docc` preview server would continue running as an orphaned process. This caused port 8080 to remain in use, preventing subsequent preview attempts.

## Problem

The process hierarchy looks like:
```
shell/script → swift-package → Swift-DocC Preview plugin → docc
```

When the shell is killed with SIGKILL (uncatchable signal) or crashes:
- `swift-package` becomes orphaned (re-parented to init/launchd)
- The plugin's parent (`swift-package`) is still alive
- `docc` continues running indefinitely

## Solution

Add `ParentProcessMonitor` - a utility that monitors the ancestor process chain and detects when any ancestor becomes orphaned. When orphaning is detected, it terminates the `docc` preview process.

The monitor:
- Records the ancestor chain on startup (limited to 4 levels to avoid false positives from legitimately daemonized processes)
- Periodically checks if any ancestor's parent has become PID 1
- Calls a cleanup callback when orphaning is detected

## Changes

- Add `ParentProcessMonitor` utility with cross-platform support (macOS via `sysctl`, Linux via `/proc/[pid]/stat`)
- Integrate monitoring into the preview plugin to terminate `docc` when parent dies

## Test plan

1. Run `swift package --disable-sandbox preview-documentation --target <Target>`
2. Wait for the preview server to start
3. Kill the parent shell with `kill -9`
4. Verify `docc` terminates within a few seconds (check with `pgrep -f "docc preview"`)

## Platforms

- macOS: Uses `sysctl` with `KERN_PROC` to query process info
- Linux: Reads `/proc/[pid]/stat` to get parent PID
- Windows: Not supported (monitor is disabled via `#if !os(Windows)`)
