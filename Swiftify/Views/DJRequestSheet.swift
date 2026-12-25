//
//  DJRequestSheet.swift
//  Swiftify
//
//  The Home card's modal presentation of the same DJ panel the player bar opens.
//

import SwiftUI

/// A typed request to Spotify DJ, with the DJ's current words shown while it speaks.
struct DJRequestSheet: View {
    var body: some View {
        DJPanelView()
            .frame(width: 380)
    }
}
