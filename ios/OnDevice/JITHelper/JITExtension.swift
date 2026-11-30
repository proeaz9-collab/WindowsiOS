// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import StikJIT

@objc(WindowsiOSJITHelperHandler)
final class WindowsiOSJITHelperHandler: NSObject, NSExtensionRequestHandling {
    private static let queue = DispatchQueue(label: "WindowsiOS.JITHelper")

    func beginRequest(with context: NSExtensionContext) {
        let info = (context.inputItems.first as? NSExtensionItem)?.userInfo
        let pid = (info?[WindowsiOSJITRequest.hostPID] as? NSNumber)?.int32Value
        let pairingData = info?[WindowsiOSJITRequest.pairingData] as? Data

        Self.queue.async {
            let response = NSExtensionItem()
            do {
                guard let pid, pid > 0, let pairingData,
                      !pairingData.isEmpty, pairingData.count <= 1_048_576 else {
                    throw CocoaError(.coderInvalidValue)
                }
                try Self.enableJIT(for: pid, pairingData: pairingData)
            } catch {
                response.userInfo = [WindowsiOSJITRequest.error: error.localizedDescription]
            }
            context.completeRequest(returningItems: [response], completionHandler: nil)
        }
    }

    private static func enableJIT(for pid: Int32, pairingData: Data) throws {
        let files = FileManager.default
        let cache = try files.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let temporaryFile = files.temporaryDirectory.appendingPathComponent("pairing-\(UUID().uuidString).plist")
        defer { try? files.removeItem(at: temporaryFile) }
        try pairingData.write(to: temporaryFile, options: [.atomic, .completeFileProtection])

        guard let script = Bundle.main.url(forResource: "henge-jit", withExtension: "js") else {
            throw CocoaError(.fileNoSuchFile)
        }
        try StikJIT.enableJIT(
            targetPID: pid,
            pairingFile: temporaryFile,
            ddiPaths: .default(in: cache.appendingPathComponent("StikJIT", isDirectory: true)),
            script: .custom(script),
            forceScript: true,
            preparationProgress: { _ in },
            progress: { _ in }
        )
    }
}
