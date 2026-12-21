import AppKit
import CryptoKit

struct UpdateFailure: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

struct AstraCueRelease: Codable {
  static let origin = URL(string: "https://astracue-updates.hamelin-wj.workers.dev")!
  static let publicKey = "hjos5aoT5mOp/rXtK/rfjwSKM0Z2fF0wCuhUmLuLfpA="
  static let limit = 25 * 1024 * 1024
  struct Envelope: Decodable { let payload, signature: Data }
  let version, notes, bundle, sha256: String
  let build, size, minimumMacOS: Int
  var directory: URL { Self.origin.appendingPathComponent("releases/\(version)") }
  var archive: URL { directory.appendingPathComponent("AstraCue-\(version)-macOS-arm64.zip") }
  var dmg: URL { archive.deletingPathExtension().appendingPathExtension("dmg") }

  static func read(_ data: Data, key: String = publicKey) throws -> Self {
    let envelope = try JSONDecoder().decode(Envelope.self, from: data)
    guard let bytes = Data(base64Encoded: key),
      try Curve25519.Signing.PublicKey(rawRepresentation: bytes)
        .isValidSignature(envelope.signature, for: envelope.payload)
    else {
      throw UpdateFailure("更新清单签名无效。")
    }
    let item = try JSONDecoder().decode(Self.self, from: envelope.payload)
    guard item.bundle == "local.magpie.AstraCue", item.build > 0,
      item.version.range(of: #"^[0-9]+(\.[0-9]+){1,2}$"#, options: .regularExpression) != nil,
      (1...limit).contains(item.size)
    else { throw UpdateFailure("版本信息不适用于AstraCue。") }
    return item
  }

  func verify(_ data: Data) throws {
    guard data.count == size,
      SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == sha256
    else { throw UpdateFailure("更新包不完整或校验失败，请重新下载。") }
  }

  private func run(_ executable: String, _ args: [String]) throws {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: executable)
    p.arguments = args
    try p.run()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { throw UpdateFailure("解压或应用签名验证失败。") }
  }

  func info(_ app: URL) throws -> NSDictionary {
    guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
      info["CFBundleIdentifier"] as? String == bundle,
      info["CFBundleExecutable"] as? String == "AstraCue"
    else { throw UpdateFailure("应用标识不匹配。") }
    return info
  }

  // Unpack only authenticated bytes, in a fresh private directory on the target volume.
  // A failed exchange leaves the installed application in place.
  func install(_ data: Data, over app: URL, current: Int, restart: Bool) throws {
    try verify(data)
    let fm = FileManager.default
    guard build > current, try info(app)["CFBundleVersion"] as? String == String(current),
      app.standardizedFileURL.path == app.resolvingSymlinksInPath().path,
      !app.path.contains("/AppTranslocation/"),
      !app.path.hasPrefix("/Volumes/") || fm.isWritableFile(atPath: app.path)
    else { throw UpdateFailure("应用位置或版本已变化，请重新打开AstraCue后再试。") }
    let dir = app.deletingLastPathComponent().appendingPathComponent(
      ".astracue-update-" + UUID().uuidString)
    try fm.createDirectory(
      at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    var clean = true
    defer { if clean { try? fm.removeItem(at: dir) } }
    let archive = dir.appendingPathComponent("update.zip")
    let candidate = dir.appendingPathComponent("AstraCue.app")
    try data.write(to: archive)
    try run("/usr/bin/ditto", ["-x", "-k", archive.path, dir.path])
    let metadata = try info(candidate)
    guard metadata["CFBundleVersion"] as? String == String(build),
      metadata["CFBundleShortVersionString"] as? String == version,
      fm.isExecutableFile(atPath: candidate.appendingPathComponent("Contents/MacOS/AstraCue").path)
    else { throw UpdateFailure("更新包与版本清单不一致。") }
    try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", candidate.path])
    try run(
      "/usr/bin/lipo",
      [candidate.appendingPathComponent("Contents/MacOS/AstraCue").path, "-verify_arch", "arm64"])
    let helper = candidate.appendingPathComponent("Contents/MacOS/astra-check")
    guard fm.isExecutableFile(atPath: helper.path) else { throw UpdateFailure("缺少检测程序。") }
    try run("/usr/bin/lipo", [helper.path, "-verify_arch", "arm64"])
    try run("/usr/bin/codesign", ["--verify", "--strict", helper.path])
    func swap() throws {
      guard renamex_np(candidate.path, app.path, UInt32(RENAME_SWAP)) == 0 else {
        throw UpdateFailure("此位置无法安全替换AstraCue，请下载 DMG 手动安装。")
      }
    }
    try swap()
    if restart {
      let p = Process()
      p.executableURL = app.appendingPathComponent("Contents/MacOS/AstraCue")
      p.arguments = ["--after-update", String(getpid())]
      do { try p.run() } catch {
        do { try swap() } catch {
          clean = false
          throw UpdateFailure("无法重新打开，原应用保留在 " + candidate.path)
        }
        throw error
      }
    }
  }
}

@MainActor final class AppUpdate {
  private let prefs: UserDefaults
  private let current = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
  private let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
  private var timer: Timer?
  private var release: AstraCueRelease?
  private var package: Data?
  private var task: Task<Void, Never>?
  private var progress: Progress?
  private var foreground = false
  private var restart = false
  private var onQuit = false
  private var presenting = false
  var busy: () -> Bool = { false }
  var automatic: Bool { !prefs.bool(forKey: "updates.disabled") }
  var autoDownload: Bool { prefs.bool(forKey: "updates.download") }
  init(_ defaults: UserDefaults) { prefs = defaults }

