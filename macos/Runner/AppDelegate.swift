import Cocoa
import Darwin
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private var instanceLockFd: Int32 = -1

  override init() {
    super.init()
    if !CommandLine.arguments.contains("--install") {
      enforceSingleInstance()
    }
  }

  override func applicationWillFinishLaunching(_ notification: Notification) {
    if !CommandLine.arguments.contains("--install") {
      enforceSingleInstance()
    }
    super.applicationWillFinishLaunching(notification)
  }

  override func applicationWillTerminate(_ notification: Notification) {
    if instanceLockFd >= 0 {
      flock(instanceLockFd, LOCK_UN)
      Darwin.close(instanceLockFd)
      instanceLockFd = -1
    }
    super.applicationWillTerminate(notification)
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag {
      for window in sender.windows {
        window.makeKeyAndOrderFront(self)
      }
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  /// Ensures only a single Kickstarter instance runs at any time, even when
  /// macOS Login Resume and the LaunchAgent fire simultaneously.
  private func enforceSingleInstance() {
    if instanceLockFd >= 0 { return }

    let existing = existingOtherInstance()
    if existing != nil {
      existing?.activate(options: .activateIgnoringOtherApps)
      exit(0)
    }

    let lockDir = (NSHomeDirectory() as NSString).appendingPathComponent(".kickstarter")
    try? FileManager.default.createDirectory(
      atPath: lockDir,
      withIntermediateDirectories: true,
      attributes: nil
    )
    let lockPath = (lockDir as NSString).appendingPathComponent(".kickstarter.lock")
    let fd = open(lockPath, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
    if fd >= 0 {
      if flock(fd, LOCK_EX | LOCK_NB) != 0 {
        Darwin.close(fd)
        existingOtherInstance()?.activate(options: .activateIgnoringOtherApps)
        exit(0)
      }
      ftruncate(fd, 0)
      let pidBytes = "\(getpid())\n"
      _ = pidBytes.withCString { ptr in
        write(fd, ptr, strlen(ptr))
      }
      instanceLockFd = fd
    }
  }

  private func existingOtherInstance() -> NSRunningApplication? {
    guard let bundleId = Bundle.main.bundleIdentifier, !bundleId.isEmpty else {
      return nil
    }
    let currentPid = NSRunningApplication.current.processIdentifier
    return NSRunningApplication
      .runningApplications(withBundleIdentifier: bundleId)
      .first(where: { $0.processIdentifier != currentPid })
  }
}
