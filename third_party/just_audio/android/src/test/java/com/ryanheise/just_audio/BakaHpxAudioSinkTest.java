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
public class BakaHpxAudioSinkTest {
    private static class Backend implements BakaHpxAudioSink.Backend {
        boolean enabled=true;
        int creates, processes, releases, drains;
        public boolean enabled() {return enabled;}
        public long create(Format f) {return ++creates;}
        public int process(long h,ByteBuffer in,int offset,int length,ByteBuffer out) {
            processes++;
            for(int i=0;i<length/4*8;i++) out.put(i,(byte)processes);
            return length/4*8;
        }
        public int drain(long h,ByteBuffer out) {return ++drains==1?8:0;}
        public void release(long h) {releases++;}
    }
    private static Format format(int rate,int channels) {
        return new Format.Builder().setSampleMimeType("audio/raw")
            .setSampleRate(rate).setChannelCount(channels).setPcmEncoding(C.ENCODING_PCM_16BIT).build();
    }
    @Test public void retriesDoNotReprocessAndEosDrainsBeforeDelegating() throws Exception {
        Backend nativeDsp=new Backend();
        int[] writes={0},ended={0};
        AudioSink target=(AudioSink)Proxy.newProxyInstance(getClass().getClassLoader(),
            new Class<?>[]{AudioSink.class},(p,m,args)-> {
                switch(m.getName()) {
                    case "configure":
                        AudioSink.AudioSinkConfig c=(AudioSink.AudioSinkConfig)args[0];
                        assertEquals(2,c.format.channelCount);
                        assertEquals(android.media.AudioFormat.CHANNEL_OUT_STEREO,c.format.channelMask);
                        assertEquals(C.ENCODING_PCM_FLOAT,c.format.pcmEncoding);
                        return null;
                    case "handleBuffer":
                        ByteBuffer b=(ByteBuffer)args[0];
                        if(++writes[0]==1) {b.position(4);return false;}
                        b.position(b.limit());return true;
                    case "playToEndOfStream": ended[0]++;return null;
                    case "isEnded": return true;
                    case "hasPendingData": return false;
                    default:return null;
                }
            });
        BakaHpxAudioSink sink=new BakaHpxAudioSink(target,nativeDsp);
        sink.configure(new AudioSink.AudioSinkConfig.Builder(format(48000,2)).build());
        ByteBuffer input=ByteBuffer.allocateDirect(4096*2);
        assertFalse(sink.handleBuffer(input,123456,1));
        assertEquals(4096,input.position());
        assertEquals(1,nativeDsp.processes);
        assertTrue(sink.handleBuffer(input,123456,1));
        assertEquals(2,nativeDsp.processes);
        assertFalse(sink.isEnded());
        sink.playToEndOfStream();
        assertEquals(0,ended[0]);
        sink.playToEndOfStream();
        assertEquals(1,ended[0]);
        assertTrue(sink.isEnded());
        sink.flush();
        assertEquals(1,nativeDsp.releases);
        sink.handleBuffer(ByteBuffer.allocateDirect(4),999999,1);
        assertEquals(2,nativeDsp.creates);
        sink.handleDiscontinuity();
        assertEquals(2,nativeDsp.releases);
        sink.release();
    }
    @Test public void unsupportedRatesBypassAndEnabledEffectsPreventEncodedBypass() throws Exception {
        Backend nativeDsp=new Backend();int[] writes={0};
        AudioSink target=(AudioSink)Proxy.newProxyInstance(getClass().getClassLoader(),
            new Class<?>[]{AudioSink.class},(p,m,args)-> {
                if(m.getName().equals("handleBuffer")) {writes[0]++;return true;}
                if(m.getName().equals("getFormatSupport")) return AudioSink.SINK_FORMAT_SUPPORTED_DIRECTLY;
                return null;
            });
        BakaHpxAudioSink sink=new BakaHpxAudioSink(target,nativeDsp);
        sink.configure(new AudioSink.AudioSinkConfig.Builder(format(192000,2)).build());
        assertTrue(sink.handleBuffer(ByteBuffer.allocateDirect(8),0,1));
        assertEquals(0,nativeDsp.creates);
        assertEquals(1,writes[0]);
        // A ten-channel layout with different speakers must not be guessed.
        sink.configure(new AudioSink.AudioSinkConfig.Builder(format(48000,10)
            .buildUpon().setChannelMask(0x3ff<<2).build()).build());
        assertEquals(0,nativeDsp.creates);
        Format encoded=new Format.Builder().setSampleMimeType("audio/ac3").build();
        assertEquals(AudioSink.SINK_FORMAT_UNSUPPORTED,sink.getFormatSupport(encoded));
        nativeDsp.enabled=false;
        assertEquals(AudioSink.SINK_FORMAT_SUPPORTED_DIRECTLY,sink.getFormatSupport(encoded));
    }
}
