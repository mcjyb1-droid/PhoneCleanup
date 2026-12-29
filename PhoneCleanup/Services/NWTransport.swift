import Foundation
import Network

/// 메일 서버와의 암호화(TLS) 연결
final class NWTransport: ByteTransport {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "mail.connection")

    init(host: String) {
        connection = NWConnection(host: NWEndpoint.Host(host), port: 993, using: .tls)
    }

    private final class Once {
        private var done = false
        private let lock = NSLock()
        func run(_ f: () -> Void) {
            lock.lock()
            let first = !done
            done = true
            lock.unlock()
            if first { f() }
        }
    }

    /// 시간이 지나면 연결을 끊어 기다리던 작업이 오류로 끝나게 한다.
    private func timer(_ seconds: Double) -> DispatchWorkItem {
        let c = connection
        let item = DispatchWorkItem { c.cancel() }
        queue.asyncAfter(deadline: .now() + seconds, execute: item)
        return item
    }

    func open() async throws {
        let once = Once(), timeout = timer(20)
        defer { timeout.cancel() }
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: once.run { k.resume() }
                case .failed(let e), .waiting(let e): once.run { k.resume(throwing: MailError.network(e.localizedDescription)) }
                case .cancelled: once.run { k.resume(throwing: MailError.network("응답 시간 초과")) }
                default: break
                }
            }
            connection.start(queue: queue)
        }
    }

    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { e in
                if let e { k.resume(throwing: MailError.network(e.localizedDescription)) } else { k.resume() }
            })
        }
    }

    func receive() async throws -> Data {
        let timeout = timer(60)
        defer { timeout.cancel() }
        return try await withCheckedThrowingContinuation { (k: CheckedContinuation<Data, Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 17) { data, _, done, e in
                if let data, !data.isEmpty { k.resume(returning: data) }
                else { k.resume(throwing: MailError.network(e?.localizedDescription ?? (done ? "서버가 연결을 끊었습니다" : "응답 없음"))) }
            }
        }
    }

    func close() { connection.cancel() }
}
