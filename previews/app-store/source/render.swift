import AppKit
let base = URL(fileURLWithPath:CommandLine.arguments[0]).deletingLastPathComponent()
let out=base.deletingLastPathComponent()
let sprites = try! JSONSerialization.jsonObject(with:Data(contentsOf:base.appendingPathComponent("sprites.json"))) as! [String:[String:Any]]
func col(_ s:String)->NSColor { let v=Int(s,radix:16)!; return NSColor(srgbRed:CGFloat(v>>16&255)/255,green:CGFloat(v>>8&255)/255,blue:CGFloat(v&255)/255,alpha:1) }
let ink=col("283429"), cream=col("F4F0E5"), green=col("A6B58D"), muted=col("65735A"), dark=col("171D18")
func box(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat,_ c:NSColor){c.setFill();NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:r,yRadius:r).fill()}
func txt(_ t:String,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ size:CGFloat,_ c:NSColor = ink,_ weight:NSFont.Weight = .bold,_ center:Bool=true){
 let p=NSMutableParagraphStyle();p.alignment=center ? .center : .left;p.lineSpacing = -2
 let f=NSFont.systemFont(ofSize:size,weight:weight);let font=NSFont(descriptor:f.fontDescriptor.withDesign(.rounded)!,size:size)!
 (t as NSString).draw(in:NSRect(x:x,y:y,width:w,height:250),withAttributes:[.font:font,.foregroundColor:c,.paragraphStyle:p])
}
func sprite(_ id:String,_ frame:String="idle",_ x:CGFloat,_ y:CGFloat,_ cell:CGFloat,_ c:NSColor=ink){
 let rows=sprites[id]![frame] as! [String];c.setFill()
 for (j,row) in rows.enumerated(){for(i,ch) in row.enumerated() where ch == "#" {NSRect(x:x+CGFloat(i)*cell,y:y+CGFloat(j)*cell,width:cell,height:cell).fill()}}
}
func sticker(_ id:String,_ frame:String,_ x:CGFloat,_ y:CGFloat,_ cell:CGFloat){
 let rows=sprites[id]![frame] as! [String];cream.setFill()
 for (j,row) in rows.enumerated(){for(i,ch) in row.enumerated() where ch == "#" {NSRect(x:x+CGFloat(i)*cell-3,y:y+CGFloat(j)*cell-3,width:cell+6,height:cell+6).fill()}}
 sprite(id,frame,x,y,cell)
}
func sparkle(_ x:CGFloat,_ y:CGFloat,_ s:CGFloat,_ c:NSColor=ink){box(x+s,y,s,s*3,0,c);box(x,y+s,s*3,s,0,c)}
func panel(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat){box(x,y,w,h,28,green)}
func phone(_ name:String,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ angle:CGFloat=0){
 let h=w*2622/1206
 NSGraphicsContext.saveGraphicsState()
 NSGraphicsContext.current!.cgContext.translateBy(x:x+w/2,y:y+h/2)
 NSGraphicsContext.current!.cgContext.rotate(by:angle * .pi / 180)
 box(-w/2-9,-h/2-9,w+18,h+18,51,col("53634C"));box(-w/2-5,-h/2-5,w+10,h+10,47,col("111511"))
 NSBezierPath(roundedRect:NSRect(x:-w/2,y:-h/2,width:w,height:h),xRadius:43,yRadius:43).addClip()
 let im=NSImage(contentsOf:base.appendingPathComponent(name+".png"))!
 im.draw(in:NSRect(x:-w/2,y:-h/2,width:w,height:h),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
 // Current iPhone hardware silhouette: centered Dynamic Island above the app UI.
 box(-w*0.16,-h/2+16,w*0.32,16,8,col("050505"))
 NSGraphicsContext.restoreGraphicsState()
}
func heading(_ title:String,_ sub:String,_ darkMode:Bool=false){txt("den",40,42,523,23,darkMode ? green : muted);txt(title,30,103,543,57,darkMode ? cream : ink);txt(sub,42,247,519,21,darkMode ? green : muted,.medium)}
func canvas(_ file:String,_ darkMode:Bool=false,_ body:()->Void){
 let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:1206,pixelsHigh:2622,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
 let ctx=NSGraphicsContext(bitmapImageRep:rep)!;NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=ctx
 ctx.cgContext.translateBy(x:0,y:2622);ctx.cgContext.scaleBy(x:2,y:-2);NSGraphicsContext.current=NSGraphicsContext(cgContext:ctx.cgContext,flipped:true)
 box(0,0,603,1311,0,darkMode ? dark : cream)
 // A soft circular field ties the series to the app's LCD palette.
 (darkMode ? col("232D23") : col("E3E8D5")).setFill();NSBezierPath(ovalIn:NSRect(x:-135,y:360,width:870,height:870)).fill()
 body();NSGraphicsContext.restoreGraphicsState()
 let rgb=CGContext(data:nil,width:1206,height:2622,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
 rgb.draw(rep.cgImage!,in:CGRect(x:0,y:0,width:1206,height:2622))
 let opaque=NSBitmapImageRep(cgImage:rgb.makeImage()!)
 try! opaque.representation(using:.png,properties:[:])!.write(to:out.appendingPathComponent("screenshots/"+file+".png"))
}
canvas("01-choose-your-egg"){
 heading("Big journeys.\nLittle eggs.","Choose your first companion.")
 panel(92,326,192,199);sprite("egg.white","idle",124,338,8)
 panel(319,326,192,199);sprite("egg.black","idle",351,338,8)
 txt("White Egg",92,481,192,18,ink,.semibold);txt("Black Egg",319,481,192,18,ink,.semibold)
 phone("01-focus",134,557,335)
}
canvas("02-hatch-a-friend"){
 heading("A little focus.\nA new friend.","Hatch a surprise at level 1.")
 panel(102,335,154,160);sprite("egg.white","idle",120,351,7)
 txt("→",263,380,77,46,muted,.semibold)
 panel(348,335,154,160);sprite("raymii","happy",366,351,7)
 phone("03-celebration",134,522,335)
}
canvas("03-focus-together",true){
 heading("Better with\na little friend.","Keep each other company.",true)
 phone("02-focusing",134,400,335)
}
canvas("04-study-rooms",true){
 heading("Study rooms.\nStudy together.","Watch your friends walk in to study.",true)
 phone("04-room",134,400,335)
}
canvas("05-swipe-to-your-room"){
 heading("Swipe to\nyour room.","See who's focusing while you focus.")
 phone("05-room-focus",134,400,335)
}
canvas("06-friends"){
 heading("Friends who\nfocus too.","Add friends by ID or QR code.")
 phone("06-friends",134,400,335)
}
canvas("07-collect-companions"){
 heading("Small friends.\nBig collection.","17 friends to hatch. Who's next?")
 // All characters, plus the two eggs and a mystery tile.
 let ids=["raymii","fangfang","pingu","mochi","poopy","doudou","chikko","drop","nova","cloud","fluff","orb","mushii","suckii","twinkle","penny","bun","egg.white","egg.black"]
 for(i,id) in ids.enumerated(){
  let x=CGFloat(i%4)*134+33;let y=CGFloat(i/4)*162+330
  panel(x,y,126,150);sprite(id,id.hasPrefix("egg") ? "idle" : "happy",x+15,y+12,6)
  txt(sprites[id]!["name"] as! String,x,y+117,126,15,ink,.semibold)
 }
 let x=CGFloat(19%4)*134+33;let y=CGFloat(19/4)*162+330
 panel(x,y,126,150);txt("?",x,y+30,126,64,muted,.heavy)
}
canvas("08-focus-at-a-glance",true){
 heading("Your focus.\nAt a glance.","Day, week and month heatmaps.",true)
 phone("07-stats-week",134,400,335)
}
canvas("09-widgets",true){
 heading("Little friends.\nRight here.","Home Screen & Lock Screen widgets.",true)
 // Faithful promotional compositions of the current widget families.
 box(42,365,519,240,32,col("222422"));panel(57,380,211,210);sprite("raymii","idle",82,416,10);txt("Lv 18",69,391,80,16,ink,.bold,false)
 txt("1 hr 35 min",288,416,253,32,cream,.bold,false);txt("2 sessions",288,464,230,20,green,.medium,false);box(290,528,237,6,3,col("474D43"));box(290,528,180,6,3,green)
 box(42,635,247,277,32,col("222422"));panel(58,650,215,182);sprite("pingu","idle",86,655,10);txt("1 hr 35 min",57,850,215,24,cream)
 box(317,635,244,277,32,col("222422"));panel(332,650,214,182);sprite("fluff","idle",359,655,10);txt("2 sessions",333,850,213,24,cream)
 txt("9:41",65,958,473,107,cream,.medium)
 box(81,1095,132,132,66,col("354131"));sprite("chikko","idle",104,1099,4.5,cream);txt("1:35",100,1181,95,22,cream)
 box(238,1095,284,132,27,col("354131"));sprite("raymii","idle",252,1125,5,cream);txt("1 hr 35 min",347,1124,165,23,cream,.bold,false);txt("2 sessions",347,1162,165,17,green,.medium,false)
}
// Contact sheet, kept outside the upload folder.
let files=try! FileManager.default.contentsOfDirectory(at:out.appendingPathComponent("screenshots"),includingPropertiesForKeys:nil).filter{$0.pathExtension=="png"}.sorted{$0.lastPathComponent<$1.lastPathComponent}
let sheetWidth=files.count*307+25
let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:sheetWidth,pixelsHigh:720,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep);box(0,0,CGFloat(sheetWidth),720,0,col("D8DDCC"))
for(i,f) in files.enumerated(){NSImage(contentsOf:f)!.draw(in:NSRect(x:CGFloat(i)*307+16,y:40,width:291,height:633))}
try! rep.representation(using:.png,properties:[:])!.write(to:out.appendingPathComponent("overview.png"))
