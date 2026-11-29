import SwiftUI

struct ContentView: View {
    @ObservedObject var client = BridgeClient.shared
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            MessagesListView()
                .tabItem {
                    Image(systemName: "message.fill")
                    Text("پیامک‌ها")
                }
                .tag(0)
                .accessibilityLabel("برگه پیامک‌ها")

            DialerView()
                .tabItem {
                    Image(systemName: "phone.fill")
                    Text("شماره‌گیر")
                }
                .tag(1)
                .accessibilityLabel("برگه شماره‌گیر تلفن")

            SettingsView()
                .tabItem {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                    Text("وضعیت شبکه")
                }
                .tag(2)
                .accessibilityLabel("برگه وضعیت اتصال و شبکه")
        }
    }
}

// MARK: - Accessible Messages List View
struct MessagesListView: View {
    @ObservedObject var client = BridgeClient.shared

    var body: some View {
        NavigationView {
            List {
                // Connection status banner
                HStack(spacing: 12) {
                    Circle()
                        .fill(client.isConnected ? Color.green : (client.isSearching ? Color.orange : Color.red))
                        .frame(width: 14, height: 14)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(client.isConnected ? "متصل به اندروید" : (client.isSearching ? "در حال جستجوی خودکار اندروید..." : "قطع ارتباط"))
                            .font(.headline)
                            .foregroundColor(client.isConnected ? .primary : .secondary)

                        if !client.currentServerIP.isEmpty {
                            Text("آدرس: \(client.currentServerIP)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    Spacer()

                    if client.isSearching {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle())
                    }
                }
                .padding(.vertical, 6)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(buildStatusAccessibilityLabel())

                if client.messages.isEmpty {
                    Text("هنوز هیچ پیامکی دریافت نشده است.")
                        .foregroundColor(.secondary)
                        .padding()
                        .accessibilityLabel("لیست پیامک‌ها خالی است.")
                } else {
                    ForEach(client.messages) { msg in
                        MessageRowView(message: msg)
                    }
                }
            }
            .navigationTitle("پیامک‌های سیم‌کارت")
            .refreshable {
                client.startAutoDiscovery()
            }
        }
    }

    private func buildStatusAccessibilityLabel() -> String {
        if client.isConnected {
            return "وضعیت: متصل به گوشی اندروید در آدرس \(client.currentServerIP)"
        } else if client.isSearching {
            return "وضعیت: در حال جستجوی خودکار گوشی اندروید در شبکه وای‌فای یا هات‌اسپات..."
        } else {
            return "وضعیت: ارتباط قطع است. برای جستجوی مجدد صفحه را به پایین بکشید."
        }
    }
}

struct MessageRowView: View {
    let message: SMSMessage
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(message.sender)
                    .font(.headline)
                    .foregroundColor(.blue)
                Spacer()
                Text(message.timestamp, style: .time)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Text(message.body)
                .font(.body)

            if let otp = message.otp {
                HStack {
                    Text("کد تایید: \(otp)")
                        .font(.headline)
                        .foregroundColor(.blue)
                    Spacer()
                    Button(action: {
                        copyOtp(otp)
                    }) {
                        Label(copied ? "کپی شد" : "کپی کد", systemImage: "doc.on.doc")
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.blue.opacity(0.15))
                            .cornerRadius(8)
                    }
                }
                .padding(8)
                .background(Color(.secondarySystemBackground))
                .cornerRadius(10)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(buildVoiceOverDescription())
        .accessibilityAction(named: "کپی کد تایید") {
            if let otp = message.otp {
                copyOtp(otp)
            }
        }
    }

    private func copyOtp(_ code: String) {
        UIPasteboard.general.string = code
        copied = true
        UIAccessibility.post(notification: .announcement, argument: "کد تایید \(code) کپی شد")
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            copied = false
        }
    }

    private func buildVoiceOverDescription() -> String {
        var text = "پیامک از \(message.sender). "
        if let otp = message.otp {
            text += "کد تایید: \(otp). برای کپی کردن روتر را بچرخانید و دو بار ضربه بزنید. "
        }
        text += "متن پیام: \(message.body)"
        return text
    }
}

