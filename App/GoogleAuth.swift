import AppKit
import CryptoKit
import Foundation
import Network

/// OAuth 2.0 for installed apps: browser sign-in, PKCE, loopback redirect to 127.0.0.1.
enum GoogleAuth {
    enum AuthError: LocalizedError {
        case listener(String)
        case denied(String)
        case stateMismatch
        case noRefreshToken

        var errorDescription: String? {
            switch self {
            case .listener(let m): return "Couldn't start local sign-in listener: \(m)"
            case .denied(let m): return "Google sign-in failed: \(m)"
            case .stateMismatch: return "Sign-in response didn't match the request."
            case .noRefreshToken: return "Google didn't return a refresh token. Try again."
            }
        }
    }

    static func signIn(client: GoogleClient) async throws -> GoogleToken {
        let verifier = randomURLSafe(64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        let state = randomURLSafe(24)

        let receiver = try await LoopbackReceiver.start()
        let redirect = "http://127.0.0.1:\(receiver.port)"

        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        c.queryItems = [
            .init(name: "client_id", value: client.clientId),
            .init(name: "redirect_uri", value: redirect),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: GoogleAPI.scope),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state),
            .init(name: "access_type", value: "offline"),
            .init(name: "prompt", value: "consent"),
        ]
        let authURL = c.url!
        await MainActor.run { _ = NSWorkspace.shared.open(authURL) }

        let query = try await receiver.waitForRedirect()
        if let error = query["error"] { throw AuthError.denied(error) }
        guard query["state"] == state else { throw AuthError.stateMismatch }
        guard let code = query["code"] else { throw AuthError.denied("no code returned") }

        let json = try await GoogleAPI.postForm(GoogleAPI.tokenURL, [
            "client_id": client.clientId,
            "client_secret": client.clientSecret,
            "code": code,
            "code_verifier": verifier,
            "redirect_uri": redirect,
            "grant_type": "authorization_code",
        ])
        guard let refresh = json["refresh_token"] as? String else { throw AuthError.noRefreshToken }

        // The primary calendar's id is the account email.
        var email: String?
        if let access = json["access_token"] as? String {
            email = try? await GoogleAPI.calendars(token: access).first(where: { $0.primary == true })?.id
        }
        return GoogleToken(refreshToken: refresh, email: email)
    }

    private static func randomURLSafe(_ bytes: Int) -> String {
        var data = Data(count: bytes)
        _ = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, bytes, $0.baseAddress!) }
        return data.base64URL
    }
}

private extension Data {
    var base64URL: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Tiny one-shot HTTP server on 127.0.0.1 that captures the OAuth redirect.
final class LoopbackReceiver {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "gcalwidget.oauth")
    private var continuation: CheckedContinuation<[String: String], Error>?
    private var finished = false
    private var early: Result<[String: String], Error>?
    let port: UInt16

    private init(listener: NWListener, port: UInt16) {
        self.listener = listener
        self.port = port
    }

    static func start() async throws -> LoopbackReceiver {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: params)

        let port: UInt16 = try await withCheckedThrowingContinuation { cont in
            var resumed = false
            listener.stateUpdateHandler = { state in
                guard !resumed else { return }
                switch state {
                case .ready:
                    resumed = true
                    cont.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let err):
                    resumed = true
                    cont.resume(throwing: GoogleAuth.AuthError.listener(err.localizedDescription))
                default: break
                }
            }
            listener.newConnectionHandler = { $0.cancel() }  // replaced below
            listener.start(queue: DispatchQueue(label: "gcalwidget.oauth.start"))
        }

        let receiver = LoopbackReceiver(listener: listener, port: port)
        listener.newConnectionHandler = { [weak receiver] conn in receiver?.handle(conn) }
        return receiver
    }

    func waitForRedirect(timeout: TimeInterval = 300) async throws -> [String: String] {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                if let early = self.early { cont.resume(with: early); return }
                self.continuation = cont
                self.queue.asyncAfter(deadline: .now() + timeout) {
                    self.finish(.failure(GoogleAuth.AuthError.denied("timed out waiting for the browser")))
                }
            }
        }
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, _, _ in
            let request = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let path = request.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            let items = URLComponents(string: "http://127.0.0.1\(path)")?.queryItems ?? []
            var query: [String: String] = [:]
            for item in items { query[item.name] = item.value ?? "" }

            // Ignore stray requests (e.g. /favicon.ico).
            guard query["code"] != nil || query["error"] != nil else {
                self.respond(conn, status: "404 Not Found", body: "")
                return
            }
            let ok = query["code"] != nil
            let html = """
            <html><body style="font-family:-apple-system;text-align:center;padding-top:80px">
            <h2>\(ok ? "Connected to Google Calendar ✓" : "Sign-in was cancelled")</h2>
            <p>You can close this tab and go back to Google Widgets.</p></body></html>
            """
            self.respond(conn, status: "200 OK", body: html)
            self.finish(.success(query))
        }
    }

    private func respond(_ conn: NWConnection, status: String, body: String) {
        let bytes = Data(body.utf8)
        let head = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(bytes.count)\r\nConnection: close\r\n\r\n"
        conn.send(content: Data(head.utf8) + bytes, completion: .contentProcessed { _ in conn.cancel() })
    }

    private func finish(_ result: Result<[String: String], Error>) {
        guard !finished else { return }
        guard let cont = continuation else { early = result; finished = true; listener.cancel(); return }
        finished = true
        continuation = nil
        listener.cancel()
        cont.resume(with: result)
    }
}
