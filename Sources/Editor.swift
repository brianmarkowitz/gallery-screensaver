import SwiftUI
import AppKit

private final class PrintView:NSView {
    var photo:NSImage?
    var style=Style()
    var index=0
    override func draw(_ dirtyRect:NSRect) {
        if let photo {drawGallery(photo,bounds,style.options,index)}
    }
}
private struct Display:NSViewRepresentable {
    let image:NSImage
    let style:Style
    let index:Int
    func makeNSView(context:Context)->PrintView {PrintView()}
    func updateNSView(_ view:PrintView,context:Context) {
        let changed=view.photo !== image
        guard changed || style != view.style || index != view.index else {return}
        view.wantsLayer=true
        if changed && view.photo != nil && style.fade {
            let fade=CATransition();fade.type = .fade;fade.duration=0.85
            view.layer?.add(fade,forKey:"galleryFade")
        }
        view.photo=image;view.style=style;view.index=index;view.needsDisplay=true
    }
}

private struct Swatch:Identifiable {
    let id:String
    let title:String
    let colors:[Color]
    init(_ key:String,_ title:String,_ hex:Int...) {
        id=key;self.title=title
        colors=hex.map { x in Color(red:Double((x>>16)&255)/255,green:Double((x>>8)&255)/255,blue:Double(x&255)/255) }
    }
}
private let rails=[Swatch("charcoal","Charcoal",0x504b45,0x191817),Swatch("walnut","Walnut",0x9a5e39,0x48240e,0x855234),Swatch("oak","Oak",0xead2ac,0xb98b56,0xe8c494),Swatch("brass","Brass",0x916328,0xffe8a8,0xb1792c),Swatch("white","White",0xffffff,0xdedbd6),Swatch("none","None",0xdddddd),Swatch("cycle","Cycle",0x272421,0x855234,0xe8c494,0xb68435,0xffffff)]
private let mats=[Swatch("ivory","Ivory",0xf6f0e4),Swatch("white","White",0xffffff),Swatch("black","Black",0x242322),Swatch("none","None",0xdddddd)]
private let walls=[Swatch("linen","Linen",0xe5e0d7,0xbdb7ac),Swatch("white","White",0xffffff,0xe5e4e1),Swatch("sage","Sage",0xb5c3af,0x7a8876),Swatch("graphite","Graphite",0x666764,0x353635),Swatch("midnight","Midnight",0x364555,0x16212c)]
private struct Samples:View {
    let title:String
    let items:[Swatch]
    @Binding var choice:String
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text(items.first{$0.id==choice}?.title ?? "").foregroundColor(.secondary)
            }
            HStack(spacing:10) {
                ForEach(items) { item in
                    Button {choice=item.id} label: {
                        ZStack {
                            RoundedRectangle(cornerRadius:7).fill(LinearGradient(colors:item.colors,startPoint:.topLeading,endPoint:.bottomTrailing))
                            if item.id=="none" {
                                Image(systemName:"slash.circle").font(.title3).foregroundColor(.black.opacity(0.6))
                            } else if item.id=="cycle" {
                                Image(systemName:"arrow.triangle.2.circlepath").font(.headline).foregroundColor(.white).shadow(radius:2)
                            } else if title=="Frame" {
                                RoundedRectangle(cornerRadius:1).fill(Color(white:0.935)).padding(6)
                                    .overlay(Rectangle().fill(Color(white:0.63)).padding(10))
                            }
                        }
                        .frame(width:35,height:34)
                        .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(.black.opacity(0.13)))
                        .overlay(RoundedRectangle(cornerRadius:9).stroke(choice==item.id ? Color.accentColor : Color.clear,lineWidth:2).padding(-3))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(title+" "+item.title)
                        .accessibilityAddTraits(choice==item.id ? .isSelected : [])
                        .help(item.id=="cycle" ? "Change the frame finish with every photo" : item.title)
                }
            }.padding(.vertical,3)
        }
    }
}
private struct Design:View {
    @ObservedObject var studio:Studio
    private func slider(_ label:String,_ value:Binding<Double>,_ range:ClosedRange<Double>)->some View {
        HStack(spacing:12) {
            Text(label).frame(width:78,alignment:.leading)
            Slider(value:value,in:range,step:0.05).labelsHidden().accessibilityLabel(label)
            Text("\(Int((value.wrappedValue*100).rounded()))%").monospacedDigit().foregroundColor(.secondary).frame(width:44,alignment:.trailing)
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:19) {
            Samples(title:"Frame",items:rails,choice:$studio.style.frame)
            slider("Print size",$studio.style.size,0.65...1.10)
            Divider()
            Samples(title:"Mat",items:mats,choice:$studio.style.mat)
            slider("Mat width",$studio.style.matWidth,0.50...1.60).disabled(studio.style.mat=="none")
            Divider()
            Samples(title:"Wall",items:walls,choice:$studio.style.wall)
            Spacer(minLength:4)
            Button("Restore appearance defaults") { studio.style=Style() }.buttonStyle(.link)
                .help("Reset frame, mat, wall, timing and order. Keep your photos.")
        }.padding(24).frame(width:364)
    }
}

