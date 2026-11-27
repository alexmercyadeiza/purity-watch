import Foundation
import NetworkExtension

autoreleasepool {
    NEProvider.startSystemExtensionMode()
    // Register IPC before the framework enters the provider lifecycle.
    FeedService.shared.start()
}
dispatchMain()
