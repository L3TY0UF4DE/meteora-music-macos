import CoreAudio
import Foundation
import SwiftUI

struct AudioOutputDevice: Identifiable, Hashable {
    let id: String
    let name: String
    let isDefault: Bool
}

enum AudioOutputDevices {
    static func list() -> [AudioOutputDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else {
            return []
        }

        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else {
            return []
        }

        let defaultID = defaultOutputDeviceID()
        return ids.compactMap { id in
            guard hasOutput(id),
                  let name = stringProperty(id, kAudioObjectPropertyName),
                  let uid = stringProperty(id, kAudioDevicePropertyDeviceUID) else { return nil }
            return AudioOutputDevice(id: uid, name: name, isDefault: id == defaultID)
        }
    }

    private static func defaultOutputDeviceID() -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id
        )
        return id
    }

    private static func hasOutput(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr else {
            return false
        }
        return size > 0
    }

    private static func stringProperty(
        _ id: AudioDeviceID,
        _ selector: AudioObjectPropertySelector
    ) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer -> OSStatus in
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, pointer)
        }
        guard status == noErr else { return nil }
        return value as String?
    }
}

struct MacAudioOutputMenu: View {
    @EnvironmentObject private var player: AudioPlayer
    @State private var devices: [AudioOutputDevice] = []

    private var selectedName: String? {
        if let uid = player.audioOutputDeviceUID {
            return devices.first(where: { $0.id == uid })?.name
        }
        return devices.first(where: \.isDefault)?.name
    }

    var body: some View {
        Menu {
            ForEach(devices) { device in
                Button {
                    player.setAudioOutputDevice(device.id)
                } label: {
                    if device.id == player.audioOutputDeviceUID {
                        Label(device.name, systemImage: "checkmark")
                    } else {
                        Text(device.name)
                    }
                }
            }

            if player.audioOutputDeviceUID != nil {
                Divider()
                Button("Use System Output") {
                    player.setAudioOutputDevice(nil)
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "hifispeaker.2.fill")
                if let selectedName {
                    Text(selectedName)
                        .lineLimit(1)
                }
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white.opacity(0.70))
            .frame(maxWidth: 116, alignment: .trailing)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Audio Output")
        .accessibilityLabel("Audio output")
        .onAppear { devices = AudioOutputDevices.list() }
    }
}
