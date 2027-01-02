import Foundation

/// Reading the input and writing the output of a tool that was given file paths (#47).
///
/// The caller is a cloud model that must not learn what is in the files. So the errors
/// here name the path and the problem and never quote the content.
enum TextFile {
    static let maxInputBytes = 10 * 1024 * 1024

    /// The path in `parameter`: absolute, or starting with `~/`. A relative path would
    /// depend on the folder that the client started this server in, which nobody sees.
    static func path(_ raw: String, parameter: String) throws -> String {
        let path = raw.hasPrefix("~/") ? NSHomeDirectory() + raw.dropFirst() : raw
        guard path.hasPrefix("/"), !path.contains("\0") else {
            throw ToolError.invalidParameter("\(parameter) must be an absolute path or start with ~/")
        }
        return path
    }

    /// The text in the file, without a byte order mark.
    static func read(_ path: String) throws -> String {
        func fail(_ problem: String) -> ToolError {
            .invalidParameter("input_path: \(problem): \(sanitizeErrorMessage(path))")
        }
        // O_NONBLOCK: opening a named pipe would otherwise wait for a writer.
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw fail(String(cString: strerror(errno))) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var status = stat()
        guard fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFREG else {
            throw fail("not a regular file")
        }
        guard status.st_size <= maxInputBytes else {
            throw fail("larger than \(maxInputBytes / 1024 / 1024) MB")
        }
        let data: Data
        do {
            data = try handle.readToEnd() ?? Data()
        } catch {
            throw fail("could not be read")
        }
        guard data.count <= maxInputBytes else {  // It grew after the check above.
            throw fail("larger than \(maxInputBytes / 1024 / 1024) MB")
        }
        guard var text = String(data: data, encoding: .utf8), !text.contains("\0") else {
            throw fail("not a UTF-8 text file (for a PDF or a Word file, extract the text first)")
        }
        // Newer versions of Foundation have dropped the mark already.
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw fail("there is no text in the file")
        }
        return text
    }

    /// Finds what would make `write` fail, before the model spends minutes on the text.
    static func checkOutput(_ path: String) throws {
        var status = stat()
        guard lstat(path, &status) != 0 else { throw exists(path) }
        guard errno == ENOENT || errno == ENOTDIR else {
            throw ToolError.invalidParameter(
                "output_path: \(String(cString: strerror(errno))): \(sanitizeErrorMessage(path))")
        }
        guard !path.hasSuffix("/") else {
            throw ToolError.invalidParameter("output_path has to name a file, not a folder")
        }
        let folder = (path as NSString).deletingLastPathComponent
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else {
            throw ToolError.invalidParameter(
                "output_path: the folder does not exist: \(sanitizeErrorMessage(folder))")
        }
        guard access(folder, W_OK) == 0 else {
            throw ToolError.invalidParameter(
                "output_path: no permission to write in \(sanitizeErrorMessage(folder))")
        }
        guard isForDocuments(folder: folder, name: (path as NSString).lastPathComponent) else {
            throw ToolError.invalidParameter(
                "output_path: hidden files and folders and ~/Library are refused, except for cloud "
                    + "folders in ~/Library: \(sanitizeErrorMessage(path))")
        }
    }

    /// Whether a new file there is a document. Programs read their settings, and the system
    /// what to start, from hidden files and from `~/Library`, and a model wrote the text.
    ///
    /// `~/Library` is found by its identity, not by its path: macOS has a second path to
    /// every home folder, `/System/Volumes/Data/Users/...`, that `realpath` keeps.
    private static func isForDocuments(folder: String, name: String) -> Bool {
        guard !name.hasPrefix("."), let real = realpath(folder, nil) else { return false }
        defer { free(real) }
        var place = String(cString: real)
        guard !place.split(separator: "/").contains(where: { $0.hasPrefix(".") }) else { return false }
        let library = identity(NSHomeDirectory() + "/Library")
        var child = ""
        while place != "/" {
            if let library, identity(place) == library {
                return ["cloudstorage", "mobile documents"].contains(child.lowercased())
            }
            child = (place as NSString).lastPathComponent
            place = (place as NSString).deletingLastPathComponent
        }
        return true
    }

    private static func identity(_ path: String) -> [UInt64]? {
        var status = stat()
        guard stat(path, &status) == 0 else { return nil }
        return [UInt64(bitPattern: Int64(status.st_dev)), status.st_ino]
    }

    /// Creates the file, readable for the user only, and never replaces one. A call that is
    /// cancelled before the file is complete leaves none.
    static func write(
        _ text: String, to path: String, close: (FileHandle) throws -> Void = { try $0.close() }
    ) throws {
        try checkOutput(path)  // Again: minutes have passed.
        try Task.checkCancellation()
        let descriptor = try create(path)
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        // Which file is ours. On exFAT and FAT the number changes whenever an empty file gets
        // contents or the other way round, so it is read again before each use.
        var ours = stat()
        func readNumber() { if fstat(descriptor, &ours) != 0 { ours = stat() } }
        var isOpen = true
        do {
            try handle.write(contentsOf: Data(text.utf8))
            try Task.checkCancellation()
            readNumber()
            isOpen = false  // After a failed close too: another file can have its number already.
            try close(handle)
            try Task.checkCancellation()
        } catch {
            // This call created it, and half a result looks like a whole one. A folder can
            // allow a new file and refuse to delete it: then the file is emptied.
            let isEmpty = isOpen && ftruncate(descriptor, 0) == 0
            if isOpen { readNumber() }
            defer { if isOpen { try? handle.close() } }
            var now = stat()
            let isThere = lstat(path, &now) == 0
            let reason = errno
            let rest: String
            if !isThere, reason == ENOENT {
                rest = "is gone"
            } else if isThere, ours.st_ino != 0, now.st_dev != ours.st_dev || now.st_ino != ours.st_ino {
                rest = "another file is there now"  // Not ours to remove.
            } else if isThere, ours.st_ino != 0, unlink(path) == 0 {
                rest = "was removed"
            } else {
                rest = isEmpty ? "is empty now" : "could not be removed: it can hold a part of the result"
            }
            if error is CancellationError { throw error }
            throw ToolError.invalidParameter(
                "output_path: could not be written completely, and \(rest): \(sanitizeErrorMessage(path))")
        }
    }

    /// A descriptor of the new, empty file. Its access is complete from the first moment.
    ///
    /// A new file normally takes over the access list of its folder, and an entry there can let
    /// others read it whatever the mode says. Removing the list afterwards would be too late
    /// for somebody who has opened the file in between.
    static func create(
        _ path: String, openWithAccess: (String, Int32, filesec_t) -> Int32 = { openx_np($0, $1, $2) }
    ) throws -> Int32 {
        guard let access = filesec_init(), var list = acl_init(1) else { throw CocoaError(.fileWriteUnknown) }
        defer {
            acl_free(UnsafeMutableRawPointer(list))
            filesec_free(access)
        }
        var flags: acl_flagset_t?
        var mode = S_IRUSR | S_IWUSR
        guard acl_get_flagset_np(UnsafeMutableRawPointer(list), &flags) == 0,
            acl_add_flag_np(flags, ACL_FLAG_NO_INHERIT) == 0,
            filesec_set_property(access, FILESEC_MODE, &mode) == 0,
            filesec_set_property(access, FILESEC_ACL, &list) == 0
        else { throw CocoaError(.fileWriteUnknown) }

        let options = O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC
        var descriptor = openWithAccess(path, options, access)
        if descriptor < 0, errno == EINVAL || errno == ENOTSUP {
            // A disk without access lists, such as exFAT, refuses the list. It has none to take over.
            descriptor = open(path, options, mode)
            if descriptor >= 0, let list = acl_get_fd_np(descriptor, ACL_TYPE_EXTENDED) {
                acl_free(UnsafeMutableRawPointer(list))
                close(descriptor)
                unlink(path)
                throw CocoaError(.fileWriteNoPermission)
            }
        }
        guard descriptor >= 0 else {
            if errno == EEXIST { throw exists(path) }
            throw ToolError.invalidParameter(
                "output_path: \(String(cString: strerror(errno))): \(sanitizeErrorMessage(path))")
        }
        return descriptor
    }

    private static func exists(_ path: String) -> ToolError {
        .invalidParameter(
            "output_path already exists and is not replaced: \(sanitizeErrorMessage(path))")
    }
}
