using static MfContracts;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows.Media;
using System.Windows.Media.Imaging;

// Synchronous CPU Source Reader: pixels and PTS come from the SAME returned IMFSample.
// No playback, seeking, UI compositor, wall-clock delay, or cached video surface is involved.
internal static unsafe class SampleDecoder
{
    [DllImport("mfplat.dll",ExactSpelling=true)]static extern int MFStartup(uint version,uint flags);
    [DllImport("mfplat.dll",ExactSpelling=true)]static extern int MFShutdown();
    [DllImport("mfplat.dll",ExactSpelling=true)]static extern int MFGetStrideForBitmapInfoHeader(uint format,uint width,out int stride);
    [DllImport("mfplat.dll",ExactSpelling=true)]static extern int MFCreateAttributes(out IntPtr attributes,uint size);
    [DllImport("mfplat.dll",ExactSpelling=true)]static extern int MFCreateMediaType(out IntPtr type);
    [DllImport("mfreadwrite.dll",CharSet=CharSet.Unicode,ExactSpelling=true)]static extern int MFCreateSourceReaderFromURL(string file,IntPtr attributes,out IntPtr reader);
    [DllImport("ole32.dll")]static extern int CoInitializeEx(IntPtr reserved,uint flags);
    [DllImport("ole32.dll")]static extern void CoUninitialize();
    static void* Slot(IntPtr instance,int index)=>((void**)*(void**)instance)[index];
    static void Check(int hr,[System.Runtime.CompilerServices.CallerArgumentExpression("hr")] string operation=""){if(hr<0)throw new System.Runtime.InteropServices.COMException($"Native call {operation} failed (0x{hr:X8})",hr);}
    static void Release(IntPtr p){if(p!=IntPtr.Zero)Marshal.Release(p);}
    static void SetGuid(IntPtr type,Guid key,Guid value)=>Check(((delegate* unmanaged[Stdcall]<IntPtr,Guid*,Guid*,int>)Slot(type,24))(type,&key,&value));
    static int GetGuid(IntPtr type,Guid key,out Guid value){Guid v=default;int hr=((delegate* unmanaged[Stdcall]<IntPtr,Guid*,Guid*,int>)Slot(type,10))(type,&key,&v);value=v;return hr;}
    internal static DecodeEvidence Decode(string file,string folder,double first,double second,bool marker)
    {
        string stage="COM.initialize";int initialized=CoInitializeEx(IntPtr.Zero,0);if(initialized<0)throw new DecoderStageException(stage,Marshal.GetExceptionForHR(initialized)!);
        IntPtr attributes=default,reader=default,type=default,current=default;bool started=false;
        try
        {
            stage="MF.startup";Check(MFStartup(0x20070,0));started=true;
            stage="reader.attributes";Check(MFCreateAttributes(out attributes,1));var key=Processing;Check(((delegate* unmanaged[Stdcall]<IntPtr,Guid*,uint,int>)Slot(attributes,21))(attributes,&key,1));
            stage="reader.open-file";Check(MFCreateSourceReaderFromURL(Path.GetFullPath(file),attributes,out reader));
            bool audio=false;
            for(uint stream=0;stream<64;stream++)
            {
                stage=$"streams.native-type[{stream}]";IntPtr native=default;int hr=((delegate* unmanaged[Stdcall]<IntPtr,uint,uint,IntPtr*,int>)Slot(reader,5))(reader,stream,0,&native);
                if(hr==unchecked((int)0xc00d36b3))break; // MF_E_INVALIDSTREAMNUMBER
                Check(hr);try{Check(GetGuid(native,Major,out var major));audio|=major==AudioType;}finally{Release(native);}
            }
            stage="streams.deselect-all";Check(((delegate* unmanaged[Stdcall]<IntPtr,uint,int,int>)Slot(reader,4))(reader,All,0));
            stage="streams.select-video";Check(((delegate* unmanaged[Stdcall]<IntPtr,uint,int,int>)Slot(reader,4))(reader,Video,1));
            stage="output.create-RGB32-type";Check(MFCreateMediaType(out type));SetGuid(type,Major,VideoType);SetGuid(type,Subtype,Rgb32);
            stage="output.set-RGB32-type";Check(((delegate* unmanaged[Stdcall]<IntPtr,uint,IntPtr,IntPtr,int>)Slot(reader,7))(reader,Video,IntPtr.Zero,type));
            stage="output.get-negotiated-type";Check(((delegate* unmanaged[Stdcall]<IntPtr,uint,IntPtr*,int>)Slot(reader,6))(reader,Video,&current));
            stage="output.frame-size";key=SizeKey;ulong packed=0;Check(((delegate* unmanaged[Stdcall]<IntPtr,Guid*,ulong*,int>)Slot(current,8))(current,&key,&packed));
            int width=checked((int)(packed>>32)),height=checked((int)(packed&0xffffffff));
            if(width<2||height<2||width>8192||height>8192)throw new InvalidDataException("Unsupported frame dimensions");
            stage="output.stride";key=StrideKey;uint nativeStride=0;int strideHr=((delegate* unmanaged[Stdcall]<IntPtr,Guid*,uint*,int>)Slot(current,7))(current,&key,&nativeStride);
            int stride;
            if(strideHr<0){stage="output.default-RGB32-stride";Check(MFGetStrideForBitmapInfoHeader(22,(uint)width,out stride));}
            else stride=unchecked((int)nativeStride);
            var requested=new[]{TimeSpan.FromSeconds(first).Ticks,TimeSpan.FromSeconds(second).Ticks};var selected=new List<FrameEvidence>();int frames=0;long last=-1,end=0;
            while(true)
            {
                stage=$"sample.read[{frames}]";uint actual=0,flags=0;long pts=0;IntPtr sample=default;
                Check(((delegate* unmanaged[Stdcall]<IntPtr,uint,uint,uint*,uint*,long*,IntPtr*,int>)Slot(reader,9))(reader,Video,0,&actual,&flags,&pts,&sample));
                try
                {
                    if((flags&0x1)!=0)throw new InvalidDataException("Source Reader error flag");
                    if((flags&0x30)!=0)throw new InvalidDataException("Media type changed during decode");
                    if(sample!=IntPtr.Zero)
                    {
                        if(pts<last)throw new InvalidDataException("Non-monotonic video timestamps");last=pts;frames++;
                        stage=$"sample.duration[{frames}]";long duration=0;Check(((delegate* unmanaged[Stdcall]<IntPtr,long*,int>)Slot(sample,37))(sample,&duration));end=Math.Max(end,checked(pts+duration));
                        if(selected.Count<2&&pts>=requested[selected.Count])
                        {
                            stage=$"sample.contiguous-buffer[{frames}]";IntPtr buffer=default;Check(((delegate* unmanaged[Stdcall]<IntPtr,IntPtr*,int>)Slot(sample,41))(sample,&buffer));
                            try
                            {
                                stage=$"sample.lock-buffer[{frames}]";IntPtr data=default;uint max=0,length=0;Check(((delegate* unmanaged[Stdcall]<IntPtr,IntPtr*,uint*,uint*,int>)Slot(buffer,3))(buffer,&data,&max,&length));
                                byte[] pixels;
                                try
                                {
                                    stage=$"sample.copy-RGB32[{frames}]";int pitch=Math.Abs(stride);if(data==IntPtr.Zero||length>max||pitch<width*4||(long)pitch*(height-1)+width*4>length)throw new InvalidDataException("RGB buffer stride/length mismatch");
                                    pixels=new byte[checked(width*height*4)];for(int row=0;row<height;row++)Marshal.Copy(data+(stride<0?height-1-row:row)*pitch,pixels,row*width*4,width*4);
                                }
                                finally{Check(((delegate* unmanaged[Stdcall]<IntPtr,int>)Slot(buffer,4))(buffer));}
                                stage=$"sample.analyze-and-save[{frames}]";var analysis=FrameAnalysis.Analyze(pixels,width,height,marker);var name=selected.Count==0?"before":"after";
                                var image=BitmapSource.Create(width,height,96,96,PixelFormats.Bgr32,null,pixels,width*4);var png=new PngBitmapEncoder();png.Frames.Add(BitmapFrame.Create(image));using(var output=File.Create(Path.Combine(folder,"decoded-"+name+".png")))png.Save(output);
                                selected.Add(new(requested[selected.Count],pts,duration,frames,analysis.Rgb,analysis.Marker));
                            }
                            finally{Release(buffer);}
                        }
                        if(frames>18000||end>TimeSpan.FromMinutes(10).Ticks)throw new InvalidDataException("Acceptance clip exceeds bounded decode limit");
                    }
                }
                finally{Release(sample);}
                if((flags&2)!=0)break;
            }
            if(selected.Count!=2)throw new InvalidDataException($"End of stream before requested samples: {selected.Count}/2, last PTS={last}");
            return new(width,height,audio,frames,end,selected.ToArray());
        }
        catch(Exception e){throw new DecoderStageException(stage,e);}
        finally{Release(current);Release(type);Release(reader);Release(attributes);if(started)MFShutdown();CoUninitialize();}
    }
}

internal sealed class DecoderStageException : Exception
{
    internal string Stage { get; }
    internal string NativeExceptionType { get; }
    internal DecoderStageException(string stage,Exception inner):base($"{stage}: {inner.Message}",inner){Stage=stage;NativeExceptionType=inner.GetType().Name;HResult=inner.HResult;}
}
