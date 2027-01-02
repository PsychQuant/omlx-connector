import Foundation
import OmlxConnectorCore

#if canImport(Darwin)
    import Darwin
#endif

/// A folder for the files of one launch that hold the API key. Every user of the Mac can read a
/// command line (#8), and only this user can read these.
///
/// - `settings.json` is what this launch passes with `--settings`.
/// - `omlx/` holds the settings of oMLX with another key, when one is needed (#64), and
///   `bin/claude` gives Claude Code the variables of the user back.
/// - `claude` names the folder in which Claude Code keeps its background sessions.
///
/// Claude Code reads `settings.json` again when it moves a session to the background, and when it
/// starts one again days later. So the end of the first process is not the end of the folder:
/// it stays as long as a process or a background session names it.
struct SessionFolder {

    let url: URL
    var payload: URL { url.appendingPathComponent("settings.json") }
    var omlx: URL { url.appendingPathComponent("omlx") }
    private var claude: URL { url.appendingPathComponent("claude") }

    static func parent(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        let home = ProbeTarget.nonEmpty(environment["HOME"]) ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent("Library/Caches/omlx-claude")
    }

    // MARK: Before the session

    /// The process keeps its number when it becomes `omlx` and then Claude Code.
    static func create(
        in parent: URL, process: Int32 = getpid(),
        claudeFolder: URL = LaunchSettings.userConfigDirectory()
    ) throws -> SessionFolder {
        let files = FileManager.default
        try files.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let folder = SessionFolder(url: parent.appendingPathComponent("\(process)-\(startTime(of: process) ?? 0)"))
        folder.remove()  // Of a launch in this process that failed.
        try files.createDirectory(at: folder.url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do { try write(Data(claudeFolder.path.utf8), to: folder.claude) } catch { folder.remove(); throw error }
        return folder
    }

    /// The settings of oMLX with `key`, for `omlx launch`, which takes a key from there or from
    /// its command line and from nowhere else. `nil` when it has that key already, or when its
    /// settings cannot be read here; then nothing changes for it.
    func makeOmlxSettings(key: String, environment: [String: String] = ProcessInfo.processInfo.environment) throws -> URL? {
        var settings: [String: Any] = [:]
        switch OmlxSettings.contents(environment: environment) {
        case .absent: break
        case .uncheckable: return nil
        case .text(let text, _):
            guard OmlxSettings.apiKey(in: text) != key else { return nil }
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard JSONText.duplicateKeys(in: text).isEmpty,
                    let parsed = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
                else { return nil }
                settings = parsed
            }
        }
        var auth = settings["auth"] as? [String: Any] ?? [:]
        auth["api_key"] = key
        settings["auth"] = auth
        try FileManager.default.createDirectory(
            at: omlx, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try Self.write(
            JSONSerialization.data(withJSONObject: settings), to: omlx.appendingPathComponent("settings.json"))
        return omlx
    }

    /// Makes the program that oMLX finds as `claude`: it sets the variables back that this launch
    /// changes for oMLX, and becomes Claude Code. Otherwise the session has them, and so does the
    /// background service that it starts, which goes on for sessions of other launches.
    /// `nil` when there is no Claude Code; then oMLX stops by itself.
    func makeStarter(environment: [String: String] = ProcessInfo.processInfo.environment) throws -> URL? {
        let path = environment["PATH"] ?? ""
        let home = ProbeTarget.nonEmpty(environment["HOME"]) ?? NSHomeDirectory()
        // Where oMLX looks, in this order.
        let places = path.split(separator: ":").map { $0 + "/claude" } + [home + "/.claude/local/claude"]
        guard let claude = places.first(where: { place in
            var isFolder: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: place, isDirectory: &isFolder)
            return exists && !isFolder.boolValue && FileManager.default.isExecutableFile(atPath: place)
        }) else { return nil }
        func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let base = environment["OMLX_BASE_PATH"].map { "export OMLX_BASE_PATH=" + quoted($0) } ?? "unset OMLX_BASE_PATH"
        let bin = url.appendingPathComponent("bin")
        try FileManager.default.createDirectory(
            at: bin, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let script = "#!/bin/sh\n\(base)\nexport PATH=\(quoted(path))\nexec \(quoted(claude)) \"$@\"\n"
        let file = bin.appendingPathComponent("claude")
        try Self.write(Data(script.utf8), to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        return bin
    }

    /// Writes a new file that only the user can read, from its first moment.
    static func write(_ data: Data, to file: URL) throws {
        let descriptor = open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.close()
    }

    // MARK: After the session

    func remove() { try? FileManager.default.removeItem(at: url) }

    /// Removes the folders that nothing uses any more, also after a crash or a restart of the Mac.
    static func removeUnused(in parent: URL) {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []).filter { name in
            owner(of: name).map { hasEnded(process: $0.process, started: $0.started) } ?? false
        }
        guard !names.isEmpty else { return }
        let processes = argumentsOfProcesses()
        for name in names {
            let folder = SessionFolder(url: parent.appendingPathComponent(name))
            let mark = Data("omlx-claude/\(name)/".utf8)
            if !processes.contains(where: { $0.range(of: mark) != nil }), !folder.isNamedByABackgroundSession(mark) {
                folder.remove()
            }
        }
    }

    /// Where Claude Code 2.1.358 writes the `--settings` of its background sessions (measured).
    private func isNamedByABackgroundSession(_ mark: Data) -> Bool {
        let files = FileManager.default
        guard let data = files.contents(atPath: claude.path) else { return false }
        let home = URL(fileURLWithPath: String(decoding: data, as: UTF8.self))
        let jobs = home.appendingPathComponent("jobs")
        let states = ((try? files.contentsOfDirectory(atPath: jobs.path)) ?? [])
            .map { jobs.appendingPathComponent($0).appendingPathComponent("state.json") }
        return ([home.appendingPathComponent("daemon/roster.json")] + states)
            .contains { files.contents(atPath: $0.path)?.range(of: mark) != nil }
    }

    /// The arguments and the first variables of every other process of this user.
    private static func argumentsOfProcesses() -> [Data] {
        var numbers = [pid_t](repeating: 0, count: 16384)
        let bytes = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &numbers, Int32(numbers.count * MemoryLayout<pid_t>.size))
        return numbers.prefix(max(0, Int(bytes)) / MemoryLayout<pid_t>.size).compactMap { process in
            guard process > 0, process != getpid() else { return nil }
            var name = [CTL_KERN, KERN_PROCARGS2, process]
            var size = 0
            guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
            var data = Data(count: size)
            guard data.withUnsafeMutableBytes({ sysctl(&name, 3, $0.baseAddress, &size, nil, 0) }) == 0 else { return nil }
            return data.prefix(size)
        }
    }

