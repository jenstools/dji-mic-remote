import CoreAudio
import Foundation
func readName(_ id: AudioObjectID) -> String {
 var key = AudioObjectPropertyAddress(mSelector:kAudioObjectPropertyName,mScope:kAudioObjectPropertyScopeGlobal,mElement:0)
 var obj:CFString = "" as CFString, size=UInt32(MemoryLayout<CFString>.size)
 let err = withUnsafeMutablePointer(to:&obj){ AudioObjectGetPropertyData(id,&key,0,nil,&size,$0)}
 return err == 0 ? obj as String : ""
}
func readID(_ obj: AudioObjectID, _ key: AudioObjectPropertySelector) -> UInt32 {
 var p=AudioObjectPropertyAddress(mSelector:key,mScope:kAudioObjectPropertyScopeGlobal,mElement:0)
 var size:UInt32=4,v:UInt32=0
 _=AudioObjectGetPropertyData(obj,&p,0,nil,&size,&v)
 return v
}
let sys=AudioObjectID(kAudioObjectSystemObject)
var key=AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDevices,mScope:kAudioObjectPropertyScopeGlobal,mElement:0)
var size:UInt32=0
guard AudioObjectGetPropertyDataSize(sys,&key,0,nil,&size)==0 else {exit(1)}
var ids=[AudioDeviceID](repeating:0,count:Int(size/4))
guard AudioObjectGetPropertyData(sys,&key,0,nil,&size,&ids)==0 else {exit(2)}
func dji(_ name:String) -> Bool { name.uppercased().hasPrefix("DJI-MIC2") }
func say(_ name:String)->String { dji(name) ? "DJI Mic 2" : name }
let routes = [(kAudioHardwarePropertyDefaultInputDevice,"RØDE NT1 5th Gen","input"),(kAudioHardwarePropertyDefaultOutputDevice,"MacBook Pro-Lautsprecher","output"),(kAudioHardwarePropertyDefaultSystemOutputDevice,"MacBook Pro-Lautsprecher","alerts")]
for (sel,name,label) in routes {
 let current=readID(sys,sel)
 let available=ids.filter{readName($0)==name}
 print(label,say(readName(current)), "previous route available:",available.count)
 if CommandLine.arguments.contains("--restore"),dji(readName(current)),available.count==1,var dev=available.first,readID(sys,sel)==current {
   var prop=AudioObjectPropertyAddress(mSelector:sel,mScope:kAudioObjectPropertyScopeGlobal,mElement:0)
   let err=AudioObjectSetPropertyData(sys,&prop,0,nil,4,&dev)
   print("restore",label,err,"readback",say(readName(readID(sys,sel))))
 }
}
for id in ids where dji(readName(id)) {print("DJI running",readID(id,kAudioDevicePropertyDeviceIsRunningSomewhere))}