  var installedVersion: String { "AstraCue \(version)（\(current)）" }
  var title: String {
    if let p = progress { return "正在下载更新 · \(Int(p.fractionCompleted * 100))%…" }
    if task != nil { return "正在检查更新…" }
    guard let r = release else { return "检查更新…" }
    if onQuit { return "退出时更新至 \(r.version)…" }
    return package == nil ? "发现新版 \(r.version)…" : "更新至 \(r.version) 已就绪…"
  }

  func start() {
    let t = Timer(timeInterval: 1800, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.tick() }
    }
    timer = t
    t.fireDate = Date().addingTimeInterval(30)
    RunLoop.main.add(t, forMode: .common)
  }
  func toggleCheck() {
    prefs.set(automatic, forKey: "updates.disabled")
    if automatic { tick() }
  }
  func toggleDownload() { prefs.set(!autoDownload, forKey: "updates.download") }
  private func tick() {
    guard automatic, task == nil, package == nil, !presenting,
      Date().timeIntervalSince1970 - prefs.double(forKey: "updates.last") >= 86400
    else { return }
    check(false)
  }

  private func alert(_ title: String, _ text: String, _ buttons: [String]) -> Int {
    presenting = true
    defer { presenting = false }
    let a = NSAlert()
    a.messageText = title
    a.informativeText = text
    buttons.forEach { a.addButton(withTitle: $0) }
    NSApp.activate(ignoringOtherApps: true)
    return a.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
  }
  private var window: NSPanel?
  private var meterTimer: Timer?
  private func showProgress() {
    guard foreground else { return }
    if let window {
      window.makeKeyAndOrderFront(nil)
      return
    }
    let panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 360, height: 118),
      styleMask: [.titled], backing: .buffered, defer: false)
    panel.title = "AstraCue · 软件更新"
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    let label = NSTextField(labelWithString: title)
    label.frame = NSRect(x: 20, y: 78, width: 320, height: 22)
    let bar = NSProgressIndicator(frame: NSRect(x: 20, y: 54, width: 320, height: 14))
    bar.isIndeterminate = progress == nil
    bar.maxValue = 1
    bar.startAnimation(nil)
    let cancel = NSButton(title: "取消", target: self, action: #selector(cancelTransfer))
    cancel.frame = NSRect(x: 250, y: 12, width: 94, height: 32)
    for item in [label, bar, cancel] as [NSView] { panel.contentView?.addSubview(item) }
    meterTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        label.stringValue = self.title
        bar.doubleValue = self.progress?.fractionCompleted ?? 0
      }
    }
    panel.center()
    panel.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    window = panel
  }
  @objc private func cancelTransfer() { task?.cancel() }
  private func endTransfer() {
    meterTimer?.invalidate()
    meterTimer = nil
    window?.close()
    window = nil
    task = nil
    progress = nil
  }
  func select() {
    guard !presenting else { return }
    if task != nil {
      foreground = true
      showProgress()
    } else if package != nil {
      offer()
    } else {
      check(true)
    }
  }

  static func fetch(_ url: URL, limit: Int, progress: Progress? = nil) async throws -> Data {
    let request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
    let watcher = TransferWatch(limit: limit, progress: progress)
    let (file, response) = try await URLSession.shared.download(for: request, delegate: watcher)
    defer { try? FileManager.default.removeItem(at: file) }
    try Task.checkCancellation()
    guard (response as? HTTPURLResponse)?.statusCode == 200, response.url == url,
      let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit
    else { throw UpdateFailure("无法获取更新文件，请稍后重试。") }
    return try Data(contentsOf: file)
  }
  private func check(_ manual: Bool) {
    foreground = manual
    task = Task {
      do {
        showProgress()
        let bytes = try await Self.fetch(
          AstraCueRelease.origin.appendingPathComponent("latest.json"), limit: 131072)
        let item = try AstraCueRelease.read(bytes)
        prefs.set(Date().timeIntervalSince1970, forKey: "updates.last")
        endTransfer()
        release = nil
        guard item.build > current else {
          if foreground { _ = alert("AstraCue已是最新版本", "版本 \(version)（\(current)）", ["完成"]) }
          return
        }
        guard foreground || item.build != prefs.integer(forKey: "updates.skip") else { return }
        release = item
        if foreground {
          offer()
        } else if automatic && autoDownload && supported(item) {
          download()
        }
      } catch { failed(error) }
    }
  }
  private func supported(_ r: AstraCueRelease) -> Bool {
    ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= r.minimumMacOS
  }
  private func offer() {
    guard let r = release else { return }
    let text = "AstraCue \(version) → \(r.version)\n\n" + r.notes
    if !supported(r) {
      _ = alert("需要 macOS \(r.minimumMacOS) 或更高版本", text, ["完成"])
    } else if !FileManager.default.isWritableFile(
      atPath: Bundle.main.bundleURL.deletingLastPathComponent().path)
      || Bundle.main.bundleURL.path.contains("/AppTranslocation/")
    {
      if alert("请使用 DMG 覆盖安装", text, ["打开下载链接", "取消"]) == 0 { NSWorkspace.shared.open(r.dmg) }
    } else if package == nil {
      let mb = String(format: "%.1f", Double(r.size) / 1_048_576)
      switch alert("发现新版本", text, ["下载更新（\(mb) MiB）", "稍后", "跳过此版本"]) {
      case 0: download()
      case 2:
        prefs.set(r.build, forKey: "updates.skip")
        release = nil
      default: break
      }
    } else {
      let active = busy()
      let buttons = active ? ["退出时安装", "稍后"] : ["重新启动并安装", "退出时安装", "稍后"]
      let answer = alert("更新包已验证", text + (active ? "\n\n请完成当前任务后再退出AstraCue。" : ""), buttons)
      onQuit = answer == (active ? 0 : 1)
      if !active && answer == 0 {
        if busy() {
          onQuit = true
          return
        }
        restart = true
        NSApp.terminate(nil)
      }
    }
  }
  private func download() {
    guard let r = release else { return }
    task = Task {
      do {
        let p = Progress(totalUnitCount: Int64(r.size))
        progress = p
        showProgress()
        let data = try await Self.fetch(r.archive, limit: r.size, progress: p)
        try r.verify(data)
        try Task.checkCancellation()
        package = data
        endTransfer()
        if foreground && !presenting { offer() }
      } catch { failed(error) }
    }
  }
  private func failed(_ error: Error) {
    endTransfer()
    if foreground && !Task.isCancelled {
      _ = alert("更新未完成", error.localizedDescription, ["知道了"])
    }
  }
  func finish() {
    guard restart || onQuit, let r = release, let data = package else { return }
    do {
      try r.install(data, over: Bundle.main.bundleURL, current: current, restart: restart)
    } catch {
      if alert("未能安装更新", error.localizedDescription, ["关闭", "下载 DMG"]) == 1 {
        NSWorkspace.shared.open(r.dmg)
      }
    }
  }
}

private final class TransferWatch: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
  let limit: Int
  let progress: Progress?
  init(limit: Int, progress: Progress? = nil) {
    self.limit = limit
    self.progress = progress
  }
  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask,
    didFinishDownloadingTo location: URL
  ) {}
  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
  ) {
    if totalBytesWritten > limit { downloadTask.cancel() }
    progress?.completedUnitCount = totalBytesWritten
  }
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) { completionHandler(nil) }
}
