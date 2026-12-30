
import UIKit
import UserNotifications

final class PushRegistration {
    static let shared = PushRegistration()
    func register() {
        DispatchQueue.main.async {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }
}
