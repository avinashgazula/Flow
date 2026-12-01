import FlowKit

extension Distribution {
    /// The build that is running. `FLOW_APP_STORE=YES` on the xcodebuild command line compiles the App Store build
    /// (see project.yml); every other build, the sideloaded betas included, is the full one.
    static let app: Distribution = {
        #if APP_STORE
        return .appStore
        #else
        return .full
        #endif
    }()
}
