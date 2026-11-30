// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

// Use the app-extension request API as in Henge's built-in JIT helper.
/// The installed bundle ID is read from PlugIns so it follows the sideloader's
/// app and extension renaming.
@objc private protocol ExtensionFactory {
    @objc(extensionWithIdentifier:error:)
    func `extension`(withIdentifier identifier: String) throws -> AnyObject
}

@objc private protocol ExtensionRequest {
    @objc(beginExtensionRequestWithInputItems:completion:)
    func beginExtensionRequest(withInputItems items: [Any], completion: @escaping (NSUUID?) -> Void)
    @objc(setRequestCompletionBlock:)
    func setRequestCompletionBlock(_ block: @escaping (NSUUID?, [Any]?) -> Void)
    @objc(setRequestCancellationBlock:)
    func setRequestCancellationBlock(_ block: @escaping (NSUUID?, NSError?) -> Void)
    @objc(setRequestInterruptionBlock:)
    func setRequestInterruptionBlock(_ block: @escaping (NSUUID?) -> Void)
    @objc(cancelExtensionRequestWithIdentifier:)
    optional func cancelExtensionRequest(withIdentifier identifier: NSUUID)
}

@MainActor
final class JITHelperSession {
    enum Result {
        case finished
        case failed(String)
    }

    private let request: ExtensionRequest
    private var identifier: NSUUID?
    private(set) var result: Result?

    init(pairingData: Data) throws {
        let url = Bundle.main.builtInPlugInsURL?.appendingPathComponent("WindowsiOSJITHelper.appex")
        guard let url, let helperID = Bundle(url: url)?.bundleIdentifier else {
            throw SetupError.message("The JIT helper is missing. Keep the app extension when signing Windows iOS.")
        }
        if NSClassFromString("NSExtension") == nil {
            dlopen("/System/Library/Frameworks/ExtensionFoundation.framework/ExtensionFoundation", RTLD_NOW)
        }
        guard let extensionClass = NSClassFromString("NSExtension") else {
            throw SetupError.message("The JIT helper requires the iPadOS app extension service.")
        }
        let factory = unsafeBitCast(extensionClass as AnyObject, to: ExtensionFactory.self)
        let installedHelper = try factory.extension(withIdentifier: helperID)
        request = unsafeBitCast(installedHelper, to: ExtensionRequest.self)
        request.setRequestCompletionBlock { [weak self] _, items in
            let item = items?.first as? NSExtensionItem
            let error = item?.userInfo?[WindowsiOSJITRequest.error] as? String
            DispatchQueue.main.async { self?.finish(error.map(Result.failed) ?? .finished) }
        }
        request.setRequestCancellationBlock { [weak self] _, error in
            let message = error?.localizedDescription ?? "The JIT helper was cancelled."
            DispatchQueue.main.async { self?.finish(.failed(message)) }
        }
        request.setRequestInterruptionBlock { [weak self] _ in
            DispatchQueue.main.async { self?.finish(.failed("The JIT helper was interrupted.")) }
        }
        let item = NSExtensionItem()
        item.userInfo = [
            WindowsiOSJITRequest.hostPID: NSNumber(value: ProcessInfo.processInfo.processIdentifier),
            WindowsiOSJITRequest.pairingData: pairingData
        ]
        request.beginExtensionRequest(withInputItems: [item]) { [weak self] identifier in
            DispatchQueue.main.async {
                if let identifier {
                    self?.identifier = identifier
                } else {
                    self?.finish(.failed("The JIT helper could not start."))
                }
            }
        }
    }

    func close() {
        if result == nil, let identifier {
            request.cancelExtensionRequest?(withIdentifier: identifier)
        }
    }

    private func finish(_ result: Result) {
        if self.result == nil { self.result = result }
    }
}

enum SetupError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let description): return description
        }
    }
}
