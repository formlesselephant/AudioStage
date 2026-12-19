import AppKit
import AVFoundation
import UniformTypeIdentifiers

private func node(_ feed: Feed,_ format: AVAudioFormat) -> AVAudioSourceNode {
    AVAudioSourceNode(format:format) { _,_,count,abl in
        let buffers = UnsafeMutableAudioBufferListPointer(abl)
        guard buffers.count == 2, buffers[0].mNumberChannels == 1,buffers[1].mNumberChannels == 1,
              buffers[0].mDataByteSize>=count*4,buffers[1].mDataByteSize>=count*4,
              let l = buffers[0].mData?.assumingMemoryBound(to:Float.self),
              let r = buffers[1].mData?.assumingMemoryBound(to:Float.self),l != r else { return kAudio_ParamError }
        for i in 0..<Int(count) { let s = feed.next(); l[i]=s.x; r[i]=s.y }
        return noErr
    }
}

@main @MainActor final class Window: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static func main() {
        let app = NSApplication.shared, controller = Window()
        app.setActivationPolicy(.regular); app.delegate=controller
        withExtendedLifetime(controller){ app.run() }
    }
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:560,height:350),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
    let room = NSPopUpButton(), start = NSTextField(string:"45")
    let status = NSTextField(wrappingLabelWithString:"Choose a local stereo file. Nothing is uploaded or saved.")
    let fileLabel = NSTextField(labelWithString:"No file selected")
    let choose = NSButton(title:"Choose File…",target:nil,action:#selector(openFile))
    let build = NSButton(title:"Prepare",target:nil,action:#selector(render))
    let play = NSButton(title:"Play",target:nil,action:#selector(toggle))
    let reveal = NSButton(title:"Reveal",target:nil,action:#selector(show))
    let select = NSSegmentedControl(labels:["A","B"],trackingMode:.selectOne,target:nil,action:#selector(change))
    let ready = NSButton(checkboxWithTitle:"Spatial processing is off downstream and volume is low.",target:nil,action:#selector(refresh))
    let rooms = Bundle.main.resourceURL!.appendingPathComponent("Rooms")
    var url: URL?, pair: PairAB?, engine: AVAudioEngine?, feed: Feed?
    var busy = false
    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu(), app = NSMenu(), edit = NSMenu()
        let appItem=NSMenuItem(), editItem=NSMenuItem()
        menu.addItem(appItem); appItem.submenu=app
        app.addItem(withTitle:"Quit Focus AB",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        menu.addItem(editItem); editItem.submenu=edit; edit.title="Edit"
        edit.addItem(withTitle:"Select All",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        edit.addItem(withTitle:"Paste",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        NSApp.mainMenu=menu
        window.title="Focus AB — Stereo · Nearfield · Medium"
        window.delegate=self; window.isReleasedWhenClosed=false
        for b in [choose,build,play,reveal,ready] { b.target=self }
        select.target=self; select.selectedSegment=0; select.setWidth(82,forSegment:0); select.setWidth(82,forSegment:1)
        room.addItems(withTitles:((try? FileManager.default.contentsOfDirectory(atPath:rooms.path)) ?? []).filter{$0.hasSuffix(".wav")}.sorted())
        room.selectItem(withTitle:"Cinema - ASH Hall.wav"); room.target=self; room.action=#selector(clear)
        start.widthAnchor.constraint(equalToConstant:65).isActive=true
        fileLabel.lineBreakMode = .byTruncatingMiddle; fileLabel.widthAnchor.constraint(equalToConstant:355).isActive=true
        let note = NSTextField(wrappingLabelWithString:"Already spatialized. Do not process twice. Keep the same EQ and output throughout. Stop before changing devices.")
        let files=NSStackView(views:[choose,fileLabel])
        let options=NSStackView(views:[room,NSTextField(labelWithString:"Start (s)"),start,build])
        let transport=NSStackView(views:[play,select,reveal])
        let stack=NSStackView(views:[note,ready,files,options,transport,status]); stack.orientation = .vertical
        stack.alignment = .leading; stack.spacing=16; stack.translatesAutoresizingMaskIntoConstraints=false
        let v=window.contentView!; v.addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo:v.leadingAnchor,constant:22),stack.topAnchor.constraint(equalTo:v.topAnchor,constant:22),stack.trailingAnchor.constraint(equalTo:v.trailingAnchor,constant:-22),note.widthAnchor.constraint(equalTo:stack.widthAnchor),status.widthAnchor.constraint(equalTo:stack.widthAnchor)])
        refresh(); window.center(); window.makeKeyAndOrderFront(nil); NSApp.activate()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication)->Bool { true }
    func windowWillClose(_ notification: Notification) { stop() }
    @objc func refresh() {
        let idle = engine == nil && !busy
        choose.isEnabled=idle; build.isEnabled=idle && url != nil; room.isEnabled=idle; start.isEnabled=idle
        ready.isEnabled=idle; play.isEnabled=pair != nil && ready.state == .on && !busy
        select.isEnabled=pair != nil && !busy; reveal.isEnabled=select.isEnabled
        play.title=engine == nil ? "Play":"Stop"
    }
    @objc func clear() { pair=nil; status.stringValue="Prepare a new comparison."; refresh() }
    @objc func openFile() {
        let panel=NSOpenPanel(); panel.allowedContentTypes=[.audio]
        panel.directoryURL=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music/Download")
        panel.beginSheetModal(for:window) { [weak self] result in
            guard let self, result == .OK,let u=panel.url else { return }
            url=u; fileLabel.stringValue=u.lastPathComponent; clear()
        }
    }
    @objc func render() {
        guard let url,let name=room.titleOfSelectedItem,engine == nil,!busy else { return }
        clear()
        guard let seconds=Int(start.stringValue) else { status.stringValue="Enter a whole number of seconds."; return }
        let folder=rooms
        busy=true; status.stringValue="Rendering both versions…"; refresh()
        Task {
            do {
                let q = try await Task.detached(priority:.userInitiated) { try prepare(url,folder,name,seconds,Bool.random()) }.value
                pair=q; select.selectedSegment=0
                status.stringValue="Ready · \(seconds) s start · \(q.a.count/q.rate) s loop. Switch A/B while playing. Reveal after choosing."
            } catch { status.stringValue=error.localizedDescription }
            busy=false; refresh()
        }
    }
    @objc func change() { feed?.select(select.selectedSegment==1) }
    @objc func show() {
        guard let pair else { return }
        status.stringValue=pair.swapped ? "A = 50%   ·   B = Current" : "A = Current   ·   B = 50%"
    }
    func stop() { engine?.stop(); engine=nil; feed=nil; refresh() }
    @objc func toggle() {
        if engine != nil {
            feed?.fadeOut(); busy=true; refresh()
            Task { try? await Task.sleep(for:.milliseconds(100)); busy=false; stop() }
            return
        }
        guard let pair,ready.state == .on,!busy,let format=AVAudioFormat(standardFormatWithSampleRate:Double(pair.rate),channels:2) else { return }
        let graph=AVAudioEngine(), source=Feed(pair,initialB:select.selectedSegment==1)
        let player=node(source,format)
        graph.attach(player); graph.connect(player,to:graph.mainMixerNode,format:format)
        do { try graph.start(); engine=graph; feed=source; refresh() }
        catch { graph.stop(); status.stringValue="Could not start audio. Check your output." }
    }
}
