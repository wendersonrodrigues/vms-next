import AppKit
import SwiftUI

@main
struct VMSNextApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store: CameraStore
    @ObservedObject private var vault = Vault.shared
    @ObservedObject private var background = BackgroundSettings.shared

    init() {
        ThinScroller.install()
        let store = CameraStore()
        _store = StateObject(wrappedValue: store)
        // Com "Lembrar senha", os alertas começam já ao abrir o app, mesmo sem janela.
        if Vault.shared.unlockWithRememberedLogin() {
            AlarmCenter.shared.start(store: store)
        }
    }

    var body: some Scene {
        WindowGroup("VMS Next", id: "main") {
            Group {
                if vault.isUnlocked {
                    ContentView()
                        .frame(minWidth: 640, minHeight: 600)
                        // Listas e formulários sem o fundo do sistema: aparece o fundo do tema.
                        .scrollContentBackground(.hidden)
                        .background(Theme.background)
                } else {
                    LoginView(vault: vault)
                }
            }
            .environmentObject(store)
            .appControls()
            .onAppear { background.windowOpened() }
            .onDisappear { background.windowClosed() }
        }
        .windowResizability(.contentSize)
        .commands {
            AppCommands(store: store)
            CommandGroup(replacing: .appInfo) {
                Button("Sobre o VMS Next", action: AppInfo.showAbout)
            }
            CommandGroup(replacing: .help) {
                HelpMenuItems()
            }
            CommandGroup(after: .appInfo) {
                Button("Sair da sessão") { vault.lock(forget: true) }
                    .disabled(!vault.isUnlocked)
            }
        }

        // Modo coluna: só as câmeras empilhadas, encostadas na lateral da tela (veja Compact/).
        Window("Coluna de câmeras", id: "compact") {
            Group {
                if vault.isUnlocked {
                    CompactColumnView()
                } else {
                    LoginView(vault: vault)
                }
            }
            .environmentObject(store)
            .appControls()
            .onAppear { background.windowOpened() }
            .onDisappear { background.windowClosed() }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 300, height: (NSScreen.main?.visibleFrame.height ?? 800) - 16)

        Window("Ajuda do VMS Next", id: "help") {
            HelpView()
                .font(AppFont.body)
        }
        .windowResizability(.contentSize)

        MenuBarExtra {
            MenuBarPanel()
                .environmentObject(store)
                .appControls()
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)
    }
}

/// Mantém o app rodando com a janela fechada (alertas continuam chegando).
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Fecha os arquivos das gravações no Mac para não ficarem corrompidos.
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            DownloadQueue.shared.cancelAll()
            LocalRecorder.shared.stopAll()
        }
        Thread.sleep(forTimeInterval: 1)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            PlaybackCache.shared.clearOnLaunch()
            RecordingDownload.clearOnLaunch()
            AppearanceSettings.shared.apply()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

/// Itens do menu Ajuda (precisam do openWindow do ambiente).
struct HelpMenuItems: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Ajuda do VMS Next") { openWindow(id: "help") }
            .keyboardShortcut("?", modifiers: .command)
        Link("Projeto no GitHub", destination: NavigationRail.githubURL)
    }
}
