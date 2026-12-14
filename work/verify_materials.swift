import Cocoa
import WebKit
// swift work/verify_materials.swift <wallpaper.html> <output-directory>
// Run against two builds for matched material and side-view comparisons.
guard CommandLine.arguments.count == 3 else { exit(2) }
let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory:true)
try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
let app=NSApplication.shared
let win=NSWindow(contentRect:NSRect(x:0,y:0,width:840,height:840),styleMask:.borderless,backing:.buffered,defer:false)
let config=WKWebViewConfiguration()
config.userContentController.addUserScript(WKUserScript(source:"window.pebbleConfig={motion:1,seed:373,paletteSeed:373,texture:'veins'};window.pebblePaused=true;",injectionTime:.atDocumentStart,forMainFrameOnly:true))
let web=WKWebView(frame:win.contentView!.bounds,configuration:config)
win.contentView=web
win.orderFrontRegardless()
let url=URL(fileURLWithPath:CommandLine.arguments[1])
web.loadFileURL(url,allowingReadAccessTo:url.deletingLastPathComponent())
DispatchQueue.main.asyncAfter(deadline:.now()+2){
web.callAsyncJavaScript("""

const stone={...window.pebbleSnapshot(),seed:373,paletteSeed:373,texture:'veins',yaw:0};
window.pebbleRestore(stone);
window.Date=class extends Date{getHours(){return 13}getMinutes(){return 0}};const images=[];
for(const texture of ['veins','hatching','terrazzo','rings','stripes','none','pixel','collage','broadStripes']){
for(const yaw of [0,1.45]){
window.pebbleRestore({...stone,colors:['#788f93','#b6cdbe','#415d6c'],texture,yaw});
const image=window.pebbleExport(520,520);
if(!image || image!==window.pebbleExport(520,520)) throw Error('Unstable '+texture);
images.push(image);
}}
return images
""",arguments:[:],in:nil,in:.page){result in if case let .success(value) = result, let images=value as? [String] {
    guard images.count == 18, Set(images).count == 18 else { exit(1) }
    for (i,str) in images.enumerated() {
        guard let data = Data(base64Encoded:str), let image = NSBitmapImageRep(data:data),
              image.pixelsWide == 520, image.pixelsHigh == 520 else { exit(1) }
        do { try data.write(to:output.appendingPathComponent("sample-\(i).png")) }
        catch { print(error); exit(1) }
    }
    print("Verified 18 reproducible front and side views.")
    exit(0)
}
print(result)
exit(1)
}
}
DispatchQueue.main.asyncAfter(deadline:.now()+40){exit(2)}
app.run()
