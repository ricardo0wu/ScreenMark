"""Inspect real published PE files without loading Windows code. Python standard library only."""
import hashlib,json,pathlib,struct,sys
root=pathlib.Path(sys.argv[1]);worker=root/'RecordingWorker'
required=['RecordingHarness.exe','ScreenMark.Recording.dll','coreclr.dll','hostfxr.dll','hostpolicy.dll','RecordingWorker/ScreenMark.Recording.Worker.exe','RecordingWorker/ScreenMark.Recording.Worker.exe.config','RecordingWorker/ScreenRecorderLib.dll']
missing=[p for p in required if not (root/p).is_file()]
def pe(path):
 b=path.read_bytes();u16=lambda n:struct.unpack_from('<H',b,n)[0];u32=lambda n:struct.unpack_from('<I',b,n)[0]
 h=u32(60);sections=u16(h+6);opt=h+24;directory=opt+(112 if u16(opt)==0x20b else 96);table=opt+u16(h+20)
 def offset(rva):
  for i in range(sections):
   s=table+i*40;v=u32(s+12)
   if v<=rva<v+max(u32(s+8),u32(s+16)):return u32(s+20)+rva-v
  raise ValueError('Invalid RVA')
 imports=[];rva=u32(directory+8)
 if rva:
  cursor=offset(rva)
  while u32(cursor+12):
   n=offset(u32(cursor+12));imports.append(b[n:b.index(0,n)].decode('ascii'));cursor+=20
 return dict(file=str(path.relative_to(root)),machine=hex(u16(h+4)),sha256=hashlib.sha256(b).hexdigest(),imports=imports)
report=dict(missing=missing,pe=[pe(p) for p in [worker/'ScreenMark.Recording.Worker.exe',worker/'ScreenRecorderLib.dll'] if p.exists()],vcRuntime={n:(worker/n).exists() for n in ['concrt140.dll','msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll']},ijwhost=(worker/'ijwhost.dll').exists(),note='net48 mixed-mode worker uses Windows Framework mscoree; ijwhost is not expected. VC runtime missing means clean machine recording is NOT ready.')
print(json.dumps(report,indent=2));sys.exit(1 if missing else 0)
