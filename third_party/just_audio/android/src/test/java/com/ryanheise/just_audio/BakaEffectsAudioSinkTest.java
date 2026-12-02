package com.ryanheise.just_audio;

import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.exoplayer.audio.AudioSink;
import java.lang.reflect.Proxy;
import java.nio.ByteBuffer;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;
import static org.junit.Assert.*;

@RunWith(RobolectricTestRunner.class)
@Config(manifest = Config.NONE, sdk = 35)
public class BakaEffectsAudioSinkTest {
    private static class Backend implements BakaEffectsAudioSink.Backend {
        boolean enabled=true;
        int creates, processes, releases, drains;
        public boolean enabled() {return enabled;}
        public long create(Format f) {return ++creates;}
        public int process(long h,ByteBuffer in,int offset,int length,ByteBuffer out) {
            processes++;
            for(int i=0;i<length*2;i++) out.put(i,(byte)processes);
            return length*2;
        }
        public void release(long h) {releases++;}
    }
    private static Format format(int rate,int channels) {
        return new Format.Builder().setSampleMimeType("audio/raw")
            .setSampleRate(rate).setChannelCount(channels).setPcmEncoding(C.ENCODING_PCM_16BIT).build();
    }
    @Test public void retriesDoNotReprocessAndEosDrainsBeforeDelegating() throws Exception {
        Backend nativeDsp=new Backend();
        int[] writes={0},ended={0};
        long[] timestamp={0};
        AudioSink target=(AudioSink)Proxy.newProxyInstance(getClass().getClassLoader(),
            new Class<?>[]{AudioSink.class},(p,m,args)-> {
                switch(m.getName()) {
                    case "configure":
                        AudioSink.AudioSinkConfig c=(AudioSink.AudioSinkConfig)args[0];
                        assertEquals(2,c.format.channelCount);
                        assertEquals(192000,c.format.sampleRate);
                        assertEquals(8192,c.preferredBufferSizeOverride);
                        assertEquals(com.google.common.primitives.ImmutableIntArray.of(1,0),c.outputChannelMapping);
                        assertEquals(Format.NO_VALUE,c.format.channelMask);
                        assertEquals(C.ENCODING_PCM_FLOAT,c.format.pcmEncoding);
                        return null;
                    case "handleBuffer":
                        ByteBuffer b=(ByteBuffer)args[0];
                        timestamp[0]=(long)args[1];
                        if(++writes[0]==1) {b.position(4);return false;}
                        b.position(b.limit());return true;
                    case "playToEndOfStream": ended[0]++;return null;
                    case "isEnded": return true;
                    case "hasPendingData": return false;
                    default:return null;
                }
            });
        BakaEffectsAudioSink sink=new BakaEffectsAudioSink(target,nativeDsp);
        sink.configure(new AudioSink.AudioSinkConfig.Builder(format(192000,2)).setPreferredBufferSizeOverride(8192).setOutputChannelMapping(com.google.common.primitives.ImmutableIntArray.of(1,0)).build());
        ByteBuffer input=ByteBuffer.allocateDirect(4096*2);
        assertFalse(sink.handleBuffer(input,123456,1));
        assertEquals(4096,input.position());
        assertEquals(1,nativeDsp.processes);
        assertEquals(123456,timestamp[0]);
        assertTrue(sink.handleBuffer(input,123456,1));
        assertEquals(2,nativeDsp.processes);
        assertEquals(123456+1024*1000000L/192000,timestamp[0]);
        assertFalse(sink.isEnded());
        sink.playToEndOfStream();
        assertEquals(1,ended[0]);
        assertTrue(sink.isEnded());
        sink.flush();
        assertEquals(1,nativeDsp.releases);
        sink.handleBuffer(ByteBuffer.allocateDirect(4),999999,1);
        assertEquals(2,nativeDsp.creates);
        assertEquals(999999,timestamp[0]);
        sink.handleDiscontinuity();
        assertEquals(2,nativeDsp.releases);
        sink.release();
    }
    @Test public void disabledBypassAndUnsupportedNegotiation() throws Exception {
        Backend nativeDsp=new Backend();int[] writes={0};
        AudioSink target=(AudioSink)Proxy.newProxyInstance(getClass().getClassLoader(),new Class<?>[]{AudioSink.class},(p,m,args)-> {
            if(m.getName().equals("handleBuffer")) {writes[0]++;ByteBuffer buffer=(ByteBuffer)args[0];buffer.position(buffer.limit());return true;}
            if(m.getName().equals("getFormatSupport")) return AudioSink.SINK_FORMAT_SUPPORTED_DIRECTLY;
            return null;
        });
        BakaEffectsAudioSink sink=new BakaEffectsAudioSink(target,nativeDsp);
        Format encoded=new Format.Builder().setSampleMimeType("audio/ac3").build();
        assertEquals(AudioSink.SINK_FORMAT_UNSUPPORTED,sink.getFormatSupport(encoded));
        assertThrows(AudioSink.ConfigurationException.class,()->sink.configure(new AudioSink.AudioSinkConfig.Builder(format(7999,2)).build()));
        nativeDsp.enabled=false;
        sink.configure(new AudioSink.AudioSinkConfig.Builder(format(48000,1)).build());
        assertTrue(sink.handleBuffer(ByteBuffer.allocateDirect(8),0,1));
        assertEquals(0,nativeDsp.creates);assertEquals(1,writes[0]);
        assertEquals(AudioSink.SINK_FORMAT_SUPPORTED_DIRECTLY,sink.getFormatSupport(encoded));
        nativeDsp.enabled=true;sink.flush();
        assertTrue(sink.handleBuffer(ByteBuffer.allocateDirect(2),1234,1));
        assertEquals(1,nativeDsp.creates);assertEquals(1,nativeDsp.processes);
        assertThrows(AudioSink.WriteException.class,()->sink.handleBuffer(ByteBuffer.allocateDirect(3),1235,1));
        sink.reset();assertEquals(1,nativeDsp.releases);
    }
    @Test public void activationWaitsForBypassBackpressureWithoutReloadingSource() throws Exception {
        Backend backend=new Backend();backend.enabled=false;int[] writes={0};
        AudioSink target=(AudioSink)Proxy.newProxyInstance(getClass().getClassLoader(),new Class<?>[]{AudioSink.class},(p,m,args)-> {
            if(m.getName().equals("handleBuffer")) {
                ByteBuffer b=(ByteBuffer)args[0];
                if(++writes[0]==1) {b.position(4);return false;}
                b.position(b.limit());return true;
            }
            return null;
        });
        BakaEffectsAudioSink sink=new BakaEffectsAudioSink(target,backend);
        sink.configure(new AudioSink.AudioSinkConfig.Builder(format(48000,2)).build());
        ByteBuffer first=ByteBuffer.allocateDirect(8);
        assertFalse(sink.handleBuffer(first,1000,1));backend.enabled=true;
        assertTrue(sink.handleBuffer(first,1000,1));assertEquals(0,backend.creates);
        ByteBuffer next=ByteBuffer.allocateDirect(16);next.position(4);
        assertTrue(sink.handleBuffer(next,2000,1));assertEquals(1,backend.creates);
        assertEquals(1,backend.processes);assertEquals(16,next.position());
        sink.release();
    }

    @Test public void rejectsShortNativeOutputInsteadOfDroppingSourceFrames() throws Exception {
        Backend backend=new Backend(){@Override public int process(long h,ByteBuffer input,int offset,int length,ByteBuffer output){return 0;}};
        AudioSink target=(AudioSink)Proxy.newProxyInstance(getClass().getClassLoader(),new Class<?>[]{AudioSink.class},(p,m,args)->null);
        BakaEffectsAudioSink sink=new BakaEffectsAudioSink(target,backend);
        sink.configure(new AudioSink.AudioSinkConfig.Builder(format(48000,6)).build());
        ByteBuffer input=ByteBuffer.allocateDirect(12);
        assertThrows(AudioSink.WriteException.class,()->sink.handleBuffer(input,100,1));
        assertEquals(0,input.position());sink.release();
    }

}
