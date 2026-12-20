import AuthenticationServices
import UIKit

/// Shows OpenAI's sign-in page in Safari's own sheet. Graphite can't see what is typed there.
@MainActor
final class SignInPage: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var waiting: CheckedContinuation<Void, Error>?

    /// Returns when the page is closed. Throws `.canceled` when the person closed it.
    func show(_ url: URL) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                waiting = c
                let s = ASWebAuthenticationSession(url: url, callbackURLScheme: "graphite") { _, error in
                    let closed = error != nil
                    Task { @MainActor in self.end(closed ? .failure(ChatGPT.Problem(.canceled)) : .success(())) }
                }
                s.presentationContextProvider = self
                session = s
                if Task.isCancelled || !s.start() { close() }
            }
        } onCancel: {
            Task { @MainActor in self.close() }
        }
    }

    /// iOS doesn't call the page's answer when the app closes it, so this has to.
    private func close() {
        session?.cancel()
        end(.failure(ChatGPT.Problem(.canceled)))
    }

    private func end(_ r: Result<Void, Error>) {
        waiting?.resume(with: r)
        (waiting, session) = (nil, nil)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
    }
}
