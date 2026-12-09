//
//  DeviceSidebarView.swift
//  ControlRoom
//
//  Created by Paul Disser on 2/5/26.
//  Copyright © 2020 Paul Hudson. All rights reserved.
//

import SwiftUI

struct DeviceSidebarView: View {
    let device: DeviceCtl.Device

    private var statusColor: Color {
        switch device.connectionState {
        case .connected:
            return .green
        case .paired:
            return .blue
        case .disconnected:
            return .gray
        default:
            return .gray
        }
    }

    private var subtitle: String {
        let versionText = device.osDescription
        let connectionText = connectionStateDescription
        return [versionText, connectionText].compactMap { $0 }.joined(separator: " • ")
    }

    private var connectionStateDescription: String? {
        switch device.connectionState {
        case .connected:
            return "Connected"
        case .paired:
            return "Paired"
        case .disconnected:
            return "Disconnected"
        default:
            return nil
        }
    }

    var body: some View {
        SidebarDeviceRow(statusColor: statusColor, symbolName: device.symbolName, title: device.name, subtitle: subtitle)
    }
}

/// One row of a sidebar list: a status dot, an icon for the kind of device, its name and a line of
/// detail. Physical devices and simulators both use it, so the two lists look the same.
struct SidebarDeviceRow: View {
    let statusColor: Color
    let symbolName: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)

            Image(systemName: symbolName)
                .foregroundColor(.secondary)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .lineLimit(1)
                if subtitle.isNotEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct DeviceSidebarView_Previews: PreviewProvider {
    static var previews: some View {
        Group {

        }
        .previewLayout(.sizeThatFits)
        .padding()
        .frame(width: 240)
    }
}
