import Darwin
import Foundation
import Network

/// Listens for the SSDP-style NOTIFY packets Bambu printers broadcast on UDP 2021 (and answers to an M-SEARCH),
/// so the printer can be picked from a list and its IP address followed when DHCP changes it.
final class PrinterDiscovery {
    var onFound: ((DiscoveredPrinter) -> Void)?
    /// True when the search can't leave this Mac although it's on a network: macOS's Local Network permission
    /// is off (or its prompt still waiting for an answer). Delivered on the main queue, on changes only.
    var onBlocked: ((Bool) -> Void)?

    // Socket operations run on one queue. Read sources avoid idle polling or a thread per port.
    private let queue = DispatchQueue(label: "local.BambuControl.discovery")
    private var sources: [DispatchSourceRead] = []
    private var monitor: NWPathMonitor?
    private var networkUp = false
    private var blocked = false
    private var retry: DispatchSourceTimer?

    func start() {
        queue.async { [weak self] in self?.listen() }
    }

    private func listen() {
        guard monitor == nil else { return }
        for port: UInt16 in [2021, 1990] {
            guard let fd = Self.openSocket(port: port) else { continue }
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            source.setEventHandler { [weak self] in self?.receive(on: fd) }
            source.setCancelHandler { close(fd) }
            sources.append(source)
            source.resume()
        }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self, weak monitor] path in
            guard let self, let monitor, self.monitor === monitor else { return }
            self.networkUp = path.status == .satisfied
            if self.networkUp { self.requestAnnouncements() }
        }
        monitor.start(queue: queue)
        self.monitor = monitor
    }

    func stop() {
        queue.async { self.shutdown() }
    }

    deinit { shutdown() }

    private func shutdown() {
        monitor?.cancel()
        monitor = nil
        retry?.cancel()
        retry = nil
        sources.forEach { $0.cancel() }
        sources.removeAll()
        networkUp = false
        blocked = false
    }

    func search() {
        queue.async { [weak self] in self?.requestAnnouncements() }
    }

    /// Send from a listening socket because printers reply to the request's source port.
    private func requestAnnouncements() {
        guard let source = sources.first else { return }
        let fd = Int32(source.handle)
        let message = "M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1990\r\nMAN: \"ssdp:discover\"\r\nMX: 3\r\nST: urn:bambulab-com:device:3dprinter:1\r\n\r\n"
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
        var failures: [Int32] = []
        for (address, port) in [("239.255.255.250", UInt16(2021)), ("239.255.255.250", 1990), ("255.255.255.255", 2021)] {
            var addr = sockaddr_in()
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            inet_pton(AF_INET, address, &addr.sin_addr)
            let sent = message.withCString { ptr in
                withUnsafePointer(to: &addr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(fd, ptr, strlen(ptr), 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            if sent < 0 { failures.append(errno) }
        }
        // Denied local network access fails every send (EHOSTUNREACH) while the Mac is on a network;
        // without a network the sends fail too, with ENETUNREACH/ENETDOWN, and that's not a permission problem.
        let denied = self.networkUp && failures.count == 3 && !failures.contains { $0 == ENETUNREACH || $0 == ENETDOWN }
        self.setBlocked(denied)
    }

    /// On `queue`. While blocked, searches again every few seconds, so the printers turn up as soon as access is on.
    private func setBlocked(_ value: Bool) {
        if value, retry == nil, monitor != nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 5, repeating: 5)
            timer.setEventHandler { [weak self] in self?.requestAnnouncements() }
            timer.resume()
            retry = timer
        } else if !value {
            retry?.cancel()
            retry = nil
        }
        guard value != blocked else { return }
        blocked = value
        DispatchQueue.main.async { [weak self] in self?.onBlocked?(value) }
    }

    private static func openSocket(port: UInt16) -> Int32? {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout<Int32>.size))
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { close(fd); return nil }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = INADDR_ANY
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else { close(fd); return nil }
        var group = ip_mreq()
        inet_pton(AF_INET, "239.255.255.250", &group.imr_multiaddr)
        group.imr_interface.s_addr = INADDR_ANY
        setsockopt(fd, IPPROTO_IP, IP_ADD_MEMBERSHIP, &group, socklen_t(MemoryLayout<ip_mreq>.size))
        return fd
    }

    private func receive(on fd: Int32) {
        var buffer = [UInt8](repeating: 0, count: 4096)
        for _ in 0..<32 {
            var from = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buffer, buffer.count, 0, $0, &length) }
            }
            guard n > 0 else { return }
            var ip = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &from.sin_addr, &ip, socklen_t(INET_ADDRSTRLEN))
            let sender = String(cString: ip)
            let text = String(decoding: buffer[0..<n], as: UTF8.self)
            if let printer = Self.parse(text, sender: sender) {
                // A printer got through, so nothing is blocked (whatever the last search's sends said).
                setBlocked(false)
                DispatchQueue.main.async { [weak self] in self?.onFound?(printer) }
            }
        }
    }

    static func parse(_ text: String, sender: String) -> DiscoveredPrinter? {
        DiscoveredPrinter.parse(text, sender: sender)
    }
}
