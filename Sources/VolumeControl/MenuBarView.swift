import SwiftUI
import AppKit
import ServiceManagement

struct MenuBarView: View {
  @ObservedObject var audioManager: AudioDeviceManager
  @State private var deleteMode = false
  @State private var groupVolume: Double = 50
  @State private var waveTime: Double = 0
  @State private var showCreateMode = false
  @State private var newGroupName = ""
  @State private var createError: String?
  @State private var launchAtStartup = false
  @FocusState private var isInputFocused: Bool

  var selectedGroupMaxVolume: Int? {
    guard let selected = audioManager.selectedGroup else { return nil }
    return audioManager.getGroupMaxVolume(selected)
  }

  var body: some View {
    VStack(spacing: 0) {
      // Row 1: Groups Management
      VStack(spacing: 12) {
        HStack(spacing: 12) {
          Text("Groups")
            .font(.system(size: 14, weight: .bold))

          Spacer()

          if !showCreateMode {
            Button(action: {
              showCreateMode = true
              createError = nil
            }) {
              HStack(spacing: 4) {
                Image(systemName: "plus.circle.fill")
                  .font(.system(size: 12))
                Text("Add")
                  .font(.caption)
              }
              .foregroundColor(.blue)
            }
            .buttonStyle(PlainButtonStyle())
          }

          Button(action: { deleteMode.toggle() }) {
            HStack(spacing: 4) {
              Image(systemName: deleteMode ? "checkmark.circle.fill" : "minus.circle.fill")
                .font(.system(size: 12))
              Text(deleteMode ? "Done" : "Delete")
                .font(.caption)
            }
            .foregroundColor(deleteMode ? .green : .yellow)
          }
          .buttonStyle(PlainButtonStyle())
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)

        // Create Group Input Mode
        if showCreateMode {
          VStack(spacing: 8) {
            HStack(spacing: 8) {
              TextField("Group name", text: $newGroupName)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
                .focused($isInputFocused)

              Button(action: { createGroup() }) {
                Image(systemName: "checkmark.circle.fill")
                  .font(.system(size: 14))
                  .foregroundColor(.green)
              }
              .buttonStyle(PlainButtonStyle())

              Button(action: { cancelCreate() }) {
                Image(systemName: "xmark.circle.fill")
                  .font(.system(size: 14))
                  .foregroundColor(.red)
              }
              .buttonStyle(PlainButtonStyle())
            }
            .padding(.horizontal, 12)

            if let error = createError {
              Text(error)
                .font(.caption2)
                .foregroundColor(.red)
                .padding(.horizontal, 12)
            }
          }
          .padding(.top, 8)
          .padding(.bottom, 8)
        }

        // Groups List (wrapped, multiple lines allowed)
        VStack(alignment: .leading, spacing: 8) {
          let sortedGroups = audioManager.groups.keys.sorted()
          let columns = [GridItem(.flexible(minimum: 70))]

          if sortedGroups.isEmpty {
            Text("No Group / Multi-Output")
              .font(.caption)
              .foregroundColor(.secondary)
              .padding(.horizontal, 12)
              .padding(.vertical, 8)
          } else {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
              ForEach(sortedGroups, id: \.self) { groupName in
                HStack(spacing: 4) {
                  Button(action: {
                    audioManager.selectGroup(groupName)
                  }) {
                    HStack(spacing: 4) {
                      Image(systemName: "speaker.2.fill")
                        .font(.system(size: 11))
                      Text(groupName)
                        .font(.caption)
                      if audioManager.selectedGroup == groupName {
                        Image(systemName: "checkmark.circle.fill")
                          .font(.caption2)
                      }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(audioManager.selectedGroup == groupName ? Color.blue : Color.gray.opacity(0.2))
                    .foregroundColor(audioManager.selectedGroup == groupName ? .white : .primary)
                    .cornerRadius(8)
                  }
                  .buttonStyle(PlainButtonStyle())

                  if deleteMode {
                    Button(action: {
                      _ = audioManager.deleteGroup(groupName)
                      deleteMode = false
                    }) {
                      Image(systemName: "xmark.circle.fill")
                        .font(.caption2)
                        .foregroundColor(.red)
                    }
                    .buttonStyle(PlainButtonStyle())
                  }
                }
              }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
          }
        }
      }

      // Selected Group Volume Slider
      if let selected = audioManager.selectedGroup {
        VStack(spacing: 8) {
          HStack {
            HStack(spacing: 6) {
              Image(systemName: "square.and.line.vertical.and.square")
                .font(.system(size: 14))
                .foregroundColor(.blue)
              if let group = audioManager.groups[selected] {
                Text(group.configuration)
                  .font(.caption)
                  .fontWeight(.semibold)
                  .foregroundColor(.blue)
              }
            }
            Spacer()
            HStack(spacing: 4) {
              Image(systemName: "speaker.fill")
                .font(.system(size: 11))
                .foregroundColor(.gray)
              Text("\(Int(groupVolume))%")
                .font(.caption)
                .monospacedDigit()
                .foregroundColor(.secondary)
            }
          }
          .padding(.horizontal, 12)

          HStack(spacing: 8) {
            Image(systemName: "speaker.fill")
              .font(.system(size: 12))
              .foregroundColor(.gray)

            CustomSlider(
              value: $groupVolume,
              range: 0...100,
              step: 1
            ) { newValue in
              if let groupName = audioManager.selectedGroup {
                _ = audioManager.setGroupVolume(groupName: groupName, targetPct: Int(newValue))
              }
            }
          }
          .padding(.horizontal, 12)
          .padding(.bottom, 8)

          // Dynamic waveform visualization
          Canvas { context, size in
            var path = Path()
            let height: CGFloat = size.height
            let width: CGFloat = size.width
            let centerY = height / 2

            // Generate animated sine wave based on volume
            let frequency: Double = 3.0
            let amplitude = (groupVolume / 100.0) * Double(height / 2 - 2)
            let timeOffset = waveTime // Animation offset

            for x in stride(from: 0, to: width, by: 1) {
              let normalizedX = Double(x / width)
              let y = sin((normalizedX * frequency + timeOffset) * .pi * 2) * amplitude
              let point = CGPoint(x: x, y: centerY + y)

              if x == 0 {
                path.move(to: point)
              } else {
                path.addLine(to: point)
              }
            }

            context.stroke(
              path,
              with: .color(.blue.opacity(0.6)),
              lineWidth: 1.5
            )
          }
          .frame(height: 20)
          .padding(.horizontal, 12)
          .onReceive(Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()) { _ in
            waveTime += 0.1
          }
        }
        .padding(.top, 12)
        .onAppear {
          groupVolume = Double(selectedGroupMaxVolume ?? 50)
        }
        .onChange(of: audioManager.selectedGroup) {
          groupVolume = Double(selectedGroupMaxVolume ?? 50)
        }
        .onChange(of: audioManager.devices) {
          // Update groupVolume when devices change (e.g., from volume keys)
          groupVolume = Double(selectedGroupMaxVolume ?? 50)
        }
      }

      // Divider()

      // Row 2: Speakers Header
      HStack(spacing: 0) {
        Text("Speakers")
          .font(.system(size: 14, weight: .bold))
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(12)
      .padding(.bottom, 0)

      // Row 3+: Device List
      VStack(spacing: 12) {
        // Show ALL devices, not just settable ones
        let allDevices = audioManager.devices

        if allDevices.isEmpty {
          Text("No devices found")
            .font(.caption)
            .foregroundColor(.secondary)
            .padding(12)
        } else {
          ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
              ForEach(allDevices, id: \.id) { device in
                DeviceVolumeRow(
                  device: device,
                  audioManager: audioManager
                )
              }
            }
            .padding(12)
          }
          .frame(maxHeight: 300)
        }
      }

      // Footer
      Divider()
        .padding(.vertical, 8)

      HStack(spacing: 8) {
        // Left: Launch at startup toggle
        Button(action: { toggleLaunchAtStartup() }) {
          HStack(spacing: 4) {
            Image(systemName: launchAtStartup ? "checkmark.circle.fill" : "circle")
              .font(.system(size: 12))
            Text("Start with OS")
              .font(.caption)
          }
          .foregroundColor(launchAtStartup ? .blue : .gray)
        }
        .buttonStyle(PlainButtonStyle())

        Spacer()

        // Right: Setup and Quit
        HStack(spacing: 8) {
          Button(action: { openAudioMIDISetup() }) {
            HStack(spacing: 4) {
              Image(systemName: "waveform.circle")
                .font(.system(size: 12))
              Text("Setup")
                .font(.caption)
            }
            .foregroundColor(.blue)
          }
          .buttonStyle(PlainButtonStyle())

          Button(action: { NSApplication.shared.terminate(nil) }) {
            HStack {
              Image(systemName: "power")
                .font(.system(size: 12))
              Text("Quit")
                .font(.caption)
            }
            .foregroundColor(.red)
          }
          .buttonStyle(PlainButtonStyle())
        }
      }
      .padding(.horizontal, 12)
      .padding(.bottom, 12)
    }
    .frame(width: 340)
    .background(.ultraThinMaterial)
    .onAppear {
      loadLaunchAtStartupState()
    }
    .onChange(of: showCreateMode) { oldValue, newValue in
      if newValue {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
          isInputFocused = true
        }
      }
    }
  }

  private func createGroup() {
    guard !newGroupName.isEmpty else {
      createError = "Group name cannot be empty"
      return
    }

    guard audioManager.groups[newGroupName] == nil else {
      createError = "Group already exists"
      return
    }

    _ = audioManager.createGroup(newGroupName, deviceIds: [])
    cancelCreate()
  }

  private func cancelCreate() {
    newGroupName = ""
    createError = nil
    showCreateMode = false
  }

  private func openAudioMIDISetup() {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", "open -a \"Audio MIDI Setup\""]
    try? process.run()
  }

  private func toggleLaunchAtStartup() {
    launchAtStartup.toggle()
    setLaunchAtStartup(launchAtStartup)
  }

  private func setLaunchAtStartup(_ enabled: Bool) {
    if enabled {
      do {
        try SMAppService.mainApp.register()
        print("[Launch] App registered for launch at startup")
      } catch {
        print("[Launch] Failed to register: \(error)")
        launchAtStartup = false
      }
    } else {
      do {
        try SMAppService.mainApp.unregister()
        print("[Launch] App unregistered from launch at startup")
      } catch {
        print("[Launch] Failed to unregister: \(error)")
        launchAtStartup = true
      }
    }
  }

  private func loadLaunchAtStartupState() {
    // Check if app is registered for launch at startup
    if #available(macOS 13.0, *) {
      launchAtStartup = SMAppService.mainApp.status == .enabled
    }
  }
}

