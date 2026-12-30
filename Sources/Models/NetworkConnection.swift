import Foundation

nonisolated enum TransportProtocol: String, Sendable, Hashable {
    case tcp = "TCP"
    case udp = "UDP"
}

nonisolated enum AddressFamily: String, Sendable, Hashable {
    case ipv4 = "IPv4"
    case ipv6 = "IPv6"
}

/// TCP connection states, matching `TCPS_*` in `<netinet/tcp_fsm.h>`.
nonisolated enum TCPState: Int32, Sendable, Hashable {
    case closed = 0, listen, synSent, synReceived, established, closeWait, finWait1, closing, lastAck, finWait2, timeWait

    var localizedName: String {
        switch self {
        case .closed: String(localized: "Closed", comment: "TCP state")
        case .listen: String(localized: "Listening", comment: "TCP state")
        case .synSent: String(localized: "SYN Sent", comment: "TCP state")
        case .synReceived: String(localized: "SYN Received", comment: "TCP state")
        case .established: String(localized: "Established", comment: "TCP state")
        case .closeWait: String(localized: "Close Wait", comment: "TCP state")
        case .finWait1: String(localized: "FIN Wait 1", comment: "TCP state")
        case .closing: String(localized: "Closing", comment: "TCP state")
        case .lastAck: String(localized: "Last ACK", comment: "TCP state")
        case .finWait2: String(localized: "FIN Wait 2", comment: "TCP state")
        case .timeWait: String(localized: "Time Wait", comment: "TCP state")
        }
    }
}

/// A socket from the kernel's protocol control block tables.
nonisolated struct NetworkConnection: Sendable, Hashable, Identifiable {
    /// Kernel PCB handle; unique for the socket's lifetime.
    let id: UInt64
    let transport: TransportProtocol
    let family: AddressFamily
    let localAddress: String
    let localPort: UInt16
    let remoteAddress: String
    let remotePort: UInt16
    /// Only set for TCP sockets.
    let tcpState: TCPState?
    /// Process that owns (or last used) the socket; 0 when unknown.
    let pid: Int32
    /// Name of the owning app; `nil` for processes that aren't apps (see `ConnectionsModel`).
    var processName: String?

    var stateName: String {
        if let tcpState { return tcpState.localizedName }
        return remotePort == 0
            ? String(localized: "Bound", comment: "UDP socket state without a remote peer")
            : String(localized: "Connected", comment: "UDP socket state with a remote peer")
    }

    var isListening: Bool { tcpState == .listen || (transport == .udp && remotePort == 0) }

    // Sort keys for Table columns.
    var protocolSortKey: String { transport.rawValue + family.rawValue }
    var processSortKey: String { processName ?? "" }
    var localSortKey: String { localAddress + ":\(localPort)" }
    var remoteSortKey: String { remoteAddress + ":\(remotePort)" }
    var localPortSortKey: Int { Int(localPort) }
    var remotePortSortKey: Int { Int(remotePort) }
    var pidSortKey: Int { Int(pid) }
}
