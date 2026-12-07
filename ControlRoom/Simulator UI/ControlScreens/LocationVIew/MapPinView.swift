//
//  MapPinView.swift
//  ControlRoom
//
//  Created by Itsuki on 12/07/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import CoreLocation
import SwiftUI

/// A pin on the map, numbered with its positions in the route, or unnumbered for the activated location.
struct MapPin: Identifiable {
    let coordinate: CLLocationCoordinate2D
    var numbers: [Int]
    /// How far the running route has got past this pin.
    var state = RouteProgress.WaypointState.upcoming

    var id: String {
        coordinate.id
    }
}

/// Draws a map pin: a badge with its route positions, or a plain pin for the activated location.
struct MapPinView: View {
    let pin: MapPin

    var body: some View {
        if pin.numbers.isEmpty {
            Image(systemName: "mappin.circle.fill")
                .font(.title)
                .foregroundStyle(.white, .red)
        } else {
            Text(pin.numbers.map(String.init).joined(separator: ", "))
                .font(.caption.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Capsule().fill(pin.state.color))
                .overlay(Capsule().stroke(.white, lineWidth: 1))
        }
    }
}
