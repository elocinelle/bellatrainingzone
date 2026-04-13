import SwiftUI
import PhotosUI

struct ContentView: View {

    // MARK: - Mode

    enum AppMode: String, CaseIterable {
        case lightTable = "Light Table"
        case image = "Image"
    }

    // MARK: - State

    @Environment(\.scenePhase) private var scenePhase

    @State private var mode: AppMode = .lightTable
    @State private var isLocked = false
    @State private var controlPanelVisible = true

    // Image loading
    @State private var photosItem: PhotosPickerItem?
    @State private var displayImage: UIImage?
    @State private var showFileImporter = false

    // Image transform (pan + pinch when not locked)
    @State private var imageScale: CGFloat = 1.0
    @State private var baseScale: CGFloat = 1.0
    @State private var imageOffset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero

    // Image opacity slider
    @State private var imageOpacity: Double = 1.0

    // Screen brightness – saved so we can restore it
    @State private var savedBrightness: CGFloat = UIScreen.main.brightness

    // Drives the circular progress ring on the unlock badge
    @GestureState private var isPressingUnlock = false

    // MARK: - Body

    var body: some View {
        ZStack {

            // ── Layer 0: Full-screen background ────────────────────────────
            Color(mode == .lightTable ? .white : .black)
                .ignoresSafeArea()

            // ── Layer 1: Image (image mode only) ───────────────────────────
            if mode == .image {
                imageContent
            }

            // ── Layer 2: Control panel / toggle button (unlocked only) ─────
            if !isLocked {
                VStack {
                    Spacer()
                    if controlPanelVisible {
                        controlPanel
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else {
                        showPanelButton
                            .transition(.opacity)
                    }
                }
                .animation(.spring(response: 0.3), value: controlPanelVisible)
            }

            // ── Layer 3: Touch shield + lock badge (locked only) ────────────
            //
            // IMPORTANT – z-ordering is intentional:
            //   • touchShield sits below lockBadge in the ZStack
            //   • SwiftUI hit-tests from the *top* of the stack downward
            //   • Touches on the badge area → handled by the badge
            //   • Touches everywhere else → fall through the badge (which
            //     occupies only its own frame), hit the shield, and are
            //     silently absorbed
            //   • The content layers below never receive any touch events
            if isLocked {
                touchShield
                lockBadge
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        // ── Lifecycle ──────────────────────────────────────────────────────
        .onAppear {
            savedBrightness = UIScreen.main.brightness
            UIScreen.main.brightness = 1.0
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            UIScreen.main.brightness = savedBrightness
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                UIScreen.main.brightness = 1.0
                UIApplication.shared.isIdleTimerDisabled = true
            } else {
                UIScreen.main.brightness = savedBrightness
                UIApplication.shared.isIdleTimerDisabled = false
            }
        }
        // ── Photo picker ───────────────────────────────────────────────────
        .onChange(of: photosItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    await MainActor.run {
                        displayImage = image
                        resetTransform()
                        mode = .image
                    }
                }
            }
        }
        // ── File importer ──────────────────────────────────────────────────
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result,
                  url.startAccessingSecurityScopedResource() else { return }
            defer { url.stopAccessingSecurityScopedResource() }
            guard let data = try? Data(contentsOf: url),
                  let image = UIImage(data: data) else { return }
            displayImage = image
            resetTransform()
            mode = .image
        }
    }

    // MARK: - Image Content

    @ViewBuilder
    private var imageContent: some View {
        if let image = displayImage {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .opacity(imageOpacity)
                .scaleEffect(imageScale)
                .offset(imageOffset)
                // Gestures are disabled when locked – the touch shield handles that
                .allowsHitTesting(!isLocked)
                .gesture(
                    SimultaneousGesture(
                        // Pan
                        DragGesture(minimumDistance: 1)
                            .onChanged { v in
                                imageOffset = CGSize(
                                    width: baseOffset.width + v.translation.width,
                                    height: baseOffset.height + v.translation.height
                                )
                            }
                            .onEnded { _ in baseOffset = imageOffset },
                        // Pinch to zoom
                        MagnificationGesture()
                            .onChanged { v in imageScale = max(0.05, baseScale * v) }
                            .onEnded { _ in
                                imageScale = max(0.05, min(20, imageScale))
                                baseScale = imageScale
                            }
                    )
                )
        } else {
            // Placeholder shown before an image is imported
            VStack(spacing: 16) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 64))
                    .foregroundStyle(.secondary)
                Text("Select an image to trace")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Text("Use Photos or Files below to import")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
            .padding(40)
        }
    }

    // MARK: - Touch Shield

    /// A full-screen transparent view that absorbs all gesture events,
    /// preventing the image or controls beneath from being disturbed while tracing.
    private var touchShield: some View {
        Color.clear
            .contentShape(Rectangle())   // make it hittable despite being clear
            .allowsHitTesting(true)
            .ignoresSafeArea()
            .onTapGesture { }            // swallow taps silently
            .gesture(DragGesture().onChanged { _ in }) // swallow drags silently
    }

    // MARK: - Lock Badge

    /// Floating badge in the bottom-right corner. Long-press 2 s to unlock.
    private var lockBadge: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                VStack(spacing: 6) {
                    // Circular progress ring that fills as the user holds
                    ZStack {
                        Circle()
                            .trim(from: 0, to: isPressingUnlock ? 1 : 0)
                            .stroke(Color.orange, lineWidth: 3)
                            .frame(width: 44, height: 44)
                            .rotationEffect(.degrees(-90))
                            .animation(
                                isPressingUnlock
                                    ? .linear(duration: 2.0)  // fill over 2 s
                                    : .linear(duration: 0.15), // snap back fast
                                value: isPressingUnlock
                            )
                        Image(systemName: "lock.fill")
                            .font(.system(size: 20, weight: .semibold))
                    }
                    Text("Hold to\nUnlock")
                        .font(.caption2)
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(.white)
                .padding(14)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
                .scaleEffect(isPressingUnlock ? 1.08 : 1.0)
                .animation(.easeInOut(duration: 0.15), value: isPressingUnlock)
                // Long-press gesture – 2 s minimum so it's hard to trigger accidentally
                .gesture(
                    LongPressGesture(minimumDuration: 2.0)
                        .updating($isPressingUnlock) { value, state, _ in state = value }
                        .onEnded { _ in
                            withAnimation(.spring(response: 0.3)) {
                                isLocked = false
                                controlPanelVisible = true
                            }
                        }
                )
                .padding(.bottom, 52)
                .padding(.trailing, 24)
            }
        }
    }

    // MARK: - Control Panel

    private var controlPanel: some View {
        VStack(spacing: 0) {
            // Drag handle + collapse chevron
            HStack {
                Color.clear.frame(width: 32)
                Spacer()
                RoundedRectangle(cornerRadius: 3)
                    .fill(.secondary.opacity(0.4))
                    .frame(width: 40, height: 5)
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.3)) { controlPanelVisible = false }
                } label: {
                    Image(systemName: "chevron.down.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .frame(width: 32)
            }
            .padding(.top, 12)
            .padding(.horizontal, 16)

            Divider().padding(.top, 10)

            VStack(spacing: 14) {
                // Mode toggle
                Picker("Mode", selection: $mode) {
                    ForEach(AppMode.allCases, id: \.self) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)

                if mode == .image {
                    // Import buttons
                    HStack(spacing: 10) {
                        PhotosPicker(selection: $photosItem, matching: .images) {
                            Label("Photos", systemImage: "photo.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        Button {
                            showFileImporter = true
                        } label: {
                            Label("Files", systemImage: "folder.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }

                    if displayImage != nil {
                        // Opacity slider
                        VStack(spacing: 6) {
                            HStack {
                                Label("Opacity", systemImage: "circle.lefthalf.filled")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(Int(imageOpacity * 100))%")
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: $imageOpacity, in: 0.05...1.0)
                        }

                        // Reset transform
                        Button {
                            withAnimation(.spring(response: 0.35)) { resetTransform() }
                        } label: {
                            Label("Reset Position & Scale", systemImage: "arrow.counterclockwise")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }

                Divider()

                // Lock button
                Button {
                    withAnimation(.spring(response: 0.3)) {
                        isLocked = true
                        controlPanelVisible = false
                    }
                } label: {
                    Label("Lock Screen", systemImage: "lock.fill")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 2)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 16)
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        .shadow(color: .black.opacity(0.12), radius: 14, y: -4)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    // MARK: - Show Panel Button

    /// Small floating button shown when the panel is hidden (but not locked).
    private var showPanelButton: some View {
        HStack {
            Button {
                withAnimation(.spring(response: 0.3)) { controlPanelVisible = true }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.title3)
                    .foregroundStyle(.primary)
                    .padding(12)
                    .background(.regularMaterial, in: Circle())
                    .shadow(color: .black.opacity(0.1), radius: 6)
            }
            .padding(.leading, 20)
            .padding(.bottom, 40)
            Spacer()
        }
    }

    // MARK: - Helpers

    private func resetTransform() {
        imageScale = 1; baseScale = 1
        imageOffset = .zero; baseOffset = .zero
    }
}

#Preview {
    ContentView()
}
