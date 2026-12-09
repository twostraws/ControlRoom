//
//  DevicesController.swift
//  ControlRoom
//
//  Created by Paul Disser on 2/5/26.
//  Copyright © 2020 Paul Hudson. All rights reserved.
//

import Combine
import Foundation

/// Loads and tracks connected physical devices using xcrun devicectl.
///
/// Polling runs only between `startMonitoring()` and `stopMonitoring()`, i.e. while the Devices
/// sidebar is showing, so devicectl isn't launched every few seconds for the life of the app.
final class DevicesController: ObservableObject {
    enum LoadingStatus {
        case loading
        case success
        case failed
    }

    @Published var loadingStatus: LoadingStatus = .loading
    @Published var devices: [DeviceCtl.Device] = []
    @Published var lastErrorMessage: String?

    private var monitor: AnyCancellable?

    /// Starts polling if it isn't already running.
    func startMonitoring() {
        guard monitor == nil else { return }

        if devices.isEmpty {
            loadingStatus = .loading
        }

        monitor = DeviceCtl.watchDeviceList()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] result in
                self?.handle(result)
            }
    }

    func stopMonitoring() {
        monitor = nil
    }

    /// Restarts polling, which fetches the device list immediately.
    func reload() {
        stopMonitoring()
        startMonitoring()
    }

    private func handle(_ result: Result<DeviceCtl.DeviceList, DeviceCtl.Error>) {
        switch result {
        case .success(let list):
            let physicalDevices = list.devices
                .filter { $0.isSimulator == false }
                .sorted { $0.name < $1.name }

            if physicalDevices != devices {
                devices = physicalDevices
            }

            lastErrorMessage = nil
            loadingStatus = .success
        case .failure(let error):
            lastErrorMessage = error.displayMessage

            // Keep showing the last good list through a transient failure.
            if devices.isEmpty {
                loadingStatus = .failed
            }
        }
    }
}

extension CommandLineError {
    /// A short, human-readable description for showing in the UI.
    var displayMessage: String {
        switch self {
        case .missingCommand:
            return "xcrun could not be launched."
        case .missingOutput:
            return "devicectl did not return the expected output."
        case .unknown(let error):
            return error.localizedDescription
        }
    }
}
