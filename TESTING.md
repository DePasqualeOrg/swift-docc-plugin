# Manual Testing: Orphaned Process Fix

This document describes how to manually test the fix for orphaned `docc` preview processes.

## The Problem

When running `swift package preview-documentation` and the parent process dies unexpectedly (e.g., terminal closed, shell killed with SIGKILL), the `docc` preview server continues running as an orphan. This keeps port 8080 in use, preventing subsequent preview attempts.

## Prerequisites

- A Swift package with a documentable target
- Terminal access
- `pgrep` command available

## Test 1: Verify the Problem (Unmodified Version)

Use the upstream/unmodified swift-docc-plugin to confirm the problem exists.

### Steps

1. Open a terminal and start the preview server:
   ```bash
   cd /path/to/your/swift-package
   swift package --disable-sandbox preview-documentation --target YourTarget
   ```

2. Wait for the server to start (you'll see "Starting Local Preview Server").

3. Find the shell's PID:
   ```bash
   # In another terminal
   pgrep -f "preview-documentation"
   ```

4. Kill the shell with SIGKILL (simulating an unexpected death):
   ```bash
   kill -9 <shell-pid>
   ```

5. Check if `docc` is still running:
   ```bash
   pgrep -f "docc preview"
   ```

### Expected Result (Unmodified)

The `docc` process is still running. Port 8080 remains in use:
```bash
lsof -i :8080
```

### Cleanup

Kill the orphaned process manually:
```bash
pkill -f "docc preview"
```

## Test 2: Verify the Fix (Modified Version)

Use the modified swift-docc-plugin with `ParentProcessMonitor`.

### Steps

1. Build the modified plugin (if needed):
   ```bash
   cd /path/to/swift-docc-plugin
   swift build
   ```

2. Open a terminal and start the preview server:
   ```bash
   cd /path/to/your/swift-package
   swift package --disable-sandbox preview-documentation --target YourTarget
   ```

3. Wait for the server to start.

4. Find the parent process PID:
   ```bash
   # In another terminal
   pgrep -f "swift-package"
   ```

5. Kill the parent with SIGKILL:
   ```bash
   kill -9 <swift-package-pid>
   ```

6. Wait 1-2 seconds (the monitor checks every second).

7. Check if `docc` is still running:
   ```bash
   pgrep -f "docc preview"
   ```

### Expected Result (Modified)

The `docc` process has terminated. Port 8080 is free:
```bash
lsof -i :8080
# Should show nothing
```

## Test 3: Normal Termination Still Works

Verify that Ctrl+C still works correctly.

### Steps

1. Start the preview server:
   ```bash
   swift package --disable-sandbox preview-documentation --target YourTarget
   ```

2. Press Ctrl+C.

3. Verify the process exited cleanly:
   ```bash
   pgrep -f "docc preview"
   # Should show nothing
   ```

## Test 4: Closing Terminal Window

### Steps

1. Open a new terminal window.

2. Start the preview server:
   ```bash
   swift package --disable-sandbox preview-documentation --target YourTarget
   ```

3. Close the terminal window (click the X or Cmd+W).

4. In another terminal, check if `docc` is still running:
   ```bash
   pgrep -f "docc preview"
   ```

### Expected Result (Modified)

The `docc` process terminates within 1-2 seconds.

## Platform Notes

- **macOS**: Uses `sysctl` with `KERN_PROC` to query process info
- **Linux**: Reads `/proc/[pid]/stat` to get parent PID
- **Windows**: Not supported (monitor is disabled)

## Troubleshooting

If the fix doesn't appear to work:

1. Verify you're using the modified plugin:
   ```bash
   # Check that ParentProcessMonitor.swift exists
   ls /path/to/swift-docc-plugin/Sources/SwiftDocCPluginUtilities/ParentProcessMonitor.swift
   ```

2. Check the process hierarchy:
   ```bash
   ps -ef | grep -E "(swift|docc)"
   ```

3. Verify the ancestor chain depth (monitor checks up to 4 levels):
   ```bash
   # Show process tree
   pstree -p <docc-pid>
   ```
