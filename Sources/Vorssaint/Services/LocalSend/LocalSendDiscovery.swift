// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Network

// Zenith fork: LocalSend's multicast discovery. Every LocalSend device joins
// 224.0.0.167:53317 and says who it is there: "announce": true asks everyone
// to answer (by POST /register to the announcer, or a multicast reply with
// "announce": false). This joins the group only while LocalSend is on, reads
// what arrives as it arrives (no polling) and sends only when asked to:
// when LocalSend starts, when the network changes and while the send panel
// is open. Never compiled into the tests, which stay off the network.

final class LocalSendDiscovery {
    /// A device's message and the address it came from, on `queue`.
    var onMessage: ((LocalSendDeviceInfo, String) -> Void)?
    /// Joined (true) or lost (false) the group, on `queue`.
    var onReady: ((Bool) -> Void)?

    private let queue: DispatchQueue
    private var group: NWConnectionGroup?
    private var retry: DispatchWorkItem?
    private var retryDelay: TimeInterval = 2
    private var running = false

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    func start() {
        queue.async { [self] in
            guard !running else { return }
            running = true
            join()
        }
    }

    func stop() {
        queue.async { [self] in
            running = false
            retry?.cancel()
            retry = nil
            leave()
        }
    }

    /// Says who this Mac is to the group; `announce` asks everyone to answer.
    func send(_ info: LocalSendDeviceInfo, announce: Bool) {
        queue.async { [self] in
            guard let group, running else { return }
            var message = info
            message.announce = announce
            group.send(content: LocalSendMessages.encode(message)) { _ in }
        }
    }

    private func join() {
        guard running, group == nil,
              let multicast = try? NWMulticastGroup(for: [.hostPort(host: NWEndpoint.Host(LocalSendProtocol.multicastHost),
                                                                    port: NWEndpoint.Port(rawValue: LocalSendProtocol.port)!)])
        else { return scheduleRetry() }
        let parameters = NWParameters.udp
        // The LocalSend app on this same Mac listens on the same port.
        parameters.allowLocalEndpointReuse = true
        parameters.includePeerToPeer = false
        let group = NWConnectionGroup(with: multicast, using: parameters)
        group.setReceiveHandler(maximumMessageSize: 16 * 1024, rejectOversizedMessages: true) { [weak self] message, content, _ in
            guard let self, let content,
                  let info = LocalSendMessages.decode(LocalSendDeviceInfo.self, from: content),
                  let endpoint = message.remoteEndpoint,
                  let address = LocalSendPeerAddress.host(of: endpoint) else { return }
            self.onMessage?(info, address.host)
        }
        group.stateUpdateHandler = { [weak self, weak group] state in
            guard let self, let group, self.group === group else { return }
            switch state {
            case .ready:
                self.retryDelay = 2
                self.onReady?(true)
            case .failed, .cancelled:
                self.leave()
                self.onReady?(false)
                self.scheduleRetry()
            default:
                break
            }
        }
        self.group = group
        group.start(queue: queue)
    }

    private func leave() {
        group?.stateUpdateHandler = nil
        group?.cancel()
        group = nil
    }

    /// Tries again later, waiting longer each time up to a minute: a Mac
    /// without a network has nothing to join until it gets one.
    private func scheduleRetry() {
        guard running, retry == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.retry = nil
            self.join()
        }
        retry = work
        queue.asyncAfter(deadline: .now() + retryDelay, execute: work)
        retryDelay = min(60, retryDelay * 2)
    }

    /// The network changed: join again so the group follows the new interface.
    func rejoin() {
        queue.async { [self] in
            guard running else { return }
            retry?.cancel()
            retry = nil
            retryDelay = 2
            leave()
            join()
        }
    }
}
