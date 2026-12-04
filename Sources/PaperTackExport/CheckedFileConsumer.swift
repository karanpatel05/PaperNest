import CoreGraphics
import Darwin
import Foundation

/// A file for a PDF context to write into that keeps the first write the
/// disk refused.
///
/// A PDF context reports no error of its own. Measured on a full disk (a
/// small HFS+ image with 192 KB free), a context writing to a URL dropped the
/// one write it could not make, a page's 3 MB picture, and still finished
/// the file. That left an 8.8 KB PDF which opens with its page and without
/// the picture. Through this consumer the export fails instead
/// (`finish` throws the system's reason, `ENOSPC` there), and nothing cut
/// short is handed over.
final class CheckedFileConsumer {
    private var descriptor: Int32
    private var failure: (any Error)?

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    /// A new file at `url` and the consumer a PDF context writes it through.
    /// The consumer keeps the file object alive for as long as the context
    /// holds it.
    static func create(at url: URL) throws -> (file: CheckedFileConsumer, consumer: CGDataConsumer) {
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        let file = CheckedFileConsumer(descriptor: descriptor)
        var callbacks = CGDataConsumerCallbacks(
            putBytes: { info, buffer, count in
                guard let info else { return 0 }
                return Unmanaged<CheckedFileConsumer>.fromOpaque(info).takeUnretainedValue().put(buffer, count)
            },
            releaseConsumer: { info in
                guard let info else { return }
                Unmanaged<CheckedFileConsumer>.fromOpaque(info).release()
            })
        let retained = Unmanaged.passRetained(file)
        guard let consumer = CGDataConsumer(info: retained.toOpaque(), cbks: &callbacks) else {
            retained.release()
            file.close()
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(EIO))
        }
        return (file, consumer)
    }

    /// Writes all of `count` bytes, or stops at the first refusal and keeps
    /// it; nothing more is written after one.
    private func put(_ buffer: UnsafeRawPointer, _ count: Int) -> Int {
        guard failure == nil, descriptor >= 0 else { return 0 }
        var offset = 0
        while offset < count {
            let written = Darwin.write(descriptor, buffer + offset, count - offset)
            if written < 0 {
                if errno == EINTR { continue }
                failure = NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                return offset
            }
            offset += written
        }
        return count
    }

    /// Closes the file once the context is finished with it, throwing the
    /// first write the disk refused, or a failure to flush it.
    func finish() throws {
        if descriptor >= 0 {
            if fsync(descriptor) != 0, failure == nil { failure = NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            if Darwin.close(descriptor) != 0, failure == nil { failure = NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            descriptor = -1
        }
        if let failure { throw failure }
    }

    /// Closes the file without asking how it went, for an export already
    /// failing for another reason.
    func close() {
        if descriptor >= 0 {
            Darwin.close(descriptor)
            descriptor = -1
        }
    }
}
