// This source file is part of the Swift.org open source project
//
// Copyright (c) 2025 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
// See https://swift.org/CONTRIBUTORS.txt for Swift project authors

import Foundation

#if !os(Windows)

/// Monitors the parent process and invokes a callback when the parent dies.
///
/// When a parent process dies unexpectedly (killed, crashed, etc.), child processes
/// are orphaned and re-parented to init/launchd (PID 1). This monitor detects that
/// condition and invokes the provided callback.
///
/// This is particularly useful for detecting when a parent is killed with SIGKILL,
/// which cannot be caught by signal handlers.
///
/// This monitor checks not just the direct parent, but the entire ancestor chain.
/// If any ancestor becomes orphaned (re-parented to PID 1), the callback is invoked.
// Thread safety: Mutable state (isRunning, monitorThread) is protected by lock.
// Immutable state (originalAncestors, onParentDeath, checkInterval) is set at init.
public final class ParentProcessMonitor: @unchecked Sendable {
    private let originalAncestors: [pid_t]
    private var monitorThread: Thread?
    private var isRunning = false
    private let lock = NSLock()
    private let onParentDeath: () -> Void

    /// The interval between parent process checks (in seconds).
    private let checkInterval: Double

    /// Maximum depth of ancestor chain to monitor.
    /// Limited to avoid false positives from terminal emulators or IDEs
    /// that are legitimately parented to init/launchd.
    private static let maxAncestorDepth = 4

    /// Creates a new parent process monitor.
    /// - Parameters:
    ///   - checkInterval: How often to check if the parent is still alive. Defaults to 1 second.
    ///   - onParentDeath: Callback invoked when the parent process dies.
    public init(checkInterval: Double = 1.0, onParentDeath: @escaping () -> Void) {
        self.originalAncestors = Self.getAncestorChain()
        self.checkInterval = checkInterval
        self.onParentDeath = onParentDeath
    }

    /// Starts monitoring the parent process in a background thread.
    public func start() {
        lock.lock()
        defer { lock.unlock() }

        guard !isRunning else { return }
        isRunning = true

        let thread = Thread { [weak self] in
            self?.monitorLoop()
        }
        thread.name = "ParentProcessMonitor"
        monitorThread = thread
        thread.start()
    }

    /// Stops monitoring the parent process.
    public func stop() {
        lock.lock()
        defer { lock.unlock() }

        isRunning = false
        monitorThread?.cancel()
        monitorThread = nil
    }

    /// Gets the chain of ancestor PIDs from the current process.
    private static func getAncestorChain() -> [pid_t] {
        var ancestors: [pid_t] = []
        var currentPID = getpid()

        for _ in 0..<maxAncestorDepth {
            let parentPID = getParentPID(of: currentPID)
            if parentPID <= 1 {
                break
            }
            ancestors.append(parentPID)
            currentPID = parentPID
        }

        return ancestors
    }

    /// Gets the parent PID of a given process.
    private static func getParentPID(of pid: pid_t) -> pid_t {
        #if canImport(Darwin)
        return getParentPIDDarwin(of: pid)
        #elseif os(Linux) || os(Android)
        return getParentPIDLinux(of: pid)
        #else
        // Fallback: can only get our own parent
        return pid == getpid() ? getppid() : 0
        #endif
    }

    #if canImport(Darwin)
    /// Gets the parent PID using macOS sysctl.
    private static func getParentPIDDarwin(of pid: pid_t) -> pid_t {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]

        let result = sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0)
        if result == 0 {
            return info.kp_eproc.e_ppid
        }
        return 0
    }
    #endif

    #if os(Linux) || os(Android)
    /// Gets the parent PID by reading /proc/[pid]/stat on Linux.
    private static func getParentPIDLinux(of pid: pid_t) -> pid_t {
        let statPath = "/proc/\(pid)/stat"
        guard let contents = try? String(contentsOfFile: statPath, encoding: .utf8) else {
            return 0
        }

        // Format: pid (comm) state ppid pgid sid ...
        // The comm field can contain spaces and parentheses, so find the last ')' first
        guard let lastParen = contents.lastIndex(of: ")") else {
            return 0
        }

        let afterComm = contents[contents.index(after: lastParen)...]
        let fields = afterComm.split(separator: " ", omittingEmptySubsequences: true)

        // fields[0] is state, fields[1] is ppid
        guard fields.count >= 2, let ppid = Int32(fields[1]) else {
            return 0
        }

        return ppid
    }
    #endif

    private func monitorLoop() {
        while true {
            lock.lock()
            let shouldContinue = isRunning
            lock.unlock()

            guard shouldContinue else { break }

            // Check if our direct parent changed (we were orphaned)
            let currentParentPID = getppid()
            if !originalAncestors.isEmpty && currentParentPID != originalAncestors[0] {
                onParentDeath()
                return
            }

            // Check if any ancestor has been orphaned (its parent became PID 1)
            for ancestorPID in originalAncestors {
                let ancestorParent = Self.getParentPID(of: ancestorPID)
                if ancestorParent == 1 {
                    // An ancestor has been orphaned - the process tree is broken
                    onParentDeath()
                    return
                }
                // If ancestor no longer exists, the tree is also broken
                if ancestorParent == 0 {
                    onParentDeath()
                    return
                }
            }

            Thread.sleep(forTimeInterval: checkInterval)
        }
    }
}

#endif // !os(Windows)
