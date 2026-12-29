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
    }

    /// Creates the file, readable for the user only, and never replaces one.
    static func write(_ text: String, to path: String) throws {
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else {
            if errno == EEXIST { throw exists(path) }
            throw ToolError.invalidParameter(
                "output_path: \(String(cString: strerror(errno))): \(sanitizeErrorMessage(path))")
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        do {
            try handle.write(contentsOf: Data(text.utf8))
            try handle.close()
        } catch {
            try? handle.close()
            unlink(path)  // This call created it, and half a result looks like a whole one.
            throw ToolError.invalidParameter(
                "output_path: could not be written completely, and was removed: \(sanitizeErrorMessage(path))")
        }
    }

    private static func exists(_ path: String) -> ToolError {
        .invalidParameter(
            "output_path already exists and is not replaced: \(sanitizeErrorMessage(path))")
    }
}
