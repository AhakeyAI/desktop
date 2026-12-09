import Foundation

@MainActor
final class PermissionFlowCoordinator: ObservableObject {
    static let shared = PermissionFlowCoordinator()

    struct Request: Hashable {
        fileprivate let id = UUID()
        let kind: AhaKeyOnboardingPermissionKind
    }

    @Published private var requests: Set<Request> = []

    var activeRequests: Set<AhaKeyOnboardingPermissionKind> { Set(requests.map(\.kind)) }
    var isRequestInFlight: Bool { !requests.isEmpty }

    func begin(_ kind: AhaKeyOnboardingPermissionKind) -> Request {
        let request = Request(kind: kind)
        requests.insert(request)
        return request
    }

    func end(_ request: Request) {
        requests.remove(request)
    }

    func waitForIdle() async {
        while isRequestInFlight && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}
