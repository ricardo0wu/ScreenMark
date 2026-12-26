internal sealed record MarkerEvidence(int Pixels,double X,double Y);
internal sealed record FrameEvidence(long RequestedTicks,long ActualSampleTicks,long SampleDurationTicks,int DecodedFrameOrdinal,int[] Rgb,MarkerEvidence? Marker);
internal sealed record DecodeEvidence(int Width,int Height,bool HasAudio,int DecodedFrames,long DurationTicks,FrameEvidence[] Frames)
{
    internal bool Pass(bool marker)=>Width>0&&Height>0&&DurationTicks>=TimeSpan.FromSeconds(4).Ticks&&(!marker||!HasAudio)&&FrameAnalysis.Pass(Frames,marker);
}
internal static class FrameAnalysis
{
    internal static (int[] Rgb,MarkerEvidence? Marker) Analyze(byte[] bgra,int width,int height,bool marker)
    {
        var index=((height/2)*width+(marker?width*25/32:width/2))*4;
        var rgb=new[]{(int)bgra[index+2],(int)bgra[index+1],(int)bgra[index]};
        if(!marker)return(rgb,null);
        long sx=0,sy=0;int count=0;
        for(int y=60;y<height-20;y++)for(int x=8;x<width-8;x++){int i=(y*width+x)*4;if(bgra[i]>230&&bgra[i+1]>230&&bgra[i+2]>230){count++;sx+=x;sy+=y;}}
        return(rgb,new(count,count==0?0:(double)sx/count,count==0?0:(double)sy/count));
    }
    internal static string[] Failures(DecodeEvidence decoded,bool marker)
    {
        var failures=new List<string>();
        if(decoded.DurationTicks<TimeSpan.FromSeconds(4).Ticks)failures.Add("duration-below-4s");
        if(marker&&decoded.HasAudio)failures.Add("unexpected-audio-track");
        if(marker&&(decoded.Width!=640||decoded.Height!=480))failures.Add("unexpected-isolated-dimensions");
        if(decoded.Frames.Length!=2)failures.Add("missing-decoded-samples");
        else
        {
            var a=decoded.Frames[0];var b=decoded.Frames[1];
            if(a.Rgb[0]<=180||a.Rgb[1]>=80)failures.Add("first-sample-not-red");
            if(b.Rgb[1]<=180||b.Rgb[0]>=80)failures.Add("second-sample-not-green");
            foreach(var f in decoded.Frames)if(f.ActualSampleTicks<f.RequestedTicks||f.ActualSampleTicks-f.RequestedTicks>TimeSpan.FromMilliseconds(100).Ticks)failures.Add("sample-timestamp-outside-tolerance");
            if(b.ActualSampleTicks<=a.ActualSampleTicks)failures.Add("nonadvancing-sample-timestamp");
            if(marker&&(a.Marker is not {Pixels:>200} am||b.Marker is not {Pixels:>200} bm||bm.X-am.X<=30||bm.Y-am.Y<=10))failures.Add("white-marker-motion-not-verified");
        }
        return failures.ToArray();
    }
    internal static bool Pass(FrameEvidence[] frames,bool marker)
    {
        if(frames.Length!=2)return false;var a=frames[0];var b=frames[1];
        bool Timing(FrameEvidence f)=>f.ActualSampleTicks>=f.RequestedTicks&&f.ActualSampleTicks-f.RequestedTicks<=TimeSpan.FromMilliseconds(100).Ticks;
        return Timing(a)&&Timing(b)&&b.ActualSampleTicks>a.ActualSampleTicks&&a.Rgb[0]>180&&a.Rgb[1]<80&&b.Rgb[1]>180&&b.Rgb[0]<80&&(!marker||(a.Marker is {Pixels:>200} am&&b.Marker is {Pixels:>200} bm&&bm.X-am.X>30&&bm.Y-am.Y>10));
    }
}