struct DeviceVolumeRow: View {
  let device: AudioDeviceInfo
  @ObservedObject var audioManager: AudioDeviceManager
  @State private var volume: Double = 0
  @State private var hasInitialized = false

  var statusColor: Color {
    if !device.canSetVolume {
      return .gray
    }
    return .primary
  }

  var deviceIcon: String {
    let lowerName = device.name.lowercased()

    if lowerName.contains("airpods") {
      return "airpodspro"
    } else if lowerName.contains("homepod") {
      return "homepod.2"
    } else if lowerName.contains("beats") {
      return "beats.icon"
    } else if lowerName.contains("hifi") || lowerName.contains("hi-fi") {
      return "hifispeaker"
    } else if lowerName.contains("headphone") || lowerName.contains("earbud") {
      return "headphones"
    } else if lowerName.contains("monitor") {
      return "display"
    } else if lowerName.contains("speaker") || lowerName.contains("studio") {
      return "speaker.wave.2.fill"
    } else if lowerName.contains("blackhole") {
      return "waveform.circle"
    } else if lowerName.contains("aggregate") {
      return "speaker.2.fill"
    } else {
      return "speaker.fill"
    }
  }

  var currentGroupName: String? {
    // Find which group this device belongs to
    audioManager.groups.first { group in
      group.value.deviceIds.contains(device.id)
    }?.key
  }

