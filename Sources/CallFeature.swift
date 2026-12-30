
import Foundation

/// WhatUp V2 includes the call entry point in the chat UI.
/// Actual voice/video transport requires WebRTC (or another RTC stack),
/// TURN/STUN infrastructure, and a signaling channel. This file keeps
/// that boundary explicit instead of pretending a database message is a call.
enum CallFeature {
    static let requiresWebRTC = true
}