private struct Show: View {
    @ObservedObject var studio:Studio
    var body:some View {
        ZStack {
            if let image=studio.photo {
                Display(image:image,style:studio.style,index:studio.frameNumber)
            } else if studio.loading { ProgressView().controlSize(.small) }
            else {Text(studio.count==0 ? "Choose photos in the Photos tab." : "Preview unavailable. Try the next photo.").foregroundColor(.secondary)}
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(Color(nsColor:.controlBackgroundColor))
    }
}
private final class CinemaWindow:NSWindow {
    var studio:Studio?
    override var canBecomeKey:Bool {true}
    override func keyDown(with event:NSEvent) {
        switch event.keyCode {
        case 123: studio?.step(-1)
        case 124: studio?.step(1)
        case 49: if studio?.playing==true {studio?.pause()} else {studio?.play()}
        default: close()
        }
    }
    override func mouseDown(with event:NSEvent) {close()}
    override func close() {
        studio?.pause();studio=nil
        super.close()
        cinema=nil
    }
}
private var cinema:CinemaWindow?
private func fullScreen(_ studio:Studio) {
    guard let screen=NSApp.keyWindow?.screen ?? NSScreen.main else{return}
    let window=CinemaWindow(contentRect:screen.frame,styleMask:.borderless,backing:.buffered,defer:false)
    window.isReleasedWhenClosed=false;window.level = .screenSaver
    window.studio=studio
    window.contentView=NSHostingView(rootView:Show(studio:studio).onTapGesture {cinema?.close()})
    cinema=window;window.makeKeyAndOrderFront(nil);studio.play()
}

private struct Playback:View {
    @ObservedObject var studio:Studio
    private let times=[5,10,15,20,30,45,60,90,120,180,300,600,900,1800,3600]
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Show(studio:studio).aspectRatio(16/9,contentMode:.fit)
                .clipShape(RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(.black.opacity(0.13)))
                .frame(maxWidth:.infinity,maxHeight:.infinity)
            HStack(spacing:14) {
                Button {studio.step(-1)} label: {Image(systemName:"backward.end.fill")}.help("Previous photo")
                Button {if studio.playing {studio.pause()} else {studio.play()}} label: {
                    Image(systemName:studio.playing ? "pause.fill" : "play.fill").frame(width:18)
                }.help(studio.playing ? "Pause" : "Play at the selected speed")
                Button {studio.step(1)} label: {Image(systemName:"forward.end.fill")}.help("Next photo")
                Text(studio.count>0 ? "\(studio.position+1) / \(studio.count)" : "No photos").foregroundColor(.secondary).monospacedDigit()
                Spacer()
                Button {fullScreen(studio)} label: { Label("Full screen",systemImage:"arrow.up.left.and.arrow.down.right") }
                    .help("Use the arrow keys to browse, Space to pause and Escape to return.")
            }.buttonStyle(.borderless).disabled(studio.count==0)
            Divider()
            HStack(spacing:22) {
                VStack(alignment:.leading,spacing:6) {
                    Text("Time per photo").font(.headline)
                    Picker("Time per photo",selection:$studio.style.seconds) {
                        ForEach(times,id:\.self) { n in
                            Text(n==3600 ? "1 hour" : (n%60==0 ? "\(n/60) min" : "\(n) sec")).tag(n)
                        }
                    }.labelsHidden().frame(width:116)
                }
                VStack(alignment:.leading,spacing:6) {
                    Text("Photo order").font(.headline)
                    Picker("Photo order",selection:$studio.style.order) {
                        Text("Random start").tag("randomStart")
                        Text("Shuffle").tag("shuffle")
                        Text("In order").tag("ordered")
                        Text("Reverse").tag("reverse")
                    }.labelsHidden().frame(width:146)
                }
                Spacer()
                Toggle("Crossfade",isOn:$studio.style.fade).toggleStyle(.switch).controlSize(.small)
            }
        }.padding(24)
    }
}

struct Editor:View {
    @ObservedObject var studio:Studio
    var body:some View {
        VStack(spacing:0) {
            ZStack {
                Picker("Gallery",selection:$studio.photosTab) {
                    Text("Appearance").tag(false)
                    Text("Photos").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width:270)
                HStack(spacing:7) {
                    Image(systemName:"photo.artframe").font(.title2)
                    Text("Gallery").font(.system(size:18,weight:.semibold))
                    Spacer()
                    if studio.changed {Text("Unsaved changes").foregroundColor(.secondary).font(.callout)}
                }.allowsHitTesting(false)
            }.padding(.horizontal,22).padding(.vertical,13)
            Divider()
            if studio.photosTab {PhotoEditor(sources:$studio.sources)}
            else {
                HStack(spacing:0) {
                    Playback(studio:studio).frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(nsColor:.controlBackgroundColor).opacity(0.46))
                    Divider()
                    Design(studio:studio)
                }
            }
            Divider()
            HStack(spacing:12) {
                if studio.working {ProgressView().controlSize(.small)}
                Text(studio.message.isEmpty ? "Changes apply the next time Gallery starts." : studio.message)
                    .foregroundColor(.secondary).lineLimit(2)
                Spacer()
                Button("Cancel") { NSApp.terminate(nil) }.keyboardShortcut(.cancelAction)
                Button(studio.working ? "Saving…" : "Save Changes") {studio.save()}
                    .keyboardShortcut(.defaultAction).disabled(!studio.changed)
            }.padding(.horizontal,20).padding(.vertical,14)
        }
        .frame(minWidth:940,idealWidth:1040,minHeight:640,idealHeight:690)
        .disabled(studio.working)
        .onChange(of:studio.photosTab) { photos in
            if photos {studio.pause()} else {studio.prepare()}
        }
        .onChange(of:studio.style) { _ in studio.message="" }
        .onChange(of:studio.sources) { _ in studio.message="" }
        .onChange(of:studio.style.order) { _ in studio.prepare() }
        .onChange(of:studio.style.seconds) { _ in if studio.playing {studio.play()} }
        .alert("Gallery",isPresented:Binding(get:{studio.error != nil},set:{if !$0 {studio.error=nil}})) {
            Button("OK",role:.cancel) {}
        } message: {Text(studio.error ?? "")}
    }
}
