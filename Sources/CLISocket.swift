import CryptoKit
import Darwin
import Foundation

struct SocketError: Error {
    let code: Int32
    init(_ code: Int32 = errno) { self.code = code }
}

struct CLIEndpoint {
    let directory: URL
    private let address: sockaddr_un

    init(bundleID: String) throws {
        var temp = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = confstr(_CS_DARWIN_USER_TEMP_DIR, &temp, temp.count)
        guard length > 0, length <= temp.count else { throw SocketError(ENOENT) }
        let key = SHA256.hash(data: Data(bundleID.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        directory = URL(fileURLWithPath: String(cString: temp), isDirectory: true).appendingPathComponent("lm-" + key)
        let path = directory.appendingPathComponent("s").path
        var addr = sockaddr_un()
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else { throw SocketError(ENAMETOOLONG) }
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: bytes.map { UInt8(bitPattern: $0) }) }
        address = addr
    }

    var path: String { directory.appendingPathComponent("s").path }

    func withAddress<T>(_ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        withUnsafePointer(to: address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(address.sun_len)) }
        }
    }

    func connect() throws -> Int32 {
        let fd = try CLIStream.open()
        do {
            guard withAddress({ Darwin.connect(fd, $0, $1) }) == 0 else { throw SocketError() }
            try CLIStream.requireLocalPeer(fd)
            return fd
        } catch {
            close(fd)
            throw error
        }
    }
}

enum CLIStream {
    static let requestLimit = 64 * 1024
    static let responseLimit = 8 * 1024 * 1024

    static func open() throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketError() }
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else {
            let error = SocketError()
            close(fd)
            throw error
        }
        return fd
    }
    static func requireLocalPeer(_ fd: Int32) throws {
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == geteuid() else { throw SocketError(EACCES) }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw SocketError() }
        var enabled: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw SocketError()
        }
    }
    private static func wait(_ fd: Int32, for event: Int16, until deadline: TimeInterval) throws {
        while true {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw SocketError(ETIMEDOUT) }
            var descriptor = pollfd(fd: fd, events: event, revents: 0)
            let result = poll(&descriptor, 1, Int32(ceil(remaining * 1000)))
            if result > 0 { return }
            if result < 0 && errno == EINTR { continue }
            throw SocketError(result == 0 ? ETIMEDOUT : errno)
        }
    }
    static func read(_ fd: Int32, limit: Int, timeout: TimeInterval) throws -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while true {
            try wait(fd, for: Int16(POLLIN), until: deadline)
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count == 0 { return data }
            if count < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                throw SocketError()
            }
            guard data.count + count <= limit else { throw SocketError(EMSGSIZE) }
            data.append(contentsOf: buffer.prefix(count))
        }
    }
    static func write(_ data: Data, to fd: Int32, timeout: TimeInterval) throws {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        try data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var sent = 0
            while sent < bytes.count {
                try wait(fd, for: Int16(POLLOUT), until: deadline)
                let count = Darwin.write(fd, base.advanced(by: sent), bytes.count - sent)
                if count > 0 { sent += count }
                else if count == 0 || (errno != EINTR && errno != EAGAIN) { throw SocketError(EPIPE) }
            }
        }
        guard shutdown(fd, SHUT_WR) == 0 else { throw SocketError() }
    }
}

final class CLIServer {
    private let endpoint: CLIEndpoint
    private let lockFD: Int32
    private let listener: Int32
    private var source: DispatchSourceRead?
    private let queue = DispatchQueue(label: "LingMinder.CLI")

    init(bundleID: String) throws {
        let endpoint = try CLIEndpoint(bundleID: bundleID)
        let path = endpoint.directory.path
        guard mkdir(path, 0o700) == 0 || errno == EEXIST else { throw SocketError() }
        var info = stat()
        guard lstat(path, &info) == 0, info.st_uid == geteuid(),
              info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o777 == 0o700 else { throw SocketError(EACCES) }
        let lockFD = Darwin.open(endpoint.directory.appendingPathComponent("lock").path,
                                 O_CREAT | O_CLOEXEC | O_RDWR | O_NOFOLLOW, 0o600)
        guard lockFD >= 0 else { throw SocketError() }
        guard flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
            let error = SocketError(); close(lockFD); throw error
        }
        do {
            let listener = try CLIStream.open()
            _ = unlink(endpoint.path)
            guard endpoint.withAddress({ bind(listener, $0, $1) }) == 0,
                  chmod(endpoint.path, 0o600) == 0,
                  listen(listener, 32) == 0 else {
                let error = SocketError()
                close(listener); _ = unlink(endpoint.path)
                throw error
            }
            self.endpoint = endpoint
            self.lockFD = lockFD
            self.listener = listener
        } catch {
            close(lockFD)
            throw error
        }
    }

    func start(_ handle: @escaping (CLICommand) throws -> CLIResponse) {
        let listener = self.listener
        let source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: queue)
        source.setEventHandler {
            let fd = accept(listener, nil, nil)
            guard fd >= 0 else { return }
            defer { close(fd) }
            do {
                try CLIStream.requireLocalPeer(fd)
                let data = try CLIStream.read(fd, limit: CLIStream.requestLimit, timeout: 2)
                let response: CLIResponse
                do {
                    let decoder = JSONDecoder()
                    let header = try decoder.decode(ProtocolHeader.self, from: data)
                    guard header.apiVersion == CLIRequest.version else {
                        throw CLIFailure(.protocolMismatch, "The app and CLI use different protocol versions.")
                    }
                    let request = try decoder.decode(CLIRequest.self, from: data)
                    response = try DispatchQueue.main.sync { try handle(request.command) }
                } catch let failure as CLIFailure {
                    response = CLIResponse(error: failure)
                } catch let failure as CoreError {
                    let code: CLIFailure.Code
                    switch failure {
                    case .invalidMinutes, .invalidTime: code = .invalidArguments
                    case .missingItem: code = .notFound
                    case .database: code = .storageError
                    }
                    response = CLIResponse(error: CLIFailure(code, failure.localizedDescription))
                } catch is DecodingError {
                    response = CLIResponse(error: CLIFailure(.invalidArguments, "Invalid CLI request."))
                } catch {
                    response = CLIResponse(error: CLIFailure(.storageError, error.localizedDescription))
                }
                var output = try CLIResponse.json(response)
                if output.count > CLIStream.responseLimit {
                    output = try CLIResponse.json(CLIResponse(error: CLIFailure(.storageError, "Response too large. For lists, lower --limit.")))
                }
                try CLIStream.write(output, to: fd, timeout: 2)
            } catch { /* A disconnected or invalid peer must not interrupt the app. */ }
        }
        source.setCancelHandler { close(listener) }
        self.source = source
        source.resume()
    }

    deinit {
        _ = unlink(endpoint.path)
        if let source { source.cancel() } else { close(listener) }
        close(lockFD)
    }

    private struct ProtocolHeader: Decodable { let apiVersion: Int }
}
