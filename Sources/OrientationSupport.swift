import UIKit

final class OrientationController {
    static var currentMask: UIInterfaceOrientationMask = .portrait

    static func apply(_ mask: UIInterfaceOrientationMask) {
        assert(Thread.isMainThread)
        currentMask = mask
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            if #available(iOS 16.0, *) {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))
            }
        }
        if #available(iOS 16.0, *) {
            for scene in scenes {
                for win in scene.windows {
                    win.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
                    var top: UIViewController? = win.rootViewController
                    while let presented = top?.presentedViewController { top = presented }
                    top?.setNeedsUpdateOfSupportedInterfaceOrientations()
                }
            }
        }
        UIViewController.attemptRotationToDeviceOrientation()
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        return OrientationController.currentMask
    }
}