    static func owner(of name: String) -> (process: Int32, started: Int)? {
        let parts = name.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let process = Int32(parts[0]), process > 0, let started = Int(parts[1]) else { return nil }
        return (process, started)
    }

    /// Whether that process is gone. Without an answer it is not. A number alone says too little:
    /// macOS gives it to another process later.
    static func hasEnded(process: Int32, started: Int) -> Bool {
        if kill(process, 0) != 0, errno == ESRCH { return true }
        return startTime(of: process).map { $0 != started } ?? false
    }

    /// When the process started, in seconds. 0 when it has ended and its parent does not know yet.
    static func startTime(of process: Int32) -> Int? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        // The 1 asks for a process that has ended, too.
        guard proc_pidinfo(process, PROC_PIDTBSDINFO, 1, &info, size) == size else { return nil }
        return info.pbi_status == UInt32(SZOMB) ? 0 : Int(info.pbi_start_tvsec)
    }

    // MARK: The process that waits

    /// Nobody runs this by hand: `omlx-claude --finish-session <folder>` waits for the end of the
    /// session and then removes its folder, unless something still uses it. This program itself is gone by then, because it
    /// became Claude Code.
    static let waitOption = "--finish-session"

    func waitInBackground() {
        var size = UInt32(PATH_MAX)
        var buffer = [CChar](repeating: 0, count: Int(size))
        guard _NSGetExecutablePath(&buffer, &size) == 0 else { return }
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        // A session of its own: closing the terminal must not end it before its work is done.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        for descriptor in 0...2 as ClosedRange<Int32> {
            posix_spawn_file_actions_addopen(&actions, descriptor, "/dev/null", O_RDWR, 0)
        }
        let words: [String] = [LauncherIdentity.name, Self.waitOption, url.path]  // Swift 6.3 needs the type
        var arguments: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) } + [nil]
        var home: [UnsafeMutablePointer<CChar>?] = [nil]  // No variables: one of them is the key.
        var child: pid_t = 0
        // When this fails, a later launch removes the folder.
        _ = posix_spawn(&child, buffer, &actions, &attributes, &arguments, &home)
        arguments.forEach { free($0) }
        posix_spawn_file_actions_destroy(&actions)
        posix_spawnattr_destroy(&attributes)
    }

    static func waitAndFinish(path: String) {
        let url = URL(fileURLWithPath: path)
        // Only a folder that this program made: the name is its, and so is the folder above.
        guard url.deletingLastPathComponent().lastPathComponent == "omlx-claude",
            let (process, started) = owner(of: url.lastPathComponent)
        else { return }
        let queue = kqueue()
        var event = kevent(
            ident: UInt(process), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_ONESHOT),
            fflags: NOTE_EXIT, data: 0, udata: nil)
        if kevent(queue, &event, 1, nil, 0, nil) == 0, startTime(of: process) == started {
            var ended = Darwin.kevent()
            while kevent(queue, nil, 0, &ended, 1, nil) < 0, errno == EINTR {}
        }
        removeUnused(in: url.deletingLastPathComponent())
    }
}
