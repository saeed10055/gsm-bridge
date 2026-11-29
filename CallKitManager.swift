import Foundation
import CallKit
import AVFoundation
import UIKit

/// Manages native Apple CallKit integration with full VoiceOver support,
/// Earpiece by default, Loudspeaker toggle, and Proximity Sensor screen darkening.
class CallKitManager: NSObject, CXProviderDelegate {
    static let shared = CallKitManager()

    private let provider: CXProvider
    private let callController = CXCallController()
    private var activeCallUUID: UUID?
    
    // Audio Session & Routing state
    private let audioSession = AVAudioSession.sharedInstance()
    var isSpeakerOn: Bool = false

    override init() {
        let config = CXProviderConfiguration()
        config.supportsVideo = false
        config.maximumCallsPerCallGroup = 1
        config.supportedHandleTypes = [.phoneNumber]
        config.includesCallsInRecents = true

        provider = CXProvider(configuration: config)
        super.init()
        provider.setDelegate(self, queue: nil)
    }

    /// Triggers the full-screen native incoming call screen on iPhone.
    func reportIncomingCall(uuid: UUID = UUID(), callerNumber: String, completion: ((Error?) -> Void)? = nil) {
        self.activeCallUUID = uuid

        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .phoneNumber, value: callerNumber)
        update.hasVideo = false
        update.localizedCallerName = callerNumber

        UIAccessibility.post(notification: .announcement, argument: "تماس ورودی از \(callerNumber)")

        provider.reportNewIncomingCall(with: uuid, update: update) { error in
            if let error = error {
                print("CallKit report error: \(error.localizedDescription)")
            }
            completion?(error)
        }
    }

    func endCurrentCall() {
        guard let uuid = activeCallUUID else { return }
        let action = CXEndCallAction(call: uuid)
        let transaction = CXTransaction(action: action)
        callController.request(transaction) { _ in }
        self.activeCallUUID = nil
        disableInCallAudio()
    }

    // MARK: - In-Call Audio Routing & Proximity Sensor Setup

    func setupInCallAudio() {
        do {
            // Configure for Voice Chat (Enables Earpiece + Microphone + Proximity)
            try audioSession.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetooth, .allowBluetoothA2DP])
            try audioSession.setActive(true)

            // 1. DEFAULT: Route to Built-in Earpiece Receiver (اسپیکر مکالمه بالای گوشی)
            try audioSession.overrideOutputAudioPort(.none)
            isSpeakerOn = false

            // 2. Enable Proximity Sensor: Darkens screen completely when held to ear
            DispatchQueue.main.async {
                UIDevice.current.isProximityMonitoringEnabled = true
            }

            print("In-Call Audio initialized on Earpiece with Proximity monitoring")
        } catch {
            print("Failed to configure audio session: \(error.localizedDescription)")
        }
    }

    func disableInCallAudio() {
        do {
            try audioSession.setActive(false, options: .notifyOthersOnDeactivation)
            DispatchQueue.main.async {
                // Disable proximity sensor when call finishes
                UIDevice.current.isProximityMonitoringEnabled = false
            }
        } catch {
            print("Failed to disable audio session: \(error.localizedDescription)")
        }
    }

    /// Toggles between Earpiece (اسپیکر مکالمه) and Loudspeaker (اسپیکر بزرگ)
    func toggleSpeaker() -> Bool {
        do {
            if isSpeakerOn {
                // Switch back to Earpiece
                try audioSession.overrideOutputAudioPort(.none)
                isSpeakerOn = false
                UIAccessibility.post(notification: .announcement, argument: "خروجی صدا: اسپیکر مکالمه")
            } else {
                // Switch to Loudspeaker
                try audioSession.overrideOutputAudioPort(.speaker)
                isSpeakerOn = true
                UIAccessibility.post(notification: .announcement, argument: "خروجی صدا: اسپیکر بزرگ و بلند")
            }
        } catch {
            print("Failed to toggle speaker: \(error.localizedDescription)")
        }
        return isSpeakerOn
    }

    // MARK: - CXProviderDelegate

    func providerDidReset(_ provider: CXProvider) {
        activeCallUUID = nil
        disableInCallAudio()
    }

    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        // Automatically setup Earpiece audio and proximity screen dimming on answer
        setupInCallAudio()
        BridgeClient.shared.sendCallAction("answer")
        UIAccessibility.post(notification: .announcement, argument: "تماس پاسخ داده شد. صدا روی اسپیکر مکالمه است.")
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        BridgeClient.shared.sendCallAction("end")
        activeCallUUID = nil
        disableInCallAudio()
        UIAccessibility.post(notification: .announcement, argument: "تماس پایان یافت")
        action.fulfill()
    }
}
