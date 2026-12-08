//
//  LanguageSelectorView.swift
//  About This Mac
//
//  Language selector view with flag emojis (English, Spanish, French, Italian, Russian).
//

import SwiftUI

struct LanguageItem: Identifiable, Equatable {
    let id: String
    let code: String
    let name: String
    let flag: String
    
    init(code: String, name: String, flag: String) {
        id = code
        self.code = code
        self.name = name
        self.flag = flag
    }
}

struct LanguageSelectorView: View {
    var onDismiss: () -> Void
    @State private var selectedLanguage: String
    private let initialLanguage: String
    
    @FocusState private var isListFocused: Bool
    @State private var hoveredLanguageCode: String? = nil
    @State private var isPointingLeft: Bool = false
    
    private let languages: [LanguageItem] = [
        LanguageItem(code: "en", name: "English", flag: "🇬🇧"),
        LanguageItem(code: "ru", name: "Русский", flag: "🇷🇺"),
        LanguageItem(code: "es", name: "Español", flag: "🇪🇸"),
        LanguageItem(code: "fr", name: "Français", flag: "🇫🇷"),
        LanguageItem(code: "de", name: "Deutsch", flag: "🇩🇪"),
        LanguageItem(code: "it", name: "Italiano", flag: "🇮🇹"),
    ]
    
    private var hasLanguageChanged: Bool {
        selectedLanguage != initialLanguage
    }
    
    init(onDismiss: @escaping () -> Void) {
        self.onDismiss = onDismiss
        let currentLang = UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first?.components(separatedBy: "-").first
        ?? Locale.current.language.languageCode?.identifier
        ?? "en"
        _selectedLanguage = State(initialValue: currentLang)
        initialLanguage = currentLang
    }
    
    var body: some View {
        VStack(spacing: 12) {
            Text(LocalizedStringKey("Language selector title"))
                .font(.title3)
                .fontWeight(.medium)
                .padding(.top, 4)
            
            VStack(spacing: 2) {
                ForEach(languages) { language in
                    let isSelected = selectedLanguage == language.code
                    
                    HStack(spacing: 8) {
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: 3, height: 16)
                            .opacity(isSelected ? 1 : 0)
                            .animation(.easeInOut(duration: 0.3), value: isSelected)
                        
                        Text(language.flag)
                            .font(.title3)
                        
                        Text(language.name)
                            .font(.body)
                            .fixedSize(horizontal: true, vertical: false)
                        
                        Spacer()

                        if isSelected {
                            Image(systemName: "arrow.right.circle.fill")
                                .foregroundColor(.blue)
                                .rotationEffect(.degrees(isPointingLeft ? 180 : 0))
                                .animation(.easeOut(duration: 0.28), value: isPointingLeft)
                        }
                    }

                    .padding(.leading, 6)
                    .padding(.trailing, 10)
                    .padding(.vertical, 6)
                    .background(isSelected ? Color.accentColor.opacity(0.08) : Color.clear)
                    .cornerRadius(6)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        triggerLanguageChange(to: language.code)
                    }
                    .onHover { hovering in
                        if hovering {
                            hoveredLanguageCode = language.code
                        } else if hoveredLanguageCode == language.code {
                            hoveredLanguageCode = nil
                        }
                    }
                }
            }
            .focusable()
            .focused($isListFocused)
            .focusEffectDisabled()
            .onMoveCommand { direction in
                moveSelection(direction: direction)
            }
            
            HStack(spacing: 12) {
                Button(action: {
                    onDismiss()
                }) {
                    Text(LocalizedStringKey("Cancel"))
                }
                .keyboardShortcut(.cancelAction)
                
                Button(action: {
                    handleConfirm()
                }) {
                    Text(LocalizedStringKey("OK"))
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(12)
        .frame(width: 168)
        .background(VisualEffectView(material: .hudWindow, blendingMode: .withinWindow).ignoresSafeArea())
        .environment(\.locale, Locale(identifier: selectedLanguage))
        .onAppear {
            isListFocused = true
        }
    }
    
    // Unified switching logic with smooth left-right arrow animation.
    private func triggerLanguageChange(to newCode: String) {
        guard selectedLanguage != newCode else { return }
        isPointingLeft = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            selectedLanguage = newCode
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                isPointingLeft = false
            }
        }
    }
    
    private func moveSelection(direction: MoveCommandDirection) {
        guard let currentIndex = languages.firstIndex(where: { $0.code == selectedLanguage }) else { return }
        
        switch direction {
        case .up:
            if currentIndex > 0 {
                triggerLanguageChange(to: languages[currentIndex - 1].code)
            }
        case .down:
            if currentIndex < languages.count - 1 {
                triggerLanguageChange(to: languages[currentIndex + 1].code)
            }
        default:
            break
        }
    }
    
    private func handleConfirm() {
        if hasLanguageChanged {
            UserDefaults.standard.set([selectedLanguage], forKey: "AppleLanguages")
            UserDefaults.standard.synchronize()

            if !AppRelauncher.relaunch() {
                onDismiss()
            }
        } else {
            onDismiss()
        }
    }
}

// MARK: - Relaunch

enum AppRelauncher {
    /// Quits the app and reopens it so the new language takes effect.
    /// A small shell helper waits until this process has fully exited before
    /// reopening the app, because applicationWillTerminate deletes the data
    /// folder and must not race with the new instance creating it again.
    /// Returns false if the helper could not be started (the app keeps running
    /// and the new language applies on the next launch).
    @discardableResult
    static func relaunch() -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = [
            "-c",
            "while kill -0 \"$0\" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open \"$1\"",
            String(ProcessInfo.processInfo.processIdentifier),
            Bundle.main.bundlePath,
        ]
        do {
            try task.run()
        } catch {
            print("Relaunch failed: \(error)")
            return false
        }
        DispatchQueue.main.async {
            NSApplication.shared.terminate(nil)
        }
        return true
    }
}

struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode
    
    func makeNSView(context: Context) -> NSVisualEffectView {
        let visualEffectView = NSVisualEffectView()
        visualEffectView.material = material
        visualEffectView.blendingMode = blendingMode
        visualEffectView.state = .active
        return visualEffectView
    }
    
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}


