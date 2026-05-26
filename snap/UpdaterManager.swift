#if canImport(Sparkle)
import Sparkle

final class UpdaterManager: ObservableObject {
    let updaterController = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )

    @Published var canCheckForUpdates = false
    private var observation: NSKeyValueObservation?

    init() {
        observation = updaterController.updater.observe(
            \.canCheckForUpdates,
            options: [.initial, .new]
        ) { [weak self] _, change in
            DispatchQueue.main.async {
                self?.canCheckForUpdates = change.newValue ?? false
            }
        }
    }

    func checkForUpdates() {
        updaterController.updater.checkForUpdates()
    }
}
#endif
