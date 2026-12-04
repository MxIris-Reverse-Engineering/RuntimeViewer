import Foundation

/// The system's own socket calls, which every local socket connection makes
/// outside tests.
struct RuntimeDarwinSocketSystemCalls: RuntimeSocketSystemCalls {
    func accept(_ socketDescriptor: Int32) -> Int32 {
        Darwin.accept(socketDescriptor, nil, nil)
    }

    func receive(_ socketDescriptor: Int32, into buffer: UnsafeMutableRawBufferPointer) -> Int {
        Darwin.recv(socketDescriptor, buffer.baseAddress, buffer.count, 0)
    }

    func send(_ socketDescriptor: Int32, from buffer: UnsafeRawBufferPointer) -> Int {
        Darwin.send(socketDescriptor, buffer.baseAddress, buffer.count, 0)
    }

    /// Shuts a connected socket down, and wakes the `accept` blocked on a
    /// listening one.
    ///
    /// Darwin's `shutdown(2)` leaves a socket that is not connected alone —
    /// `soshutdown` answers `ENOTCONN` before it touches it — so it wakes no
    /// `accept` blocked on a listening socket, which then waits for the next
    /// client however long that takes, holding the socket and its port (CA.37
    /// of the 2026-12-04 codebase audit). Closing the socket would wake it,
    /// but not while another thread may still be about to use the number
    /// (`RuntimeSocketDescriptor`). A client does wake it: a connection made to
    /// the socket's own address, which the accepting loop takes and drops, as
    /// it is invalidated by then.
    func shutdown(_ socketDescriptor: Int32) {
        guard Darwin.shutdown(socketDescriptor, SHUT_RDWR) != 0, errno == ENOTCONN, Self.isListening(socketDescriptor) else { return }
        Self.connectToListeningSocket(socketDescriptor)
    }

    func close(_ socketDescriptor: Int32) {
        _ = Darwin.close(socketDescriptor)
    }

    // MARK: - Waking an Accept

    private static func isListening(_ socketDescriptor: Int32) -> Bool {
        var acceptsConnections: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(socketDescriptor, SOL_SOCKET, SO_ACCEPTCONN, &acceptsConnections, &length) == 0 else { return false }
        return acceptsConnections != 0
    }

    /// Connects to the IPv4 address the listening socket is bound to — the
    /// loopback address when it is bound to every address — and lets go of
    /// the connection once it is made, a second at most.
    private static func connectToListeningSocket(_ listeningSocketDescriptor: Int32) {
        var address = sockaddr_in()
        var addressLength = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &address) { addressPointer in
            addressPointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddressPointer in
                getsockname(listeningSocketDescriptor, socketAddressPointer, &addressLength)
            }
        }
        guard nameResult == 0, address.sin_family == sa_family_t(AF_INET) else { return }
        if address.sin_addr.s_addr == INADDR_ANY {
            address.sin_addr.s_addr = in_addr_t(INADDR_LOOPBACK).bigEndian
        }

        let wakingSocketDescriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard wakingSocketDescriptor >= 0 else { return }
        defer { _ = Darwin.close(wakingSocketDescriptor) }
        var noSignalOnBrokenPipe: Int32 = 1
        setsockopt(wakingSocketDescriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignalOnBrokenPipe, socklen_t(MemoryLayout<Int32>.size))
        // Not blocking: a listener whose queue is full would hold a blocking
        // connect for over a minute.
        _ = fcntl(wakingSocketDescriptor, F_SETFL, fcntl(wakingSocketDescriptor, F_GETFL) | O_NONBLOCK)

        let connectResult = withUnsafePointer(to: &address) { addressPointer in
            addressPointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddressPointer in
                connect(wakingSocketDescriptor, socketAddressPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connectResult != 0, errno == EINPROGRESS else { return }
        // Closing before the handshake is done would take the connection back
        // before it reaches the listener's queue.
        var pollDescriptor = pollfd(fd: wakingSocketDescriptor, events: Int16(POLLOUT), revents: 0)
        _ = poll(&pollDescriptor, 1, 1000)
    }
}