  var body: some View {
    VStack(spacing: 3) {
      HStack {
        HStack(spacing: 8) {
          Image(systemName: deviceIcon)
            .font(.system(size: 14))
            .foregroundColor(device.canSetVolume ? .blue : .gray)
            .frame(width: 20)

          VStack(alignment: .leading, spacing: 2) {
            Text(device.name)
              .font(.caption)
              .fontWeight(.semibold)
          }
        }
        Spacer()
        HStack(spacing: 4) {
          Image(systemName: "speaker.fill")
            .font(.system(size: 11))
            .foregroundColor(.gray)

          Text("\(Int(volume))%")
            .font(.caption)
            .monospacedDigit()
            .foregroundColor(.secondary)
        }
      }
      .foregroundColor(statusColor)

      if device.canSetVolume {
        CustomSlider(
          value: $volume,
          range: 0...100,
          step: 1
        ) { newValue in
          _ = audioManager.setDeviceVolume(deviceId: device.id, percent: Int(newValue))
        }
      } else {
        HStack {
          Rectangle()
            .fill(Color.gray.opacity(0.3))
            .frame(height: 4)
        }
      }

      HStack(spacing: 0) {
        Spacer()
        Menu {
          Button("No Group") {
            _ = audioManager.removeDeviceFromGroup(device.id)
          }
          Divider()
          ForEach(Array(audioManager.groups.keys.sorted()), id: \.self) { groupName in
            Button(currentGroupName == groupName ? "✓ \(groupName)" : groupName) {
              _ = audioManager.addDeviceToGroup(device.id, groupName: groupName)
            }
          }
        } label: {
          HStack(spacing: 4) {
            Image(systemName: "speaker.2.fill")
              .font(.system(size: 10))
            Text(currentGroupName ?? "No Group")
              .font(.caption2)
          }
          .foregroundColor(.blue)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
      }
    }
    .padding(8)
    .background(Color.gray.opacity(0.1))
    .cornerRadius(6)
    .onAppear {
      volume = Double(device.currentVolumePct ?? 0)
      hasInitialized = true
    }
    .onChange(of: device.currentVolumePct) { oldValue, newValue in
      // Only sync if we're not currently dragging the slider
      // This is detected by checking if volume hasn't been set to the actual device volume yet
      if hasInitialized {
        volume = Double(newValue ?? Int(volume))
      }
    }
  }
}

#Preview("DeviceVolumeRow") {
  let manager = AudioDeviceManager()
  let testDevice = AudioDeviceInfo(
    id: 123,
    name: "Test Speaker",
    uid: "test-uid",
    outputChannels: 2,
    canSetVolume: true,
    currentVolumePct: 50
  )

  return DeviceVolumeRow(device: testDevice, audioManager: manager)
    .padding()
}

#Preview {
  let manager = AudioDeviceManager()

  // 模拟添加一个测试 Group
  _ = manager.createGroup("Test Group", deviceIds: [])
  manager.selectGroup("Test Group")

  return MenuBarView(audioManager: manager)
    .frame(width: 340)
    .padding()
}

