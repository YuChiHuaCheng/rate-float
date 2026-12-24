import SwiftUI

/// Unified dark visual tokens for RateFloat (inspired by GitHub Primer Dark + obsidian FX palette).
enum RFTheme {
    // Surfaces
    static let canvasDefault = Color(red: 0.055, green: 0.075, blue: 0.092)    // #0E1317
    static let canvasSubtle = Color(red: 0.086, green: 0.114, blue: 0.137)     // #161D23
    static let canvasInset = Color(red: 0.043, green: 0.059, blue: 0.073)      // #0B0F13
    static let surfaceElevated = Color(red: 0.125, green: 0.161, blue: 0.192)  // #202931

    // Borders
    static let borderDefault = Color(red: 0.184, green: 0.231, blue: 0.271)    // #2F3B45
    static let borderMuted = Color(red: 0.129, green: 0.165, blue: 0.196)      // #212A32

    // Typography
    static let fgDefault = Color(red: 0.914, green: 0.941, blue: 0.961)        // #E9F0F5
    static let fgMuted = Color(red: 0.561, green: 0.616, blue: 0.659)          // #8F9DA8
    static let fgSubtle = Color(red: 0.427, green: 0.482, blue: 0.525)         // #6D7B86

    // Semantic accents
    static let accentMint = Color(red: 0.431, green: 0.902, blue: 0.729)       // #6EE6BA
    static let accentBlue = Color(red: 0.345, green: 0.651, blue: 1.000)       // #58A6FF
    static let alertGold = Color(red: 0.980, green: 0.765, blue: 0.325)        // #FAC353
    static let coralDown = Color(red: 0.980, green: 0.545, blue: 0.525)        // #FA8B86
    static let warningAmber = Color(red: 0.859, green: 0.635, blue: 0.180)     // #DBA22E
    static let btnPrimaryBg = Color(red: 0.137, green: 0.525, blue: 0.384)     // #238662
}
