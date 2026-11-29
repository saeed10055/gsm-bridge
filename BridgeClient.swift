import Foundation
import Network
import UserNotifications
import UIKit

struct SMSMessage: Identifiable {
    let id: String
    let sender: String
    let body: String
    let otp: String?
    let timestamp: Date
}

class BridgeClient: ObservableObject {
    static let shared = BridgeClient()

    @Published var isConnected = false
    @Published var isSearching = false
    @Published var currentServerIP: String = ""
    @Published var messages: [SMSMessage] = []

    private var webSocketTask: URLSessionWebSocketTask?
    private var browser: NWBrowser?
    private var udpListener: NWListener?
    private var udpConnection: NWConnection?
    private var isReconnecting = false

    init() {
        setupNotificationPermissions()
        startAutoDiscovery()
    }

    func setupNotificationPermissions() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            if granted {
                print("Notifications authorized")
            }
        }
    }

    // MARK: - Zero-Config Auto-Discovery Engine

    func startAutoDiscovery() {
        guard !isConnected else { return }
        isSearching = true
        print("Starting Auto-Discovery across Bonjour, UDP, and Gateway...")

        // 1. Apple Bonjour / DNS-SD Discovery
        startBonjourDiscovery()

        // 2. UDP Beacon Discovery (Works on Hotspot & Strict Routers)
        startUdpDiscovery()

        // 3. Hotspot Gateway Fallback Probe
        probeHotspotGateway()
    }

    private func startBonjourDiscovery() {
        let descriptor = NWBrowser.Descriptor.bonjour(type: "_gsmbridge._tcp", domain: nil)
        let params = NWParameters()
        params.includePeerToPeer = true

        browser = NWBrowser(for: descriptor, using: params)
        browser?.browseResultsChangedHandler = { [weak self] results, _ in
            for result in results {
                if case .service(let name, _, _, _) = result.endpoint {
                    print("Discovered GSM Bridge via Bonjour: \(name)")
                    self?.resolveEndpoint(result.endpoint)
                }
            }
        }
        browser?.start(queue: .main)
    }

    private func resolveEndpoint(_ endpoint: NWEndpoint) {
        let connection = NWConnection(to: endpoint, using: .tcp)
        connection.stateUpdateHandler = { [weak self] state in
            if case .ready = state {
                if let remote = connection.currentPath?.remoteEndpoint,
                   case .hostPort(let host, _) = remote {
                    let ip = "\(host)"
                    print("Resolved Android IP via Bonjour: \(ip)")
                    connection.cancel()
                    self?.connect(toIP: ip)
                }
            }
        }
        connection.start(queue: .main)
    }

    private func startUdpDiscovery() {
        // Send UDP Discovery Broadcast
        let broadcastHost = NWEndpoint.Host("255.255.255.255")
        let broadcastPort = NWEndpoint.Port(rawValue: 8766)!
        let params = NWParameters.udp
        params.allowLocalEndpointReuse = true

        udpConnection = NWConnection(host: broadcastHost, port: broadcastPort, using: params)
        udpConnection?.stateUpdateHandler = { [weak self] state in
            if case .ready = state {
                let msg = "DISCOVER_GSM_BRIDGE".data(using: .utf8)!
                self?.udpConnection?.send(content: msg, completion: .idempotent)
            }
        }
        udpConnection?.start(queue: .global())

        // Listen for UDP Beacon responses
        do {
            udpListener = try NWListener(using: .udp, on: 8766)
            udpListener?.newConnectionHandler = { [weak self] newConnection in
                newConnection.start(queue: .global())
                newConnection.receiveMessage { data, _, _, _ in
                    if let data = data, let text = String(data: data, encoding: .utf8),
                       text.contains("GSM_BRIDGE") {
                        if case .hostPort(let host, _) = newConnection.endpoint {
                            let ip = "\(host)"
                            print("Discovered Android IP via UDP Beacon: \(ip)")
                            DispatchQueue.main.async {
                                self?.connect(toIP: ip)
                            }
                        }
                    }
                }
            }
            udpListener?.start(queue: .global())
        } catch {
            print("UDP Listener error: \(error)")
        }
    }

    /// When iPhone is connected to Android Hotspot, the Android phone is the Default Gateway router
    private func probeHotspotGateway() {
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self = self, !self.isConnected else { return }
            // Typical hotspot gateway IPs: 192.168.43.1 (AOSP/Samsung/Xiaomi), 192.168.49.1 (Wi-Fi Direct)
            let candidateHotspotIPs = ["192.168.43.1", "192.168.49.1", "172.20.10.1"]
            for candidate in candidateHotspotIPs {
                self.testProbe(ip: candidate)
            }
        }
    }

    private func testProbe(ip: String) {
        guard let url = URL(string: "http://\(ip):8765/status") else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 1.5
        URLSession.shared.dataTask(with: req) { [weak self] _, res, _ in
            if let httpRes = res as? HTTPURLResponse, httpRes.statusCode == 200 {
                print("Hotspot Gateway probed successfully at: \(ip)")
                DispatchQueue.main.async {
                    self?.connect(toIP: ip)
                }
            }
        }.resume()
    }

    // MARK: - Connection & Messaging

    func connect(toIP ip: String) {
        guard !isConnected else { return }
        self.currentServerIP = ip
        self.isSearching = false

        guard let url = URL(string: "ws://\(ip):8765") else { return }
        let session = URLSession(configuration: .default)
        webSocketTask = session.webSocketTask(with: url)
        webSocketTask?.resume()

        listenForMessages()
    }

    private func listenForMessages() {
        webSocketTask?.receive { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .failure(let error):
                print("WS Disconnected: \(error)")
                DispatchQueue.main.async {
                    self.isConnected = false
                    UIAccessibility.post(notification: .announcement, argument: "ارتباط با گوشی اندروید قطع شد. در حال جستجوی مجدد.")
                }
                self.scheduleReconnect()
            case .success(let message):
                switch message {
                case .string(let text):
                    self.handlePayload(text)
                default:
                    break
                }
                self.listenForMessages()
            }
        }
    }

    private func handlePayload(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = json["event"] as? String,
              let payload = json["data"] as? [String: Any] else { return }

        DispatchQueue.main.async {
            if !self.isConnected {
                self.isConnected = true
                UIAccessibility.post(notification: .announcement, argument: "گوشی اندروید به صورت خودکار شناسایی و متصل شد.")
            }

            switch event {
            case "INCOMING_CALL":
                let caller = payload["number"] as? String ?? "شماره ناشناس"
                CallKitManager.shared.reportIncomingCall(callerNumber: caller)

            case "CALL_ENDED":
                CallKitManager.shared.endCurrentCall()

            case "NEW_SMS":
                let sender = payload["sender"] as? String ?? "ناشناس"
                let body = payload["body"] as? String ?? ""
                let otp = payload["otp"] as? String
                let msg = SMSMessage(
                    id: UUID().uuidString,
                    sender: sender,
                    body: body,
                    otp: otp?.isEmpty == false ? otp : nil,
                    timestamp: Date()
                )
                self.messages.insert(msg, at: 0)

                let feedback = UINotificationFeedbackGenerator()
                feedback.notificationOccurred(.success)

                let announcement = otp != nil
                    ? "پیامک جدید از \(sender). کد تایید: \(otp!). متن پیام: \(body)"
                    : "پیامک جدید از \(sender). متن: \(body)"
                UIAccessibility.post(notification: .announcement, argument: announcement)

                self.showLocalNotification(sender: sender, body: body, otp: otp)

            default:
                break
            }
        }
    }

    private func showLocalNotification(sender: String, body: String, otp: String?) {
        let content = UNMutableNotificationContent()
        content.title = "پیامک از \(sender)"
        content.body = body
        if let otp = otp, !otp.isEmpty {
            content.subtitle = "کد تایید: \(otp)"
        }
        content.sound = .default

        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    func sendCallAction(_ action: String) {
        let payload: [String: Any] = ["action": action]
        if let data = try? JSONSerialization.data(withJSONObject: payload),
           let str = String(data: data, encoding: .utf8) {
            webSocketTask?.send(.string(str)) { error in
                if let error = error {
                    print("Error sending action: \(error)")
                }
            }
        }
    }

    private func scheduleReconnect() {
        guard !isReconnecting else { return }
        isReconnecting = true
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.isReconnecting = false
            self?.startAutoDiscovery()
        }
    }
}
