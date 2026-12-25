import SwiftUI

struct MarqueePrivacyView: View {
    private var policyURL: URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "MarqueePrivacyPolicyURL") as? String,
              let url = URL(string: value), url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    var body: some View {
        FilmList {
            Section(film: "Your media server") {
                Text("Marquee connects to the media servers and services you choose. Your media-server password goes to that server during sign-in. Marquee saves the session on your device. The server can record requests and playback activity.").focusableOnTV()
            }
            Section(film: "Marquee accounts and sync") {
                Text("If you turn on account sync, your device encrypts your settings and library before sending them to your account server. The service stores encrypted records, revisions and timestamps, and uses temporary counters with hashed network addresses to limit abuse.").focusableOnTV()
                Text("Use Settings → Account to turn off sync on this device or delete your Marquee account and its synced data. Marquee sync is optional.").focusableOnTV()
            }
            Section(film: "Diagnostics") {
                Text("Share Diagnostics is off until you turn it on. While it is on, Marquee sends crashes, freezes, dropped frames, and how playback and network requests performed to your account server, under a random ID. Reports leave out titles, addresses, sign-ins and your account number. The server keeps them for 30 days. Turning it off deletes anything not yet sent.").focusableOnTV()
            }
            #if !APP_STORE
            Section(film: "Updates") {
                Text("Once a day Marquee asks GitHub, where its releases are, whether there is a newer version. The request says nothing about you beyond the network address any request carries. You can turn it off in Settings → About.").focusableOnTV()
            }
            #endif
            Section(film: "Connected services") {
                Text("Metadata, subtitles, tracking, and other integrations send requests to the services you enable. These services have their own privacy policies. If enabled, Shazam uses an audio sample for song identification.").focusableOnTV()
            }
            if let policyURL {
                Section(film: "Full policy and support") {
                    #if os(tvOS)
                    Text(policyURL.absoluteString).focusableOnTV()
                    #else
                    Link("Read the Marquee Privacy Policy", destination: policyURL)
                    #endif
                }
            }
        }
        .flowPageTitle("Privacy Policy")
    }
}
