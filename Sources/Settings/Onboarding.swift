import AppKit
import Combine
import CoreLocation
import SwiftUI

// MARK: - Location Permission Manager
final class LocationPermission: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = LocationPermission()
    private let manager = CLLocationManager()
    @Published var status: CLAuthorizationStatus

    override init() {
        status = manager.authorizationStatus
        super.init()
        manager.delegate = self
    }

    var isAuthorized: Bool {
        status == .authorizedAlways
    }

    var isDenied: Bool {
        status == .denied || status == .restricted
    }

    func request() {
        manager.requestAlwaysAuthorization()
    }

    func refresh() {
        status = manager.authorizationStatus
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        DispatchQueue.main.async {
            self.status = manager.authorizationStatus
        }
    }
}

// MARK: - First-Launch Onboarding View
final class OnboardingState: ObservableObject {
    @Published var sudoersInstalled: Bool = PMSetHelper.isSudoersInstalled
    @Published var isConfiguringClamshell: Bool = false

    func refresh() {
        sudoersInstalled = PMSetHelper.isSudoersInstalled
    }

    func configureClamshell(app: App) {
        isConfiguringClamshell = true
        Thread.detachNewThread { [weak self] in
            let ok: Bool = PMSetHelper.installSudoers()
            DispatchQueue.main.async {
                guard let self else { return }
                self.isConfiguringClamshell = false
                self.sudoersInstalled = PMSetHelper.isSudoersInstalled
                if ok {
                    app.prefs.setPreventLidSleep(true)
                }
            }
        }
    }
}

struct OnboardingView: View {
    @ObservedObject var app: App
    @ObservedObject var prefs: Prefs
    @ObservedObject var location = LocationPermission.shared
    @ObservedObject var state = OnboardingState()

    var dark: Bool { app.currentScheme == .dark }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            VStack(spacing: 10) {
                if let icon = NSApp.applicationIconImage ?? NSImage(named: "AppIcon") {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: Color.black.opacity(dark ? 0.40 : 0.12), radius: 6, y: 3)
                }
                Text("Welcome to Sino")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.primary)
                Text("Configure optional permissions for enhanced monitoring and clamshell sleep control.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .padding(.horizontal, 16)
            }
            .padding(.top, 32)
            .padding(.horizontal, 24)

            // Permissions list
            VStack(spacing: 12) {
                SettingsGroup {
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: "wifi")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(Color.blue, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Wi-Fi Network Name").font(Chrome.section)
                                Spacer()
                                if location.isAuthorized {
                                    HStack(spacing: 4) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.green)
                                        Text("Granted")
                                            .font(Chrome.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                } else if location.isDenied {
                                    Button("Open Settings") {
                                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
                                            NSWorkspace.shared.open(url)
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                } else {
                                    Button("Enable") {
                                        location.request()
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                }
                            }
                            Text("macOS requires Location permission to display the active Wi-Fi SSID in the menu bar and network card. Without it, Sino displays \"Wi-Fi\".")
                                .font(Chrome.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(14)
                }

                SettingsGroup {
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: "moon.stars.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(Color.indigo, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Clamshell Sleep (Optional)").font(Chrome.section)
                                Spacer()
                                if state.sudoersInstalled {
                                    HStack(spacing: 4) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.green)
                                        Text("Configured")
                                            .font(Chrome.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                } else {
                                    Button(state.isConfiguringClamshell ? "Configuring…" : "Configure…") {
                                        state.configureClamshell(app: app)
                                    }
                                    .disabled(state.isConfiguringClamshell)
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            Text("Allows Awake to keep your MacBook awake when the lid is closed. Installs a passwordless pmset rule for the current user only (/etc/sudoers.d/sino_awake_v2) via an admin prompt.")
                                .font(Chrome.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(14)
                }
            }
            .padding(.top, 20)
            .padding(.horizontal, 24)

            Spacer(minLength: 16)

            // Footer
            HStack {
                Button("Skip for Now") {
                    app.closeOnboarding()
                }
                .buttonStyle(.plain)
                .font(Chrome.text)
                .foregroundStyle(.secondary)

                Spacer()

                Button("Get Started") {
                    app.closeOnboarding()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 22)
        }
        .frame(width: 480, height: 430)
        .background(Chrome.window(dark))
        .preferredColorScheme(app.currentScheme)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            location.refresh()
            state.refresh()
        }
    }
}
