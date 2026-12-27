import SwiftUI
import Photos
import AppKit

umask(0o077)
if CommandLine.arguments.contains("--sync") {
    do {try Store.syncBackground();exit(0)}
    catch {fputs(error.localizedDescription+"\n",stderr);exit(1)}
}

final class GalleryDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow!
    var studio: Studio!
    func applicationDidFinishLaunching(_ notification:Notification) {
        let menu=NSMenu()
        let appItem=menu.addItem(withTitle:"Gallery Settings",action:nil,keyEquivalent:"")
        let appMenu=NSMenu()
        appMenu.addItem(withTitle:"About Gallery Settings",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle:"Hide Gallery Settings",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        appMenu.addItem(withTitle:"Quit Gallery Settings",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        appItem.submenu=appMenu
        let edit=NSMenu(title:"Edit")
        edit.addItem(withTitle:"Undo",action:Selector(("undo:")),keyEquivalent:"z")
        edit.addItem(withTitle:"Cut",action:#selector(NSText.cut(_:)),keyEquivalent:"x")
        edit.addItem(withTitle:"Copy",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        edit.addItem(withTitle:"Paste",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        edit.addItem(withTitle:"Select All",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        menu.addItem(withTitle:"Edit",action:nil,keyEquivalent:"").submenu=edit
        let controls=NSMenu(title:"Window")
        controls.addItem(withTitle:"Minimize",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        controls.addItem(withTitle:"Close",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        menu.addItem(withTitle:"Window",action:nil,keyEquivalent:"").submenu=controls
        NSApp.mainMenu=menu
        studio=Studio()
        window=NSWindow(contentRect:NSRect(x:0,y:0,width:1040,height:690),styleMask:[.titled,.resizable,.closable,.miniaturizable],backing:.buffered,defer:false)
        window.title="Gallery Settings"
        window.delegate=self
        window.isReleasedWhenClosed=false
        window.contentView=NSHostingView(rootView:Editor(studio:studio))
        window.contentMinSize=NSSize(width:940,height:640)
        window.setContentSize(NSSize(width:1040,height:690))
        window.center()
        window.setFrameAutosaveName("GalleryEditor")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        let args = CommandLine.arguments
        if let flag = args.firstIndex(of: "--album"), flag + 1 < args.count,
           !FileManager.default.fileExists(atPath: Store.selection.path) {
            let name = args[flag+1]
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                guard status == .authorized || status == .limited else {return}
                let matches = Library.albums().filter { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
                DispatchQueue.main.async {
                    guard !self.studio.changed, !self.studio.working else {return}
                    guard matches.count == 1, let album = matches.first, album.count > 0 else {
                        self.studio.error = "No unique, nonempty album matched. Choose your photos in Gallery Settings."
                        return
                    }
                    self.studio.sources.albums = [album.id]
                    self.studio.save()
                }
            }
        }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        window?.makeKeyAndOrderFront(nil); return true
    }
    func windowShouldClose(_ sender:NSWindow)->Bool {
        guard !studio.working else {NSSound.beep();return false}
        if !studio.changed {return true}
        let alert=NSAlert()
        alert.messageText="Discard unsaved changes?"
        alert.informativeText="Your current Gallery settings and original photos will stay as they are."
        alert.addButton(withTitle:"Keep Editing")
        alert.addButton(withTitle:"Discard Changes")
        return alert.runModal() == .alertSecondButtonReturn
    }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        if studio?.working == true { NSSound.beep();return .terminateCancel }
        return .terminateNow
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
}
let delegate=GalleryDelegate()
let application=NSApplication.shared
application.delegate=delegate
application.setActivationPolicy(.regular)
application.run()
