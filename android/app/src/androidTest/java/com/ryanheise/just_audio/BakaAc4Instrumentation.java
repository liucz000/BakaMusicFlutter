package com.ryanheise.just_audio;

import android.app.Activity;
import android.app.Instrumentation;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.Player;
import androidx.media3.decoder.DecoderInputBuffer;
import androidx.media3.decoder.SimpleDecoderOutputBuffer;
import androidx.media3.exoplayer.DefaultRenderersFactory;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.Renderer;
import androidx.media3.exoplayer.analytics.AnalyticsListener;
import androidx.media3.exoplayer.audio.DefaultAudioSink;
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo;
import androidx.media3.exoplayer.mediacodec.MediaCodecUtil;
import java.io.File;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;
import java.net.ServerSocket;
import java.net.Socket;
import java.io.RandomAccessFile;
import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;

/** Device-only fixture validation. Does not launch Flutter or change user queues. */
public final class BakaAc4Instrumentation extends Instrumentation {
    private Bundle arguments;
    @Override public void onCreate(Bundle arguments) { super.onCreate(arguments); this.arguments = arguments; start(); }

    private static void require(boolean value, String message) {
        if (!value) throw new AssertionError(message);
    }

    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            nativePackets(result);
            String path = arguments == null ? "" : arguments.getString("fixture", "");
            if (!path.isEmpty()) {
                File source = new File(path);
                if ("http".equals(arguments.getString("transport", "file"))) {
                    try (FixtureServer server = new FixtureServer(source)) {
                        playback(source, server.uri(), result);
                    }
                } else playback(source, android.net.Uri.fromFile(source), result);
            }
            result.putString("result", "passed");
            finish(Activity.RESULT_OK, result);
        } catch (Throwable error) {
            result.putString("failure", error.toString());
            finish(Activity.RESULT_CANCELED, result);
        }
    }

    private void nativePackets(Bundle result) throws Exception {
        byte[] raw;
        try (var input = getContext().getAssets().open("ac4/p83.ac4")) { raw = input.readAllBytes(); }
        ArrayList<byte[]> packets = new ArrayList<>();
        for (int offset = 0; offset < raw.length;) {
            int size = ((raw[offset + 2] & 255) << 8) | (raw[offset + 3] & 255);
            int header = 4;
            if (size == 65535) {
                size = ((raw[offset + 4] & 255) << 16) | ((raw[offset + 5] & 255) << 8) | (raw[offset + 6] & 255);
                header = 7;
            }
            int total = size + header + ((raw[offset + 1] & 255) == 0x41 ? 2 : 0);
            packets.add(Arrays.copyOfRange(raw, offset, offset + total));
            offset += total;
        }
        BakaAc4Decoder decoder = new BakaAc4Decoder(new Format.Builder()
            .setSampleMimeType(MimeTypes.AUDIO_AC4).setSampleRate(51200).setChannelCount(2).build());
        byte[] first = null;
        try {
            for (int i = 0; i < packets.size(); i++) {
                byte[] pcm = decode(decoder, packets.get(i), i * 40000L);
                require(pcm.length > 0, "native frame missing");
                if (i == 0) first = pcm;
            }
            decoder.flush();
            require(Arrays.equals(first, decode(decoder, packets.get(0), 900000)), "reset PCM differs");
            result.putInt("nativeFrames", packets.size());
            result.putInt("nativeRate", decoder.sampleRate);
            result.putInt("nativeChannels", decoder.channelCount);
        } finally { decoder.release(); }
    }

    private byte[] decode(BakaAc4Decoder decoder, byte[] packet, long timestamp) throws Exception {
        DecoderInputBuffer input = null;
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10);
        while (input == null && System.nanoTime() < deadline) {
            input = decoder.dequeueInputBuffer();
            if (input == null) Thread.sleep(1);
        }
        require(input != null, "input timeout");
        input.ensureSpaceForWrite(packet.length);
        input.data.put(packet); input.flip(); input.timeUs = timestamp;
        decoder.queueInputBuffer(input);
        SimpleDecoderOutputBuffer output = null;
        while (output == null && System.nanoTime() < deadline) {
            output = decoder.dequeueOutputBuffer();
            if (output == null) Thread.sleep(1);
        }
        require(output != null, "output timeout");
        require(output.timeUs == timestamp, "timestamp changed");
        byte[] bytes = new byte[output.data.remaining()]; output.data.get(bytes); output.release();
        return bytes;
    }

    private void playback(File source, android.net.Uri uri, Bundle result) throws Exception {
        require(source.isFile() && source.getCanonicalPath().startsWith(getTargetContext().getCacheDir().getCanonicalPath() + File.separator), "fixture must be in target cache");
        Format format = new Format.Builder().setSampleMimeType(MimeTypes.AUDIO_AC4).setSampleRate(48000).setChannelCount(2).build();
        boolean systemSupported = false;
        for (MediaCodecInfo codec : MediaCodecUtil.getDecoderInfos(MimeTypes.AUDIO_AC4, false, false)) {
            if (codec.isFormatSupported(getTargetContext(), format)) systemSupported = true;
        }
        result.putBoolean("platformSupported", systemSupported);
        CountDownLatch ready = new CountDownLatch(1);
        AtomicReference<PlaybackException> error = new AtomicReference<>();
        AtomicReference<ExoPlayer> playerRef = new AtomicReference<>();
        AtomicReference<String> decoderName = new AtomicReference<>();
        BakaAudioDiagnostics diagnostics = new BakaAudioDiagnostics();
        BakaAc4Policy policy = new BakaAc4Policy();
        runOnMainSync(() -> {
            ExoPlayer player = new ExoPlayer.Builder(getTargetContext(), (handler, video, audio, text, metadata) -> {
                Renderer[] defaults = new DefaultRenderersFactory(getTargetContext()).createRenderers(handler, video, audio, text, metadata);
                Renderer[] renderers = Arrays.copyOf(defaults, defaults.length + 1);
                renderers[defaults.length] = new BakaAc4AudioRenderer(getTargetContext(), handler, audio,
                    new DefaultAudioSink.Builder(getTargetContext()).setEnableFloatOutput(true).build(), policy);
                return renderers;
            }).build();
            playerRef.set(player);
            player.addAnalyticsListener(diagnostics);
            player.addAnalyticsListener(new AnalyticsListener() {
                @Override public void onAudioDecoderInitialized(EventTime time, String name, long initialized, long duration) { decoderName.set(name); }
            });
            player.addListener(new Player.Listener() {
                @Override public void onPlaybackStateChanged(int state) { if (state == Player.STATE_READY) ready.countDown(); }
                @Override public void onPlayerError(PlaybackException failure) { error.set(failure); ready.countDown(); }
            });
            player.setMediaItem(MediaItem.fromUri(uri));
            player.prepare(); player.play();
        });
        try {
            require(ready.await(20, TimeUnit.SECONDS), "playback preparation timeout");
            require(error.get() == null, "playback error: " + describe(error.get()));
            Thread.sleep(1500);
            require(decoderName.get() != null, "no initialized decoder");
            result.putString("playbackDecoder", decoderName.get());
            result.putString("transport", uri.getScheme());
            runOnMainSync(() -> {
                var observation = diagnostics.snapshot(getTargetContext(), playerRef.get());
                result.putBoolean("audioTrackInitialized", Boolean.TRUE.equals(observation.get("trackInitialized")));
                result.putBoolean("audioPositionAdvancing", Boolean.TRUE.equals(observation.get("positionAdvancingObserved")));
            });
            require(result.getBoolean("audioTrackInitialized"), "AudioTrack did not initialize");
            require(result.getBoolean("audioPositionAdvancing"), "AudioTrack did not advance");
            if (!systemSupported) require("baka-ac4-rust".equals(decoderName.get()), "software fallback not selected");
            if (systemSupported) require(!"baka-ac4-rust".equals(decoderName.get()), "system decoder was bypassed");
            runOnMainSync(() -> playerRef.get().seekTo(120000));
            Thread.sleep(1500);
            runOnMainSync(() -> result.putLong("positionAfterSeekMs", playerRef.get().getCurrentPosition()));
            require(result.getLong("positionAfterSeekMs") >= 120000, "seek did not advance");
            require(error.get() == null, "seek error: " + error.get());
            runOnMainSync(() -> { playerRef.get().pause(); playerRef.get().seekTo(1000); playerRef.get().play(); });
            Thread.sleep(1000);
            require(error.get() == null, "backward seek/resume error: " + error.get());
            runOnMainSync(() -> result.putLong("positionAfterBackwardSeekMs", playerRef.get().getCurrentPosition()));
            require(result.getLong("positionAfterBackwardSeekMs") >= 1000 && result.getLong("positionAfterBackwardSeekMs") < 10000,
                "backward seek did not resume near target");
        } finally { runOnMainSync(() -> playerRef.get().release()); }
    }

    private static String describe(Throwable error) {
        StringBuilder detail = new StringBuilder();
        for (int depth = 0; error != null && depth < 8; depth++, error = error.getCause())
            detail.append(error).append("; ");
        return detail.toString();
    }

    /** Test-only Range origin; bounded buffers, no production server or music cache. */
    private static final class FixtureServer implements AutoCloseable {
        private final ServerSocket server;
        private final File source;
        private final java.util.Set<Socket> clients = java.util.concurrent.ConcurrentHashMap.newKeySet();
        FixtureServer(File source) throws Exception {
            this.source = source;
            server = new ServerSocket(0, 8, java.net.InetAddress.getByName("127.0.0.1"));
            Thread accept = new Thread(() -> {
                while (!server.isClosed()) {
                    try {
                        Socket socket = server.accept(); clients.add(socket);
                        Thread worker = new Thread(() -> serve(socket), "ac4-test-http");
                        worker.setDaemon(true); worker.start();
                    } catch (Exception ignored) { break; }
                }
            }, "ac4-test-accept");
            accept.setDaemon(true); accept.start();
        }
        android.net.Uri uri() { return android.net.Uri.parse("http://127.0.0.1:" + server.getLocalPort() + "/fixture.mp4"); }
        private void serve(Socket socket) {
            try (socket; RandomAccessFile file = new RandomAccessFile(source, "r")) {
                socket.setSoTimeout(10000);
                BufferedReader request = new BufferedReader(new InputStreamReader(socket.getInputStream(), StandardCharsets.US_ASCII));
                String first = request.readLine(), line;
                long start = 0, end = file.length() - 1;
                boolean range = false;
                while ((line = request.readLine()) != null && !line.isEmpty()) {
                    if (line.toLowerCase(java.util.Locale.ROOT).startsWith("range: bytes=")) {
                        String[] parts = line.substring(13).trim().split("-", -1);
                        start = Long.parseLong(parts[0]);
                        if (parts.length > 1 && !parts[1].isEmpty()) end = Math.min(end, Long.parseLong(parts[1]));
                        range = true;
                    }
                }
                require(start >= 0 && start <= end && end < file.length(), "invalid fixture range");
                String header = "HTTP/1.1 " + (range ? "206 Partial Content" : "200 OK")
                    + "\r\nContent-Type: audio/mp4\r\nAccept-Ranges: bytes\r\nConnection: close\r\nContent-Length: " + (end - start + 1)
                    + (range ? "\r\nContent-Range: bytes " + start + "-" + end + "/" + file.length() : "") + "\r\n\r\n";
                var output = socket.getOutputStream(); output.write(header.getBytes(StandardCharsets.US_ASCII));
                if (first != null && first.startsWith("HEAD ")) return;
                file.seek(start);
                byte[] buffer = new byte[65536]; long remaining = end - start + 1;
                while (remaining > 0) {
                    int count = file.read(buffer, 0, (int)Math.min(buffer.length, remaining));
                    if (count < 0) break;
                    output.write(buffer, 0, count); remaining -= count;
                }
            } catch (Exception | AssertionError ignored) { /* Client may cancel a read on seek. */ }
            finally { clients.remove(socket); }
        }
        public void close() throws Exception {
            server.close();
            for (Socket socket : clients) socket.close();
        }
    }
}
