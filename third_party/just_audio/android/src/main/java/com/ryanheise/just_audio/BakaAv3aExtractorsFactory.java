package com.ryanheise.just_audio;

import android.net.Uri;
import androidx.media3.extractor.Extractor;
import androidx.media3.extractor.ExtractorsFactory;
import java.util.List;
import java.util.Map;

final class BakaAv3aExtractorsFactory implements ExtractorsFactory {
    private final ExtractorsFactory defaults;
    BakaAv3aExtractorsFactory(ExtractorsFactory defaults) { this.defaults = defaults; }
    @Override public Extractor[] createExtractors() { return wrap(defaults.createExtractors()); }
    @Override public Extractor[] createExtractors(Uri uri, Map<String, List<String>> headers) {
        return wrap(defaults.createExtractors(uri, headers));
    }
    private static Extractor[] wrap(Extractor[] defaults) {
        Extractor[] result = new Extractor[defaults.length + 1];
        result[0] = new BakaAv3aExtractor(defaults);
        System.arraycopy(defaults, 0, result, 1, defaults.length);
        return result;
    }
}
