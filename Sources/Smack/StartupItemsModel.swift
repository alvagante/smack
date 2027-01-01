import Foundation

@MainActor
final class StartupItemsModel: ObservableObject {
    @Published private(set) var inventory: StartupInventory?
    @Published private(set) var isLoading = false
    @Published private(set) var pending: Set<String> = []
    @Published var query = ""
    @Published var showApple = false
    @Published var error: String?
    /// Called after every successful scan, including partial ones.
    var onInventory: ((StartupInventory) -> Void)?
    private let defaults: UserDefaults
    private let toggle: @Sendable (Bool, StartupControl) async -> StartupToggleResult
    private var loadTask: Task<Void, Never>?
    static let removedLoginItemsKey = "startupItems.removedLoginItems"

    init(defaults: UserDefaults = .standard,
         toggle: @escaping @Sendable (Bool, StartupControl) async -> StartupToggleResult = {
             await StartupItemController.setEnabled($0, control: $1)
         }) {
        self.defaults = defaults
        self.toggle = toggle
    }

    var removedLoginItems: [String] { defaults.stringArray(forKey: Self.removedLoginItemsKey) ?? [] }

    func receiveCached(_ partial: StartupInventory) {
        guard let previous = inventory else { inventory = partial; return }
        inventory = StartupInventory(timestamp: partial.timestamp,
            items: previous.items.filter { !partial.includedCategories.contains($0.category) } + partial.items,
            warnings: partial.warnings,
            includesBackgroundTasks: partial.includesBackgroundTasks || previous.includesBackgroundTasks,
            includedCategories: previous.includedCategories.union(partial.includedCategories))
    }

    /// Refreshing repeats the last kind of scan, so a full scan stays full.
    func load(includeBackgroundTasks: Bool? = nil) {
        guard !isLoading else { return }
        let includeBackgroundTasks = includeBackgroundTasks ?? inventory?.includesBackgroundTasks ?? false
        isLoading = true
        loadTask = Task {
            let result = await StartupItemCollector.collect(
                includeBackgroundTasks: includeBackgroundTasks,
                removedLoginItems: removedLoginItems
            )
            guard !Task.isCancelled else { return }
            inventory = result
            isLoading = false
            onInventory?(result)
        }
    }

    func setEnabled(_ enabled: Bool, for item: StartupItem) {
        guard !pending.contains(item.id) else { return }
        pending.insert(item.id)
        Task {
            let result = await toggle(enabled, item.control)
            pending.remove(item.id)
            switch result {
            case .completed:
                if case .loginItem(let path) = item.control {
                    var removed = removedLoginItems.filter { $0 != path }
                    if !enabled { removed.append(path) }
                    defaults.set(removed, forKey: Self.removedLoginItemsKey)
                }
                if let index = inventory?.items.firstIndex(where: { $0.id == item.id }) {
                    inventory?.items[index].isEnabled = enabled
                }
            case .cancelled:
                break
            case .failed(let message):
                error = "\(item.name) could not be \(enabled ? "enabled" : "disabled"): \(message)"
            }
        }
    }
}