// MARK: - Accessible Keypad Dialer
struct DialerView: View {
    @State private var number = ""
    @State private var selectedSim = 1

    var body: some View {
        NavigationView {
            VStack(spacing: 20) {
                // Dual-SIM Picker
                Picker("انتخاب سیم‌کارت", selection: $selectedSim) {
                    Text("سیم ۱ (ایرانسل)").tag(1)
                    Text("سیم ۲ (همراه اول)").tag(2)
                }
                .pickerStyle(SegmentedPickerStyle())
                .padding(.horizontal, 24)
                .accessibilityLabel("انتخاب سیم‌کارت خروجی: سیم \(selectedSim) انتخاب شده است")

                Text(number.isEmpty ? "شماره را وارد کنید" : number)
                    .font(.system(size: 32, weight: .semibold, design: .monospaced))
                    .frame(height: 50)
                    .accessibilityLabel("شماره وارد شده: \(number.isEmpty ? "خالی" : number)")

                let keys = [
                    ["1", "2", "3"],
                    ["4", "5", "6"],
                    ["7", "8", "9"],
                    ["*", "0", "#"]
                ]

                VStack(spacing: 16) {
                    ForEach(keys, id: \.self) { row in
                        HStack(spacing: 24) {
                            ForEach(row, id: \.self) { key in
                                Button(action: {
                                    number.append(key)
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    UIAccessibility.post(notification: .announcement, argument: key)
                                }) {
                                    Text(key)
                                        .font(.title)
                                        .frame(width: 72, height: 72)
                                        .background(Color(.secondarySystemBackground))
                                        .clipShape(Circle())
                                }
                                .accessibilityLabel("کلید \(key)")
                            }
                        }
                    }
                }

                HStack(spacing: 40) {
                    Button(action: {
                        if !number.isEmpty {
                            number.removeLast()
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        }
                    }) {
                        Image(systemName: "delete.left.fill")
                            .font(.title)
                            .foregroundColor(.secondary)
                    }
                    .accessibilityLabel("حذف رقم آخر")

                    Button(action: {
                        BridgeClient.shared.sendCallAction("dial:\(number):\(selectedSim)")
                        UIAccessibility.post(notification: .announcement, argument: "در حال برقراری تماس با سیم \(selectedSim) با شماره \(number)")
                    }) {
                        Image(systemName: "phone.fill")
                            .font(.title)
                            .foregroundColor(.white)
                            .frame(width: 72, height: 72)
                            .background(Color.green)
                            .clipShape(Circle())
                    }
                    .accessibilityLabel("تماس گرفتن با سیم \(selectedSim) با شماره \(number)")
                }

                Spacer()
            }
            .padding(.top, 20)
            .navigationTitle("شماره‌گیر")
        }
    }
}

// MARK: - Accessible Settings & Network Status
struct SettingsView: View {
    @ObservedObject var client = BridgeClient.shared

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("شناسایی خودکار شبکه").accessibilityAddTraits(.isHeader)) {
                    HStack {
                        Text("حالت جستجو:")
                        Spacer()
                        Text("کاملاً خودکار (Zero-Config)")
                            .foregroundColor(.blue)
                    }

                    HStack {
                        Text("پروتکل‌ها:")
                        Spacer()
                        Text("Bonjour + UDP + Hotspot")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }

                    Button("اسکن و جستجوی مجدد شبکه") {
                        client.startAutoDiscovery()
                        UIAccessibility.post(notification: .announcement, argument: "جستجوی خودکار برای یافتن گوشی اندروید آغاز شد")
                    }
                    .accessibilityHint("برای اسکن دوباره شبکه وای‌فای یا هات‌اسپات دو بار ضربه بزنید")
                }

                Section(header: Text("وضعیت دستگاه اندروید")) {
                    HStack {
                        Text("وضعیت اتصال:")
                        Spacer()
                        Text(client.isConnected ? "متصل ✓" : "قطع")
                            .foregroundColor(client.isConnected ? .green : .red)
                    }

                    if !client.currentServerIP.isEmpty {
                        HStack {
                            Text("آی‌پی شناسایی‌شده:")
                            Spacer()
                            Text(client.currentServerIP)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("وضعیت شبکه")
        }
    }
}
