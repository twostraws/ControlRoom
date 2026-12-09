//
//  DeviceLocationSimulator.swift
//  ControlRoom
//
//  Created by Claude on 12/8/26.
//  Copyright © 2026 Paul Hudson. All rights reserved.
//

import CoreLocation
import Foundation

/// The device operations location simulation needs. The live version talks to devicectl; tests supply fakes.
/// Every completion must be called on the main thread.
struct DeviceLocationClient {
    var setLocation: (_ coordinate: CLLocationCoordinate2D, _ completion: @escaping (Result<Void, DeviceCtl.Error>) -> Void) -> Void
    var clearLocation: (_ completion: @escaping (Result<Void, DeviceCtl.Error>) -> Void) -> Void
}

extension DeviceLocationClient {
    static func live(deviceID: String) -> DeviceLocationClient {
        DeviceLocationClient(
            setLocation: { coordinate, completion in
                DeviceCtl.setLocation(deviceID, latitude: coordinate.latitude, longitude: coordinate.longitude) { result in
                    DispatchQueue.main.async { completion(result) }
                }
            },
            clearLocation: { completion in
                DeviceCtl.clearLocation(deviceID) { result in
                    DispatchQueue.main.async { completion(result) }
                }
            }
        )
    }
}

/// Simulates a location on a physical device and keeps it current.
///
/// devicectl sets a position once, and iOS only hands apps a new fix when the position changes. An
/// app that expects fixes to keep arriving, such as a moving map, soon treats a position that was set
/// once as stale ("GPS not current") and stops using it. Sending the very same coordinate again does
/// not help. So while a simulation is active, the position is sent again every second, moved by an
/// amount far too small to matter (about 10 cm), which is enough for iOS to issue a fresh fix.
final class DeviceLocationSimulator: ObservableObject {
    /// What the last change did, for showing under the map.
    @Published private(set) var status = ""
    /// True while a position is being kept current on the device.
    @Published private(set) var isActive = false

    /// How far a re-sent position may be from the chosen one, in degrees. About 10 cm on the ground.
    static let refreshNudge = 0.000001
    /// How often the position is sent again.
    static let refreshInterval: TimeInterval = 1
    /// Stop re-sending after this many failures in a row, rather than failing once a second forever.
    static let failureLimit = 5

    private let client: DeviceLocationClient
    private var coordinate: CLLocationCoordinate2D?
    private var timer: Timer?
    private var isSending = false
    private var consecutiveFailures = 0

    init(client: DeviceLocationClient) {
        self.client = client
    }

    deinit {
        timer?.invalidate()
    }

    /// Makes the device report `coordinate`, and keeps it current until `stop()`.
    func activate(_ coordinate: CLLocationCoordinate2D) {
        self.coordinate = coordinate
        isActive = true
        consecutiveFailures = 0
        send(coordinate, isRefresh: false)
        restartTimer()
    }

    /// Stops simulating, so the device reports where it really is again.
    func stop() {
        timer?.invalidate()
        timer = nil
        coordinate = nil
        isActive = false

        client.clearLocation { [weak self] result in
            guard let self, self.isActive == false else { return }

            switch result {
            case .success:
                self.status = "The device is reporting its real location again."
            case .failure(let error):
                self.status = "Couldn’t stop simulating: \(error.displayMessage)"
            }
        }
    }

    /// Sends the active position again, nudged so that iOS issues a new fix. Called once a second by the timer.
    func refresh() {
        guard let coordinate, isSending == false else { return }
        send(Self.nudged(coordinate), isRefresh: true)
    }

    /// `coordinate` moved by a random amount no larger than `refreshNudge` in each direction.
    static func nudged(_ coordinate: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        var latitudeOffset = Double.random(in: -refreshNudge...refreshNudge)

        // An offset of exactly zero would re-send the same position, which iOS ignores.
        if latitudeOffset == 0 {
            latitudeOffset = refreshNudge
        }

        return CLLocationCoordinate2D(
            latitude: coordinate.latitude + latitudeOffset,
            longitude: coordinate.longitude + Double.random(in: -refreshNudge...refreshNudge)
        )
    }

    private func send(_ coordinate: CLLocationCoordinate2D, isRefresh: Bool) {
        // A refresh never queues behind a send that is still running; the next tick will do.
        isSending = true

        client.setLocation(coordinate) { [weak self] result in
            guard let self else { return }

            self.isSending = false

            // Stopped, or moved somewhere else, while this was on its way.
            guard self.isActive, let active = self.coordinate else { return }

            switch result {
            case .success:
                self.consecutiveFailures = 0
                self.status = String(format: "The device is reporting %.5f, %.5f. It is re-sent every second so apps keep treating it as current.", active.latitude, active.longitude)
            case .failure(let error):
                self.consecutiveFailures += 1

                if self.consecutiveFailures >= Self.failureLimit {
                    self.timer?.invalidate()
                    self.timer = nil
                    self.isActive = false
                    self.coordinate = nil
                    self.status = "Stopped re-sending the location after repeated failures: \(error.displayMessage)"
                } else {
                    self.status = "Couldn’t change the location: \(error.displayMessage)"
                }
            }
        }
    }

    private func restartTimer() {
        timer?.invalidate()

        let timer = Timer(timeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
            self?.refresh()
        }

        // Common modes, so it keeps firing while a menu is open or a window is being dragged.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
