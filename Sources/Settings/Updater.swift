import AppKit
import Combine
import Foundation
import UserNotifications

final class Updater: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = Updater()
    static let repo = "Aduersarius/sino"
    @Published var status = "—"
    @Published var updateURL: URL?
    @Published var downloadURL: URL?
    @Published var downloadDigest: String?
    @Published var isUpdating = false
    @Published var updateProgress: String? = nil
    @Published var availableVersion: String?

    var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    private override init() { super.init() }

    func start() {
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        c.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        check(notify: true)
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            self?.check(notify: true)
        }
    }

    func check(notify: Bool = false) {
        guard !isUpdating else { return }
        status = "Checking…"
        if !notify {
            updateURL = nil
            downloadURL = nil
            downloadDigest = nil
        }
        guard let url = URL(string: "https://api.github.com/repos/\(Updater.repo)/releases/latest") else { return }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: req) { data, resp, err in
            DispatchQueue.main.async {
                if let err {
                    self.status = err.localizedDescription
                    return
                }
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code == 404 {
                    self.status = "No GitHub releases yet"
                    return
                }
                guard let data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tag = json["tag_name"] as? String else {
                    self.status = "Couldn't read GitHub"
                    return
                }
                let latest = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
                if let html = json["html_url"] as? String { self.updateURL = URL(string: html) }
                if let assets = json["assets"] as? [[String: Any]],
                   let zipAsset = assets.first(where: { ($0["name"] as? String)?.hasSuffix(".zip") == true }),
                   let dl = zipAsset["browser_download_url"] as? String {
                    self.downloadURL = URL(string: dl)
                    self.downloadDigest = zipAsset["digest"] as? String
                }
                if latest.compare(self.current, options: .numeric) == .orderedDescending {
                    self.availableVersion = latest
                    self.status = "\(latest) available"
                    if notify, Prefs.shared.updateNotify { self.ping(latest) }
                } else {
                    self.availableVersion = nil
                    self.status = "Up to date"
                }
            }
        }.resume()
    }

    func performUpdate() {
        guard !isUpdating else { return }
        guard let dl = downloadURL,
              UpdateValidator.isTrustedGitHubURL(dl),
              UpdateValidator.parseSHA256Digest(downloadDigest) != nil else {
            openUpdate()  // nothing we can verify: let the user download from the release page
            return
        }
        let digest = downloadDigest  // read on main; the completion handler runs on a background queue

        isUpdating = true
        updateProgress = "Downloading update…"

        URLSession.shared.downloadTask(with: dl) { tempURL, resp, err in
            if let err {
                DispatchQueue.main.async {
                    self.isUpdating = false
                    self.updateProgress = nil
                    self.status = "Download failed: \(err.localizedDescription)"
                }
                return
            }
            guard let tempURL else {
                DispatchQueue.main.async {
                    self.isUpdating = false
                    self.updateProgress = nil
                    self.status = "Download failed"
                }
                return
            }

            let zip = FileManager.default.temporaryDirectory
                .appendingPathComponent("sino-update-\(UUID().uuidString).zip")
            guard (try? FileManager.default.moveItem(at: tempURL, to: zip)) != nil,
                  UpdateValidator.verifyFile(zip, matchesDigest: digest) else {
                try? FileManager.default.removeItem(at: zip)
                DispatchQueue.main.async {
                    self.isUpdating = false
                    self.updateProgress = nil
                    self.status = "Update failed verification"
                }
                return
            }

            DispatchQueue.main.async {
                self.updateProgress = "Installing update…"
            }

            let script = """
            set -e
            DEST="/Applications/Sino.app"
            WORK=$(mktemp -d /tmp/sino_update_XXXXXX)
            trap 'rm -rf "$WORK"; rm -f "$1"' EXIT
            cp "$1" "$WORK/Sino.app.zip"
            ditto -x -k "$WORK/Sino.app.zip" "$WORK"
            APP=$(find "$WORK" -maxdepth 2 -name 'Sino.app' | head -1)
            [ -n "$APP" ] || { echo "no app in archive" >&2; exit 3; }
            rm -rf "$DEST.new"
            cp -R "$APP" "$DEST.new" || { echo "copy failed" >&2; exit 4; }
            # The running instance resets Awake and fans on terminate; stop it before the swap.
            osascript -e 'tell application id "com.lov3u.sino" to quit' >/dev/null 2>&1 || true
            for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
                pgrep -f 'Sino.app/Contents/MacOS/Sino' >/dev/null || break
                sleep 0.25
            done
            rm -rf "$DEST"
            mv "$DEST.new" "$DEST"
            xattr -cr "$DEST" 2>/dev/null || true
            # No re-signing: the release carries its own signature and the digest above is the
            # trust check. Signing again produced a new cdhash on every update, which silently
            # dropped the user's Screen Recording grant.
            sleep 0.5
            open -n "$DEST"
            """

            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/bin/bash")
                proc.arguments = ["-c", script, "sino-update", zip.path]
                try? proc.run()
                proc.waitUntilExit()

                DispatchQueue.main.async {
                    if proc.terminationStatus == 0 {
                        NSApp.terminate(nil)
                    } else {
                        self.isUpdating = false
                        self.updateProgress = nil
                        self.status = "Installation failed"
                    }
                }
            }
        }.resume()
    }

    private func ping(_ latest: String) {
        let key = "sino.update.notifiedTag"
        if (UserDefaults.standard.string(forKey: key) ?? UserDefaults.standard.string(forKey: "pulse.update.notifiedTag")) == latest { return }
        UserDefaults.standard.set(latest, forKey: key)
        let c = UNMutableNotificationContent()
        c.title = "Sino"
        c.body = "Version \(latest) is ready — update available"
        c.sound = .default
        let req = UNNotificationRequest(identifier: "sino.update.\(latest)", content: c, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    func openUpdate() {
        if let u = updateURL { NSWorkspace.shared.open(u) }
        else if let u = URL(string: "https://github.com/\(Updater.repo)/releases") {
            NSWorkspace.shared.open(u)
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        openUpdate()
        completionHandler()
    }
}
