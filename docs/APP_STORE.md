# Marquee App Store builds

Marquee opens with Jellyfin, Emby, or Plex sign-in. It also offers user-configured WebDAV, live TV and IPTV VOD, and optional Seerr requests. Document these integrations in the App Review notes and use only sources and sample media you have authorization to use. The Store build excludes stream add-on installation and lookups. Authorize remote servers over HTTPS. Test local server sign-in with App Transport Security's local networking exception and the Siri Remote.

## Build for review

Regenerate `Marquee.xcodeproj` with `xcodegen generate` after project changes. Install an Apple Distribution certificate with its private key and matching provisioning for the app and its iOS widget or Apple TV Top Shelf extension. The registered App Store bundle ID and corresponding App Group and iCloud capabilities must match your Apple Developer account.

Set `MARQUEE_STORE_TEAM_ID`, `MARQUEE_STORE_BUNDLE_ID` and `MARQUEE_PRIVACY_POLICY_URL` to the review configuration. Set `MARQUEE_ACCOUNT_SERVER_HOST` to the production sync host if you offer account-number-only sign-in. Run `scripts/archive-app-store.sh tvos 36` with the next available build number. The script also accepts `ios` and `macos` and exports to `build/app-store/`. Upload the signed export to App Store Connect after verification.

The privacy policy page is at `web/public/privacy.html`. Publish it before entering its URL in App Store Connect and the archive configuration. Provide the privacy policy text for tvOS. Supply a support contact, accurate App Privacy disclosures reflecting the shipping services, and a dedicated HTTPS demo server with credentials and sample media reviewers can use. If account creation is offered, verify Delete Account on the review backend.

`FLOW_APP_STORE=YES scripts/ui-test.sh tvos` uses the same Store configuration as the archive. For a manual simulator build, run `scripts/prepare-store-build.sh` and pass `-xcconfig Config/AppStore.xcconfig` to Xcode. The configuration passes the exclusion flag to Swift packages and enables only the local ATS exception. Check the signed archive's privacy manifests and run a real Apple TV playback and first-launch pass before submission.
