import SwiftUI

enum Device {
    static var isIPad: Bool {
        #if os(iOS)
        return UIDevice.current.userInterfaceIdiom == .pad
        #else
        return false
        #endif
    }
    
    static var isMac: Bool {
        #if os(macOS)
        return true
        #else
        return false
        #endif
    }
    
    static var isMacOrPad: Bool {
        isMac || isIPad
    }
}

extension View {
    var isIPad: Bool { Device.isIPad }
    var isMacOrPad: Bool { Device.isMacOrPad }
}
