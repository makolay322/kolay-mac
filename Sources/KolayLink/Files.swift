import Foundation

/// A file on its way into Downloads, hidden until it is complete.
final class Incoming {
    private let directory: URL
    private let part: URL
    private let handle: FileHandle

    init(in directory: URL) throws {
        self.directory = directory
        part = directory.appendingPathComponent(".kolaylink-\(UUID().uuidString).part")
        let descriptor = open(part.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
        guard descriptor >= 0 else { throw Proto.Failure("rejected") }
        handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    func write(_ data: Data) throws { try handle.write(contentsOf: data) }

    /// Gives the file its name; an existing file is never replaced.
    func publish(as name: String) throws -> URL {
        try handle.close()
        let stem = (name as NSString).deletingPathExtension, suffix = (name as NSString).pathExtension
        for number in 1...99 {
            let candidate = number == 1 ? name : "\(stem) (\(number))" + (suffix.isEmpty ? "" : ".\(suffix)")
            let target = directory.appendingPathComponent(candidate)
            // link() fails if anything, even a symbolic link, already has the name.
            if link(part.path, target.path) == 0 { return target }
            if errno != EEXIST { break }
        }
        throw Proto.Failure("rejected")
    }

    /// Removes the working name; a published file stays.
    deinit { unlink(part.path) }
}

/// The one file waiting to be fetched by the phone.
struct Outgoing {
    let url: URL
    let name: String
    let size: Int
    let id = UUID().uuidString

    init(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize,
              Proto.validFileName(url.lastPathComponent) else { throw Proto.Failure("bad_message") }
        self.url = url
        self.name = url.lastPathComponent
        self.size = size
    }
}
